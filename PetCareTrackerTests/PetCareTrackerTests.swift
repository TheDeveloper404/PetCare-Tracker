import XCTest
import SwiftData
import CoreData
@testable import PetCare_Tracker

@MainActor final class PersistenceTests: XCTestCase {
    var directory: URL!
    var store: CareStore!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try CareStore(container: Persistence.container(inMemory: true), photos: PhotoStore(directory: directory))
    }
    override func tearDownWithError() throws {
        store = nil
        try FileManager.default.removeItem(at: directory)
    }
    // "Users can create and manage multiple pet profiles."
    func testCRUDAndCascade() throws {
        var draft = PetDraft(); draft.name = "Milo"
        let pet = try store.savePet(draft, premium: false)
        draft.name = "Milo edited"
        try store.savePet(draft, pet: pet, premium: false)
        XCTAssertEqual(store.pets.first?.name, "Milo edited")
        var record = RecordDraft(); record.title = "Vaccination"
        let saved = try store.saveRecord(record, pet: pet)
        record.notes = "Updated"
        try store.saveRecord(record, pet: pet, record: saved)
        XCTAssertEqual(store.records.first?.notes, "Updated")
        var reminder = ReminderDraft(); reminder.title = "Follow up"
        try store.saveReminder(reminder, pet: pet, record: saved)
        try store.saveWeight(pet: pet, day: "2026-11-03", kilograms: 4.2, notes: "")
        try store.deleteRecord(saved)
        XCTAssertTrue(store.records.isEmpty)
        XCTAssertTrue(store.reminders.isEmpty)
        try store.saveReminder(reminder, pet: pet)
        try store.deletePet(pet)
        XCTAssertTrue(store.pets.isEmpty)
        XCTAssertTrue(store.weights.isEmpty)
        XCTAssertTrue(store.reminders.isEmpty)
    }
    // "Free: One pet profile"
    func testPremiumLimitDoesNotBlockExistingData() throws {
        var draft = PetDraft(); draft.name = "Milo"
        let first = try store.savePet(draft, premium: false)
        draft.name = "Luna"
        XCTAssertThrowsError(try store.savePet(draft, premium: false))
        try store.savePet(draft, premium: true)
        try store.savePet(draft, pet: first, premium: false)
        XCTAssertEqual(store.pets.count, 2)
    }
    // "No silent data loss."
    func testFailedSaveRollsBack() throws {
        var draft = PetDraft(); draft.name = "Original"
        let pet = try store.savePet(draft, premium: false)
        store.saveOperation = { _ in throw CareError.persistence }
        draft.name = "Changed"
        XCTAssertThrowsError(try store.savePet(draft, pet: pet, premium: false))
        XCTAssertEqual(pet.name, "Original")
        XCTAssertThrowsError(try store.savePet(draft, premium: true))
        store.saveOperation = { try $0.save() }
        try store.reload()
        XCTAssertEqual(store.pets.count, 1)
    }
    // "Data survives application restarts."
    func testDiskReopen() throws {
        let url = directory.appendingPathComponent("test.store")
        var first: CareStore? = try CareStore(container: Persistence.container(url: url), photos: store.photos)
        var draft = PetDraft(); draft.name = "Survives restart"
        try first!.savePet(draft, premium: false)
        first = nil
        let reopened = try CareStore(container: Persistence.container(url: url), photos: store.photos)
        XCTAssertEqual(reopened.pets.first?.name, "Survives restart")
    }
    // ADR 007: the app's data lives in the App Group container; startup fails without the entitlement.
    func testAppGroupContainerIsAvailable() {
        XCTAssertNotNil(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID))
    }
    // ADR 007: schema V1 must stay CloudKit-compatible so iCloud sync needs no migration.
    func testSchemaIsCloudKitCompatible() throws {
        let model = try XCTUnwrap(NSManagedObjectModel.makeManagedObjectModel(for: PetCareSchemaV1.models))
        XCTAssertEqual(model.entities.count, 4)
        for entity in model.entities {
            let name = entity.name ?? "?"
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty, "\(name) has a unique constraint")
            for attribute in entity.attributesByName.values {
                XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil,
                              "\(name).\(attribute.name) is non-optional without a default")
            }
            for relationship in entity.relationshipsByName.values {
                XCTAssertTrue(relationship.isOptional, "\(name).\(relationship.name) is not optional")
                XCTAssertNotEqual(relationship.deleteRule, .denyDeleteRule, "\(name).\(relationship.name) uses deny")
            }
        }
    }
    // "Weight measurements" / "Allow users to: Add records Edit records Delete records"
    func testWeightEditingAndDeletionUsesCanonicalKilograms() throws {
        var draft = PetDraft(); draft.name = "Milo"
        let pet = try store.savePet(draft, premium: false)
        try store.saveWeight(pet: pet, day: "2026-11-03", kilograms: WeightUnit.pounds.canonical(10), notes: "")
        let entry = try XCTUnwrap(store.weights.first)
        XCTAssertEqual(WeightUnit.pounds.display(entry.kilograms), 10, accuracy: 0.00001)
        try store.saveWeight(pet: pet, day: "2026-11-04", kilograms: 5, notes: "Updated", entry: entry)
        XCTAssertEqual(store.weights.first?.notes, "Updated")
        XCTAssertEqual(store.weights.count, 1)
        XCTAssertThrowsError(try store.saveWeight(pet: pet, day: "2026-11-04", kilograms: .nan, notes: ""))
        try store.deleteWeight(entry)
        XCTAssertTrue(store.weights.isEmpty)
    }
    // "conversia completa, conform limbii, la salvare, cu teste EN/RO"
    func testWeightEditorSavesAndEditsLocalizedDecimals() throws {
        var draft = PetDraft(); draft.name = "Milo"
        let pet = try store.savePet(draft, premium: false)
        for (language, input) in [("en", "4.7"), ("ro", "4,7")] {
            let locale = Locale(identifier: language)
            let model = WeightEditorModel(entry: nil, unit: .kilograms, locale: locale)
            model.value = input; model.notes = language
            XCTAssertTrue(model.save(store: store, pet: pet, unit: .kilograms))
            let entry = try XCTUnwrap(store.weights.first { $0.notes == language })
            XCTAssertEqual(entry.kilograms, 4.7, accuracy: 0.000001)
            let edit = WeightEditorModel(entry: entry, unit: .kilograms, locale: locale)
            XCTAssertEqual(edit.value, input)
            edit.value = language == "en" ? "5.25" : "5,25"
            XCTAssertTrue(edit.save(store: store, pet: pet, unit: .kilograms))
            XCTAssertEqual(entry.kilograms, 5.25, accuracy: 0.000001)
        }
    }

    // "No silent data loss." / "pastrarea preciziei greutatii la editare (EN/RO si lb)"
    func testWeightEditorPreservesPrecisionWhenOnlyNotesChange() throws {
        var draft = PetDraft(); draft.name = "Milo"
        let pet = try store.savePet(draft, premium: false)
        for kilograms in [4.123456789, 0.00000000123456789] {
            for language in ["en", "ro"] {
                for unit in WeightUnit.allCases {
                    try store.saveWeight(pet: pet, day: "2026-11-04", kilograms: kilograms, notes: "Original")
                    let entry = try XCTUnwrap(store.weights.first { $0.notes == "Original" })
                    let model = WeightEditorModel(entry: entry, unit: unit, locale: Locale(identifier: language))
                    model.notes = "Notes only"
                    XCTAssertTrue(model.save(store: store, pet: pet, unit: unit))
                    // Conversion to/from pounds can differ by a floating-point ULP, not by formatting precision.
                    XCTAssertEqual(entry.kilograms, kilograms, accuracy: kilograms.ulp * 2)
                    XCTAssertEqual(entry.notes, "Notes only")
                    try store.deleteWeight(entry)
                }
            }
        }
    }

    // "conversia completa, conform limbii, la salvare, cu teste EN/RO"
    func testWeightEditorRejectsPartialNumbersWithoutChangingStoredWeight() throws {
        var draft = PetDraft(); draft.name = "Milo"
        let pet = try store.savePet(draft, premium: false)
        try store.saveWeight(pet: pet, day: "2026-11-04", kilograms: 4.7, notes: "Original")
        let entry = try XCTUnwrap(store.weights.first)
        for (language, invalid) in [("en", "4,7"), ("en", "4.7.2"), ("en", "4junk"), ("ro", "4.7"), ("ro", "4,7junk"), ("ro", ""), ("en", "0"), ("en", "-2")] {
            let model = WeightEditorModel(entry: entry, unit: .kilograms, locale: Locale(identifier: language))
            model.value = invalid
            XCTAssertFalse(model.save(store: store, pet: pet, unit: .kilograms), "Unexpectedly accepted \(language): \(invalid)")
            XCTAssertNotNil(model.error)
            XCTAssertEqual(entry.kilograms, 4.7, accuracy: 0.000001)
            XCTAssertEqual(store.weights.count, 1)
        }
    }

    // "Support configurable reminder dates." / "Support recurring reminders where appropriate."
    func testReminderEditingAndCompletion() throws {
        var draft = PetDraft(); draft.name = "Milo"
        let pet = try store.savePet(draft, premium: false)
        var reminder = ReminderDraft(); reminder.title = "Care"; reminder.startDay = "2026-01-31"; reminder.recurrence = .monthly
        let saved = try store.saveReminder(reminder, pet: pet)
        try store.completeReminder(saved, now: CalendarDay(iso: "2026-02-01")!.date())
        XCTAssertEqual(CalendarDay(ReminderCalendar.due(saved.definition)!).iso, "2026-02-28")
        reminder.startDay = "2026-03-15"
        try store.saveReminder(reminder, pet: pet, reminder: saved)
        XCTAssertNil(saved.completedThrough)
        XCTAssertEqual(CalendarDay(ReminderCalendar.due(saved.definition)!).iso, "2026-03-15")
        reminder.isEnabled = false
        try store.saveReminder(reminder, pet: pet, reminder: saved)
        XCTAssertNil(ReminderCalendar.due(saved.definition))
    }
    // "Reminder.interval: every N days/weeks/months/years, N between 1 and 12, on top of the existing repeat rule." (docs/APPLICATION.md)
    func testCustomIntervalsMultiplyTheRepeatRule() {
        let zone = TimeZone(identifier: "Europe/Bucharest")!
        func days(_ start: String, _ rule: RepeatRule, _ interval: Int) -> [String] {
            let item = ReminderDefinition(id: UUID(), title: "Care", petName: "Milo", startDay: start, hour: 9, minute: 0, recurrence: rule, interval: interval)
            return (0...2).map { CalendarDay(ReminderCalendar.occurrence(item, index: $0, timeZone: zone)!, timeZone: zone).iso }
        }
        XCTAssertEqual(days("2026-01-01", .daily, 3), ["2026-01-01", "2026-01-04", "2026-01-07"])
        XCTAssertEqual(days("2026-01-01", .weekly, 2), ["2026-01-01", "2026-01-15", "2026-01-29"])
        XCTAssertEqual(days("2025-11-30", .monthly, 3), ["2025-11-30", "2026-02-28", "2026-05-30"])
        XCTAssertEqual(days("2024-02-29", .yearly, 2), ["2024-02-29", "2026-02-28", "2028-02-29"])
        XCTAssertEqual(days("2026-01-31", .monthly, 1), ["2026-01-31", "2026-02-28", "2026-03-31"])
        let item = ReminderDefinition(id: UUID(), title: "Care", petName: "Milo", startDay: "2026-01-01", hour: 9, minute: 0, recurrence: .daily, interval: 3)
        let next = ReminderCalendar.next(item, after: CalendarDay(iso: "2026-01-05")!.date(timeZone: zone), timeZone: zone)
        XCTAssertEqual(next.map { CalendarDay($0, timeZone: zone).iso }, "2026-01-07")
    }
    // "validare 1...12 in saveReminder; schimbarea intervalului sterge istoricul de finalizare" (approved plan)
    func testReminderIntervalValidationPersistenceAndCompletionReset() throws {
        var draft = PetDraft(); draft.name = "Milo"
        let pet = try store.savePet(draft, premium: true)
        var reminder = ReminderDraft(); reminder.title = "Care"; reminder.startDay = "2026-01-10"; reminder.recurrence = .monthly
        for invalid in [0, 13] {
            reminder.interval = invalid
            XCTAssertThrowsError(try store.saveReminder(reminder, pet: pet)) { XCTAssertEqual($0 as? CareError, .invalidDate) }
        }
        XCTAssertTrue(store.reminders.isEmpty)
        reminder.interval = 3
        let saved = try store.saveReminder(reminder, pet: pet)
        XCTAssertEqual(ReminderDraft(saved).interval, 3)
        XCTAssertEqual(saved.recurrence.title(interval: saved.interval), "Every 3 months")
        try store.completeReminder(saved, now: CalendarDay(iso: "2026-01-11")!.date())
        XCTAssertEqual(CalendarDay(ReminderCalendar.due(saved.definition)!).iso, "2026-04-10")
        reminder.interval = 2
        try store.saveReminder(reminder, pet: pet, reminder: saved)
        XCTAssertNil(saved.completedThrough)
        // A one-off reminder never keeps an interval.
        reminder.recurrence = .never; reminder.interval = 5
        try store.saveReminder(reminder, pet: pet, reminder: saved)
        XCTAssertEqual(saved.interval, 1)
    }
    // ADR 008: validation, sorted storage and completion of a treatment course.
    func testTreatmentCourseValidationStorageAndCompletion() throws {
        var petDraft = PetDraft(); petDraft.name = "Milo"
        let pet = try store.savePet(petDraft, premium: true)
        var draft = ReminderDraft(); draft.title = "Antibiotic"; draft.startDay = "2026-03-01"; draft.recurrence = .daily
        draft.hour = 20; draft.minute = 0
        draft.extraTimes = [ClockTime(hour: 20, minute: 0)]
        XCTAssertThrowsError(try store.saveReminder(draft, pet: pet)) { XCTAssertEqual($0 as? CareError, .invalidTimes) }
        draft.extraTimes = (1...4).map { ClockTime(hour: $0, minute: 0) }
        XCTAssertThrowsError(try store.saveReminder(draft, pet: pet)) { XCTAssertEqual($0 as? CareError, .invalidDate) }
        draft.extraTimes = [ClockTime(hour: 8, minute: 0)]; draft.endDay = "2026-02-28"
        XCTAssertThrowsError(try store.saveReminder(draft, pet: pet)) { XCTAssertEqual($0 as? CareError, .invalidDate) }
        XCTAssertTrue(store.reminders.isEmpty)
        draft.endDay = "2026-03-02"
        let saved = try store.saveReminder(draft, pet: pet)
        XCTAssertEqual([saved.hour, saved.minute], [8, 0])
        XCTAssertEqual(saved.extraTimes, "20:00")
        XCTAssertEqual(ReminderDraft(saved).endDay, "2026-03-02")
        // Doses are completed one by one; after the last one the course switches itself off.
        let zone = TimeZone.current
        for _ in 0..<3 { try store.completeReminder(saved, now: CalendarDay(iso: "2026-02-01")!.date(timeZone: zone)) }
        XCTAssertTrue(saved.isEnabled)
        try store.completeReminder(saved, now: CalendarDay(iso: "2026-02-01")!.date(timeZone: zone))
        XCTAssertFalse(saved.isEnabled)
        // Review fix 3: extending the course keeps its history.
        var longer = ReminderDraft(saved); longer.isEnabled = true; longer.endDay = "2026-03-03"
        let doneThrough = saved.completedThrough
        try store.saveReminder(longer, pet: pet, reminder: saved)
        XCTAssertEqual(saved.completedThrough, doneThrough)
        XCTAssertEqual(CalendarDay(try XCTUnwrap(ReminderCalendar.due(saved.definition))).iso, "2026-03-03")
        // Changing the times clears the completion history; a one-off drops the end day.
        var edit = ReminderDraft(saved); edit.isEnabled = true; edit.extraTimes = [ClockTime(hour: 14, minute: 0)]
        try store.saveReminder(edit, pet: pet, reminder: saved)
        XCTAssertNil(saved.completedThrough)
        edit.recurrence = .never
        try store.saveReminder(edit, pet: pet, reminder: saved)
        XCTAssertNil(saved.endDay)
    }
    // Review fix 4: marking the missed 08:00 dose at 21:00 leaves the 20:00 dose due; earlier days are skipped.
    func testMarkAsDoneKeepsLaterDosesOfTodayAndSkipsEarlierDays() throws {
        var petDraft = PetDraft(); petDraft.name = "Milo"
        let pet = try store.savePet(petDraft, premium: true)
        var draft = ReminderDraft(); draft.title = "Antibiotic"; draft.startDay = "2026-03-01"; draft.recurrence = .daily
        draft.hour = 8; draft.minute = 0; draft.extraTimes = [ClockTime(hour: 20, minute: 0)]
        let reminder = try store.saveReminder(draft, pet: pet)
        let zone = TimeZone.current
        let evening = CalendarDay(iso: "2026-03-01")!.instant(hour: 21, minute: 0, timeZone: zone)!
        try store.completeReminder(reminder, now: evening)
        XCTAssertEqual(ReminderCalendar.due(reminder.definition), CalendarDay(iso: "2026-03-01")!.instant(hour: 20, minute: 0, timeZone: zone))
        // Three days later, one tap skips the missed days; today's 08:00 is the next due dose.
        let later = CalendarDay(iso: "2026-03-04")!.instant(hour: 7, minute: 0, timeZone: zone)!
        try store.completeReminder(reminder, now: later)
        XCTAssertEqual(ReminderCalendar.due(reminder.definition), CalendarDay(iso: "2026-03-04")!.instant(hour: 8, minute: 0, timeZone: zone))
        XCTAssertTrue(reminder.isEnabled)
    }
    // "Daca marchezi accidental un memento nerecurent ca finalizat, apoi il reactivezi fara schimbarea datei, acesta ramane neprogramat."
    func testReenablingCompletedOneOffSchedulesItsOriginalFutureDate() throws {
        var petDraft = PetDraft(); petDraft.name = "Milo"
        let pet = try store.savePet(petDraft, premium: false)
        var draft = ReminderDraft(); draft.title = "Vet"; draft.startDay = "2030-11-10"
        let reminder = try store.saveReminder(draft, pet: pet)
        let now = CalendarDay(iso: "2030-11-01")!.date()
        let originalDate = try XCTUnwrap(ReminderCalendar.due(reminder.definition))
        try store.completeReminder(reminder, now: now)
        XCTAssertFalse(reminder.isEnabled)
        XCTAssertTrue(NotificationPlan.build([reminder.definition], now: now).isEmpty)

        draft = ReminderDraft(reminder); draft.isEnabled = true
        try store.saveReminder(draft, pet: pet, reminder: reminder)
        XCTAssertNil(reminder.completedThrough)
        XCTAssertEqual(ReminderCalendar.due(reminder.definition), originalDate)
        XCTAssertEqual(NotificationPlan.build([reminder.definition], now: now).map(\.date), [originalDate])
    }

    // "Support recurring reminders where appropriate."
    func testPausingAndReenablingRecurringReminderPreservesCompletion() throws {
        var petDraft = PetDraft(); petDraft.name = "Milo"
        let pet = try store.savePet(petDraft, premium: false)
        var draft = ReminderDraft(); draft.title = "Care"; draft.startDay = "2030-01-01"; draft.recurrence = .daily
        let reminder = try store.saveReminder(draft, pet: pet)
        try store.completeReminder(reminder, now: CalendarDay(iso: "2030-01-02")!.date())
        let completed = reminder.completedThrough
        let due = ReminderCalendar.due(reminder.definition)
        draft.isEnabled = false
        try store.saveReminder(draft, pet: pet, reminder: reminder)
        draft.isEnabled = true
        try store.saveReminder(draft, pet: pet, reminder: reminder)
        XCTAssertEqual(reminder.completedThrough, completed)
        XCTAssertEqual(ReminderCalendar.due(reminder.definition), due)
    }

    // "No silent data loss."
    func testFailedOneOffReactivationPreservesCompletedState() throws {
        var petDraft = PetDraft(); petDraft.name = "Milo"
        let pet = try store.savePet(petDraft, premium: false)
        var draft = ReminderDraft(); draft.title = "Vet"; draft.startDay = "2030-11-10"
        let reminder = try store.saveReminder(draft, pet: pet)
        try store.completeReminder(reminder, now: CalendarDay(iso: "2030-11-01")!.date())
        let completed = reminder.completedThrough
        store.saveOperation = { _ in throw CareError.persistence }
        draft.isEnabled = true
        XCTAssertThrowsError(try store.saveReminder(draft, pet: pet, reminder: reminder))
        XCTAssertFalse(reminder.isEnabled)
        XCTAssertEqual(reminder.completedThrough, completed)
    }

    // "pauza mementourilor asociate la mutarea programarii (cu mesaj pentru revizuire)"
    func testAppointmentMovePausesLinkedRemindersAndShowsNotice() throws {
        var petDraft = PetDraft(); petDraft.name = "Milo"
        let pet = try store.savePet(petDraft, premium: false)
        var draft = RecordDraft(); draft.category = .appointment; draft.title = "Vet"
        draft.appointmentAt = CalendarDay(iso: "2026-11-10")!.date()
        let record = try store.saveRecord(draft, pet: pet)
        var reminder = ReminderDraft(); reminder.title = "Vet reminder"; reminder.startDay = "2026-11-10"
        let linked = try store.saveReminder(reminder, pet: pet, record: record)
        draft.notes = "Unrelated edit"
        try store.saveRecord(draft, pet: pet, record: record)
        XCTAssertTrue(linked.isEnabled)
        let model = RecordEditorModel(record: record, category: .appointment)
        model.draft.appointmentAt = CalendarDay(iso: "2026-11-12")!.date()
        XCTAssertTrue(model.save(store: store, pet: pet))
        XCTAssertTrue(model.didPauseReminders)
        XCTAssertFalse(linked.isEnabled)
        XCTAssertTrue(NotificationPlan.build([linked.definition], now: .distantPast).isEmpty)
    }
    // "No silent data loss."
    func testFailedAppointmentMoveDoesNotPauseReminders() throws {
        var petDraft = PetDraft(); petDraft.name = "Milo"
        let pet = try store.savePet(petDraft, premium: false)
        var draft = RecordDraft(); draft.category = .appointment; draft.title = "Vet"
        let oldDate = draft.appointmentAt
        let record = try store.saveRecord(draft, pet: pet)
        var reminder = ReminderDraft(); reminder.title = "Vet reminder"
        let linked = try store.saveReminder(reminder, pet: pet, record: record)
        draft.appointmentAt = oldDate.addingTimeInterval(86400)
        store.saveOperation = { _ in throw CareError.persistence }
        XCTAssertThrowsError(try store.saveRecord(draft, pet: pet, record: record))
        XCTAssertTrue(linked.isEnabled)
        XCTAssertEqual(record.appointmentAt, oldDate)
    }
}

@MainActor final class CalendarTests: XCTestCase {
    // ADR 008: a treatment course repeats several times a day and stops after its last day.
    func testTreatmentCourseTimesAndEndDay() {
        let zone = TimeZone(secondsFromGMT: 0)!
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let item = ReminderDefinition(id: UUID(), title: "Antibiotic", petName: "Milo", startDay: "2026-03-01", hour: 20, minute: 0,
                                      recurrence: .daily, extraTimes: [ClockTime(hour: 8, minute: 0)], endDay: "2026-03-03")
        let all = (0..<8).map { ReminderCalendar.occurrence(item, index: $0, timeZone: zone) }
        let labels = all.compactMap { $0.map { CalendarDay($0, timeZone: zone).iso + " " + String(calendar.component(.hour, from: $0)) } }
        XCTAssertEqual(labels, ["2026-03-01 8", "2026-03-01 20", "2026-03-02 8", "2026-03-02 20", "2026-03-03 8", "2026-03-03 20"])
        XCTAssertNil(all[6]); XCTAssertNil(all[7])
        let morning = CalendarDay(iso: "2026-03-02")!.instant(hour: 9, minute: 0, timeZone: zone)!
        XCTAssertEqual(ReminderCalendar.next(item, after: morning, timeZone: zone), all[3])
        // Binary search across the end: the last dose, then nothing.
        XCTAssertEqual(ReminderCalendar.next(item, after: all[4]!, timeZone: zone), all[5])
        XCTAssertNil(ReminderCalendar.next(item, after: all[5]!, timeZone: zone))
        // A one-off with two times ends after its second time; an end day is ignored for one-offs.
        let once = ReminderDefinition(id: UUID(), title: "Drops", petName: "Milo", startDay: "2026-03-01", hour: 8, minute: 0,
                                      recurrence: .never, extraTimes: [ClockTime(hour: 18, minute: 30)], endDay: "2026-02-01")
        XCTAssertEqual(ReminderCalendar.next(once, after: all[0]!, timeZone: zone).map { calendar.component(.hour, from: $0) }, 18)
        XCTAssertNil(ReminderCalendar.occurrence(once, index: 2, timeZone: zone))
        // Monthly keeps both times on the clamped day; the interval applies to days, not to times.
        let monthly = ReminderDefinition(id: UUID(), title: "Tablet", petName: "Milo", startDay: "2024-01-31", hour: 9, minute: 0,
                                         recurrence: .monthly, interval: 2, extraTimes: [ClockTime(hour: 21, minute: 0)])
        XCTAssertEqual(CalendarDay(ReminderCalendar.occurrence(monthly, index: 3, timeZone: zone)!, timeZone: zone).iso, "2024-03-31")
        XCTAssertEqual(calendar.component(.hour, from: ReminderCalendar.occurrence(monthly, index: 3, timeZone: zone)!), 21)
    }
    // ADR 008: the widget lists the earliest pending items across pets, missed times included.
    func testUpcomingCareOrderingLimitAndExclusions() {
        let zone = TimeZone(secondsFromGMT: 0)!
        let now = CalendarDay(iso: "2026-03-02")!.instant(hour: 12, minute: 0, timeZone: zone)!
        // Started days ago and never marked done: only its first missed time is listed (review fix 2).
        let daily = ReminderDefinition(id: UUID(), title: "Pill", petName: "Milo", startDay: "2026-02-20", hour: 8, minute: 0,
                                       recurrence: .daily, extraTimes: [ClockTime(hour: 20, minute: 0)])
        var disabled = ReminderDefinition(id: UUID(), title: "Off", petName: "Milo", startDay: "2026-03-02", hour: 13, minute: 0, recurrence: .daily)
        disabled.isEnabled = false
        let finished = ReminderDefinition(id: UUID(), title: "Done", petName: "Luna", startDay: "2026-02-01", hour: 9, minute: 0,
                                          recurrence: .daily, completedThrough: now, endDay: "2026-02-03")
        let visit = UpcomingCare(date: now.addingTimeInterval(3600), petName: "Luna", title: "Vet")
        let past = UpcomingCare(date: now.addingTimeInterval(-3600), petName: "Luna", title: "Old visit")
        let items = UpcomingCare.next(reminders: [daily, disabled, finished], appointments: [visit, past], now: now, limit: 3, timeZone: zone)
        // The missed 20 Feb 08:00 stays first, once; then the visit and today's 20:00; the past appointment is gone.
        XCTAssertEqual(items.map(\.title), ["Pill", "Vet", "Pill"])
        XCTAssertEqual(items.map(\.date), items.map(\.date).sorted())
        XCTAssertEqual(items.filter { $0.date < now }.count, 1)
        XCTAssertEqual(CalendarDay(items[0].date, timeZone: zone).iso, "2026-02-20")
        XCTAssertEqual(UpcomingCare.next(reminders: [daily], appointments: [], now: now, limit: 0, timeZone: zone), [])
    }
    func testClockTimeListParsing() {
        XCTAssertEqual(ClockTime.list(""), [])
        XCTAssertEqual(ClockTime.list("08:00,20:30"), [ClockTime(hour: 8, minute: 0), ClockTime(hour: 20, minute: 30)])
        for invalid in ["8:00", "24:00", "08:60", "08:00,", "x", "08:00;09:00"] { XCTAssertNil(ClockTime.list(invalid), invalid) }
        XCTAssertEqual(ClockTime.text([ClockTime(hour: 7, minute: 5)]), "07:05")
        // Review fix 9: an oversized list is rejected before parsing.
        XCTAssertNil(ClockTime.list(Array(repeating: "08:00", count: 5).joined(separator: ",")))
        XCTAssertNil(ClockTime.list(String(repeating: "01:00,", count: 100_000) + "01:00"))
    }
    // "distinguish date-only values from exact timestamps."
    func testDateOnlyRoundTrip() {
        XCTAssertNotNil(CalendarDay(iso: "2024-02-29"))
        XCTAssertNil(CalendarDay(iso: "2025-02-29"))
        XCTAssertNil(CalendarDay(iso: "2026-04-31"))
        let value = CalendarDay(iso: "2026-11-03")!
        for name in ["Pacific/Kiritimati", "America/Los_Angeles", "Europe/Bucharest"] {
            let zone = TimeZone(identifier: name)!
            XCTAssertEqual(CalendarDay(value.date(timeZone: zone), timeZone: zone), value)
        }
    }
    // "Handle time zones, daylight saving changes, and calendar edge cases."
    func testMonthlyAndYearlyClamping() {
        let zone = TimeZone(secondsFromGMT: 0)!
        var item = ReminderDefinition(id: UUID(), title: "Care", petName: "Milo", startDay: "2024-01-31", hour: 9, minute: 0, recurrence: .monthly)
        XCTAssertEqual(CalendarDay(ReminderCalendar.occurrence(item, index: 1, timeZone: zone)!, timeZone: zone).iso, "2024-02-29")
        XCTAssertEqual(CalendarDay(ReminderCalendar.occurrence(item, index: 2, timeZone: zone)!, timeZone: zone).iso, "2024-03-31")
        item = ReminderDefinition(id: UUID(), title: "Care", petName: "Milo", startDay: "2024-02-29", hour: 9, minute: 0, recurrence: .yearly)
        XCTAssertEqual(CalendarDay(ReminderCalendar.occurrence(item, index: 1, timeZone: zone)!, timeZone: zone).iso, "2025-02-28")
        XCTAssertEqual(CalendarDay(ReminderCalendar.occurrence(item, index: 4, timeZone: zone)!, timeZone: zone).iso, "2028-02-29")
    }
    // "Handle time zones, daylight saving changes, and calendar edge cases."
    func testDailyPreservesWallClockAcrossDST() {
        let zone = TimeZone(identifier: "America/New_York")!
        let item = ReminderDefinition(id: UUID(), title: "Care", petName: "Milo", startDay: "2026-03-07", hour: 9, minute: 0, recurrence: .daily)
        let before = ReminderCalendar.occurrence(item, index: 0, timeZone: zone)!
        let after = ReminderCalendar.occurrence(item, index: 1, timeZone: zone)!
        XCTAssertEqual(after.timeIntervalSince(before), 23 * 3600)
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        XCTAssertEqual(calendar.component(.hour, from: after), 9)
    }
    // "Support recurring reminders where appropriate."
    func testNextSkipsDecades() {
        let zone = TimeZone(secondsFromGMT: 0)!
        let item = ReminderDefinition(id: UUID(), title: "Care", petName: "Milo", startDay: "2001-01-01", hour: 9, minute: 0, recurrence: .daily)
        let now = CalendarDay(iso: "2026-11-03")!.date(timeZone: zone)
        XCTAssertEqual(CalendarDay(ReminderCalendar.next(item, after: now, timeZone: zone)!, timeZone: zone).iso, "2026-11-04")
    }
}
