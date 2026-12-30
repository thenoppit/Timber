import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Reports
//
// Daily / weekly / monthly totals per category, the Klokki-parity ask, plus a
// simple earnings figure and CSV export.
//
// Two decisions worth naming:
//
//  • BILLABLE STAYS, but quietly. A rate lives on the *category* and only
//    shows where it earns something: an amber "£/h" chip on the category row
//    and one earnings line in the report. No currency column, no invoice
//    screen, no money glyphs in the forest — the game stays the game.
//
//  • NO CURRENCY SYMBOL. The rate is whatever number was typed; Timber never
//    guesses a locale's currency. `CategoryRow.money` prints a bare number.

struct ReportsView: View {
    @EnvironmentObject var store: SessionStore

    enum Span: String, CaseIterable, Identifiable {
        case day = "Day", week = "Week", month = "Month", all = "All"
        var id: String { rawValue }

        var range: (from: Date, to: Date) {
            let cal = Calendar.current
            let now = Date()
            switch self {
            case .day:
                let f = cal.startOfDay(for: now)
                return (f, cal.date(byAdding: .day, value: 1, to: f) ?? f)
            case .week:
                let f = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) ?? now
                return (f, cal.date(byAdding: .weekOfYear, value: 1, to: f) ?? f)
            case .month:
                let f = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
                return (f, cal.date(byAdding: .month, value: 1, to: f) ?? f)
            case .all:
                return (.distantPast, .distantFuture)
            }
        }

        var title: String {
            switch self {
            case .day:   return "Today"
            case .week:  return "This week"
            case .month: return "This month"
            case .all:   return "All time"
            }
        }
    }

    @State private var span: Span = .week

    var body: some View {
        let r = span.range
        let totals = store.categoryTotals(from: r.from, to: r.to)
        let totalSec = totals.reduce(0) { $0 + $1.sec }
        let earn = totals.reduce(0.0) { $0 + $1.earnings }

        VStack(alignment: .leading, spacing: 6) {
            // Span picker — a segmented row of the four windows.
            HStack(spacing: 4) {
                ForEach(Span.allCases) { s in
                    Button { span = s } label: {
                        Text(s.rawValue)
                            .font(Theme.body(10, span == s ? .bold : .regular))
                            .foregroundStyle(span == s ? Theme.bgBottom : Theme.creamDim)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                span == s ? Theme.leaf : Theme.surface.opacity(0.6),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 2)
                exportButton
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(span.title.uppercased())
                        .font(Theme.display(8, .semibold))
                        .foregroundStyle(Theme.creamFaint)
                    Text(HistoryView.duration(totalSec))
                        .font(Theme.pixelNum(14))
                        .foregroundStyle(Theme.cream)
                }
                if earn > 0 {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("EARNED")
                            .font(Theme.display(8, .semibold))
                            .foregroundStyle(Theme.creamFaint)
                        Text(String(format: "%.2f", earn))
                            .font(Theme.pixelNum(14))
                            .foregroundStyle(Theme.amber)
                    }
                }
                Spacer()
                Text("\(totals.count) \(totals.count == 1 ? "section" : "sections")")
                    .font(Theme.body(9))
                    .foregroundStyle(Theme.creamFaint)
            }

            if totals.isEmpty {
                Text("Nothing recorded in this window.")
                    .font(Theme.body(10))
                    .foregroundStyle(Theme.creamFaint)
                    .padding(.vertical, 4)
            } else {
                // Bars scaled to the largest category, so the shape of the
                // week reads at a glance without a chart.
                let maxSec = totals.map(\.sec).max() ?? 1
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(totals) { t in
                        reportRow(t, maxSec: maxSec)
                    }
                }
            }
        }
    }

    // MARK: One category's row

    private func reportRow(_ t: SessionStore.CategoryTotal, maxSec: Int) -> some View {
        let frac = maxSec > 0 ? CGFloat(t.sec) / CGFloat(maxSec) : 0
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(t.label)
                    .font(Theme.body(10, .medium))
                    .foregroundStyle(Theme.cream)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let r = store.rate(for: t.label), r > 0 {
                    Text(CategoryRow.money(r))
                        .font(Theme.body(8))
                        .foregroundStyle(Theme.amber.opacity(0.85))
                        .help(t.billableSec > 0
                              ? "\(HistoryView.duration(t.billableSec)) of this billable"
                              : "Hourly rate for \(t.label)")
                }

                Spacer(minLength: 4)

                if t.earnings > 0 {
                    Text(String(format: "%.2f", t.earnings))
                        .font(Theme.body(9, .semibold))
                        .foregroundStyle(Theme.amber)
                }

                Text(HistoryView.duration(t.sec))
                    .font(Theme.body(10, .semibold))
                    .foregroundStyle(Theme.leaf.opacity(0.9))
                    .frame(width: 52, alignment: .trailing)
            }

            // The bar. 3pt tall, leaf-filled to the category's share of the
            // largest one — a pixel-art progress bar, not a corporate chart.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surface.opacity(0.55))
                    Capsule()
                        .fill(Theme.leaf.opacity(0.75))
                        .frame(width: max(2, geo.size.width * frac))
                }
            }
            .frame(height: 3)
        }
    }

    // MARK: Export

    private var exportButton: some View {
        Button {
            exportCSV()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "square.and.arrow.up")
                    .font(Theme.symbol(10, .semibold))
                Text("CSV")
                    .font(Theme.body(10, .medium))
            }
            .foregroundStyle(Theme.creamDim)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.surface.opacity(0.6), in: Capsule())
        }
        .buttonStyle(.plain)
        .help("Export every session to a CSV file")
    }

    /// NSSavePanel rather than a hardcoded path: the user picks where the file
    /// goes, and nothing is written until they say so.
    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "timber-sessions.csv"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            store.writeCSV(to: url)
        }
    }
}