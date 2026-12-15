import WidgetKit
import SwiftUI
import SwiftData

struct CareEntry: TimelineEntry {
    let date: Date
    let isPremium: Bool
    let items: [UpcomingCare]
    /// The store could not be read (for example before the first unlock after a restart).
    var unavailable = false
}

/// Reads the shared store read-only; the app reloads timelines after every change (AppServices.updateWidget).
struct Provider: TimelineProvider {
    static let maxItems = 3

    func placeholder(in context: Context) -> CareEntry {
        Self.previewEntry(now: .now)
    }

    static func previewEntry(now: Date) -> CareEntry {
        CareEntry(date: now, isPremium: true, items: [
            UpcomingCare(date: now.addingTimeInterval(3_600), petName: "Milo", title: L10n.text("Deworming")),
            UpcomingCare(date: now.addingTimeInterval(86_400), petName: "Luna", title: L10n.text("Vaccination")),
            UpcomingCare(date: now.addingTimeInterval(172_800), petName: "Milo", title: L10n.text("Dental cleaning"))
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (CareEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : load(now: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CareEntry>) -> Void) {
        let now = Date.now
        let current = load(now: now)
        // A new entry when each listed time passes, so it turns "Overdue"; then a fresh read.
        let later = current.items.map(\.date).filter { $0 > now }.map { CareEntry(date: $0, isPremium: current.isPremium, items: current.items) }
        // Retry soon when the store was not readable; otherwise a periodic fresh read.
        let refresh = Calendar.current.date(byAdding: current.unavailable ? .minute : .hour, value: current.unavailable ? 15 : 6, to: now) ?? now
        completion(Timeline(entries: [current] + later, policy: later.isEmpty ? .after(refresh) : .atEnd))
    }

    private func load(now: Date) -> CareEntry {
        let isPremium = SharedStore.defaults?.bool(forKey: SharedStore.premiumKey) ?? false
        guard isPremium else { return CareEntry(date: now, isPremium: false, items: []) }
        do {
            let context = ModelContext(try SharedStore.readOnlyContainer())
            let reminders = try context.fetch(FetchDescriptor<Reminder>()).map(\.definition)
            let appointments = try context.fetch(FetchDescriptor<CareRecord>()).compactMap { record -> UpcomingCare? in
                guard record.category == .appointment, let date = record.appointmentAt else { return nil }
                return UpcomingCare(date: date, petName: record.pet?.name ?? "", title: record.title)
            }
            return CareEntry(date: now, isPremium: true,
                             items: UpcomingCare.next(reminders: reminders, appointments: appointments, now: now, limit: Self.maxItems))
        } catch {
            // No store yet (app never opened) or protected until first unlock: say so, retry later.
            return CareEntry(date: now, isPremium: true, items: [], unavailable: true)
        }
    }
}

struct PetCareWidgetEntryView: View {
    /// The app's teal (light/dark) from the widget's asset catalog.
    static let accent = Color("AccentColor")
    @Environment(\.widgetFamily) private var family
    let entry: CareEntry

    var body: some View {
        Group {
            if !entry.isPremium {
                message(L10n.text("Unlock the widget with Premium"), symbol: "lock")
            } else if entry.unavailable {
                message(L10n.text("Open PetCare to update this widget."), symbol: "arrow.clockwise")
            } else if entry.items.isEmpty {
                message(L10n.text("No upcoming care"), symbol: "checkmark.circle")
            } else {
                VStack(alignment: .leading, spacing: family == .systemSmall ? 6 : 4) {
                    Label(L10n.text("Next care"), systemImage: "pawprint").font(.caption.bold()).foregroundStyle(Self.accent)
                    ForEach(Array(entry.items.prefix(family == .systemSmall ? 1 : Provider.maxItems).enumerated()), id: \.offset) { _, item in
                        row(item)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Redacted when the device is locked (StandBy): pet and care names stay private.
                .privacySensitive()
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
        // SwiftUI formats dates with the environment locale (a format's own locale is overridden),
        // so the app's language choice is applied here for the whole widget.
        .environment(\.locale, SharedStore.locale)
    }

    private func row(_ item: UpcomingCare) -> some View {
        Group {
            if family == .systemSmall { smallRow(item) } else { mediumRow(item) }
        }
    }

    /// Medium shows three items: two lines each (title + time, then pet) so they fit under the header.
    private func mediumRow(_ item: UpcomingCare) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title).font(.subheadline.bold()).lineLimit(1)
                Spacer(minLength: 8)
                when(item)
            }
            Text(item.petName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func when(_ item: UpcomingCare) -> some View {
        Group {
            if item.date < entry.date {
                Text(L10n.text("Overdue")).font(.caption2.bold()).foregroundStyle(.orange)
            } else {
                Text(item.date, format: .dateTime.weekday(.abbreviated).hour().minute()).font(.caption2)
            }
        }
    }

    private func smallRow(_ item: UpcomingCare) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(item.petName).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(item.title).font(.headline).lineLimit(2)
            when(item)
        }
    }

    private func message(_ text: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Self.accent)
            Text(text).font(.caption).multilineTextAlignment(.center)
        }
    }
}

struct PetCareWidget: Widget {
    let kind = "PetCareWidget"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            PetCareWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(L10n.text("Next care"))
        .description(L10n.text("Upcoming reminders and appointments for your pets."))
        // Home Screen only: no Lock Screen (accessory) families, by product decision.
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#Preview(as: .systemMedium) {
    PetCareWidget()
} timeline: {
    Provider.previewEntry(now: .now)
    CareEntry(date: .now, isPremium: false, items: [])
}
