import SwiftUI
import WidgetKit

struct Dashboard: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = ForecastModel()
    @State private var clock = Date.now
    @State private var lastAutoRefresh = Date.distantPast
    @AppStorage("windInKilometers") private var windInKilometers = false
    @AppStorage("forecastHours") private var forecastHours = 48
    @AppStorage("showNearbyRain") private var showNearbyRain = false
    @AppStorage(ForecastPreferences.temperatureExtremaKey, store: ForecastPreferences.store) private var showTemperatureExtrema = true
    @State private var tab = Tab.forecast
    @State private var dockHeight: CGFloat = 0
    @State private var metric = Metric.overview
    @State private var selectedTime: Date?
    @State private var chartSelection: Date?
    @State private var showPlaces = false
    @State private var showSettings = false
    @State private var nearbyResult: NearbyResult?

    private enum Tab: String {
        case forecast, outlook, radar
    }

    private struct NearbyRequest: Equatable {
        let place: ForecastPlace
        let fetchedAt: Date
    }

    private struct NearbyResult {
        let request: NearbyRequest
        let values: [Date: Double]?
    }

    private var nearbyRequest: NearbyRequest? {
        guard showNearbyRain, let place = model.place, let forecast = model.forecast else { return nil }
        return NearbyRequest(place: place, fetchedAt: forecast.fetchedAt)
    }

    private var hours: [ForecastHour] {
        model.forecast?.hours(from: clock, limit: forecastHours) ?? []
    }

    private var selected: ForecastHour? {
        guard let selectedTime else { return hours.first }
        let hours = hours
        return hours.last { $0.time <= selectedTime } ?? hours.first
    }

    var body: some View {
        TabView(selection: $tab) {
            forecastPage
                .tabItem { Label("Předpověď", systemImage: "chart.xyaxis.line") }
                .toolbar(.hidden, for: .tabBar)
                .tag(Tab.forecast)
            OutlookView(model: model, now: clock, bottomMargin: dockClearance, windInKilometers: windInKilometers,
                        active: tab == .outlook && scenePhase == .active, placeButton: placeButton)
                .tabItem { Label("Výhled", systemImage: "calendar") }
                .toolbar(.hidden, for: .tabBar)
                .tag(Tab.outlook)
            RadarView(
                place: model.place,
                localHours: Array(hours.prefix(3)),
                active: tab == .radar && scenePhase == .active,
                bottomMargin: dockClearance,
                choosePlace: { showPlaces = true },
                refreshForecast: refreshCurrentForecast
            )
            .tabItem { Label("Radar", systemImage: "dot.radiowaves.left.and.right") }
            .toolbar(.hidden, for: .tabBar)
            .tag(Tab.radar)
        }
        .background(Color.canvas.ignoresSafeArea())
        .overlay(alignment: .bottom) { dock }
        .sheet(isPresented: $showPlaces) { PlacesView(model: model) }
        .sheet(isPresented: $showSettings) { settings }
        .task { model.locateOnLaunch() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            model.respectLocationPermission()
            while !Task.isCancelled {
                clock = .now
                if !model.loading, let forecast = model.forecast,
                   clock.timeIntervalSince(forecast.fetchedAt) > 3600,
                   clock.timeIntervalSince(lastAutoRefresh) > 300 {
                    lastAutoRefresh = clock
                    await model.refresh(for: model.place)
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
        }
        .task(id: model.place) {
            selectedTime = nil
            chartSelection = nil
            await model.refresh(for: model.place)
        }
        .onChange(of: chartSelection) { _, value in
            if let value { selectedTime = value }
        }
        .onChange(of: showTemperatureExtrema) { _, _ in
            WidgetCenter.shared.reloadAllTimelines()
        }
        .task(id: nearbyRequest) {
            guard let request = nearbyRequest, !request.place.isGPS || model.hasLocationPermission else {
                nearbyResult = nil
                return
            }
            let values = try? await ForecastAPI.nearbyPrecipitation(for: request.place)
            guard !Task.isCancelled, nearbyRequest == request else { return }
            nearbyResult = NearbyResult(request: request, values: values)
        }
    }

    private var dockClearance: CGFloat { dockHeight + 8 }

    private var dock: some View {
        HStack(spacing: 4) {
            dockButton("Předpověď", icon: "chart.xyaxis.line", selection: .forecast)
            dockButton("Výhled", icon: "calendar", selection: .outlook)
            dockButton("Radar", icon: "dot.radiowaves.left.and.right", selection: .radar)
        }
        .padding(5)
        .background(.regularMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.edge, lineWidth: 1).allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
        .frame(maxWidth: 400)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { dockHeight = $0 }
    }

    private func dockButton(_ title: LocalizedStringKey, icon: String, selection: Tab) -> some View {
        Button {
            tab = selection
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.body.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(tab == selection ? Color.brand : .secondary)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(tab == selection ? Color.summary : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tab == selection ? .isSelected : [])
        .accessibilityIdentifier("tab.\(selection.rawValue)")
    }

    private var forecastPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let selected {
                    summary(for: selected)
                    if let message = model.error { status(message, icon: "arrow.clockwise.circle") }
                    metricPicker
                    chartPanel(selected)
                } else {
                    emptyForecast
                }
                source
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 22)
            .frame(maxWidth: 690)
            .frame(maxWidth: .infinity)
        }
        .contentMargins(.bottom, dockClearance, for: .scrollContent)
        .background(Color.canvas.ignoresSafeArea())
        .refreshable { await refreshCurrentForecast() }
    }

    private func refreshCurrentForecast() async {
        clock = .now
        selectedTime = nil
        chartSelection = nil
        await model.refresh(for: model.place)
        guard !Task.isCancelled else { return }
        clock = .now
        selectedTime = nil
        chartSelection = nil
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                .frame(width: 35, height: 35)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            Text("Meteodin")
                .font(.title2.weight(.bold))
                .tracking(-0.65)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(Color.paper, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Nastavení")
        }
    }

    private func summary(for hour: ForecastHour) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                placeButton
                Spacer(minLength: 8)
                Text(ForecastClock.format(hour.time, "EEEdMHHmm"))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.brand)
                    .multilineTextAlignment(.trailing)
                    .padding(.top, 5)
                    .accessibilityLabel(ForecastClock.format(hour.time, "EEEEdMMMMHHmm"))
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) { temperature(for: hour) }
                VStack(alignment: .leading, spacing: 3) { temperature(for: hour) }
            }
            Divider().overlay(Color.edge)
            LazyVGrid(columns: [
                GridItem(.adaptive(minimum: 94), spacing: 8, alignment: .leading)
            ], alignment: .leading, spacing: 9) {
                reading("Srážky", icon: "drop", value: "\(number(hour.precipitation, 1)) mm",
                        until: hour.endTime)
                reading("Vítr", icon: "wind", value: ForecastClock.wind(hour.sample.wind, inKilometers: windInKilometers))
                reading("Nárazy", icon: "wind.circle", value: ForecastClock.wind(hour.gust, inKilometers: windInKilometers))
                reading("Oblačnost", icon: "cloud", value: "\(number(hour.sample.cloudTotal)) %")
                reading("Vlhkost", icon: "humidity", value: "\(number(hour.sample.humidity)) %")
                reading("Tlak", icon: "gauge.with.dots.needle.50percent", value: "\(number(hour.sample.pressure, 1)) hPa")
            }
        }
        .padding(14)
        .background(Color.summary, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.edge, lineWidth: 1).allowsHitTesting(false) }
    }

    @ViewBuilder private func temperature(for hour: ForecastHour) -> some View {
        HStack(alignment: .center, spacing: 10) {
            WeatherSymbol(hour: hour).font(.system(size: 30))
            Text("\(number(hour.sample.temperature, 1))°")
                .font(.system(.largeTitle, design: .rounded, weight: .semibold).monospacedDigit())
                .tracking(-1)
                .accessibilityLabel("\(number(hour.sample.temperature, 1)) stupňů Celsia")
        }
        VStack(alignment: .leading, spacing: 2) {
            Text(hour.condition.name).font(.subheadline.weight(.semibold))
            Text("Pocitově \(number(hour.sample.apparent, 1))°")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var placeButton: some View {
        Button {
            showPlaces = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.place?.isGPS == true ? "location.fill" : "mappin")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.brand)
                Text(model.place?.displayName ?? String(localized: "Vybrat místo"))
                    .font(.title3.weight(.bold))
                    .multilineTextAlignment(.leading)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.brand)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Otevře výběr místa")
    }

    private func reading(_ title: LocalizedStringKey, icon: String, value: String, until: Date? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let until {
                Text("Do \(ForecastClock.format(until, "HHmm"))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var metricPicker: some View {
        ViewThatFits(in: .horizontal) {
            metricButtons
            ScrollView(.horizontal) { metricButtons }
                .scrollIndicators(.hidden)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) * 1.5,
                  let index = Metric.allCases.firstIndex(of: metric) else { return }
            let next = index + (value.translation.width < 0 ? 1 : -1)
            if Metric.allCases.indices.contains(next) { metric = Metric.allCases[next] }
        })
    }

    private var metricButtons: some View {
        HStack(spacing: 3) {
            ForEach(Metric.allCases) { item in
                Button {
                    metric = item
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.icon).font(.system(size: 14, weight: .medium))
                        Text(item.title).font(.caption2.weight(.semibold))
                            .fixedSize()
                    }
                    .foregroundStyle(item == metric ? Color.brand : Color.secondary)
                    .padding(.horizontal, 7)
                    .frame(maxWidth: .infinity, minHeight: 51)
                    .background(item == metric ? Color.summary : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item == metric ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 14))
    }

    private func chartPanel(_ selected: ForecastHour) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            forecastSymbols(selected)
            Divider()
            switch metric {
            case .overview:
                chart(.overview, selected)
                if let request = nearbyRequest, nearbyResult?.request != request {
                    ProgressView("Načítám srážky v okolí…").font(.caption)
                } else if nearbyRequest != nil, nearbyResult?.values == nil {
                    Text("Maximum srážek v okolí se nepodařilo načíst.").font(.caption).foregroundStyle(.secondary)
                }
            case .wind:
                chart(.wind, selected)
                if let direction = selected.sample.direction {
                    Text("Vítr od \(number(direction))°").font(.caption).foregroundStyle(.secondary)
                }
            case .clouds:
                chart(.clouds, selected)
            case .pressure:
                chart(.pressure, selected)
            case .humidity:
                chart(.humidity, selected)
                if let dewPoint = selected.sample.dewPoint {
                    Text("Rosný bod \(number(dewPoint, 1)) °C").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.edge.opacity(0.7), lineWidth: 1).allowsHitTesting(false) }
    }

    private func forecastSymbols(_ selected: ForecastHour) -> some View {
        HStack(spacing: 3) {
            let step = max(1, Int(ceil(Double(hours.count) / 8)))
            ForEach(Array(stride(from: 0, to: hours.count, by: step)), id: \.self) { index in
                let hour = hours[index]
                Button {
                    chartSelection = nil
                    selectedTime = hour.time
                } label: {
                    VStack(spacing: 4) {
                        WeatherSymbol(hour: hour)
                            .font(.system(size: 15))
                            .frame(height: 19)
                        Text(ForecastClock.format(hour.time, "HH"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(hour.time == selected.time ? Color.summary : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(hour.time == selected.time ? .isSelected : [])
                .accessibilityLabel("\(ForecastClock.format(hour.time, "EEEEHHmm")), \(hour.condition.name)")
            }
        }
    }

    private func chart(_ kind: ChartKind, _ selected: ForecastHour) -> some View {
        let nearby = nearbyRequest != nil && nearbyResult?.request == nearbyRequest ? nearbyResult?.values ?? [:] : [:]
        return ForecastChart(kind: kind, hours: hours, selected: selected, windInKilometers: windInKilometers,
                             showTemperatureExtrema: showTemperatureExtrema,
                             nearby: nearby, selectedTime: $chartSelection)
    }

    private var emptyForecast: some View {
        VStack(alignment: .leading, spacing: 15) {
            if model.place == nil {
                if model.locating {
                    placeButton
                    ProgressView("Zjišťuji aktuální polohu…")
                        .frame(maxWidth: .infinity, minHeight: 140)
                } else {
                    ContentUnavailableView {
                        Label("Vyberte místo", systemImage: "location.slash")
                    } description: {
                        if let message = model.locationError { Text(message) }
                    } actions: {
                        Button("Vyhledat místo") { showPlaces = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                placeButton
                if model.loading || model.forecast == nil && model.error == nil {
                    ProgressView("Načítám předpověď…")
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    ContentUnavailableView {
                        Label("Předpověď není dostupná", systemImage: "cloud.slash")
                    } description: {
                        Text(model.error ?? String(localized: "Uložená předpověď už vypršela."))
                    } actions: {
                        Button("Zkusit znovu") { Task { await model.refresh(for: model.place) } }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .padding(14)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 20))
    }

    private func status(_ message: String, icon: String) -> some View {
        Label(message, systemImage: icon)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 3)
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(ForecastAPI.attribution)
            if let forecast = model.forecast {
                Text("Načteno \(ForecastClock.format(forecast.fetchedAt, "dMHHmm"))")
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 3)
    }

    private var settings: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Rozsah", selection: $forecastHours) {
                        Text("48 hodin").tag(48)
                        Text("Až 72 hodin").tag(72)
                    }
                    Picker("Rychlost větru", selection: $windInKilometers) {
                        Text("m/s").tag(false)
                        Text("km/h").tag(true)
                    }
                    Toggle("Maximum srážek v okolí", isOn: $showNearbyRain)
                    Toggle("Popisky minim a maxim teploty", isOn: $showTemperatureExtrema)
                } header: {
                    Text("Předpověď")
                } footer: {
                    Text("Maximum se počítá z devíti bodů modelu s rozestupem přibližně 2 km.")
                }
                Section {
                    NavigationLink {
                        PrivacyPolicyView()
                    } label: {
                        Label("Zásady ochrany soukromí", systemImage: "hand.raised")
                    }
                    if model.place?.isGPS == true {
                        Button("Smazat uloženou polohu", role: .destructive) {
                            model.forgetLocation()
                        }
                    }
                }
                Section {
                    Link("ČHMÚ · ALADIN CZ 1 km", destination: URL(string: "https://opendata.chmi.cz/meteorology/weather/nwp_aladin/CZ_1km/")!)
                    Link("Model ECMWF IFS · Open-Meteo", destination: URL(string: "https://open-meteo.com/en/docs/ecmwf-api")!)
                    Link("Radarová data ČHMÚ · CZRAD a COTREC", destination: RadarFeed.dataURL)
                    Link("Názvy a vyhledávání míst · GeoNames", destination: URL(string: "https://www.geonames.org/")!)
                    Link("Licence otevřených dat (CC BY 4.0)", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                    Link("Podmínky API Open-Meteo", destination: URL(string: "https://open-meteo.com/en/terms")!)
                } header: {
                    Text("Zdroje dat")
                } footer: {
                    Text("Meteodin je nezávislá aplikace. Licence CC BY 4.0 se vztahuje na uvedená otevřená data. Mapový podklad radaru se řídí podmínkami Apple MapKit.")
                }
            }
            .navigationTitle("Nastavení")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Hotovo") { showSettings = false }
                }
            }
        }
    }

    private func number(_ value: Double?, _ decimals: Int = 0) -> String {
        ForecastClock.number(value, decimals: decimals)
    }
}
