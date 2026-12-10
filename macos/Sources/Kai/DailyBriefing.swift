@preconcurrency import EventKit
import Foundation
@preconcurrency import UserNotifications

struct BriefingItem: Identifiable, Sendable {
    let id: String
    let title: String
    let date: Date
    var allDay = false
    var timer = false

    func time(on day: Date) -> String {
        if allDay { return "All day" }
        if Calendar.current.isDate(date, inSameDayAs: day) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

struct DailyBriefing {
    let day: Date
    let meetings: [BriefingItem]?
    let tasks: [BriefingItem]?
    let alerts: [BriefingItem]

    var reply: String {
        let sections: [(String, [BriefingItem]?, String)] = [
            ("Meetings", meetings, "Allow Calendar access to include meetings."),
            ("Reminders and timers", alerts, ""),
            ("Tasks", tasks, "Allow Reminders access to include Apple Reminders tasks.")
        ]
        let blocks = sections.map { heading, items, unavailable in
            let lines: String
            if let items {
                lines = items.isEmpty ? "None today." : items.map { "• \($0.time(on: day)) — \($0.title)" }.joined(separator: "\n")
            } else {
                lines = unavailable
            }
            return "**\(heading)**\n\(lines)"
        }
        return "**\(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))**\n\n"
            + blocks.joined(separator: "\n\n")
    }
}

@MainActor
final class KaiAgenda {
    private let calendars = EKEventStore()
    private let alertPrefix = "kai.day."

    func reply(to command: DayCommand) async throws -> String {
        switch command {
        case .briefing:
            return await briefing().reply
        case .reminder, .timer:
            guard let alert = command.alert() else {
                switch command {
                case .reminder: return "Give me a reminder and a future time, like “Remind me to follow up tomorrow at 10 AM.”"
                default: return "Give me a duration, like “Set a 25-minute focus timer.”"
                }
            }
            let center = UNUserNotificationCenter.current()
            guard try await center.requestAuthorization(options: [.alert, .sound]),
                  await center.notificationSettings().alertSetting == .enabled else {
                return "Allow Kai notifications in System Settings → Notifications, then try again."
            }
            let delay = alert.date.timeIntervalSinceNow
            guard delay > 0 else { return "That time has passed. Choose a future time." }

            let content = UNMutableNotificationContent()
            content.title = alert.kind == .timer ? "Timer finished" : "Kai reminder"
            content.body = alert.title
            content.sound = .default
            content.userInfo = ["due": alert.date.timeIntervalSince1970, "kind": alert.kind.rawValue]
            let request = UNNotificationRequest(
                identifier: alertPrefix + UUID().uuidString, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
            )
            try await center.add(request)
            let when = alert.date.formatted(date: .abbreviated, time: .shortened)
            if alert.kind == .timer {
                let name = alert.title == "Timer" ? "your timer" : "your “\(alert.title)” timer"
                return "Started \(name). It ends at \(alert.date.formatted(.dateTime.hour().minute().second()))."
            }
            return "I’ll remind you to \(alert.title) on \(when)."
        }
    }

    func briefing() async -> DailyBriefing {
        let now = Date.now
        let calendar = Calendar.current
        let today = calendar.dateInterval(of: .day, for: now)
        let end = today?.end ?? now
        var meetings: [BriefingItem]?
        var tasks: [BriefingItem]?

        if let today {
            if await canReadEvents() {
                let predicate = calendars.predicateForEvents(withStart: today.start, end: today.end, calendars: nil)
                meetings = calendars.events(matching: predicate)
                    .filter { $0.status != .canceled && ($0.isAllDay || $0.endDate > now) }
                    .map {
                        BriefingItem(id: "\($0.eventIdentifier ?? "")-\($0.startDate.timeIntervalSince1970)",
                                     title: $0.title ?? "Untitled event", date: $0.startDate, allDay: $0.isAllDay)
                    }
                    .sorted { $0.date < $1.date }
            }
            if await canReadTasks() {
                let predicate = calendars.predicateForIncompleteReminders(
                    withDueDateStarting: nil, ending: end, calendars: nil
                )
                tasks = await withCheckedContinuation { continuation in
                    calendars.fetchReminders(matching: predicate) { reminders in
                        let items = (reminders ?? []).compactMap { reminder -> BriefingItem? in
                            guard let components = reminder.dueDateComponents, let date = components.date
                                    ?? calendar.date(from: components), date < end else { return nil }
                            return BriefingItem(id: reminder.calendarItemIdentifier, title: reminder.title ?? "Untitled task",
                                                date: date, allDay: components.hour == nil && calendar.isDate(date, inSameDayAs: now))
                        }
                        continuation.resume(returning: items.sorted { $0.date < $1.date })
                    }
                }
            }
        }

        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        let alerts = pending.compactMap { request -> BriefingItem? in
            guard request.identifier.hasPrefix(alertPrefix),
                  let due = request.content.userInfo["due"] as? Double else { return nil }
            let date = Date(timeIntervalSince1970: due)
            let timer = (request.content.userInfo["kind"] as? String) == DayAlertKind.timer.rawValue
            guard date > now, timer || date < end else { return nil }
            return BriefingItem(id: request.identifier, title: request.content.body, date: date, timer: timer)
        }
        .sorted { $0.date < $1.date }
        return DailyBriefing(day: now, meetings: meetings, tasks: tasks, alerts: alerts)
    }

    private func canReadEvents() async -> Bool {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { return true }
        return (try? await calendars.requestFullAccessToEvents()) == true
    }

    private func canReadTasks() async -> Bool {
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess { return true }
        return (try? await calendars.requestFullAccessToReminders()) == true
    }
}
