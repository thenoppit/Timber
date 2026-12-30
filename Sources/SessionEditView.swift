import SwiftUI

// MARK: - Editing one recorded session
//
// Inline in the panel rather than a sheet: a sheet over a menu bar popover
// fights the popover's own dismissal, and the panel is the only surface this
// app has. The editor replaces the day's list in place, so there is one
// thing to look at at a time.
//
// Start/end are DatePickers bound to the session's own dates. durationSec and
// the growth stage are recomputed by the store, never here — so the tree in
// the forest and the number in the report can never disagree.

struct SessionEditView: View {
    @EnvironmentObject var store: SessionStore
    let session: FocusSession
    let onDone: () -> Void

    @State private var label: String
    @State private var start: Date
    @State private var end: Date
    @State private var notes: String
    @State private var billable: Bool
    @State private var rateText: String
    @State private var confirmingDelete = false

    init(session: FocusSession, onDone: @escaping () -> Void) {
        self.session = session
        self.onDone = onDone
        _label   = State(initialValue: session.label)
        _start   = State(initialValue: session.start)
        _end     = State(initialValue: session.end)
        _notes   = State(initialValue: session.notes)
        _billable = State(initialValue: session.billable)
        _rateText = State(initialValue: {
            // Seed the rate field from the category's existing rate, formatted
            // without a trailing ".00" so the field doesn't fight the user.
            guard let r = SessionStore.shared.rate(for: session.label), r > 0 else { return "" }
            return r == r.rounded() ? String(format: "%.0f", r) : String(format: "%.2f", r)
        }())
    }

    private var trimmedLabel: String {
        label.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Live duration from the picked range — shown so a mistyped time is
    /// obvious before saving, not after.
    private var draftedSec: Int {
        max(0, Int(end.timeIntervalSince(start)))
    }

    private var draftedEarnings: Double {
        guard billable, let r = Double(rateText.replacingOccurrences(of: ",", with: ".")), r > 0
        else { return 0 }
        return r * Double(draftedSec) / 3600
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("EDIT SESSION")
                    .font(Theme.display(9, .semibold))
                    .foregroundStyle(Theme.creamFaint)
                Spacer()
                Text(HistoryView.duration(draftedSec))
                    .font(Theme.body(11, .semibold))
                    .foregroundStyle(Theme.leaf)
            }

            field("Label") {
                TextField("Section", text: $label)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(Theme.body(11))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("Start")
                    .font(Theme.body(9, .medium))
                    .foregroundStyle(Theme.creamFaint)
                DatePicker("", selection: $start, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .controlSize(.small)
                    .environment(\.colorScheme, .dark)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("End")
                    .font(Theme.body(9, .medium))
                    .foregroundStyle(Theme.creamFaint)
                DatePicker("", selection: $end, in: start..., displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .controlSize(.small)
                    .environment(\.colorScheme, .dark)
            }

            field("Note") {
                TextField("Anything worth remembering", text: $notes, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .font(Theme.body(11))
                    .lineLimit(1...3)
            }

            // MARK: Billable

            HStack(spacing: 6) {
                Toggle("Billable", isOn: $billable)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .font(Theme.body(10, .medium))

                if billable {
                    TextField("Rate /h", text: $rateText)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(Theme.body(11))
                        .frame(width: 62)
                        .onSubmit(saveRate)
                }
                Spacer(minLength: 2)
                if billable, draftedEarnings > 0 {
                    Text(CategoryRow.money(draftedEarnings))
                        .font(Theme.body(10, .semibold))
                        .foregroundStyle(Theme.amber)
                        .help("Earnings for this session at the rate entered")
                }
            }

            HStack(spacing: 6) {
                Button("Save") { save() }
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedLabel.isEmpty)

                Button("Cancel") { onDone() }
                    .controlSize(.small)

                Spacer()

                Button(role: .destructive) { confirmingDelete = true } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "trash")
                            .font(Theme.symbol(10))
                        Text("Delete")
                            .font(Theme.body(10))
                    }
                }
                .controlSize(.small)
                .help("Removes this session from the forest and the history")
            }

            if confirmingDelete {
                HStack(spacing: 6) {
                    Text("Delete this session for good?")
                        .font(Theme.body(10))
                        .foregroundStyle(Theme.cream)
                    Spacer(minLength: 4)
                    Button("Delete") {
                        store.deleteSession(session.id)
                        onDone()
                    }
                    .controlSize(.small)
                    .tint(Theme.berry)
                    Button("Keep") { confirmingDelete = false }
                        .controlSize(.small)
                }
                .padding(6)
                .background(Theme.berry.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: Theme.radiusChip))
            }
        }
        .padding(8)
        .background(Theme.surface.opacity(0.7),
                    in: RoundedRectangle(cornerRadius: Theme.radiusCard))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.radiusCard)
                .stroke(Theme.amber.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: Pieces

    @ViewBuilder
    private func field<Content: View>(_ title: String,
                                      @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(Theme.body(9, .medium))
                .foregroundStyle(Theme.creamFaint)
            content()
        }
    }

    // MARK: Actions

    private func save() {
        saveRate()
        store.update(session.id,
                     label: trimmedLabel,
                     start: start,
                     end: end,
                     notes: notes,
                     billable: billable)
        onDone()
    }

    /// Saving the rate alongside the session, so the hourly rate lives on the
    /// category (as the spec asks) and every past session of that category
    /// reports against it.
    private func saveRate() {
        let t = rateText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let r = Double(t), r > 0 else {
            // Blank or nonsense clears the rate rather than storing 0.
            store.setRate(nil, for: session.label)
            return
        }
        store.setRate(r, for: session.label)
    }
}