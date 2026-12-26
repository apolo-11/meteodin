import SwiftUI

struct OutlookView<PlaceButton: View>: View {
    @ObservedObject var model: ForecastModel
    let now: Date
    let bottomMargin: CGFloat
    let windInKilometers: Bool
    let active: Bool
    let placeButton: PlaceButton

    private struct Request: Equatable {
        let place: ForecastPlace
        let day: Date
    }

    private var today: Date { ForecastClock.calendar.startOfDay(for: now) }

    private var request: Request? {
        guard active, let place = model.place else { return nil }
        return Request(place: place, day: today)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Dlouhodobá předpověď")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                placeButton

                if model.place != nil {
                    let days = model.outlook?.days.filter { $0.date >= today } ?? []
                    if !days.isEmpty {
                        forecastDays(days)
                    } else if let error = model.outlookError {
                        ContentUnavailableView {
                            Label("Dlouhodobá předpověď teď není dostupná.", systemImage: "cloud.slash")
                        } description: {
                            Text(error)
                        } actions: {
                            Button("Zkusit znovu") { Task { await model.refreshOutlook(for: model.place) } }
                                .buttonStyle(.borderedProminent)
                        }
                    } else if model.outlookLoading || model.outlook == nil {
                        ProgressView("Načítám předpověď…")
                            .frame(maxWidth: .infinity, minHeight: 140)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: 690)
            .frame(maxWidth: .infinity)
        }
        .contentMargins(.bottom, bottomMargin, for: .scrollContent)
        .background(Color.canvas.ignoresSafeArea())
        .task(id: request) {
            guard let request else { return }
            await model.refreshOutlook(for: request.place, force: false)
        }
        .refreshable { await model.refreshOutlook(for: model.place) }
        .accessibilityIdentifier("outlook.scroll")
    }

    private func forecastDays(_ days: [ForecastDay]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                ForEach(days) { day in
                    if day.id != days.first?.id { Divider().overlay(Color.edge) }
                    dayRow(day)
                }
            }
            .padding(.horizontal, 12)
            .background(Color.paper, in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Color.edge).allowsHitTesting(false) }
            if let error = model.outlookError {
                Label(error, systemImage: "arrow.clockwise.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Link("Model ECMWF IFS · Open-Meteo", destination: URL(string: "https://open-meteo.com/en/docs/ecmwf-api")!)
                .font(.caption)
                .accessibilityIdentifier("outlook.source")
            if let forecast = model.outlook {
                Text("Načteno \(ForecastClock.format(forecast.fetchedAt, "dMHHmm"))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func dayRow(_ day: ForecastDay) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                dayLabel(day)
                Spacer(minLength: 0)
                readings(day)
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) {
                dayLabel(day)
                readings(day)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("outlook.day")
    }

    private func dayLabel(_ day: ForecastDay) -> some View {
        HStack(spacing: 9) {
            WeatherSymbol(code: day.code)
                .font(.title3)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                if day.date == today {
                    Text("Dnes").font(.subheadline.weight(.semibold))
                } else {
                    Text(ForecastClock.format(day.date, "EEEE")).font(.subheadline.weight(.semibold))
                }
                Text(ForecastClock.format(day.date, "dMMM"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
        .accessibilityValue(WeatherCondition.description(for: day.code, isDay: true).name)
    }

    private func readings(_ day: ForecastDay) -> some View {
        HStack(alignment: .top, spacing: 10) {
            reading("Min.", value: Text("\(ForecastClock.number(day.minimum))°"),
                    tint: TemperaturePlot.color(day.minimum))
            reading("Max.", value: Text("\(ForecastClock.number(day.maximum))°"),
                    tint: TemperaturePlot.color(day.maximum))
            reading("Srážky", value: day.precipitation.map { Text("\(ForecastClock.number($0, decimals: 1)) mm") } ?? Text("—"),
                    tint: Color.precip)
            reading("Max. vítr", value: day.maximumWind.map { Text(ForecastClock.wind($0, inKilometers: windInKilometers)) } ?? Text("—"),
                    tint: Color.brand)
        }
    }

    private func reading(_ title: LocalizedStringKey, value: Text, tint: Color) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            value.font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(tint)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
