import CoreLocation
import SwiftUI
import WidgetKit

@MainActor
final class ForecastModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var place = SelectedPlace.read(fallback: .standard)
    @Published private(set) var forecast: Forecast?
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var outlook: OutlookForecast?
    @Published private(set) var outlookLoading = false
    @Published private(set) var outlookError: String?
    @Published private(set) var locating = false
    @Published var locationError: String?

    private var requestID = UUID()
    private var outlookRequestID = UUID()
    private var localityTask: Task<Void, Never>?
    private let locationManager = CLLocationManager()
    private static let skippedLocationKey = "skipAutomaticLocation"

    var hasLocationPermission: Bool {
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: true
        default: false
        }
    }

    override init() {
        super.init()
        if let place {
            forecast = DiskForecast.read(for: place)
        }
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func choose(_ place: ForecastPlace) {
        locating = false
        guard self.place != place else { return }
        localityTask?.cancel()
        requestID = UUID()
        loading = false
        resetOutlook()
        forecast = DiskForecast.read(for: place)
        error = nil
        self.place = place
        SelectedPlace.save(place)
        if !place.isGPS {
            DiskForecast.removeGPSForecast()
            WidgetForecastCache.removeGPSForecast()
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    func refreshOutlook(for target: ForecastPlace?, force: Bool = true) async {
        guard let target, target == place, !target.isGPS || hasLocationPermission else { return }
        if !force, let outlook, Date.now.timeIntervalSince(outlook.fetchedAt) < 3600,
           ForecastClock.calendar.isDateInToday(outlook.fetchedAt) { return }

        let id = UUID()
        outlookRequestID = id
        outlookLoading = true
        outlookError = nil
        defer {
            if outlookRequestID == id { outlookLoading = false }
        }
        do {
            let forecast = try await ForecastAPI.outlook(for: target)
            try Task.checkCancellation()
            guard outlookRequestID == id else { return }
            outlook = forecast
        } catch where Task.isCancelled {
            return
        } catch {
            guard outlookRequestID == id else { return }
            outlookError = error is URLError
                ? String(localized: "Předpověď nelze načíst. Zkontrolujte připojení.")
                : error.localizedDescription
        }
    }

    private func resetOutlook() {
        outlookRequestID = UUID()
        outlook = nil
        outlookLoading = false
        outlookError = nil
    }

    func refresh(for target: ForecastPlace?) async {
        guard let target, target == place else { return }
        if target.isGPS && !hasLocationPermission {
            respectLocationPermission()
            return
        }
        let id = UUID()
        requestID = id
        loading = true
        error = nil
        defer {
            if requestID == id { loading = false }
        }
        do {
            let newForecast = try await ForecastAPI.forecast(for: target)
            try Task.checkCancellation()
            guard requestID == id else { return }
            forecast = newForecast
            DiskForecast.save(newForecast, for: target)
            if target.isGPS { WidgetCenter.shared.reloadAllTimelines() }
        } catch where Task.isCancelled {
            return
        } catch {
            guard requestID == id else { return }
            self.error = error is URLError
                ? String(localized: "Předpověď nelze načíst. Zkontrolujte připojení.")
                : error.localizedDescription
        }
    }

    func locateOnLaunch() {
        respectLocationPermission()
        guard place?.isGPS ?? !UserDefaults.standard.bool(forKey: Self.skippedLocationKey) else { return }
        locate()
    }

    func respectLocationPermission() {
        guard place?.isGPS == true, !hasLocationPermission else { return }
        forgetLocation()
        locationError = String(localized: "Povolte aplikaci přístup k poloze v Nastavení iPhonu nebo vyberte místo ručně.")
    }

    func forgetLocation() {
        guard place?.isGPS == true else { return }
        locating = false
        localityTask?.cancel()
        requestID = UUID()
        loading = false
        resetOutlook()
        error = nil
        locationError = nil
        UserDefaults.standard.set(true, forKey: Self.skippedLocationKey)
        SelectedPlace.remove()
        DiskForecast.removeGPSForecast()
        WidgetForecastCache.removeGPSForecast()
        forecast = nil
        place = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    func locate() {
        guard !locating else { return }
        locationError = nil
        locating = true
        updateLocation()
    }

    private func updateLocation() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            locationManager.requestLocation()
        case .restricted, .denied:
            locating = false
            locationError = String(localized: "Povolte aplikaci přístup k poloze v Nastavení iPhonu nebo vyberte místo ručně.")
        @unknown default:
            locating = false
            locationError = String(localized: "Poloha není dostupná. Vyberte místo ručně.")
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            respectLocationPermission()
            if locating, manager.authorizationStatus != .notDetermined { updateLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        let target = ForecastPlace.gps(latitude: coordinate.latitude, longitude: coordinate.longitude)
        Task { @MainActor in
            guard locating, hasLocationPermission else { return }
            locating = false
            guard let target else {
                locationError = ForecastError.outsideCoverage.localizedDescription
                return
            }
            UserDefaults.standard.removeObject(forKey: Self.skippedLocationKey)
            choose(target)
            if place?.needsLocality == true { resolveLocality(for: target) }
        }
    }

    private func resolveLocality(for target: ForecastPlace) {
        localityTask?.cancel()
        localityTask = Task { [weak self] in
            let locality = await Task.detached(priority: .utility) {
                GPSLocalities.nearest(to: target)
            }.value
            guard !Task.isCancelled, let locality, let self,
                  place == target, hasLocationPermission else { return }

            let namedPlace = target.named(locality)
            place = namedPlace
            SelectedPlace.save(namedPlace)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Task { @MainActor in
            guard locating else { return }
            locating = false
            locationError = String(localized: "Polohu se nepodařilo zjistit. Zkuste to znovu nebo vyberte místo ručně.")
        }
    }
}
