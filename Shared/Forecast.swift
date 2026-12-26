import Foundation

struct ForecastPlace: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let region: String?
    let latitude: Double
    let longitude: Double

    static let prague = Self(id: "3067696", name: "Praha", region: "Hlavní město Praha", latitude: 50.0880, longitude: 14.4208)
    static let unnamedGPS = "Moje poloha"
    var isGPS: Bool { id == "gps" }
    var needsLocality: Bool { isGPS && name == Self.unnamedGPS }

    static func gps(latitude: Double, longitude: Double) -> Self? {
        let latitude = (latitude * 1_000).rounded() / 1_000
        let longitude = (longitude * 1_000).rounded() / 1_000
        guard (48.4...51.2).contains(latitude), (12.0...19.1).contains(longitude) else { return nil }
        return Self(id: "gps", name: unnamedGPS, region: nil, latitude: latitude, longitude: longitude)
    }

    func named(_ name: String) -> Self {
        Self(id: id, name: name, region: region, latitude: latitude, longitude: longitude)
    }

    var displayName: String {
        if needsLocality { return String(localized: "Moje poloha") }
        if id == Self.prague.id || (isGPS && name == Self.prague.name) { return String(localized: "Praha") }
        return name
    }

    var displayRegion: String? {
        if id == Self.prague.id, region == Self.prague.region {
            return String(localized: "Hlavní město Praha")
        }
        return region
    }

    // A name resolved after a GPS forecast starts does not change the forecast location.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude &&
            (lhs.isGPS || (lhs.name == rhs.name && lhs.region == rhs.region))
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(latitude)
        hasher.combine(longitude)
        if !isGPS {
            hasher.combine(name)
            hasher.combine(region)
        }
    }
}

enum GPSLocalities {
    private struct Locality: Sendable {
        let name: String
        let latitude: Double
        let longitude: Double
    }

    private static let localities: [Locality] = {
        guard let url = Bundle.main.url(forResource: "Localities", withExtension: "tsv"),
              let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return data.split(whereSeparator: \.isNewline).compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let fields = line.split(separator: "\t")
            guard fields.count == 3, let latitude = Double(fields[1]), let longitude = Double(fields[2]) else {
                return nil
            }
            return Locality(name: String(fields[0]), latitude: latitude, longitude: longitude)
        }
    }()

    static func nearest(to place: ForecastPlace) -> String? {
        let longitudeScale = cos(place.latitude * .pi / 180)
        var shortestDistanceSquared = Double.infinity
        var name: String?
        for locality in localities {
            let latitudeDelta = locality.latitude - place.latitude
            let longitudeDelta = (locality.longitude - place.longitude) * longitudeScale
            let distanceSquared = latitudeDelta * latitudeDelta + longitudeDelta * longitudeDelta
            if distanceSquared < shortestDistanceSquared {
                shortestDistanceSquared = distanceSquared
                name = locality.name
            }
        }
        return name
    }
}

struct ForecastSample: Codable, Sendable {
    let time: Date
    let temperature: Double?
    let apparent: Double?
    let dewPoint: Double?
    let humidity: Double?
    let cloudTotal: Double?
    let precipitation: Double?
    let snowfall: Double?
    let pressure: Double?
    let cloudLow: Double?
    let cloudMid: Double?
    let cloudHigh: Double?
    let wind: Double?
    let direction: Double?
    let gust: Double?
    let code: Int?
    let isDay: Bool
}

struct ForecastHour: Identifiable, Sendable {
    let sample: ForecastSample
    let nextSample: ForecastSample?

    var time: Date { sample.time }
    var id: Date { time }
    var endTime: Date { time.addingTimeInterval(ForecastClock.hour) }
    var midpoint: Date { time.addingTimeInterval(ForecastClock.hour / 2) }
    var precipitation: Double? { nextSample?.precipitation }
    var snowfall: Double? { nextSample?.snowfall }
    var gust: Double? { nextSample?.gust }

    var code: Int? {
        // Open-Meteo's precipitation codes describe the hour ending at the sample time.
        let nextCode = nextSample?.code
        if WeatherCondition.isPrecipitation(nextCode) || WeatherCondition.isPrecipitation(sample.code) {
            return nextCode
        }
        return sample.code
    }

    var condition: (name: String, icon: String) {
        WeatherCondition.description(for: code, isDay: sample.isDay)
    }
}

enum WeatherCondition {
    static func isPrecipitation(_ code: Int?) -> Bool {
        // Cloud, fog, and clear-sky codes are instantaneous. Precipitation codes start at 51.
        (code ?? 0) >= 51
    }

    static func description(for code: Int?, isDay: Bool) -> (name: String, icon: String) {
        switch code {
        case 0: (String(localized: "Jasno"), isDay ? "sun.max.fill" : "moon.stars.fill")
        case 1: (String(localized: "Skoro jasno"), isDay ? "cloud.sun.fill" : "cloud.moon.fill")
        case 2: (String(localized: "Polojasno"), isDay ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: (String(localized: "Zataženo"), "cloud.fill")
        case 45, 48: (String(localized: "Mlha"), "cloud.fog.fill")
        case 51, 53, 55: (String(localized: "Mrholení"), "cloud.drizzle.fill")
        case 56, 57, 66, 67: (String(localized: "Mrznoucí srážky"), "cloud.sleet.fill")
        case 61, 63, 65, 80, 81, 82: (String(localized: "Déšť"), "cloud.rain.fill")
        case 71, 73, 75, 77, 85, 86: (String(localized: "Sněžení"), "cloud.snow.fill")
        case 95, 96, 97, 99: (String(localized: "Bouřky"), "cloud.bolt.rain.fill")
        default: (String(localized: "Předpověď"), "cloud")
        }
    }
}

struct Forecast: Codable, Sendable {
    let samples: [ForecastSample]
    let fetchedAt: Date

    private enum CodingKeys: String, CodingKey {
        case samples = "hours"
        case fetchedAt
    }

    func hours(from date: Date, limit: Int) -> [ForecastHour] {
        let start = ForecastClock.startOfHour(date)
        return samples.indices.lazy.filter { samples[$0].time >= start }.prefix(limit).map { index in
            let sample = samples[index]
            let nextIndex = index + 1
            let nextSample = samples.indices.contains(nextIndex) ? samples[nextIndex] : nil
            let isConsecutive = nextSample?.time.timeIntervalSince(sample.time) == ForecastClock.hour
            return ForecastHour(sample: sample, nextSample: isConsecutive ? nextSample : nil)
        }
    }
}

struct ForecastDay: Identifiable, Sendable {
    let date: Date
    let minimum: Double
    let maximum: Double
    let precipitation: Double?
    let maximumWind: Double?
    let code: Int?

    var id: Date { date }
}

struct OutlookForecast: Sendable {
    let days: [ForecastDay]
    let fetchedAt: Date
}

enum ForecastError: LocalizedError {
    case unavailable, outlookUnavailable, badResponse, outsideCoverage

    var errorDescription: String? {
        switch self {
        case .unavailable: String(localized: "Pro tuto polohu teď nejsou dostupná data ALADIN.")
        case .outlookUnavailable: String(localized: "Dlouhodobá předpověď teď není dostupná.")
        case .badResponse: String(localized: "Server předpovědi neodpověděl správně.")
        case .outsideCoverage: String(localized: "Model ALADIN CZ pokrývá Česko a okolí hranic.")
        }
    }
}

enum ForecastAPI {
    private static let forecastEndpoint = "https://api.open-meteo.com/v1/forecast"
    static let model = "chmi_aladin_cz_1km"
    static let attribution = String(localized: "Data ČHMÚ · Model ALADIN CZ 1 km · Open-Meteo")
    private static let session = URLSession(configuration: .ephemeral)
    static let fields = [
        "temperature_2m", "apparent_temperature", "dew_point_2m", "relative_humidity_2m",
        "precipitation", "snowfall", "pressure_msl", "cloud_cover",
        "cloud_cover_low", "cloud_cover_mid", "cloud_cover_high", "wind_speed_10m",
        "wind_direction_10m", "wind_gusts_10m", "weather_code", "is_day"
    ]

    static func forecast(for place: ForecastPlace) async throws -> Forecast {
        let response: HourlyResponse = try await request(forecastURL(
            latitudes: [place.latitude], longitudes: [place.longitude], fields: fields
        ))
        let samples = response.hourly.samples
        guard !samples.isEmpty else { throw ForecastError.unavailable }
        return Forecast(samples: samples, fetchedAt: .now)
    }

    static func outlook(for place: ForecastPlace) async throws -> OutlookForecast {
        var url = URLComponents(string: forecastEndpoint)!
        let fields = [
            "weather_code", "temperature_2m_max", "temperature_2m_min", "precipitation_sum",
            "wind_speed_10m_max"
        ]
        url.queryItems = [
            URLQueryItem(name: "latitude", value: String(place.latitude)),
            URLQueryItem(name: "longitude", value: String(place.longitude)),
            URLQueryItem(name: "models", value: "ecmwf_ifs"),
            URLQueryItem(name: "daily", value: fields.joined(separator: ",")),
            URLQueryItem(name: "wind_speed_unit", value: "ms"),
            URLQueryItem(name: "forecast_days", value: "10"),
            URLQueryItem(name: "timezone", value: ForecastClock.zone.identifier)
        ]
        let response: DailyResponse = try await request(url.url!)
        let days = response.daily.days
        guard !days.isEmpty else { throw ForecastError.outlookUnavailable }
        return OutlookForecast(days: days, fetchedAt: .now)
    }

    static func nearbyPrecipitation(for place: ForecastPlace) async throws -> [Date: Double] {
        // Sample the centre and eight nearby locations, about 2 km apart.
        let latitudeStep = 2.0 / 111
        let longitudeStep = latitudeStep / cos(place.latitude * .pi / 180)
        let offsets = [-1.0, 0, 1]
        let locations = offsets.flatMap { north in
            offsets.map { east in
                (place.latitude + north * latitudeStep, place.longitude + east * longitudeStep)
            }
        }
        let responses: [HourlyResponse] = try await request(forecastURL(
            latitudes: locations.map(\.0), longitudes: locations.map(\.1), fields: ["precipitation"]
        ))
        var values: [Date: Double] = [:]
        for response in responses {
            for (time, value) in zip(response.hourly.time, response.hourly.precipitation ?? []) {
                if let value, value.isFinite {
                    let date = Date(timeIntervalSince1970: time - ForecastClock.hour)
                    values[date] = max(values[date] ?? value, value)
                }
            }
        }
        guard !values.isEmpty else { throw ForecastError.unavailable }
        return values
    }

    static func search(_ name: String) async throws -> [ForecastPlace] {
        var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        url.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "count", value: "20"),
            URLQueryItem(name: "language", value: ForecastClock.language),
            URLQueryItem(name: "countryCode", value: "CZ")
        ]
        let response: SearchResponse = try await request(url.url!)
        return (response.results ?? []).filter { $0.country_code == "CZ" }.map {
            ForecastPlace(id: String($0.id), name: $0.name, region: $0.admin2 ?? $0.admin1,
                          latitude: $0.latitude, longitude: $0.longitude)
        }
    }

    private static func forecastURL(latitudes: [Double], longitudes: [Double], fields: [String]) -> URL {
        var url = URLComponents(string: forecastEndpoint)!
        url.queryItems = [
            URLQueryItem(name: "latitude", value: latitudes.map { String($0) }.joined(separator: ",")),
            URLQueryItem(name: "longitude", value: longitudes.map { String($0) }.joined(separator: ",")),
            URLQueryItem(name: "hourly", value: fields.joined(separator: ",")),
            URLQueryItem(name: "models", value: model),
            URLQueryItem(name: "forecast_hours", value: "72"),
            URLQueryItem(name: "wind_speed_unit", value: "ms"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "timezone", value: "GMT")
        ]
        return url.url!
    }

    private static func request<T: Decodable>(_ url: URL) async throws -> T {
        var request = URLRequest(url: url, timeoutInterval: 18)
        request.cachePolicy = .reloadRevalidatingCacheData
        let (data, response) = try await session.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw ForecastError.badResponse
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

private struct SearchResponse: Decodable {
    struct Match: Decodable {
        let id: Int
        let name: String
        let admin1: String?
        let admin2: String?
        let country_code: String
        let latitude: Double
        let longitude: Double
    }

    let results: [Match]?
}

private struct HourlyResponse: Decodable {
    let hourly: Hourly
}

struct DailyResponse: Decodable {
    struct Daily: Decodable {
        let time: [String]
        let temperature_2m_min: [Double?]
        let temperature_2m_max: [Double?]
        let precipitation_sum: [Double?]?
        let wind_speed_10m_max: [Double?]?
        let weather_code: [Int?]?

        var days: [ForecastDay] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = ForecastClock.calendar
            formatter.timeZone = ForecastClock.zone
            formatter.dateFormat = "yyyy-MM-dd"

            return zip(temperature_2m_min, temperature_2m_max).enumerated().compactMap { index, temperatures in
                guard time.indices.contains(index), let date = formatter.date(from: time[index]),
                      let minimum = temperatures.0, let maximum = temperatures.1 else { return nil }
                return ForecastDay(
                    date: date, minimum: minimum, maximum: maximum,
                    precipitation: value(precipitation_sum, at: index),
                    maximumWind: value(wind_speed_10m_max, at: index),
                    code: value(weather_code, at: index)
                )
            }
        }

        private func value<T>(_ values: [T?]?, at index: Int) -> T? {
            guard let values, values.indices.contains(index) else { return nil }
            return values[index]
        }
    }

    let daily: Daily
}

private struct Hourly: Decodable {
    let time: [Double]
    let temperature_2m: [Double?]?
    let apparent_temperature: [Double?]?
    let dew_point_2m: [Double?]?
    let cloud_cover: [Double?]?
    let relative_humidity_2m: [Double?]?
    let precipitation: [Double?]?
    let snowfall: [Double?]?
    let pressure_msl: [Double?]?
    let cloud_cover_low: [Double?]?
    let cloud_cover_mid: [Double?]?
    let cloud_cover_high: [Double?]?
    let wind_speed_10m: [Double?]?
    let wind_direction_10m: [Double?]?
    let wind_gusts_10m: [Double?]?
    let weather_code: [Int?]?
    let is_day: [Int?]?

    var samples: [ForecastSample] {
        guard let temperature_2m, temperature_2m.count == time.count,
              let lastValid = temperature_2m.lastIndex(where: { $0 != nil }) else { return [] }
        return (0...lastValid).map { index in
            ForecastSample(
                time: Date(timeIntervalSince1970: time[index]),
                temperature: temperature_2m[index], apparent: value(apparent_temperature, at: index),
                dewPoint: value(dew_point_2m, at: index), humidity: value(relative_humidity_2m, at: index),
                cloudTotal: value(cloud_cover, at: index),
                precipitation: value(precipitation, at: index), snowfall: value(snowfall, at: index),
                pressure: value(pressure_msl, at: index), cloudLow: value(cloud_cover_low, at: index),
                cloudMid: value(cloud_cover_mid, at: index), cloudHigh: value(cloud_cover_high, at: index),
                wind: value(wind_speed_10m, at: index), direction: value(wind_direction_10m, at: index),
                gust: value(wind_gusts_10m, at: index), code: value(weather_code, at: index),
                isDay: value(is_day, at: index) == 1
            )
        }
    }

    private func value<T>(_ values: [T?]?, at index: Int) -> T? {
        guard let values, values.indices.contains(index) else { return nil }
        return values[index]
    }
}

enum ForecastClock {
    static let hour: TimeInterval = 3600
    static let zone = TimeZone(identifier: "Europe/Prague")!
    static let language = Bundle.main.preferredLocalizations.first == "en" ? "en" : "cs"
    static let locale: Locale = {
        let region = Locale.current.region?.identifier ?? (language == "en" ? "GB" : "CZ")
        return Locale(identifier: "\(language)_\(region)")
    }()

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = locale
        return calendar
    }

    static func startOfHour(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / hour) * hour)
    }

    static func midnightDates(in hours: [ForecastHour]) -> [Date] {
        guard let start = hours.first?.time, let end = hours.last?.time else { return [] }
        let calendar = calendar
        var midnight = calendar.startOfDay(for: start)
        var dates: [Date] = []
        while midnight <= end {
            if midnight >= start { dates.append(midnight) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: midnight) else { break }
            midnight = next
        }
        return dates
    }

    static func format(_ date: Date, _ template: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    static func number(_ value: Double?, decimals: Int = 0) -> String {
        guard let value else { return "—" }
        return value.formatted(.number.precision(.fractionLength(decimals)).locale(locale))
    }

    static func wind(_ value: Double?, inKilometers: Bool) -> String {
        let adjusted = value.map { inKilometers ? $0 * 3.6 : $0 }
        return "\(number(adjusted, decimals: inKilometers ? 0 : 1)) \(inKilometers ? "km/h" : "m/s")"
    }
}

enum SelectedPlace {
    static let group = "group.cz.apolo.meteogram"
    static let key = "selectedForecastPlace"

    static func read(fallback: UserDefaults? = nil) -> ForecastPlace? {
        let data = UserDefaults(suiteName: group)?.data(forKey: key) ?? fallback?.data(forKey: key)
        return data.flatMap { try? JSONDecoder().decode(ForecastPlace.self, from: $0) }
    }

    static func save(_ place: ForecastPlace) {
        guard let data = try? JSONEncoder().encode(place) else { return }
        UserDefaults.standard.set(data, forKey: key)
        UserDefaults(suiteName: group)?.set(data, forKey: key)
    }

    static func remove() {
        UserDefaults(suiteName: group)?.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
    }
}

enum ForecastPreferences {
    static let store = UserDefaults(suiteName: SelectedPlace.group)
    // Keep the existing key so an upgrade preserves the user's choice.
    static let temperatureExtremaKey = "showDailyTemperatureExtrema"

    static var showTemperatureExtrema: Bool {
        store?.object(forKey: temperatureExtremaKey) as? Bool ?? true
    }
}

enum DiskForecast {
    struct Saved: Codable {
        let place: ForecastPlace
        let forecast: Forecast
    }

    private static var url: URL {
        (FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SelectedPlace.group)
         ?? URL.cachesDirectory).appending(path: "last-aladin-forecast.json")
    }

    static func read(for place: ForecastPlace) -> Forecast? {
        guard let saved = read(), saved.place == place else { return nil }
        return saved.forecast
    }

    private static func read() -> Saved? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    static func removeGPSForecast() {
        guard read()?.place.isGPS == true else { return }
        try? FileManager.default.removeItem(at: url)
    }

    static func save(_ forecast: Forecast, for place: ForecastPlace) {
        guard let data = try? JSONEncoder().encode(Saved(place: place, forecast: forecast)) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

enum WidgetForecastCache {
    struct Saved: Codable, Sendable {
        let selection: ForecastPlace
        let place: ForecastPlace
        let forecast: Forecast
    }

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SelectedPlace.group)?
            .appending(path: "widget-aladin-forecast.json")
    }

    static func read(for selection: ForecastPlace) -> Saved? {
        guard let url, let saved = read(at: url), saved.selection == selection else { return nil }
        return saved
    }

    private static func read(at url: URL) -> Saved? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    static func save(_ saved: Saved) {
        guard let url, let data = try? JSONEncoder().encode(saved) else { return }
        // Coordinate with the app if it clears the saved GPS location during a refresh.
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: nil) { url in
            guard SelectedPlace.read() == saved.selection else { return }
            if let existing = read(at: url), existing.selection == saved.selection,
               existing.forecast.fetchedAt > saved.forecast.fetchedAt { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    static func removeGPSForecast() {
        guard let url else { return }
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: nil) { url in
            guard read(at: url)?.place.isGPS == true else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }
}
