import AppKit
import Charts
import SwiftUI

struct StorageUsageView: View {
    @State private var report: StorageReport?
    @State private var isLoading = false
    @State private var hoveredID: StorageCategory.Kind?
    @State private var confirmClearTemp = false
    @State private var lastFreedBytes: Int64?

    private func color(for kind: StorageCategory.Kind) -> Color {
        switch kind {
        case .app: .blue
        case .journal: .green
        case .backups: .indigo
        case .versions: .orange
        case .drawings: .pink
        case .aiChat: .purple
        case .databases: .teal
        case .tempAndCache: .gray
        case .other: .brown
        }
    }

    private func icon(for kind: StorageCategory.Kind) -> String {
        switch kind {
        case .app: "app.badge.checkmark"
        case .journal: "doc.text"
        case .backups: "externaldrive.badge.timemachine"
        case .versions: "clock.arrow.circlepath"
        case .drawings: "pencil.and.outline"
        case .aiChat: "sparkles"
        case .databases: "flask"
        case .tempAndCache: "internaldrive"
        case .other: "folder"
        }
    }

    private var activeCategory: StorageCategory? {
        guard let report, let hoveredID else { return nil }
        return report.categories.first { $0.id == hoveredID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let report {
                summaryHeader(report)
                stackedBar(report)
                Divider()
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(report.categories) { category in
                            categoryRow(category, total: report.totalBytes)
                        }
                    }
                    .padding(.vertical, 2)
                }
                Divider()
                footer(report)
            } else {
                ProgressView("Speicherplatz wird berechnet …")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18)
        .task { await reload() }
        .confirmationDialog(
            "Temporäre Dateien und Cache löschen?",
            isPresented: $confirmClearTemp
        ) {
            Button("Löschen", role: .destructive) { clearTemp() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Dein Journal, alle Backups, der Versionsverlauf, Zeichnungen und gespeicherte NMR-Projekte bleiben vollständig erhalten.")
        }
    }

    private func summaryHeader(_ report: StorageReport) -> some View {
        HStack(spacing: 20) {
            let nonZero = report.categories.filter { $0.bytes > 0 }
            Chart(nonZero) { cat in
                SectorMark(
                    angle: .value("Größe", cat.bytes),
                    innerRadius: .ratio(0.62),
                    angularInset: 1.5
                )
                .cornerRadius(3)
                .foregroundStyle(color(for: cat.id))
                .opacity(hoveredID == nil || hoveredID == cat.id ? 1.0 : 0.35)
            }
            .frame(width: 112, height: 112)
            .overlay {
                VStack(spacing: 1) {
                    if let active = activeCategory {
                        Text(StorageReport.formattedBytes(active.bytes))
                            .font(.callout.bold().monospacedDigit())
                            .lineLimit(1)
                        Text(active.title)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                    } else {
                        Text(StorageReport.formattedBytes(report.totalBytes))
                            .font(.callout.bold().monospacedDigit())
                            .lineLimit(1)
                        Text("Gesamt")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .animation(.easeOut(duration: 0.16), value: hoveredID)

            VStack(alignment: .leading, spacing: 6) {
                Text("Gesamter Speicherplatz")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(StorageReport.formattedBytes(report.totalBytes))
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                Text("Umfasst das Programm, dein Journal, Backups, Versionsverlauf sowie temporäre Dateien & Caches.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let lastFreedBytes, lastFreedBytes > 0 {
                    Label("\(StorageReport.formattedBytes(lastFreedBytes)) freigegeben", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func stackedBar(_ report: StorageReport) -> some View {
        let nonZero = report.categories.filter { $0.bytes > 0 }
        return GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(nonZero) { cat in
                    let fraction = max(cat.share(of: report.totalBytes), 0.012)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(color(for: cat.id))
                        .frame(width: max(4, (geo.size.width - CGFloat(max(0, nonZero.count - 1)) * 2) * fraction))
                        .opacity(hoveredID == nil || hoveredID == cat.id ? 1.0 : 0.35)
                        .onHover { inside in
                            hoveredID = inside ? cat.id : (hoveredID == cat.id ? nil : hoveredID)
                        }
                        .help("\(cat.title): \(StorageReport.formattedBytes(cat.bytes))")
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 12)
        .background(Color.secondary.opacity(0.14), in: Capsule())
        .animation(.easeOut(duration: 0.16), value: hoveredID)
    }

    private func categoryRow(_ category: StorageCategory, total: Int64) -> some View {
        let isHovered = hoveredID == category.id
        let pct = category.share(of: total) * 100
        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(color(for: category.id).opacity(0.18))
                    .frame(width: 26, height: 26)
                Image(systemName: icon(for: category.id))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(color(for: category.id))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(category.title)
                    .font(.callout.weight(.medium))
                Text(category.detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(String(format: "%.1f %%", pct))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 44, alignment: .trailing)
            Text(StorageReport.formattedBytes(category.bytes))
                .font(.callout.monospacedDigit())
                .frame(width: 78, alignment: .trailing)
            if let url = category.primaryURL {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Image(systemName: "folder")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Im Finder zeigen")
            } else {
                Color.clear.frame(width: 16, height: 16)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isHovered ? Color.secondary.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { inside in
            hoveredID = inside ? category.id : (hoveredID == category.id ? nil : hoveredID)
        }
    }

    private func footer(_ report: StorageReport) -> some View {
        HStack(spacing: 10) {
            Button {
                Task { await reload() }
            } label: {
                Label("Aktualisieren", systemImage: "arrow.clockwise")
            }
            .disabled(isLoading)
            Spacer()
            Button("Temporäre Dateien löschen …", role: .destructive) {
                confirmClearTemp = true
            }
            .disabled(report.cleanableBytes == 0)
        }
    }

    private func reload() async {
        isLoading = true
        defer { isLoading = false }
        let paths = AppPaths.current
        let appURL = Bundle.main.bundleURL
        let bid = Bundle.main.bundleIdentifier
        let result = await Task.detached(priority: .userInitiated) {
            StorageScanner.scan(appBundleURL: appURL, paths: paths, bundleID: bid)
        }.value
        report = result
    }

    private func clearTemp() {
        guard let urls = report?.cleanableURLs else { return }
        Task {
            let freed = await Task.detached(priority: .userInitiated) {
                StorageScanner.clearTemporaryFiles(urls: urls)
            }.value
            lastFreedBytes = freed
            await reload()
        }
    }
}
