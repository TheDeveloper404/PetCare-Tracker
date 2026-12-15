import Foundation

/// One line of the widget: a pending reminder time or a future appointment.
nonisolated struct UpcomingCare: Equatable, Sendable {
    let date: Date
    let petName: String
    let title: String

    /// The earliest pending items across all pets, oldest first. Like the Today screen, a reminder shows
    /// its first missed time once (until marked as done); after it only future times follow, so an old
    /// missed reminder cannot push appointments or other pets out of the list.
    static func next(reminders: [ReminderDefinition], appointments: [UpcomingCare], now: Date, limit: Int,
                     timeZone: TimeZone = .current) -> [UpcomingCare] {
        guard limit > 0 else { return [] }
        var items = appointments.filter { $0.date >= now }
        for reminder in reminders {
            guard let due = ReminderCalendar.due(reminder, timeZone: timeZone) else { continue }
            items.append(UpcomingCare(date: due, petName: reminder.petName, title: reminder.title))
            var date = ReminderCalendar.next(reminder, after: max(due, now), timeZone: timeZone)
            var count = 1
            while let value = date, count < limit {
                items.append(UpcomingCare(date: value, petName: reminder.petName, title: reminder.title))
                date = ReminderCalendar.next(reminder, after: value, timeZone: timeZone); count += 1
            }
        }
        return Array(items.sorted { $0.date == $1.date ? $0.title < $1.title : $0.date < $1.date }.prefix(limit))
    }
}
