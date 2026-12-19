import CoreGraphics
import SwiftUI

/// Interaktiver nativer Plot für automatisch geladene UV/Vis-, Fluoreszenz-, CV- und DPV-Messdateien.
struct SpectrumChartView: View {
    let series: [SpectrumSeries]
    var tint: Color = .accentColor

    @State private var hiddenIDs: Set<String> = []
    @State private var hoverPoint: (seriesTitle: String, point: CGPoint, xUnit: String, yUnit: String, xLabel: String, yLabel: String, color: Color)?

    private var palette: [Color] {
        [tint, .orange, .teal, .purple, .pink, .green]
    }

    private var visibleSeries: [(offset: Int, element: SpectrumSeries)] {
        series.enumerated().filter { !hiddenIDs.contains($0.element.id) }
    }

    private var activeSeries: [SpectrumSeries] {
        let vis = visibleSeries.map(\.element)
        return vis.isEmpty ? series : vis
    }

    private var bounds: CGRect {
        SpectrumSeries.combinedBounds(of: activeSeries)
    }

    private var primary: SpectrumSeries? {
        activeSeries.first ?? series.first
    }

    private let plotInsetLeft: CGFloat = 58
    private let plotInsetRight: CGFloat = 14
    private let plotInsetTop: CGFloat = 10
    private let plotInsetBottom: CGFloat = 34

    var body: some View {
        if let primary, !bounds.isNull {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label(primary.kind.displayLabel, systemImage: "waveform.path.ecg")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                    if let hover = hoverPoint {
                        Text(verbatim: "\(hover.xLabel) = \(SpectrumSeries.formatCompact(hover.point.x))\(hover.xUnit.isEmpty ? "" : " \(hover.xUnit)") · \(hover.yLabel) = \(SpectrumSeries.formatCompact(hover.point.y))\(hover.yUnit.isEmpty ? "" : " \(hover.yUnit)")")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(hover.color.opacity(0.14), in: Capsule())
                    } else if visibleSeries.count == 1, !primary.summaryLine.isEmpty {
                        Text(verbatim: primary.summaryLine)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.vertical, 2)
                    }
                    Spacer(minLength: 0)
                    if visibleSeries.count == 1, !primary.metadata.isEmpty {
                        Text(verbatim: primary.metadata.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(height: 22, alignment: .leading)
                .frame(maxWidth: 680)

                GeometryReader { geo in
                    let plotRect = CGRect(
                        x: plotInsetLeft,
                        y: plotInsetTop,
                        width: max(40, geo.size.width - plotInsetLeft - plotInsetRight),
                        height: max(40, geo.size.height - plotInsetTop - plotInsetBottom)
                    )
                    Canvas { context, _ in
                        drawChart(in: &context, plotRect: plotRect, primary: primary)
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            updateHover(at: location, plotRect: plotRect)
                        case .ended:
                            hoverPoint = nil
                        }
                    }
                }
                .frame(height: 196)
                .frame(maxWidth: 680)
                .background(Color(NSColor.textBackgroundColor).opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.18), lineWidth: 0.8))
                .accessibilityLabel(primary.kind.displayLabel)

                if series.count > 1 {
                    legendBar
                } else {
                    singleFooter(for: primary)
                }
            }
            .padding(.top, 2)
        }
    }

    private func drawChart(in context: inout GraphicsContext, plotRect: CGRect, primary: SpectrumSeries) {
        let size = plotRect.size
        let b = bounds

        // Grid + ticks
        let xTicks = SpectrumSeries.niceTicks(min: b.minX, max: b.maxX, targetCount: 6)
        let yTicks = SpectrumSeries.niceTicks(min: b.minY, max: b.maxY, targetCount: 5)

        for t in xTicks {
            let x = plotRect.minX + SpectrumSeries.position(CGPoint(x: t, y: b.minY), in: b, size: size).x
            var grid = Path()
            grid.move(to: CGPoint(x: x, y: plotRect.minY))
            grid.addLine(to: CGPoint(x: x, y: plotRect.maxY))
            context.stroke(grid, with: .color(.secondary.opacity(0.12)), lineWidth: 0.7)

            var tick = Path()
            tick.move(to: CGPoint(x: x, y: plotRect.maxY))
            tick.addLine(to: CGPoint(x: x, y: plotRect.maxY + 4))
            context.stroke(tick, with: .color(.secondary.opacity(0.55)), lineWidth: 0.8)

            context.draw(
                Text(SpectrumSeries.formatCompact(t)).font(.system(size: 9.5).monospacedDigit()).foregroundStyle(.secondary),
                at: CGPoint(x: x, y: plotRect.maxY + 12),
                anchor: .center
            )
        }

        for t in yTicks {
            let y = plotRect.minY + SpectrumSeries.position(CGPoint(x: b.minX, y: t), in: b, size: size).y
            var grid = Path()
            grid.move(to: CGPoint(x: plotRect.minX, y: y))
            grid.addLine(to: CGPoint(x: plotRect.maxX, y: y))
            context.stroke(grid, with: .color(.secondary.opacity(0.12)), lineWidth: 0.7)

            var tick = Path()
            tick.move(to: CGPoint(x: plotRect.minX - 4, y: y))
            tick.addLine(to: CGPoint(x: plotRect.minX, y: y))
            context.stroke(tick, with: .color(.secondary.opacity(0.55)), lineWidth: 0.8)

            context.draw(
                Text(SpectrumSeries.formatCompact(t)).font(.system(size: 9.5).monospacedDigit()).foregroundStyle(.secondary),
                at: CGPoint(x: plotRect.minX - 7, y: y),
                anchor: .trailing
            )
        }

        // Zero crosshair for CV / bipolar spectra
        let dashed = StrokeStyle(lineWidth: 0.8, dash: [3, 3])
        if b.minY < 0 && b.maxY > 0 {
            let y0 = plotRect.minY + SpectrumSeries.position(CGPoint(x: b.minX, y: 0), in: b, size: size).y
            var z = Path()
            z.move(to: CGPoint(x: plotRect.minX, y: y0))
            z.addLine(to: CGPoint(x: plotRect.maxX, y: y0))
            context.stroke(z, with: .color(.secondary.opacity(0.45)), style: dashed)
        }
        if primary.isElectrochemical && b.minX < 0 && b.maxX > 0 {
            let x0 = plotRect.minX + SpectrumSeries.position(CGPoint(x: 0, y: b.minY), in: b, size: size).x
            var z = Path()
            z.move(to: CGPoint(x: x0, y: plotRect.minY))
            z.addLine(to: CGPoint(x: x0, y: plotRect.maxY))
            context.stroke(z, with: .color(.secondary.opacity(0.45)), style: dashed)
        }

        // Curves (clipped to plotRect)
        var clipped = context
        clipped.clip(to: Path(plotRect))
        for (idx, s) in visibleSeries {
            let color = palette[idx % palette.count]
            var path = Path()
            for (i, p) in s.points.enumerated() {
                let pos = SpectrumSeries.position(p, in: b, size: size)
                let pt = CGPoint(x: plotRect.minX + pos.x, y: plotRect.minY + pos.y)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            clipped.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))

            // Subtle peak dot when displaying a single non-CV curve
            if visibleSeries.count == 1, !s.isElectrochemical, let peak = s.peakPoint {
                let pos = SpectrumSeries.position(peak, in: b, size: size)
                let pt = CGPoint(x: plotRect.minX + pos.x, y: plotRect.minY + pos.y)
                let dot = CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)
                clipped.fill(Path(ellipseIn: dot), with: .color(color))
            }
        }

        // Hover marker + hairline
        if let hover = hoverPoint {
            let pos = SpectrumSeries.position(hover.point, in: b, size: size)
            let pt = CGPoint(x: plotRect.minX + pos.x, y: plotRect.minY + pos.y)
            var vline = Path()
            vline.move(to: CGPoint(x: pt.x, y: plotRect.minY))
            vline.addLine(to: CGPoint(x: pt.x, y: plotRect.maxY))
            clipped.stroke(vline, with: .color(hover.color.opacity(0.35)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
            let dot = CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)
            clipped.fill(Path(ellipseIn: dot), with: .color(hover.color))
            clipped.stroke(Path(ellipseIn: dot), with: .color(Color(NSColor.textBackgroundColor)), lineWidth: 1.2)
        }

        // Outer frame
        context.stroke(Path(plotRect), with: .color(.secondary.opacity(0.45)), lineWidth: 0.9)

        // Axis titles
        let xTitle = primary.xUnit.isEmpty ? primary.xLabel : "\(primary.xLabel) (\(primary.xUnit))"
        let yTitle = primary.yUnit.isEmpty ? primary.yLabel : "\(primary.yLabel) (\(primary.yUnit))"
        context.draw(
            Text(xTitle).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary),
            at: CGPoint(x: plotRect.midX, y: plotRect.maxY + 25),
            anchor: .center
        )
        var rotated = context
        rotated.translateBy(x: 11, y: plotRect.midY)
        rotated.rotate(by: .degrees(-90))
        rotated.draw(
            Text(yTitle).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary),
            at: .zero,
            anchor: .center
        )
    }

    private func updateHover(at location: CGPoint, plotRect: CGRect) {
        guard plotRect.contains(location) else {
            hoverPoint = nil
            return
        }
        let b = bounds
        let size = plotRect.size
        var bestDist = CGFloat.infinity
        var best: (String, CGPoint, String, String, String, String, Color)?

        for (idx, s) in visibleSeries {
            let color = palette[idx % palette.count]
            for p in s.points {
                let pos = SpectrumSeries.position(p, in: b, size: size)
                let sx = plotRect.minX + pos.x
                let sy = plotRect.minY + pos.y
                let dx = sx - location.x
                let dy = sy - location.y
                // Weight horizontal distance strongly for spectra, Euclidean for CV loops
                let d2 = s.isElectrochemical ? (dx * dx + dy * dy) : (dx * dx * 4 + dy * dy * 0.25)
                if d2 < bestDist {
                    bestDist = d2
                    best = (s.title, p, s.xUnit, s.yUnit, s.xLabel, s.yLabel, color)
                }
            }
        }
        if let best {
            hoverPoint = best
        }
    }

    private var legendBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(series.enumerated()), id: \.element.id) { idx, s in
                    let isHidden = hiddenIDs.contains(s.id)
                    let color = palette[idx % palette.count]
                    Button {
                        if isHidden {
                            hiddenIDs.remove(s.id)
                        } else if visibleSeries.count > 1 {
                            hiddenIDs.insert(s.id)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(isHidden ? Color.secondary.opacity(0.35) : color).frame(width: 7, height: 7)
                            Text(verbatim: s.title)
                                .font(.caption2)
                                .lineLimit(1)
                                .strikethrough(isHidden)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(isHidden ? 0.06 : 0.12), in: Capsule())
                        .foregroundStyle(isHidden ? .tertiary : .primary)
                    }
                    .buttonStyle(.plain)
                    .help(isHidden ? "Kurve einblenden" : "Kurve ausblenden")
                }
            }
        }
    }

    private func singleFooter(for s: SpectrumSeries) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: "\(s.points.count) " + String(localized: "Messpunkte") + (s.skipped > 0 ? " · \(s.skipped) " + String(localized: "übersprungen") : ""))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: s.title)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: 680)
    }
}
