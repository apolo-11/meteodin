import Foundation
import ImageIO

struct RadarFrame: Identifiable {
    enum Kind {
        case observation, prediction
    }

    let date: Date
    let image: CGImage
    let kind: Kind

    var id: Date { date }
}

struct RadarSequence {
    let frames: [RadarFrame]
    let latestObservation: RadarFrame
    let extrapolatedFrom: Date?

    var forecastEnd: Date? {
        guard let last = frames.last, last.kind == .prediction else { return nil }
        return last.date
    }
}

enum RadarFeed {
    static let dataURL = URL(string: "https://opendata.chmi.cz/meteorology/weather/radar/")!

    private static let observationURL = dataURL.appending(path: "composite/maxz/png_masked/")
    private static let predictionURL = dataURL.appending(path: "composite/fct_maxz/png_masked/")
    private static let observationName = #/href="pacz2gmaps3\.z_max3d\.(\d{8}\.\d{4})\.0\.png"/#
    private static let predictionName = #/pacz2gmaps3\.fct_z_max\.(\d{8}\.\d{4})\.(10|20|30|40|50|60)\.png/#

    private struct Entry {
        let stamp: String
        let date: Date
    }

    static func load(now: Date = .now) async throws -> RadarSequence {
        let listing = try await download(observationURL, revalidate: true)
        let entries = observationEntries(in: listing, now: now)
        guard !entries.isEmpty else { throw RadarError.noMeasurements }

        async let observed = observations(for: entries)
        async let predicted = extrapolation(for: entries)
        let (observations, prediction) = await (observed, predicted)
        try Task.checkCancellation()
        guard let latest = observations.last else { throw RadarError.noMeasurements }

        let future = prediction?.frames.filter { $0.date > max(latest.date, now) } ?? []
        return RadarSequence(
            frames: observations + future,
            latestObservation: latest,
            extrapolatedFrom: future.isEmpty ? nil : prediction?.base
        )
    }

    private static func observationEntries(in listing: Data, now: Date) -> [Entry] {
        let html = String(decoding: listing, as: UTF8.self)
        let oldest = now.addingTimeInterval(-3600)
        let formatter = utcFormatter()
        let stamps = Set(html.matches(of: observationName).map { String($0.1) })
        return stamps.sorted().suffix(24).compactMap { stamp in
            guard let date = formatter.date(from: stamp), (oldest...now).contains(date) else { return nil }
            return Entry(stamp: stamp, date: date)
        }
    }

    private static func observations(for entries: [Entry]) async -> [RadarFrame] {
        await withTaskGroup(of: RadarFrame?.self) { group in
            for entry in entries {
                group.addTask {
                    let url = observationURL.appending(path: "pacz2gmaps3.z_max3d.\(entry.stamp).0.png")
                    guard let data = try? await download(url), let image = image(from: data) else { return nil }
                    return RadarFrame(date: entry.date, image: image, kind: .observation)
                }
            }
            var frames: [RadarFrame] = []
            for await frame in group {
                if let frame { frames.append(frame) }
            }
            return frames.sorted { $0.date < $1.date }
        }
    }

    private static func extrapolation(for entries: [Entry]) async -> (base: Date, frames: [RadarFrame])? {
        for entry in entries.suffix(3).reversed() {
            guard !Task.isCancelled else { return nil }
            let url = predictionURL.appending(path: "pacz2gmaps3.fct_z_max.\(entry.stamp).ft60s10.tar")
            guard let archive = try? await download(url) else { continue }
            let frames = predictionFrames(in: archive, from: entry.date)
            if !frames.isEmpty { return (entry.date, frames) }
        }
        return nil
    }

    static func predictionFrames(in archive: Data, from base: Date) -> [RadarFrame] {
        // ČHMÚ uses plain TAR with 512-byte records and one PNG per lead time.
        let formatter = utcFormatter()
        var offset = 0
        var frames: [Date: RadarFrame] = [:]
        while archive.count - offset >= 512 {
            if archive[offset] == 0 { break }
            let name = String(decoding: archive[offset..<(offset + 100)].prefix { $0 != 0 }, as: UTF8.self)
            let sizeField = String(decoding: archive[(offset + 124)..<(offset + 136)], as: UTF8.self)
            let start = offset + 512
            guard let size = Int(sizeField.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\0"))), radix: 8),
                  size >= 0, size <= archive.count - start else { break }
            let type = archive[offset + 156]
            if type == 0 || type == 48,
               let filename = name.split(separator: "/").last,
               let match = filename.wholeMatch(of: predictionName),
               let date = formatter.date(from: String(match.1)),
               let minutes = Int(match.2), date.timeIntervalSince(base) == Double(minutes * 60),
               let image = image(from: archive.subdata(in: start..<(start + size))) {
                frames[date] = RadarFrame(date: date, image: image, kind: .prediction)
            }
            offset = start + ((size + 511) / 512) * 512
        }
        return frames.values.sorted { $0.date < $1.date }
    }

    private static func utcFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd.HHmm"
        return formatter
    }

    private static func image(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              ),
              image.width == 680, image.height == 460 else { return nil }
        // The bands above and to the right of the map are vertical cross-sections.
        guard let map = image.cropping(to: CGRect(x: 0, y: 82, width: 598, height: 378)) else { return nil }
        return clearMissingCoverage(in: map) ?? map
    }

    private static func clearMissingCoverage(in map: CGImage) -> CGImage? {
        let bytesPerRow = map.width * 4
        let byteCount = bytesPerRow * map.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: map.width, height: map.height, bitsPerComponent: 8,
                                      bytesPerRow: bytesPerRow, space: colorSpace,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.draw(map, in: CGRect(x: 0, y: 0, width: map.width, height: map.height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: byteCount)

        // The CZRAD palette uses opaque #C4C4C4 for areas without data.
        for offset in stride(from: 0, to: byteCount, by: 4) {
            guard pixels[offset] == 196, pixels[offset + 1] == 196,
                  pixels[offset + 2] == 196, pixels[offset + 3] == 255 else { continue }
            pixels[offset] = 0
            pixels[offset + 1] = 0
            pixels[offset + 2] = 0
            pixels[offset + 3] = 0
        }
        return context.makeImage()
    }

    private static func download(_ url: URL, revalidate: Bool = false) async throws -> Data {
        let policy: URLRequest.CachePolicy = revalidate ? .reloadRevalidatingCacheData : .useProtocolCachePolicy
        let request = URLRequest(url: url, cachePolicy: policy, timeoutInterval: 10)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private enum RadarError: LocalizedError {
        case noMeasurements

        var errorDescription: String? {
            String(localized: "ČHMÚ zatím neposkytl radarové snímky z poslední hodiny.")
        }
    }
}
