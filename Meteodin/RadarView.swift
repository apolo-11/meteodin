import MapKit
import SwiftUI

struct RadarView: View {
    let place: ForecastPlace?
    let localHours: [ForecastHour]
    let active: Bool
    let bottomMargin: CGFloat
    let choosePlace: () -> Void
    let refreshForecast: () async -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var sequence: RadarSequence?
    @State private var frameIndex = 0
    @State private var playOverride: Bool?
    @State private var loadError: String?
    @State private var lastAttempt = Date.distantPast
    @State private var loading = false

    private var frame: RadarFrame? {
        guard let frames = sequence?.frames, frames.indices.contains(frameIndex) else { return nil }
        return frames[frameIndex]
    }

    private var playing: Bool { playOverride ?? !reduceMotion }
    private var canPlay: Bool { (sequence?.frames.count ?? 0) > 1 }

    private var frameDelay: TimeInterval {
        guard let frames = sequence?.frames, frames.indices.contains(frameIndex + 1) else { return 1.2 }
        let gap = frames[frameIndex + 1].date.timeIntervalSince(frames[frameIndex].date)
        return min(0.8, max(0.24, gap / 300 * 0.24))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                radarCard
                localForecast
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: 690)
            .frame(maxWidth: .infinity)
        }
        .contentMargins(.bottom, bottomMargin, for: .scrollContent)
        .background(Color.canvas.ignoresSafeArea())
        .refreshable { await refresh() }
        .task(id: active) {
            guard active else { return }
            while !Task.isCancelled {
                if Date.now.timeIntervalSince(lastAttempt) >= 300 {
                    await loadRadar()
                }
                do { try await Task.sleep(for: .seconds(30)) } catch { break }
            }
        }
        .task(id: active && playing && canPlay) {
            guard active && playing && canPlay else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(frameDelay)) } catch { break }
                advance()
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Meteoradar").font(.title2.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                Task { await refresh() }
            } label: {
                Group {
                    if loading {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17, weight: .medium))
                    }
                }
                .frame(width: 44, height: 44)
                .background(Color.paper, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(loading)
            .accessibilityLabel("Aktualizovat radar")
        }
    }

    private var radarCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let sequence, let frame {
                HStack(alignment: .firstTextBaseline) {
                    let title: LocalizedStringKey = frame.kind == .observation ? "Radarové měření" : "Radarový odhad"
                    Label(
                        title,
                        systemImage: frame.kind == .observation ? "dot.radiowaves.left.and.right" : "clock.arrow.circlepath"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(frame.kind == .observation ? Color.brand : Color.precip)
                    Spacer(minLength: 8)
                    Text(ForecastClock.format(frame.date, "dMHHmm"))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .accessibilityElement(children: .combine)

                RadarMap(frame: frame, place: place)
                    .frame(height: 305)
                    .clipShape(RoundedRectangle(cornerRadius: 13))

                playbackControls(sequence)
                if let error = loadError {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                } else if let end = sequence.forecastEnd, let base = sequence.extrapolatedFrom {
                    Text("Odhad do \(ForecastClock.format(end, "HHmm")) z měření v \(ForecastClock.format(base, "HHmm")).")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Radarový odhad teď není dostupný.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if let error = loadError {
                ContentUnavailableView {
                    Label("Radar není dostupný", systemImage: "cloud.slash")
                } description: {
                    Text(error)
                } actions: {
                    Button("Zkusit znovu") { Task { await loadRadar() } }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("Načítám radarové snímky…")
                    .frame(maxWidth: .infinity, minHeight: 275)
            }

            VStack(alignment: .leading, spacing: 4) {
                Link("Radarová data ČHMÚ · CZRAD a COTREC", destination: RadarFeed.dataURL)
                Link("Licence otevřených dat (CC BY 4.0)", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                Text("Snímky upravujeme tak, aby byly oblasti bez radarových dat průhledné.")
                    .foregroundStyle(.secondary)
            }
            .font(.caption2)
            .tint(Color.brand)
        }
        .padding(12)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.edge, lineWidth: 1).allowsHitTesting(false) }
    }

    private func playbackControls(_ sequence: RadarSequence) -> some View {
        HStack(spacing: 4) {
            Button {
                if !playing && frameIndex == sequence.frames.count - 1 { frameIndex = 0 }
                playOverride = !playing
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .frame(width: 44, height: 44)
                    .background(Color.summary, in: Circle())
            }
            .accessibilityLabel(playing ? Text("Pozastavit animaci") : Text("Přehrát animaci"))
            .disabled(!canPlay)

            Button {
                step(by: -1)
            } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Předchozí snímek")
            .disabled(frameIndex == 0)

            Button {
                step(by: 1)
            } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Další snímek")
            .disabled(frameIndex >= sequence.frames.count - 1)

            Spacer(minLength: 4)
            Button {
                playOverride = false
                showLatestObservation(sequence)
            } label: {
                Text("Poslední měření")
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.trailing)
                    .frame(minHeight: 44)
            }
        }
        .buttonStyle(.plain)
    }

    private var localForecast: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Hodinové srážky · ALADIN")
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            Button(action: choosePlace) {
                Label(place?.displayName ?? String(localized: "Vyhledat místo"), systemImage: "mappin")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.brand)
                    .frame(minHeight: 36)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Otevře výběr místa")

            if place != nil && localHours.isEmpty {
                Text("Hodinový výhled zatím není dostupný.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if !localHours.isEmpty {
                let columns = dynamicTypeSize.isAccessibilitySize ? 1 : localHours.count
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                    ForEach(localHours) { hour in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Do \(ForecastClock.format(hour.endTime, "HHmm"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(ForecastClock.number(hour.precipitation, decimals: 1)) mm")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Color.precip)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                        .background(Color.canvas, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 20))
    }

    private func refresh() async {
        async let radar: Void = loadRadar(showLatest: true)
        async let forecast: Void = refreshForecast()
        _ = await (radar, forecast)
    }

    private func loadRadar(showLatest: Bool = false) async {
        guard !loading else { return }
        loading = true
        lastAttempt = .now
        defer {
            loading = false
            if Task.isCancelled { lastAttempt = .distantPast }
        }

        do {
            let next = try await RadarFeed.load()
            try Task.checkCancellation()
            let previous = frame?.date
            sequence = next
            loadError = nil
            if let previous, playing, !showLatest {
                frameIndex = next.frames.firstIndex { $0.date >= previous } ?? 0
            } else {
                showLatestObservation(next)
            }
        } catch where Task.isCancelled {
            return
        } catch {
            loadError = error is URLError
                ? String(localized: "Radarová data se nepodařilo aktualizovat.")
                : error.localizedDescription
        }
    }

    private func showLatestObservation(_ sequence: RadarSequence) {
        frameIndex = sequence.frames.firstIndex { $0.date == sequence.latestObservation.date } ?? 0
    }

    private func step(by offset: Int) {
        guard let frames = sequence?.frames, frames.indices.contains(frameIndex + offset) else { return }
        playOverride = false
        frameIndex += offset
    }

    private func advance() {
        guard let count = sequence?.frames.count, count > 1 else { return }
        frameIndex = (frameIndex + 1) % count
    }
}

private struct RadarMap: UIViewRepresentable {
    let frame: RadarFrame
    let place: ForecastPlace?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        map.pointOfInterestFilter = .excludingAll
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.setRegion(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 49.8, longitude: 15.5),
            span: MKCoordinateSpan(latitudeDelta: 3.8, longitudeDelta: 8.1)
        ), animated: false)
        map.addOverlay(context.coordinator.overlay, level: .aboveRoads)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.frameDate != frame.date || coordinator.frameKind != frame.kind {
            coordinator.frameDate = frame.date
            coordinator.frameKind = frame.kind
            coordinator.renderer.setImage(frame.image)
        }
        if coordinator.place != place {
            coordinator.place = place
            map.removeAnnotation(coordinator.pin)
            if let place {
                coordinator.pin.coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
                coordinator.pin.title = place.displayName
                map.addAnnotation(coordinator.pin)
            }
        } else if let place, coordinator.pin.title != place.displayName {
            coordinator.pin.title = place.displayName
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        let overlay = RadarOverlay()
        let pin = MKPointAnnotation()
        lazy var renderer = RadarRenderer(overlay: overlay)
        var frameDate: Date?
        var frameKind: RadarFrame.Kind?
        var place: ForecastPlace?

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            renderer
        }
    }
}

private final class RadarOverlay: NSObject, MKOverlay {
    let coordinate = CLLocationCoordinate2D(latitude: 49.75, longitude: 15.45)

    var boundingMapRect: MKMapRect {
        let northwest = MKMapPoint(CLLocationCoordinate2D(latitude: 51.458, longitude: 11.267))
        let southeast = MKMapPoint(CLLocationCoordinate2D(latitude: 48.047, longitude: 19.624))
        return MKMapRect(x: northwest.x, y: northwest.y, width: southeast.x - northwest.x, height: southeast.y - northwest.y)
    }
}

private final class RadarRenderer: MKOverlayRenderer {
    private let lock = NSLock()
    private var image: CGImage?

    func setImage(_ image: CGImage) {
        lock.withLock { self.image = image }
        setNeedsDisplay()
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let image = lock.withLock({ self.image }) else { return }
        let target = rect(for: overlay.boundingMapRect)
        context.saveGState()
        // Hide the embedded timestamp and border without shifting the radar pixels.
        let pixelWidth = target.width / CGFloat(image.width)
        let pixelHeight = target.height / CGFloat(image.height)
        context.clip(to: CGRect(x: target.minX + pixelWidth, y: target.minY + 12 * pixelHeight,
                               width: target.width - 2 * pixelWidth, height: target.height - 13 * pixelHeight))
        context.translateBy(x: target.minX, y: target.maxY)
        context.scaleBy(x: 1, y: -1)
        context.setAlpha(0.77)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(origin: .zero, size: target.size))
        context.restoreGState()
    }
}
