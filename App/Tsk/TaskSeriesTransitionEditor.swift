import SwiftUI
import TskCore

private enum SeriesOffsetMode: String, CaseIterable { case preserve = "Keep existing offsets", clear = "Clear", set = "Choose first date" }

struct TaskSeriesTransitionEditor: View {
    private static let commonRules = ["daily", "weekdays", "weekly", "monthly", "quarterly", "yearly", "biannual"]
    let store: TaskStore
    let template: TaskRecord
    let occurrenceID: UUID?
    let onSave: (TaskRecord, [TaskRecord]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var effective: Date
    @State private var firstDue: Date
    @State private var rule: String
    @State private var timeZone = TimeZone.current.identifier
    @State private var plannedMode = SeriesOffsetMode.preserve
    @State private var planned: Date
    @State private var hasUntil: Bool
    @State private var until: Date
    @State private var preview: TaskSeriesTransitionPreview?
    @State private var error: String?
    @State private var isPreviewing = false
    @FocusState private var typing: String?

    init(store: TaskStore, template: TaskRecord, occurrenceID: UUID? = nil, onSave: @escaping (TaskRecord, [TaskRecord]) -> Void) {
        self.store = store; self.template = template; self.occurrenceID = occurrenceID; self.onSave = onSave
        let defaults = TaskSeriesTransitionDefaults(template: template, tasks: store.allTasks, now: store.currentDate)
        _effective = State(initialValue: defaults.effectiveDate)
        _firstDue = State(initialValue: defaults.firstDue)
        _rule = State(initialValue: defaults.recurrence)
        _planned = State(initialValue: defaults.planned)
        _hasUntil = State(initialValue: defaults.hasUntil)
        _until = State(initialValue: defaults.until)
    }

    var body: some View {
        NavigationStack {
            Form {
                if occurrenceID == nil {
                    Section("Separate successor template") {
                        Text("This retires the old template now and creates a separate recurring template. Completed history and excluded overdue work keep the old template. Existing affected future tasks keep their IDs and move to the new template.")
                        Text("No new occurrences are generated here. The designated Taskwarrior client creates later occurrences after synchronization and a report.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Group {
                    if occurrenceID == nil { Section("Effective date and first due") {
                        DatePicker("Apply from", selection: $effective, displayedComponents: [.date, .hourAndMinute]).accessibilityIdentifier("transition-effective")
                        Text("Only unfinished tasks due on or after this time and still in the future are moved. Preview shows the exact cutoff. The old generator must already cover earlier positions.").font(.footnote)
                        DatePicker("New first due", selection: $firstDue, displayedComponents: [.date, .hourAndMinute])
                            .environment(\.timeZone, generatorZone).accessibilityIdentifier("transition-first-due")
                    } }
                    Section("Frequency") {
                        if occurrenceID != nil {
                            Text("The new frequency starts with the next upcoming occurrence. Earlier occurrences and completed history keep their dates.").font(.footnote)
                            Picker("Choose a frequency", selection: $rule) {
                                ForEach(Self.commonRules, id: \.self) { Text($0.capitalized).tag($0) }
                                if !Self.commonRules.contains(rule) { Text(rule).tag(rule) }
                            }
                            .pickerStyle(.inline)
                        } else {
                            Menu("Choose a frequency") {
                                ForEach(Self.commonRules, id: \.self) { value in Button(value.capitalized) { rule = value } }
                            }
                        }
                        TextField("Taskwarrior recurrence", text: $rule).textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing, equals: "rule").accessibilityIdentifier("transition-rule")
                    }
                    Section("Generator time zone") {
                        TextField("Generator time zone", text: $timeZone).textInputAutocapitalization(.never).autocorrectionDisabled().focused($typing, equals: "zone").accessibilityIdentifier("transition-zone")
                        Menu("Common time zones") {
                            ForEach(Array(Set([TimeZone.current.identifier, "UTC", "Europe/Paris", "America/New_York", "Asia/Tokyo"])).sorted(), id: \.self) { zone in Button(zone) { timeZone = zone } }
                        }
                        Text("Use the same time zone as the designated Taskwarrior generator, for both old and new series. Calendar stepping depends on it; changing the generator's zone later changes later dates.").font(.footnote)
                    }
                    if occurrenceID == nil { Section("Scheduled") {
                        Picker("Scheduled", selection: $plannedMode) { ForEach(SeriesOffsetMode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.accessibilityIdentifier("transition-planned-mode")
                        if plannedMode == .set { DatePicker("First planned date", selection: $planned, displayedComponents: [.date, .hourAndMinute]).environment(\.timeZone, generatorZone).accessibilityIdentifier("transition-planned-date") }
                        Text("Keep preserves each task's existing offset from its due date. Choosing a first date applies that new offset to all moved occurrences and the new template.").font(.footnote)
                    }
                    Section("Until") {
                        Toggle("Set Until", isOn: $hasUntil).accessibilityIdentifier("transition-has-until")
                        if hasUntil { DatePicker("Until date", selection: $until, displayedComponents: [.date, .hourAndMinute]).environment(\.timeZone, generatorZone).accessibilityIdentifier("transition-until") }
                        Text("Until must cover every retained future occurrence. Taskwarrior 3.5 can still generate its first occurrence beyond Until and retire a template with unfinished occurrences. Retained tasks stay available.").font(.footnote)
                    } }
                }
                .disabled(preview != nil || isPreviewing || store.isSaving)
                if let preview { review(preview) }
            }
            .accessibilityIdentifier("series-transition-form")
            .navigationTitle(occurrenceID == nil ? "Change cadence or schedule" : "Change frequency")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top) {
                if let error { Text(error).foregroundStyle(.red).padding().frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial).accessibilityIdentifier("transition-error") }
            }
            .safeAreaInset(edge: .bottom) {
                if typing != nil { HStack { Spacer(); Button("Done") { typing = nil }.accessibilityIdentifier("dismiss-transition-keyboard") }.padding().background(.regularMaterial) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(store.isSaving) }
                ToolbarItem(placement: .confirmationAction) {
                    if let preview { Button(occurrenceID == nil ? "Retire and create" : "Apply frequency") { save(preview) }.disabled(store.isSaving).accessibilityIdentifier("save-series-transition") }
                    else { Button("Preview", action: buildPreview).disabled(store.isSaving || isPreviewing).accessibilityIdentifier("preview-series-transition") }
                }
            }
            .interactiveDismissDisabled(store.isSaving)
            .modifier(TaskWorkspacePanel(store: store))
        }
    }

    private var generatorZone: TimeZone { TimeZone(identifier: timeZone) ?? .current }

    @ViewBuilder private func review(_ preview: TaskSeriesTransitionPreview) -> some View {
        Section(occurrenceID == nil ? "Review explicit transition" : "Preview upcoming dates") {
            Text("\(preview.affected.count) existing future \(preview.affected.count == 1 ? "task moves" : "tasks move")").accessibilityIdentifier("transition-preview-count")
            if occurrenceID == nil {
                Text("Effective cutoff: \(date(preview.effectiveDate, zone: generatorZone))")
                Text("Retire old template now").font(.headline)
                Text(preview.original.description)
                Text("Completed history and excluded unfinished tasks stay linked here.").font(.footnote)
                Text("Create separate template").font(.headline)
                Text(preview.successor.description)
                    .accessibilityIdentifier("transition-successor-" + preview.successor.id.uuidString)
            }
            Text("\(preview.successor.attributes["recur"] ?? "") · \(preview.generatorTimeZone)")
            Text("First due: \(date(preview.successor.deadline!, zone: generatorZone))").accessibilityIdentifier("transition-preview-first-due")
            ForEach(Array(zip(preview.affected, preview.moved)), id: \.0.id) { old, moved in
                VStack(alignment: .leading, spacing: 5) {
                    Text(old.description)
                    Text("Due: \(date(old.deadline!, zone: generatorZone)) → \(date(moved.deadline!, zone: generatorZone))")
                    Text("Scheduled: \(optionalDate(old.plannedDate)) → \(optionalDate(moved.plannedDate))").font(.caption)
                }
                .accessibilityIdentifier("transition-preview-\(old.id.uuidString)")
            }
            if occurrenceID != nil {
                Text("Next due generated by Taskwarrior: \(date(preview.nextGeneratorDue, zone: generatorZone))")
            }
            Button("Back to editing") { self.preview = nil; error = nil }.accessibilityIdentifier("edit-transition-preview")
            if error != nil { Button("Preview again", action: buildPreview).accessibilityIdentifier("refresh-transition-preview") }
        }
    }

    private func date(_ value: Date, zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium; formatter.timeStyle = .short; formatter.timeZone = zone
        return formatter.string(from: value)
    }
    private func optionalDate(_ value: Date?) -> String { value.map { date($0, zone: generatorZone) } ?? "None" }
    private func offset(_ mode: SeriesOffsetMode, value: Date) throws -> TaskSeriesOffsetChange {
        switch mode {
        case .preserve: .preserve
        case .clear: .clear
        case .set: try .setting(date: value, relativeTo: firstDue)
        }
    }
    private func buildPreview() {
        guard !isPreviewing else { return }
        typing = nil; isPreviewing = true
        Task {
            defer { isPreviewing = false }
            do {
                if let occurrenceID {
                    preview = try await store.manager.previewSeriesFrequency(from: occurrenceID, recurrence: rule, generatorTimeZone: timeZone)
                } else {
                    let draft = try TaskSeriesTransitionDraft(effectiveDate: effective, firstDue: firstDue, recurrence: rule, generatorTimeZone: timeZone, planned: offset(plannedMode, value: planned), until: hasUntil ? until : nil)
                    preview = try await store.manager.previewSeriesTransition(id: template.id, draft: draft)
                }
                error = nil
            }
            catch { self.error = error.localizedDescription }
        }
    }
    private func save(_ preview: TaskSeriesTransitionPreview) {
        Task {
            if let saved = await store.perform({ try await $0.applySeriesTransition(preview) }) { onSave(saved, preview.moved); dismiss() }
            else { error = store.error }
        }
    }
}
