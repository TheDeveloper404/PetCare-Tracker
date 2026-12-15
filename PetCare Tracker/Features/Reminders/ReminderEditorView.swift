import SwiftUI
import Observation

@MainActor @Observable final class ReminderEditorModel {
    var draft: ReminderDraft
    var error: String?
    var isSaving = false
    let reminder: Reminder?
    init(reminder: Reminder?, record: CareRecord?) {
        self.reminder = reminder; draft = reminder.map(ReminderDraft.init) ?? ReminderDraft()
        if reminder == nil, let record {
            draft.title = record.title
            if let date = record.appointmentAt {
                draft.startDay = CalendarDay(date).iso
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft.hour = parts.hour ?? 9; draft.minute = parts.minute ?? 0
            }
        }
    }
    /// A new extra time 4 hours after the latest one, skipping times already chosen.
    func addTime() {
        let taken = Set([ClockTime(hour: draft.hour, minute: draft.minute)] + draft.extraTimes)
        let latest = taken.max() ?? ClockTime(hour: draft.hour, minute: draft.minute)
        var hour = latest.hour
        repeat { hour = (hour + 4) % 24 } while taken.contains(ClockTime(hour: hour, minute: latest.minute))
        draft.extraTimes.append(ClockTime(hour: hour, minute: latest.minute))
    }
    /// A 7-day course by default when the end date is switched on.
    func setHasEndDay(_ on: Bool) {
        guard on else { draft.endDay = nil; return }
        let start = CalendarDay(iso: draft.startDay)?.date() ?? Date()
        draft.endDay = CalendarDay(Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start).iso
    }
    func save(services: AppServices, pet: Pet, record: CareRecord?) async -> Bool {
        guard !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            try services.store.saveReminder(draft, pet: pet, reminder: reminder, record: record)
            if draft.isEnabled, services.notifications.authorization == .notDetermined { await services.notifications.requestPermission() }
            await services.reconcile()
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
}

struct ReminderEditorView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    let pet: Pet
    let record: CareRecord?
    @State private var model: ReminderEditorModel
    @State private var deleting = false
    @State private var paywall = false
    init(pet: Pet, reminder: Reminder? = nil, record: CareRecord? = nil) {
        self.pet = pet; self.record = record; _model = State(initialValue: ReminderEditorModel(reminder: reminder, record: record))
    }
    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section("Care activity") {
                    TextField("Title", text: $model.draft.title).accessibilityIdentifier("reminderTitle")
                    DayPicker(title: "First date", iso: $model.draft.startDay)
                    DatePicker("Time", selection: Binding(get: {
                        Calendar.current.date(from: DateComponents(hour: model.draft.hour, minute: model.draft.minute)) ?? Date()
                    }, set: {
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                        model.draft.hour = parts.hour ?? 9; model.draft.minute = parts.minute ?? 0
                    }), displayedComponents: .hourAndMinute)
                    ForEach(Array(model.draft.extraTimes.enumerated()), id: \.offset) { index, _ in
                        HStack {
                            DatePicker("Another time", selection: Binding(get: {
                                let time = model.draft.extraTimes.indices.contains(index) ? model.draft.extraTimes[index] : ClockTime(hour: 9, minute: 0)
                                return Calendar.current.date(from: DateComponents(hour: time.hour, minute: time.minute)) ?? Date()
                            }, set: {
                                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                                guard model.draft.extraTimes.indices.contains(index) else { return }
                                model.draft.extraTimes[index] = ClockTime(hour: parts.hour ?? 9, minute: parts.minute ?? 0)
                            }), displayedComponents: .hourAndMinute)
                            Button("Remove time", systemImage: "minus.circle.fill") { model.draft.extraTimes.remove(at: index) }
                                .labelStyle(.iconOnly).foregroundStyle(.red).buttonStyle(.borderless)
                                .accessibilityIdentifier("removeReminderTime")
                        }
                    }
                    if 1 + model.draft.extraTimes.count < ClockTime.maxPerDay {
                        // Times saved while premium was active stay editable; adding more needs premium.
                        if services.premium.isPremium {
                            Button("Add time", systemImage: "plus.circle") { model.addTime() }
                                .accessibilityIdentifier("addReminderTime")
                        } else {
                            Button("Add more times a day with premium", systemImage: "clock.badge") { paywall = true }
                                .disabled(services.premium.isRefreshing).accessibilityIdentifier("timesLocked")
                        }
                    }
                    Picker("Repeat", selection: $model.draft.recurrence) {
                        ForEach(RepeatRule.allCases) { Text($0.title).tag($0) }
                    }.accessibilityIdentifier("reminderRepeat")
                    if model.draft.recurrence != .never {
                        // An interval saved while premium was active stays editable.
                        if services.premium.isPremium || model.draft.interval > 1 {
                            Stepper(value: $model.draft.interval, in: RepeatRule.intervals) {
                                Text(model.draft.recurrence.title(interval: model.draft.interval))
                            }.accessibilityIdentifier("reminderInterval")
                        } else {
                            Button("Set a custom interval with premium", systemImage: "repeat") { paywall = true }
                                .disabled(services.premium.isRefreshing).accessibilityIdentifier("intervalLocked")
                        }
                        // An end date saved while premium was active stays editable.
                        if services.premium.isPremium || model.draft.endDay != nil {
                            Toggle("End date", isOn: Binding(get: { model.draft.endDay != nil }, set: { model.setHasEndDay($0) }))
                                .accessibilityIdentifier("reminderEndToggle")
                            if model.draft.endDay != nil {
                                DayPicker(title: "Last day", iso: Binding(get: { model.draft.endDay ?? model.draft.startDay }, set: { model.draft.endDay = $0 }))
                            }
                        } else {
                            Button("Set an end date with premium", systemImage: "calendar.badge.clock") { paywall = true }
                                .disabled(services.premium.isRefreshing).accessibilityIdentifier("endDateLocked")
                        }
                    }
                    Toggle("Enabled", isOn: $model.draft.isEnabled)
                }
                Section {
                    Text("Reminder times follow your current time zone. Monthly dates use the last day when needed.")
                    Text("iOS limits pending notifications. Open the app regularly to refresh upcoming reminders.")
                    Text("A denied permission keeps this reminder in the app. Enable notifications in Settings to receive alerts.")
                    InlineError(message: model.error)
                }.font(.footnote)
                if model.reminder != nil {
                    Section {
                        Button("Mark as done") {
                            guard let reminder = model.reminder else { return }
                            do { try services.store.completeReminder(reminder); dismiss() }
                            catch { model.error = error.localizedDescription }
                        }
                        Button("Delete reminder", role: .destructive) { deleting = true }
                    }
                }
            }
            .disabled(model.isSaving)
            .navigationTitle(L10n.text(model.reminder == nil ? "Add reminder" : "Edit reminder")).navigationBarTitleDisplayMode(.inline)
            // Opened from a list row the editor is pushed: Cancel already goes back, a second Back button
            // only squeezed the title ("Editează me…").
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if model.isSaving { ProgressView() }
                    else { Button("Save") { Task { if await model.save(services: services, pet: pet, record: record) { dismiss() } } }.accessibilityIdentifier("saveReminder") }
                }
            }
            .interactiveDismissDisabled(model.isSaving)
            .sheet(isPresented: $paywall) { PremiumView() }
            .confirmationDialog("Delete this reminder?", isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete reminder", role: .destructive) {
                    guard let reminder = model.reminder else { return }
                    do { try services.store.deleteReminder(reminder); dismiss() }
                    catch { model.error = error.localizedDescription }
                }
            }
        }
    }
}

struct ReminderRow: View {
    @Environment(\.locale) private var locale
    let reminder: Reminder
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(reminder.title).font(.headline)
            if let due = ReminderCalendar.due(reminder.definition) {
                HStack {
                    if due < Date() { Label("Overdue", systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
                    Text(due, format: .dateTime.day().month().hour().minute())
                }.font(.subheadline)
            } else { Text("Inactive").font(.subheadline).foregroundStyle(.secondary) }
            Text(schedule).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("reminderSchedule")
        }.padding(.vertical, 4)
    }
    /// "Daily", or for a treatment course "Daily · 08:00, 20:00 · until 20 Dec".
    private var schedule: String {
        let definition = reminder.definition
        var parts = [reminder.recurrence.title(interval: reminder.interval)]
        if definition.times.count > 1 {
            parts.append(definition.times.compactMap { time in
                Calendar.current.date(from: DateComponents(hour: time.hour, minute: time.minute))?.formatted(.dateTime.hour().minute().locale(locale))
            }.joined(separator: ", "))
        }
        if let end = definition.endDay.flatMap(CalendarDay.init(iso:)) {
            parts.append(String(format: L10n.text("until %@"), end.date().formatted(.dateTime.day().month().locale(locale))))
        }
        return parts.joined(separator: " · ")
    }
}

struct RemindersView: View {
    @Environment(AppServices.self) private var services
    @State private var choosingPet = false
    @State private var selectedPet: Pet?
    var body: some View {
        NavigationStack {
            Group {
                if services.store.reminders.isEmpty {
                    EmptyCareView(title: "A little help remembering", message: "Plan care activities and keep their dates in one place.", symbol: "bell", actionTitle: "Add reminder") { choosingPet = true }
                } else {
                    List {
                        Section { NotificationStatusView() }
                        ForEach(services.store.reminders.sorted {
                            (ReminderCalendar.due($0.definition) ?? .distantFuture) < (ReminderCalendar.due($1.definition) ?? .distantFuture)
                        }) { reminder in
                            if let pet = reminder.pet {
                                NavigationLink {
                                    ReminderEditorView(pet: pet, reminder: reminder)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(pet.name).font(.caption).foregroundStyle(.secondary)
                                        ReminderRow(reminder: reminder)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Reminders")
            .toolbar { ToolbarItem(placement: .primaryAction) { Button("Add reminder", systemImage: "plus") { choosingPet = true } } }
            .confirmationDialog(L10n.text(services.store.pets.isEmpty ? "Add a pet first" : "Choose a pet"), isPresented: $choosingPet, titleVisibility: .visible) {
                ForEach(services.store.pets) { pet in Button(pet.name) { selectedPet = pet } }
            }
            .sheet(item: $selectedPet) { ReminderEditorView(pet: $0) }
        }
    }
}
