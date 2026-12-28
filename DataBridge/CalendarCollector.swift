import Foundation
import EventKit

enum CalendarCollector {
    static func collect(days: Int) async -> [String: Any] {
        let store = EKEventStore()
        var result: [String: Any] = [:]

        let eventsGranted = (try? await store.requestFullAccessToEvents()) ?? false
        if eventsGranted {
            let now = Date()
            let start = Calendar.current.date(byAdding: .day, value: -days, to: now) ?? now
            let end = Calendar.current.date(byAdding: .day, value: 14, to: now) ?? now
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            let events = store.events(matching: predicate)
            var items: [[String: Any]] = []
            for event in events.prefix(400) {
                var item: [String: Any] = [
                    "title": event.title ?? "",
                    "start": ISODate.string(event.startDate),
                    "end": ISODate.string(event.endDate),
                    "allDay": event.isAllDay,
                    "calendar": event.calendar?.title ?? ""
                ]
                if let location = event.location, !location.isEmpty {
                    item["location"] = location
                }
                if let notes = event.notes, !notes.isEmpty {
                    item["notes"] = String(notes.prefix(300))
                }
                items.append(item)
            }
            result["eventCount"] = events.count
            result["returnedEvents"] = items.count
            result["events"] = items
        } else {
            result["eventsError"] = "日历未授权"
        }

        let remindersGranted = (try? await store.requestFullAccessToReminders()) ?? false
        if remindersGranted {
            let predicate = EKEventStore.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            let reminders: [EKReminder] = await withCheckedContinuation { (continuation: CheckedContinuation<[EKReminder], Never>) in
                let guardFlag = ResumeGuard()
                store.fetchReminders(matching: predicate) { list in
                    if guardFlag.claim() {
                        continuation.resume(returning: list ?? [])
                    }
                }
            }
            var items: [[String: Any]] = []
            for reminder in reminders.prefix(300) {
                var item: [String: Any] = [
                    "title": reminder.title ?? "",
                    "list": reminder.calendar?.title ?? ""
                ]
                if let notes = reminder.notes, !notes.isEmpty {
                    item["notes"] = String(notes.prefix(200))
                }
                if let components = reminder.dueDateComponents, let due = Calendar.current.date(from: components) {
                    item["due"] = ISODate.string(due)
                }
                items.append(item)
            }
            result["reminderCount"] = reminders.count
            result["returnedReminders"] = items.count
            result["reminders"] = items
        } else {
            result["remindersError"] = "提醒事项未授权"
        }

        return result
    }
}
