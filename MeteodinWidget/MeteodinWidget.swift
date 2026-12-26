import Charts
import SwiftUI
import WidgetKit

struct MeteodinWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: ForecastEntry

    private var compact: Bool { family == .systemSmall }
    private var usesSystemTint: Bool { renderingMode != .fullColor }
    private var axisFont: Font { .system(size: 8, weight: .medium, design: .monospaced) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center) {
                Text(entry.place?.displayName ?? "Meteodin").font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                if let current = entry.hours.first {
                    WeatherSymbol(hour: current)
                        .font(compact ? .caption2 : .subheadline)
                    if let temperature = current.sample.temperature {
                        Text("\(ForecastClock.number(temperature))°")
                            .font(.system(compact ? .headline : .title2, design: .rounded, weight: .semibold).monospacedDigit())
                            .foregroundStyle(TemperaturePlot.color(temperature))
                    }
                    if !compact {
                        let amount = ForecastClock.number(current.precipitation, decimals: 1)
                        Text("\(amount) mm")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color.precip)
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilityLabel(Text("Srážky"))
                        .accessibilityValue(Text("\(amount) mm"))
                    }
                }
            }
            if let first = entry.hours.first, let last = entry.hours.last, first.time < last.time {
                HStack {
                    Text("°C").foregroundStyle(Color.temp)
                    Spacer()
                    Text("mm").foregroundStyle(Color.precip)
                }
                .font(axisFont)
                .accessibilityHidden(true)
                chart(from: first.time, to: last.endTime)
                timeLabels(from: first.time, to: last.time)
            } else {
                let message: LocalizedStringKey = if entry.place == nil {
                    "Nastavte místo v aplikaci."
                } else if entry.needsAppForecast {
                    "Otevřete Meteodin pro aktuální předpověď."
                } else {
                    "Předpověď není dostupná"
                }
                Text(message)
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity, alignment: .leading)
            }
        }
        .containerBackground(for: .widget) {
            Color(uiColor: .secondarySystemGroupedBackground)
        }
    }

    private func chart(from start: Date, to end: Date) -> some View {
        let hours = entry.hours
        let extrema = entry.showTemperatureExtrema ? TemperatureExtreme.inHours(hours) : []
        let extremaFontSize: CGFloat = compact ? 7.5 : 8.5
        let domain = TemperaturePlot.domain(for: hours.compactMap(\.sample.temperature), showingExtrema: !extrema.isEmpty)
        let temperatureStyle = TemperaturePlot.lineStyle(in: domain)
        let precipitation = PrecipitationScale(plotDomain: domain, maximum: hours.compactMap(\.precipitation).max() ?? 0)
        let ticks = compact ? [0, precipitation.ticks[4]] : [0, precipitation.ticks[2], precipitation.ticks[4]]
        return Chart {
            ForEach(ForecastClock.midnightDates(in: hours), id: \.self) { time in
                RuleMark(x: .value("Začátek dne", time))
                    .foregroundStyle(Color.secondary.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 0.75))
                    .accessibilityHidden(true)
            }

            ForEach(hours) { hour in
                if let amount = hour.precipitation, amount > 0 {
                    let kind = PrecipitationKind(hour: hour)
                    RectangleMark(xStart: .value("Začátek", hour.time),
                                  xEnd: .value("Konec", hour.endTime),
                                  yStart: .value("Nula", domain.lowerBound),
                                  yEnd: .value("Srážky", precipitation.position(amount)))
                        .foregroundStyle(kind.barStyle(usingSystemTint: usesSystemTint))
                        .accessibilityLabel(Text(kind.title))
                        .accessibilityValue("\(ForecastClock.number(amount, decimals: 1)) mm")
                }
            }
            ForEach(hours) { hour in
                if let temperature = hour.sample.temperature {
                    LineMark(x: .value("Čas", hour.time), y: .value("Teplota", temperature))
                        .lineStyle(StrokeStyle(lineWidth: compact ? 1.5 : 2, lineCap: .round))
                        .foregroundStyle(temperatureStyle)
                        .alignsMarkStylesWithPlotArea()
                }
            }
            TemperatureExtremeMarks(extrema: extrema, fontSize: extremaFontSize)
        }
        .chartXScale(domain: start.addingTimeInterval(-ForecastClock.hour / 2)...end)
        .chartYScale(domain: domain)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: compact ? 2 : 3)) { tick in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.18))
                if let value = tick.as(Double.self) {
                    AxisValueLabel {
                        Text(ForecastClock.number(value, decimals: value.rounded() == value ? 0 : 1))
                            .font(axisFont)
                            .foregroundStyle(TemperaturePlot.color(value))
                    }
                }
            }
            AxisMarks(position: .trailing, values: ticks.map(precipitation.position)) { tick in
                AxisValueLabel {
                    Text(ticks[tick.index].formatted(.number.precision(.fractionLength(0...2)).locale(ForecastClock.locale)))
                        .font(axisFont)
                        .foregroundStyle(Color.precip)
                }
            }
        }
        .chartXAxis(.hidden)
        .chartOverlay { proxy in
            if !extrema.isEmpty {
                GeometryReader { geometry in
                    if let frame = proxy.plotFrame {
                        TemperatureExtremeLabels(extrema: extrema, fontSize: extremaFontSize, proxy: proxy,
                                                 plot: geometry[frame], usesSystemTint: usesSystemTint)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .accessibilityLabel("Vývoj teploty a srážek na dva dny")
    }

    private func timeLabels(from start: Date, to end: Date) -> some View {
        let format = compact ? "EEE" : "EEEHH"
        return HStack {
            Text(ForecastClock.format(start, format))
            Spacer(minLength: 4)
            if !compact {
                Text(ForecastClock.format(entry.hours[entry.hours.count / 2].time, format))
                Spacer(minLength: 4)
            }
            Text(ForecastClock.format(end, format))
        }
        .font(axisFont)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, compact ? 8 : 12)
    }
}

@main
struct MeteodinWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MeteogramWidget", provider: MeteodinProvider()) { entry in
            MeteodinWidgetView(entry: entry)
        }
        .configurationDisplayName("Meteodin")
        .description("Hodinový vývoj teploty a srážek pro místo vybrané v aplikaci.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
