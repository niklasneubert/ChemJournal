import SwiftUI
import Charts

/// Stern-Volmer-Auftragung in der Analytik-Karte: Messpunkte I₀/I (bzw. τ₀/τ) gegen [Q] und die Ausgleichsgerade
/// durch (0 | 1).
struct SternVolmerChartView: View {
    let fit: AnalysisEntry.SternVolmerFit
    let unit: String
    let isLifetime: Bool
    var tint: Color = .blue

    private var maxX: Double { max(fit.ratios.map(\.x).max() ?? 1, .leastNonzeroMagnitude) }
    private var yLabel: String { isLifetime ? "τ₀/τ" : "I₀/I" }

    var body: some View {
        Chart {
            LineMark(x: .value("[Q]", 0), y: .value(yLabel, 1), series: .value("Serie", "Fit"))
                .foregroundStyle(tint.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1.5))
            LineMark(x: .value("[Q]", maxX), y: .value(yLabel, 1 + fit.ksv * maxX), series: .value("Serie", "Fit"))
                .foregroundStyle(tint.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1.5))
            ForEach(Array(fit.ratios.enumerated()), id: \.offset) { _, p in
                PointMark(x: .value("[Q]", p.x), y: .value(yLabel, p.y))
                    .foregroundStyle(tint)
                    .symbolSize(36)
            }
        }
        .chartXAxisLabel("[Q] (\(unit))")
        .chartYAxisLabel(yLabel)
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 180)
        .frame(maxWidth: 420, alignment: .leading)
        .accessibilityLabel("Stern-Volmer-Auftragung")
    }
}
