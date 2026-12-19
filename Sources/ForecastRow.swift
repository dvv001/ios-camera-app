import SwiftUI

// Translated from HaruApp/Controls/ForecastRow.xaml (MIT):
// Grid Margin 0,0,0,48; rows Auto/12/Auto/12/Auto; accent badge
// (Margin 6, SemiBold Small white); icon 66 + 36 gap + CONDITION;
// four columns 1*/12/1*/12/1*/12/1.5*. SlideIn LineIndex 1...7.
// Icon assets not copied: SF Symbols instead of Meteocons PNGs.
struct ForecastRow: View {
    let badge: String
    let symbolName: String
    let condition: String
    let humidityLabel: String
    let precipitationLabel: String
    let windLabel: String
    let temperature: String
    let humidity: String
    let precipitation: String
    let wind: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { // 12px rows scaled
            Text(badge.uppercased())
                .font(.system(size: Metro.fontSmall, weight: .semibold))
                .foregroundStyle(.white)
                .monospacedDigit()
                .padding(5) // badge Margin 6px scaled
                .background(Metro.accent)
                .slideIn(1)

            HStack(alignment: .center, spacing: 24) { // 36px gap scaled
                Image(systemName: symbolName)
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54) // 66px icon scaled
                    .slideIn(2)
                VStack(alignment: .leading, spacing: -6) { // label Margin 0,0,0,-8
                    HaruLabel(text: HaruStrings.labelCondition)
                        .slideIn(3)
                    HaruConditionText(text: condition)
                        .slideIn(3)
                }
            }

            // Column widths 1 / 1 / 1 / 1.5 with 12px gutters scaled
            GeometryReader { geo in
                let gutter: CGFloat = 10
                let unit = (geo.size.width - gutter * 3) / 4.5
                HStack(alignment: .top, spacing: gutter) {
                    column(HaruStrings.labelTemp, temperature, width: unit, line: 4)
                    column(humidityLabel, humidity, width: unit, line: 5)
                    column(precipitationLabel, precipitation, width: unit, line: 6)
                    column(windLabel, wind, width: unit * 1.5, line: 7)
                }
            }
            .frame(height: 44)
        }
        .padding(.bottom, 39) // Grid Margin bottom 48px scaled
    }

    private func column(_ label: String, _ value: String,
                        width: CGFloat, line: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HaruLabel(text: label)
            Text(value)
                .font(.system(size: Metro.fontNormal, weight: .regular))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: width, alignment: .leading)
        .slideIn(line)
    }
}
