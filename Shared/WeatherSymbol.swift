import SwiftUI

struct WeatherSymbol: View {
    let code: Int?
    let isDay: Bool

    init(hour: ForecastHour) {
        self.init(code: hour.code, isDay: hour.sample.isDay)
    }

    init(code: Int?, isDay: Bool = true) {
        self.code = code
        self.isDay = isDay
    }

    private var primary: Color {
        switch code {
        case 0: isDay ? .orange : .indigo
        case 1, 2: .orange
        default: Color(red: 0.33, green: 0.48, blue: 0.57)
        }
    }

    var body: some View {
        Image(systemName: WeatherCondition.description(for: code, isDay: isDay).icon)
            .symbolRenderingMode(.palette)
            .foregroundStyle(primary, Color(red: 0.29, green: 0.56, blue: 0.80), Color.indigo)
            .accessibilityHidden(true)
    }
}
