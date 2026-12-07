import SwiftUI
import TskCore

struct TaskRowFrequencyPicker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let presets = ["daily", "weekdays", "weekly", "monthly", "yearly"]
    let store: TaskStore
    let editing: TaskRowEditing
    let frequency: String
    @State private var choice: String?
    @State private var custom: String
    @State private var result: (rule: String, dates: [Date], transition: TaskSeriesTransitionPreview?)?
    @State private var error: String?
    @State private var isApplying = false
    @FocusState private var customFocused: Bool

    init(store: TaskStore, editing: TaskRowEditing, frequency: String) {
        self.store = store
        self.editing = editing
        self.frequency = frequency
        let isPreset = Self.presets.contains(frequency)
        _choice = State(initialValue: isPreset ? frequency : nil)
        _custom = State(initialValue: isPreset ? "" : frequency)
    }

    private var rule: TaskRecurrenceRule? { try? TaskRecurrenceRule(choice ?? custom) }

    private var hasPendingGhostEdits: Bool {
        guard editing.draft.ghost != nil else { return false }
        return (try? editing.draft.hasChanges) != false
    }

    var body: some View {
        let selection = rule?.rawValue
        let current = result.flatMap { $0.rule == selection ? $0 : nil }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Repeat", systemImage: "repeat").font(.headline)
                Spacer()
                Button {
                    if let transition = current?.transition { apply(transition) }
                } label: {
                    Image(systemName: "checkmark")
                        .frame(width: 32, height: 32)
                        .background(.primary.opacity(0.08), in: Circle())
                        .padding(6)
                        .contentShape(Rectangle())
                }
                .disabled(current?.transition == nil || hasPendingGhostEdits)
                .accessibilityLabel("Apply frequency")
                .accessibilityIdentifier("save-series-transition")
            }
            ForEach(Self.presets, id: \.self) { preset in
                option(preset.capitalized, value: preset)
            }
            option("Custom…", value: nil)
            if choice == nil {
                TextField("e.g. 2weeks", text: $custom)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .focused($customFocused)
                    .accessibilityLabel("Custom frequency")
                    .accessibilityIdentifier("row-repeat-custom-input")
                if !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, selection == nil {
                    Text("Enter a valid frequency, such as 2weeks.")
                        .font(.footnote).foregroundStyle(.red)
                        .accessibilityIdentifier("row-repeat-invalid")
                }
            }
            if let dates = current?.dates {
                Text(upcomingLine(dates))
                    .font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("row-repeat-upcoming")
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
                    .accessibilityIdentifier("transition-error")
            }
            if hasPendingGhostEdits {
                Text("Save the other template edits before changing frequency.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .disabled(isApplying || store.isSaving)
        .task(id: selection) { await loadDates(selection, debounce: choice == nil) }
    }

    private func option(_ title: String, value: String?) -> some View {
        Button {
            choice = value
            customFocused = false
            error = nil
        } label: {
            HStack {
                Text(title)
                Spacer()
                if choice == value { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(choice == value ? .isSelected : [])
        .accessibilityIdentifier("row-repeat-choice-" + (value ?? "custom"))
    }

    private func upcomingLine(_ dates: [Date]) -> String {
        guard !dates.isEmpty else { return "No upcoming dates" }
        let calendar = Calendar.current
        let hasSameDay = Set(dates.map { calendar.startOfDay(for: $0) }).count < dates.count
        let hasDifferentYears = Set(dates.map { calendar.component(.year, from: $0) }).count > 1
        let labels = dates.map { date in
            var format = Date.FormatStyle.dateTime.month(.abbreviated).day()
            if hasDifferentYears { format = format.year() }
            if hasSameDay { format = format.hour().minute() }
            return date.formatted(format)
        }
        return "Next: " + labels.joined(separator: " · ")
    }

    private func loadDates(_ selection: String?, debounce: Bool = false) async {
        guard !Task.isCancelled, rule?.rawValue == selection else { return }
        result = nil
        error = nil
        guard let selection else { return }
        let id = editing.draft.original.id
        let zone = TimeZone.current.identifier
        do {
            if debounce { try await Task.sleep(for: .milliseconds(150)) }
            let transition = selection == frequency ? nil : try await store.manager.previewSeriesFrequency(from: id, recurrence: selection, generatorTimeZone: zone)
            let dates: [Date]
            if let transition {
                dates = transition.upcomingDates
            } else {
                dates = try await store.manager.currentSeriesUpcomingDates(from: id, generatorTimeZone: zone)
            }
            guard !Task.isCancelled, rule?.rawValue == selection else { return }
            result = (selection, dates, transition)
        } catch {
            guard !Task.isCancelled, rule?.rawValue == selection else { return }
            self.error = error.localizedDescription
        }
    }

    private func apply(_ preview: TaskSeriesTransitionPreview) {
        guard !isApplying else { return }
        isApplying = true
        customFocused = false
        Task {
            defer { isApplying = false }
            guard await store.perform({ try await $0.applySeriesTransition(preview) }) != nil else {
                let saveError = store.error
                await loadDates(rule?.rawValue)
                if error == nil { error = saveError }
                return
            }
            if let occurrence = preview.moved.first(where: { $0.id == editing.draft.original.id }) {
                editing.draft.rebase(onto: occurrence)
            }
            editing.parameter = nil
            if editing.draft.ghost != nil, store.rowEditing === editing {
                await editing.collapse(in: store, reduceMotion: reduceMotion)
            }
        }
    }
}
