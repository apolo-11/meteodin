import Charts
import SwiftUI

enum Metric: CaseIterable, Identifiable {
    case overview, wind, clouds, pressure, humidity

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Přehled"
        case .wind: "Vítr"
        case .clouds: "Oblačnost"
        case .pressure: "Tlak"
        case .humidity: "Vlhkost"
        }
    }

    var icon: String {
        switch self {
        case .overview: "chart.xyaxis.line"
        case .wind: "wind"
        case .clouds: "cloud"
        case .pressure: "gauge.with.dots.needle.50percent"
        case .humidity: "humidity"
        }
    }
}

enum ChartKind {
    case overview, wind, clouds, pressure, humidity

    var title: LocalizedStringKey {
        switch self {
        case .overview: "Teplota a srážky"
        case .wind: "Vítr a nárazy"
        case .clouds: "Oblačnost podle výšky"
        case .pressure: "Tlak na hladině moře"
        case .humidity: "Relativní vlhkost"
        }
    }

}

private struct PlotSeries: Identifiable {
    let id: String
    let color: Color
    let value: (ForecastHour) -> Double?
    var isPrecipitation = false
    var usesHourMidpoint = false

    func plotTime(for hour: ForecastHour) -> Date {
        usesHourMidpoint ? hour.midpoint : hour.time
    }
}

private let cloudLayers = [
    PlotSeries(id: String(localized: "Nízká"), color: .cloudLow, value: \.sample.cloudLow),
    PlotSeries(id: String(localized: "Střední"), color: .cloudMid, value: \.sample.cloudMid),
    PlotSeries(id: String(localized: "Vysoká"), color: .cloudHigh, value: \.sample.cloudHigh)
]

struct ForecastChart: View {
    let kind: ChartKind
    let hours: [ForecastHour]
    let selected: ForecastHour
    let windInKilometers: Bool
    let showTemperatureExtrema: Bool
    let nearby: [Date: Double]
    @Binding var selectedTime: Date?

    private var timeDomain: ClosedRange<Date> {
        let start = hours[0].time
        let end = hours[hours.count - 1].endTime
        return start.addingTimeInterval(-ForecastClock.hour / 2)...end
    }

    private var series: [PlotSeries] {
        switch kind {
        case .overview:
            let temperature = PlotSeries(id: String(localized: "Teplota"), color: .temp, value: \.sample.temperature)
            guard !nearby.isEmpty else { return [temperature] }
            return [
                temperature,
                PlotSeries(id: String(localized: "Maximum v okolí"), color: .precip,
                           value: { nearby[$0.time] }, isPrecipitation: true, usesHourMidpoint: true)
            ]
        case .wind:
            return [
                PlotSeries(id: String(localized: "Rychlost"), color: .humidity, value: { scaledWind($0.sample.wind) }),
                PlotSeries(id: String(localized: "Nárazy"), color: .temp,
                           value: { scaledWind($0.gust) }, usesHourMidpoint: true)
            ]
        case .clouds:
            return []
        case .pressure:
            return [PlotSeries(id: String(localized: "Tlak"), color: .pressure, value: \.sample.pressure)]
        case .humidity:
            return [PlotSeries(id: String(localized: "Vlhkost"), color: .humidity, value: \.sample.humidity)]
        }
    }

    private func yDomain(showingExtrema: Bool) -> ClosedRange<Double> {
        let values = series.filter { !$0.isPrecipitation }.flatMap { item in hours.compactMap(item.value) }
        switch kind {
        case .clouds: return 0...4
        case .humidity: return 0...100
        case .wind: return 0...max(5, ceil((values.max() ?? 0) * 1.1 / 5) * 5)
        case .overview: return TemperaturePlot.domain(for: values, showingExtrema: showingExtrema)
        case .pressure:
            let step: Double = 4
            let floorValue = floor((values.min() ?? 0) / step) * step
            let ceilValue = ceil((values.max() ?? 0) / step) * step
            return (floorValue - step / 2)...(max(ceilValue, floorValue + step) + step / 2)
        }
    }

    private var unit: String {
        switch kind {
        case .overview: "°C"
        case .wind: windInKilometers ? "km/h" : "m/s"
        case .clouds, .humidity: "%"
        case .pressure: "hPa"
        }
    }

    private var activeValue: String {
        if kind == .clouds { return ForecastClock.number(selected.sample.cloudTotal) }
        return ForecastClock.number(series.first?.value(selected), decimals: kind == .wind && windInKilometers ? 0 : 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    Text(kind.title).font(.subheadline.weight(.semibold)).fixedSize()
                    Spacer(minLength: 8)
                    activeValues.fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.title).font(.subheadline.weight(.semibold))
                    activeValues
                }
            }
            .accessibilityElement(children: .combine)

            if kind == .wind { windDirection }
            if kind == .overview { axisUnits }
            plot.frame(height: kind == .clouds ? 240 : 200)
            if kind == .wind || kind == .clouds || kind == .overview { legend }
        }
    }

    private var activeValues: some View {
        HStack(spacing: 10) {
            Text("\(activeValue) \(unit)")
                .foregroundStyle(activeValueColor)
            if kind == .overview {
                Text("\(ForecastClock.number(selected.precipitation, decimals: 1)) mm")
                    .foregroundStyle(Color.precip)
            }
        }
        .font(.subheadline.weight(.semibold).monospacedDigit())
    }

    private var activeValueColor: Color {
        switch kind {
        case .overview: TemperaturePlot.color(selected.sample.temperature)
        case .clouds: .brand
        default: series.first?.color ?? .primary
        }
    }

    private var axisUnits: some View {
        HStack {
            Text("°C").foregroundStyle(Color.temp).frame(width: 30, alignment: .trailing)
            Spacer()
            Text("mm").foregroundStyle(Color.precip).frame(width: 30, alignment: .leading)
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .accessibilityHidden(true)
    }

    private var windDirection: some View {
        let step = max(1, hours.count / 9)
        return HStack {
            ForEach(Array(Swift.stride(from: 0, to: hours.count, by: step)), id: \.self) { index in
                Group {
                    if let direction = hours[index].sample.direction {
                        Image(systemName: "arrow.up")
                            .rotationEffect(.degrees(direction + 180))
                    } else {
                        Text("·")
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Color.humidity)
        .padding(.horizontal, 10)
        .accessibilityHidden(true)
    }

    private var legend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { legendContent }
            VStack(alignment: .leading, spacing: 5) { legendContent }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var legendContent: some View {
        if kind == .overview {
            legendItem("Teplota", color: TemperaturePlot.color(selected.sample.temperature), symbol: "line.diagonal")
            ForEach(PrecipitationKind.allCases, id: \.self) { precipitation in
                legendItem(precipitation.title, color: precipitation.color, symbol: precipitation.symbol)
            }
            if !nearby.isEmpty {
                legendItem("Maximum v okolí \(ForecastClock.number(nearby[selected.time], decimals: 1)) mm",
                           color: .precip, symbol: "line.diagonal")
            }
        } else if kind == .clouds {
            ForEach(cloudLayers.reversed()) { layer in
                legendItem("\(layer.id) \(ForecastClock.number(layer.value(selected))) %", color: layer.color)
            }
        } else {
            ForEach(series) { item in
                legendItem("\(item.id) \(ForecastClock.number(item.value(selected), decimals: kind == .wind && !windInKilometers ? 1 : 0))", color: item.color)
            }
        }
    }

    private func legendItem(_ title: LocalizedStringKey, color: Color, symbol: String = "circle.fill") -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).font(.system(size: 7)).foregroundStyle(color)
        }
    }

    private var plot: some View {
        let extrema = kind == .overview && showTemperatureExtrema ? TemperatureExtreme.inHours(hours) : []
        let extremaFontSize: CGFloat = 10
        let domain = yDomain(showingExtrema: !extrema.isEmpty)
        let temperatureStyle = TemperaturePlot.lineStyle(in: domain)
        let precipitation = PrecipitationScale(
            plotDomain: kind == .clouds ? 0...1 : domain,
            maximum: hours.reduce(0) { highest, hour in
                max(highest, hour.precipitation ?? 0, kind == .overview ? nearby[hour.time] ?? 0 : 0)
            }
        )
        return Chart {
            ForEach(ForecastClock.midnightDates(in: hours), id: \.self) { time in
                RuleMark(x: .value("Začátek dne", time))
                    .foregroundStyle(Color.secondary.opacity(0.3))
            }

            if kind == .clouds {
                cloudBands
            }

            if kind == .overview || kind == .clouds {
                ForEach(hours) { hour in
                    if let amount = hour.precipitation, amount > 0 {
                        let kind = PrecipitationKind(hour: hour)
                        RectangleMark(xStart: .value("Začátek", hour.time),
                                      xEnd: .value("Konec", hour.endTime),
                                      yStart: .value("Nula", precipitation.plotDomain.lowerBound),
                                      yEnd: .value("Srážky", precipitation.position(amount)))
                            .foregroundStyle(kind.barStyle().opacity(hour.time == selected.time ? 1 : 0.9))
                            .accessibilityLabel(Text(kind.title))
                            .accessibilityValue("\(ForecastClock.number(amount, decimals: 1)) mm")
                    }
                }
            }

            ForEach(series) { item in
                let isTemperature = kind == .overview && !item.isPrecipitation
                let style = isTemperature ? temperatureStyle : AnyShapeStyle(item.color)
                ForEach(lineSegments(for: item), id: \.start) { segment in
                    let seriesID = "\(item.id)-\(segment.start.timeIntervalSince1970)"
                    ForEach(segment.points) { point in
                        let y = item.isPrecipitation ? precipitation.position(point.value) : point.value
                        LineMark(x: .value("Čas", point.time), y: .value(item.id, y),
                                 series: .value("Řada", seriesID))
                            .foregroundStyle(style)
                            .alignsMarkStylesWithPlotArea()
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: item.isPrecipitation ? [4, 4] : []))
                            .accessibilityLabel(item.id)
                            .accessibilityValue("\(ForecastClock.number(point.value, decimals: 1)) \(item.isPrecipitation ? "mm" : unit)")
                    }
                }

                if let value = item.value(selected) {
                    let y = item.isPrecipitation ? precipitation.position(value) : value
                    PointMark(x: .value("Vybraná hodina", item.plotTime(for: selected)), y: .value(item.id, y))
                        .symbolSize(36)
                        .foregroundStyle(isTemperature ? TemperaturePlot.color(value) : item.color)
                        .accessibilityHidden(true)
                }
            }

            TemperatureExtremeMarks(extrema: extrema, fontSize: extremaFontSize)

            RuleMark(x: .value("Vybraná hodina", selected.time))
                .lineStyle(StrokeStyle(lineWidth: 1.25, dash: [3, 3]))
                .foregroundStyle(Color.primary.opacity(0.36))
        }
        .chartXScale(domain: timeDomain)
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: tickDates) {
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.10))
                AxisValueLabel {
                    Color.clear.frame(width: 1, height: 11)
                }
            }
        }
        .chartYAxis {
            if kind == .clouds {
                AxisMarks(position: .leading, values: [0.5, 1.5, 2.5, 3.5]) { tick in
                    AxisValueLabel {
                        Text(tick.index == 0 ? String(localized: "Srážky") : cloudLayers[tick.index - 1].id)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.secondary)
                    }
                }
            } else {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Color.secondary.opacity(0.17))
                    if let value = value.as(Double.self) {
                        AxisValueLabel {
                            Text(ForecastClock.number(value, decimals: value.rounded() == value ? 0 : 1))
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(kind == .overview ? TemperaturePlot.color(value) : Color.secondary)
                                .frame(width: 30, alignment: .trailing)
                        }
                    }
                }
            }
            if kind == .overview || kind == .clouds {
                let ticks = kind == .clouds ? [precipitation.ticks[0], precipitation.ticks[4]] : precipitation.ticks
                AxisMarks(position: .trailing, values: ticks.map(precipitation.position)) { tick in
                    AxisValueLabel {
                        let number = ticks[tick.index].formatted(.number.precision(.fractionLength(0...2)).locale(ForecastClock.locale))
                        Text(kind == .clouds && tick.index == 1 ? "\(number) mm" : number)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.precip)
                        .frame(width: kind == .clouds ? 42 : 30, alignment: .leading)
                    }
                }
            }
        }
        .chartXSelection(value: $selectedTime)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let plotFrame = proxy.plotFrame {
                    let frame = geometry[plotFrame]
                    if !extrema.isEmpty {
                        TemperatureExtremeLabels(extrema: extrema, fontSize: extremaFontSize, proxy: proxy, plot: frame)
                    }
                    ForEach(tickDates, id: \.self) { date in
                        if let position = proxy.position(forX: date) {
                            Text(ForecastClock.format(date, "HHmm"))
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .position(x: min(geometry.size.width - 14, frame.minX + position),
                                          y: frame.maxY + 10)
                        }
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @ChartContentBuilder private var cloudBands: some ChartContent {
        ForEach(1...3, id: \.self) { boundary in
            RuleMark(y: .value("Hranice vrstvy", Double(boundary)))
                .foregroundStyle(Color.edge)
                .accessibilityHidden(true)
        }

        ForEach(Array(cloudLayers.enumerated()), id: \.element.id) { index, layer in
            let center = Double(index) + 1.5
            ForEach(lineSegments(for: layer), id: \.start) { segment in
                let seriesID = "\(layer.id)-\(segment.start.timeIntervalSince1970)"
                ForEach(segment.points) { point in
                    let halfThickness = min(100, max(0, point.value)) / 100 * 0.42
                    AreaMark(x: .value("Čas", point.time),
                             yStart: .value("Dolní okraj", center - halfThickness),
                             yEnd: .value("Horní okraj", center + halfThickness),
                             series: .value("Vrstva", seriesID))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(layer.color)
                        .accessibilityLabel("\(layer.id) oblačnost")
                        .accessibilityValue("\(ForecastClock.number(point.value)) %")
                }
            }
        }
    }

    private var tickDates: [Date] {
        let interval = hours.count > 50 ? 12 : hours.count > 20 ? 8 : max(1, hours.count / 4)
        let matching = hours.filter { ForecastClock.calendar.component(.hour, from: $0.time) % interval == 0 }
        return matching.map(\.time)
    }

    private struct Point: Identifiable {
        let time: Date
        let value: Double
        var id: Date { time }
    }

    private struct Segment {
        let start: Date
        var points: [Point]
    }

    private func lineSegments(for series: PlotSeries) -> [Segment] {
        var segments: [Segment] = []
        var points: [Point] = []
        for hour in hours {
            if let value = series.value(hour) {
                points.append(Point(time: series.plotTime(for: hour), value: value))
            } else if let first = points.first {
                segments.append(Segment(start: first.time, points: points))
                points.removeAll()
            }
        }
        if let first = points.first { segments.append(Segment(start: first.time, points: points)) }
        return segments
    }

    private func scaledWind(_ value: Double?) -> Double? {
        value.map { windInKilometers ? $0 * 3.6 : $0 }
    }
}

extension Color {
    static let brand = Color(light: 0x1E548B, dark: 0xA5CDFF)
    static let humidity = Color(light: 0x287365, dark: 0x7DD4BD)
    static let pressure = Color(light: 0x786119, dark: 0xEAD38A)
    static let cloudHigh = Color(light: 0x91B7E0, dark: 0xBDD9FB)
    static let cloudMid = Color(light: 0x648FBE, dark: 0x85ACDF)
    static let cloudLow = Color(light: 0x40658C, dark: 0x5E87BB)
    static let canvas = Color(light: 0xEAF2FC, dark: 0x111B2A)
    static let paper = Color(light: 0xFAFCFF, dark: 0x1A293D)
    static let summary = Color(light: 0xDCEBFA, dark: 0x233A58)
    static let edge = Color(light: 0xCFE0F2, dark: 0x344D6A)
}
