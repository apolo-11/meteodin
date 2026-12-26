import Charts
import SwiftUI

struct PrecipitationScale {
    let plotDomain: ClosedRange<Double>
    let ticks: [Double]

    init(plotDomain: ClosedRange<Double>, maximum: Double) {
        self.plotDomain = plotDomain
        let targetStep = max(1, maximum) / 4
        let step = [0.25, 0.5, 1, 2, 2.5, 5, 10, 20, 25].first { $0 >= targetStep } ?? ceil(targetStep)
        ticks = (0...4).map { Double($0) * step }
    }

    func position(_ amount: Double) -> Double {
        // Swift Charts shares one plot domain for both axes.
        let fraction = amount / ticks[4]
        return plotDomain.lowerBound + fraction * (plotDomain.upperBound - plotDomain.lowerBound)
    }
}

enum PrecipitationKind: CaseIterable {
    case rain, snow

    init(hour: ForecastHour) {
        self = (hour.snowfall ?? 0) > 0 ? .snow : .rain
    }

    var title: LocalizedStringKey {
        switch self {
        case .rain: "Déšť"
        case .snow: "Sníh"
        }
    }

    var symbol: String {
        switch self {
        case .rain: "drop.fill"
        case .snow: "snowflake"
        }
    }

    var color: Color {
        switch self {
        case .rain: Color(light: 0x0876AC, dark: 0x48A4E8)
        case .snow: Color(light: 0x76238D, dark: 0xDDA8FC)
        }
    }

    func barStyle(usingSystemTint: Bool = false) -> AnyShapeStyle {
        guard usingSystemTint else { return AnyShapeStyle(color) }
        let fill = Color.primary.opacity(0.60)
        guard self == .snow else { return AnyShapeStyle(fill) }

        // The stripe distinguishes snow from rain when the widget loses its own colors.
        let stripe = Color.primary.opacity(0.20)
        return AnyShapeStyle(LinearGradient(stops: [
            .init(color: fill, location: 0),
            .init(color: fill, location: 0.55),
            .init(color: stripe, location: 0.55),
            .init(color: stripe, location: 0.72),
            .init(color: fill, location: 0.72),
            .init(color: fill, location: 1)
        ], startPoint: .bottom, endPoint: .top))
    }
}

enum TemperaturePlot {
    static func domain(for samples: [Double], showingExtrema: Bool = false) -> ClosedRange<Double> {
        let lower = floor((samples.min() ?? 0) / 2) * 2
        let upper = max(ceil((samples.max() ?? 0) / 2) * 2, lower + 2)
        let padding = showingExtrema ? max(1, (upper - lower) * 0.18) : 1
        return (lower - padding)...(upper + padding)
    }

    static func color(_ value: Double?) -> Color {
        (value ?? 0) < 0 ? .tempBelowZero : .temp
    }

    static func lineStyle(in domain: ClosedRange<Double>) -> AnyShapeStyle {
        if domain.lowerBound >= 0 { return AnyShapeStyle(Color.temp) }
        if domain.upperBound <= 0 { return AnyShapeStyle(Color.tempBelowZero) }

        // Both stops share the plot position of 0 °C for a sharp color transition.
        let zero = domain.upperBound / (domain.upperBound - domain.lowerBound)
        return AnyShapeStyle(LinearGradient(stops: [
            .init(color: .temp, location: 0),
            .init(color: .temp, location: zero),
            .init(color: .tempBelowZero, location: zero),
            .init(color: .tempBelowZero, location: 1)
        ], startPoint: .top, endPoint: .bottom))
    }
}

struct TemperatureExtreme: Identifiable {
    enum Kind {
        case minimum, maximum

        var title: LocalizedStringKey {
            switch self {
            case .minimum: "Lokální minimum teploty"
            case .maximum: "Lokální maximum teploty"
            }
        }
    }

    let time: Date
    let temperature: Double
    let kind: Kind

    var id: Date { time }
    var formattedTemperature: String {
        let rounded = (temperature * 10).rounded() / 10
        return (rounded == 0 ? 0 : rounded)
            .formatted(.number.precision(.fractionLength(0...1)).locale(ForecastClock.locale))
    }

    static func inHours(_ hours: [ForecastHour]) -> [Self] {
        let hourlyInterval = ForecastClock.hour
        var extrema: [Self] = []
        var start = 0
        while start < hours.count {
            guard let temperature = hours[start].sample.temperature, temperature.isFinite else {
                start += 1
                continue
            }

            var end = start
            while end + 1 < hours.count,
                  hours[end + 1].time.timeIntervalSince(hours[end].time) == hourlyInterval,
                  hours[end + 1].sample.temperature == temperature {
                end += 1
            }

            // A flat top or bottom is one extreme if the slope reverses across it.
            if start > 0, end + 1 < hours.count,
               hours[start].time.timeIntervalSince(hours[start - 1].time) == hourlyInterval,
               hours[end + 1].time.timeIntervalSince(hours[end].time) == hourlyInterval,
               let previous = hours[start - 1].sample.temperature, previous.isFinite,
               let next = hours[end + 1].sample.temperature, next.isFinite {
                let center = start + (end - start) / 2
                if temperature < previous, temperature < next {
                    extrema.append(Self(time: hours[center].time, temperature: temperature, kind: .minimum))
                } else if temperature > previous, temperature > next {
                    extrema.append(Self(time: hours[center].time, temperature: temperature, kind: .maximum))
                }
            }
            start = end + 1
        }
        return extrema
    }
}

struct TemperatureExtremeMarks: ChartContent {
    let extrema: [TemperatureExtreme]
    let fontSize: CGFloat

    var body: some ChartContent {
        ForEach(extrema) { point in
            PointMark(x: .value("Čas", point.time), y: .value("Teplota", point.temperature))
                .symbolSize(fontSize * 1.6)
                .foregroundStyle(TemperaturePlot.color(point.temperature))
                .accessibilityLabel(Text(point.kind.title))
                .accessibilityValue("\(point.formattedTemperature) °C")
        }
    }
}

struct TemperatureExtremeLabels: View {
    let extrema: [TemperatureExtreme]
    let fontSize: CGFloat
    let proxy: ChartProxy
    let plot: CGRect
    var usesSystemTint = false

    var body: some View {
        let positioned = extrema.compactMap { point in
            proxy.position(for: (x: point.time, y: point.temperature)).map { position in
                (point, CGPoint(x: plot.minX + position.x, y: plot.minY + position.y))
            }
        }
        // WidgetKit applies the same tint to opaque pixels of the text and capsule.
        let background = usesSystemTint ? Color.primary.opacity(0.18) : Color(uiColor: .secondarySystemGroupedBackground)
        Canvas { context, canvasSize in
            var occupied: [CGRect] = []
            for (point, anchor) in positioned {
                var text = context.resolve(
                    Text("\(point.formattedTemperature)°")
                        .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
                )
                text.shading = .color(usesSystemTint ? .primary : TemperaturePlot.color(point.temperature))
                let textSize = text.measure(in: canvasSize)
                let labelSize = CGSize(width: ceil(textSize.width) + 4, height: ceil(textSize.height))
                guard let frame = labelFrame(at: anchor, size: labelSize, below: point.kind == .minimum,
                                             occupied: occupied) else { continue }
                context.fill(Capsule().path(in: frame), with: .color(background))
                context.draw(text, at: CGPoint(x: frame.midX, y: frame.midY))
                occupied.append(frame)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func labelFrame(at point: CGPoint, size: CGSize, below: Bool, occupied: [CGRect]) -> CGRect? {
        guard size.width <= plot.width else { return nil }
        let x = min(max(point.x - size.width / 2, plot.minX), plot.maxX - size.width)
        let abovePoint = CGRect(x: x, y: point.y - size.height - 3, width: size.width, height: size.height)
        let belowPoint = CGRect(x: x, y: point.y + 3, width: size.width, height: size.height)
        let preferred = below ? belowPoint : abovePoint
        let frame = plot.contains(preferred) ? preferred : (below ? abovePoint : belowPoint)
        let minimumSpacing: CGFloat = 4
        let outward = frame.midY < point.y ? -minimumSpacing : minimumSpacing
        return [frame, frame.offsetBy(dx: 0, dy: outward)].first { candidate in
            let exclusion = candidate.insetBy(dx: -minimumSpacing, dy: -minimumSpacing)
            return plot.contains(candidate) && !occupied.contains(where: { exclusion.intersects($0) })
        }
    }
}

extension Color {
    static let temp = Color(light: 0xA94E1C, dark: 0xFFAD77)
    static let tempBelowZero = Color(light: 0x1956C5, dark: 0x92B9FF)
    static let precip = Color(light: 0x295F9E, dark: 0x81B9FF)

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                           blue: Double(rgb & 255) / 255, alpha: 1)
        })
    }
}
