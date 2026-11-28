import CoreGraphics
import SwiftUI

struct CyclicVoltammogramView: View {
    let raw: String

    var body: some View {
        if !raw.isEmpty {
            let trace = CVTrace(raw)
            VStack(alignment: .leading, spacing: 6) {
                if trace.count >= 2, !trace.bounds.isNull {
                    Canvas { context, size in
                        var axes = Path()
                        axes.move(to: .zero)
                        axes.addLine(to: CGPoint(x: 0, y: size.height))
                        axes.addLine(to: CGPoint(x: size.width, y: size.height))
                        context.stroke(axes, with: .color(.secondary), lineWidth: 1)
                        for segment in trace.segments {
                            var path = Path()
                            for (index, point) in segment.enumerated() {
                                let p = trace.position(point, in: size)
                                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
                            }
                            context.stroke(path, with: .color(.accentColor), lineWidth: 1.6)
                        }
                    }
                    .frame(maxWidth: 450).frame(height: 150)
                    .accessibilityLabel("Cyclovoltammogramm")
                    Text(verbatim: trace.axisCaption)
                }
                Text("\(trace.count) Messpunkte · \(trace.skipped) nicht lesbare Zeilen")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}
