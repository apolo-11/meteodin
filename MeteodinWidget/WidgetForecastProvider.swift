import CoreLocation
import WidgetKit

struct ForecastEntry: TimelineEntry {
    let date: Date
    let place: ForecastPlace?
    let hours: [ForecastHour]
    let showTemperatureExtrema: Bool
    let needsAppForecast: Bool
}

struct MeteodinProvider: TimelineProvider {
    func placeholder(in context: Context) -> ForecastEntry {
        WidgetForecastReading(place: nil).entry(at: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (ForecastEntry) -> Void) {
        Task {
            let reading = await WidgetForecastLoader.shared.snapshot(for: SelectedPlace.read())
            completion(reading.entry(at: .now))
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<ForecastEntry>) -> Void) {
        Task {
            let selection = SelectedPlace.read()
            let reading = await WidgetForecastLoader.shared.load(for: selection)
            let current = SelectedPlace.read()
            if selection != current {
                let snapshot = await WidgetForecastLoader.shared.snapshot(for: current)
                completion(Timeline(entries: [snapshot.entry(at: .now)],
                                    policy: current == nil ? .never : .after(.now)))
                return
            }
            completion(reading.timeline(at: .now))
        }
    }
}

private struct WidgetForecastReading: Sendable {
    static let refreshInterval: TimeInterval = 3 * 3600
    static let retryInterval: TimeInterval = 30 * 60

    let place: ForecastPlace?
    var forecast: Forecast?
    var retry = false
    var needsAppForecast = false

    func entry(at date: Date) -> ForecastEntry {
        let hours = forecast?.hours(from: date, limit: 48) ?? []
        return ForecastEntry(date: date, place: place, hours: hours,
                             showTemperatureExtrema: ForecastPreferences.showTemperatureExtrema,
                             needsAppForecast: needsAppForecast)
    }

    func hasUsableForecast(at date: Date) -> Bool {
        forecast?.hours(from: date, limit: 2).count == 2
    }

    func timeline(at now: Date) -> Timeline<ForecastEntry> {
        let first = entry(at: now)
        guard place != nil || retry else { return Timeline(entries: [first], policy: .never) }
        let upcoming = (forecast?.samples ?? []).lazy.filter { $0.time > now }.prefix(12)
        let entries = [first] + upcoming.map { entry(at: $0.time) }
        let earliestRetry = now.addingTimeInterval(Self.retryInterval)
        let refreshAt = if retry || first.hours.count < 2 {
            earliestRetry
        } else if let forecast, let last = forecast.samples.last {
            max(earliestRetry, min((needsAppForecast ? now : forecast.fetchedAt).addingTimeInterval(Self.refreshInterval), last.time))
        } else {
            earliestRetry
        }
        return Timeline(entries: entries, policy: .after(refreshAt))
    }
}

private actor WidgetForecastLoader {
    static let shared = WidgetForecastLoader()
    private var requests: [ForecastPlace: Task<WidgetForecastReading, Never>] = [:]

    func snapshot(for selection: ForecastPlace?) async -> WidgetForecastReading {
        guard let selection else { return WidgetForecastReading(place: nil) }
        let access = selection.isGPS ? await WidgetLocationRequest.accessLevel() : .widget
        if access == .denied { return WidgetForecastReading(place: nil) }
        return cached(for: selection, includeWidgetCache: access == .widget)
    }

    func load(for selection: ForecastPlace?) async -> WidgetForecastReading {
        guard let selection else { return WidgetForecastReading(place: nil) }
        if let request = requests[selection] { return await request.value }
        let request = Task { await refresh(for: selection) }
        requests[selection] = request
        let reading = await request.value
        requests[selection] = nil
        return reading
    }

    private func refresh(for selection: ForecastPlace) async -> WidgetForecastReading {
        let previous = cached(for: selection)
        guard selection.isGPS else { return await download(selection, for: selection, fallback: previous) }
        switch await WidgetLocationRequest().read() {
        case .denied:
            WidgetForecastCache.removeGPSForecast()
            return WidgetForecastReading(place: nil, retry: true)
        case .appOnly:
            WidgetForecastCache.removeGPSForecast()
            return cached(for: selection, includeWidgetCache: false)
        case .unavailable:
            var fallback = previous
            fallback.retry = true
            return fallback
        case let .position(latitude, longitude, accuracy):
            guard let position = ForecastPlace.gps(latitude: latitude, longitude: longitude) else {
                var fallback = previous
                fallback.retry = true
                return fallback
            }
            let place = GPSLocalities.nearest(to: position).map(position.named) ?? position
            let moved = previous.place.map { old in
                let distance = CLLocation(latitude: old.latitude, longitude: old.longitude)
                    .distance(from: CLLocation(latitude: latitude, longitude: longitude))
                let changedLocality = !old.needsLocality && !place.needsLocality && old.name != place.name
                return changedLocality || distance >= max(2_000, accuracy)
            } ?? true
            return await download(place, for: selection, fallback: previous, moved: moved)
        }
    }

    private func download(_ place: ForecastPlace, for selection: ForecastPlace, fallback: WidgetForecastReading,
                          moved: Bool = false) async -> WidgetForecastReading {
        guard SelectedPlace.read() == selection else { return WidgetForecastReading(place: nil) }
        if selection.isGPS, await WidgetLocationRequest.accessLevel() != .widget {
            WidgetForecastCache.removeGPSForecast()
            return await snapshot(for: selection)
        }
        let now = Date.now
        if !moved, let forecast = fallback.forecast,
           now.timeIntervalSince(forecast.fetchedAt) < WidgetForecastReading.refreshInterval,
           fallback.hasUsableForecast(at: now) {
            return fallback
        }
        let result = try? await ForecastAPI.forecast(for: place)
        if selection.isGPS, await WidgetLocationRequest.accessLevel() != .widget {
            WidgetForecastCache.removeGPSForecast()
            return await snapshot(for: selection)
        }
        let reading = WidgetForecastReading(place: place, forecast: result)
        guard let result, reading.hasUsableForecast(at: .now) else {
            return WidgetForecastReading(place: fallback.forecast == nil ? place : fallback.place,
                                         forecast: fallback.forecast, retry: true)
        }
        WidgetForecastCache.save(.init(selection: selection, place: place, forecast: result))
        return reading
    }

    private func cached(for selection: ForecastPlace, includeWidgetCache: Bool = true) -> WidgetForecastReading {
        let fromApp = WidgetForecastReading(place: selection, forecast: DiskForecast.read(for: selection),
                                            needsAppForecast: selection.isGPS && !includeWidgetCache)
        guard includeWidgetCache, let saved = WidgetForecastCache.read(for: selection) else { return fromApp }
        let place = saved.place == selection && saved.place.needsLocality ? selection : saved.place
        let fromWidget = WidgetForecastReading(place: place, forecast: saved.forecast)
        let now = Date.now
        let appUsable = fromApp.hasUsableForecast(at: now)
        let widgetUsable = fromWidget.hasUsableForecast(at: now)
        if appUsable != widgetUsable { return appUsable ? fromApp : fromWidget }
        return saved.forecast.fetchedAt >= (fromApp.forecast?.fetchedAt ?? .distantPast) ? fromWidget : fromApp
    }
}

@MainActor
private final class WidgetLocationRequest: NSObject, CLLocationManagerDelegate {
    enum Access { case widget, appOnly, denied }
    enum Result: Sendable {
        case position(latitude: Double, longitude: Double, accuracy: Double)
        case unavailable, appOnly, denied
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<Result, Never>?
    private var timeout: Task<Void, Never>?

    static func accessLevel() -> Access { accessLevel(of: CLLocationManager()) }

    private static func accessLevel(of manager: CLLocationManager) -> Access {
        switch manager.authorizationStatus {
        case .denied, .restricted: return .denied
        case .authorizedAlways, .authorizedWhenInUse: return manager.isAuthorizedForWidgetUpdates ? .widget : .appOnly
        default: return .appOnly
        }
    }

    func read() async -> Result {
        switch Self.accessLevel(of: manager) {
        case .denied: return .denied
        case .appOnly: return .appOnly
        case .widget: break
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: .unavailable)
                    return
                }
                self.continuation = continuation
                manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
                manager.delegate = self
                manager.requestLocation()
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(4)) } catch { return }
                    self?.finish(.unavailable)
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.unavailable) }
        }
    }

    private func finish(_ result: Result) {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel()
        timeout = nil
        manager.stopUpdatingLocation()
        manager.delegate = nil
        continuation.resume(returning: result)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let result: Result
        if let location = locations.last, location.horizontalAccuracy >= 0,
           abs(location.timestamp.timeIntervalSinceNow) <= 5 * 60 {
            result = .position(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                               accuracy: location.horizontalAccuracy)
        } else {
            result = .unavailable
        }
        Task { @MainActor in finish(result) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor in finish(.unavailable) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch Self.accessLevel(of: self.manager) {
            case .denied: finish(.denied)
            case .appOnly: finish(.appOnly)
            case .widget: break
            }
        }
    }
}
