import SwiftUI
import TskCore

struct TaskRowFrequencyPicker: View {
    private static let presets = ["daily", "weekdays", "weekly", "monthly", "yearly"]
    let store: TaskStore
    let editing: TaskRowEditing
    let frequency: String
    @State private var choice: String?
    @State private var custom: String
    @State private var preview: TaskSeriesTransitionPreview?
    @State private var error: String?
    @State private var isWorking = false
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Repeat", systemImage: "repeat").font(.headline)
                Spacer()
                if let preview {
                    Button("Apply") { apply(preview) }
                        .accessibilityIdentifier("save-series-transition")
                } else {
                    Button("Preview", action: buildPreview)
                        .disabled(rule == nil || rule?.rawValue == frequency)
                        .accessibilityIdentifier("preview-series-transition")
                }
            }
            if let preview {
                let dates = preview.moved.compactMap(\.deadline) + [preview.nextGeneratorDue]
                Text("Upcoming dates").font(.subheadline.weight(.semibold))
                ForEach(dates.indices, id: \.self) { index in
                    Text(dates[index], format: .dateTime.year().month(.abbreviated).day().hour().minute())
                        .accessibilityIdentifier(index == 0 ? "transition-preview-first-due" : "transition-preview-date-\(index)")
                }
                Button("Back to editing") { self.preview = nil; error = nil }
            } else {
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
                    if !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, rule == nil {
                        Text("Enter a valid frequency, such as 2weeks.")
                            .font(.footnote).foregroundStyle(.red)
                            .accessibilityIdentifier("row-repeat-invalid")
                    }
                }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
                    .accessibilityIdentifier("transition-error")
            }
        }
        .padding(16)
        .disabled(isWorking || store.isSaving)
        .onChange(of: custom) { error = nil }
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

    private func buildPreview() {
        guard !isWorking, let rule, rule.rawValue != frequency else { return }
        let id = editing.draft.original.id
        customFocused = false
        isWorking = true
        Task {
            defer { isWorking = false }
            do {
                preview = try await store.manager.previewSeriesFrequency(from: id, recurrence: rule.rawValue, generatorTimeZone: TimeZone.current.identifier)
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func apply(_ preview: TaskSeriesTransitionPreview) {
        guard !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            guard await store.perform({ try await $0.applySeriesTransition(preview) }) != nil else {
                error = store.error
                self.preview = nil
                return
            }
            if let occurrence = preview.moved.first(where: { $0.id == editing.draft.original.id }) {
                editing.draft.rebase(onto: occurrence)
            }
            editing.parameter = nil
        }
    }
}
