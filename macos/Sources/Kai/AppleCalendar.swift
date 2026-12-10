@preconcurrency import EventKit
import SwiftUI

struct AppleCalendarDraft: Identifiable {
    let id = UUID()
    var title: String
    var start: Date
    var end: Date

    private static let command = #"^(?:please\s+)?(?:(?:can|could|would) you (?:please )?)?(schedule|shedule|add|create|book|set up)\s+"#
    private static let calendarDestination = #"\s+(?:on|in)\s+(?:(?:my|the)\s+)?(?:(?:apple|mac(?:book)?|laptop|computer)(?:['’]?s)?\s+)?calend[ae]r[.!?]*$"#

    static func isRequested(by input: String) -> Bool {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        guard text.range(of: #"\bgoogle\s+calend[ae]r\b"#, options: options) == nil else { return false }
        if text.range(of: #"^(?:on|in) my (?:apple|mac(?:book)?|laptop|computer)(?:['’]?s)?\s+calend[ae]r[.!?]*$"#,
                      options: options) != nil {
            return true
        }
        guard let verb = text.range(of: command, options: options) else { return false }
        let action = text[verb].lowercased()
        return action.contains("schedule") || action.contains("shedule")
            || text.range(of: #"\b(?:event|meeting|appointment|calend[ae]r)\b"#, options: options) != nil
    }

    init(request input: String, now: Date = .now) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let commandRange = text.range(of: Self.command, options: options)
        let details = commandRange.map { String(text[$0.upperBound...]) } ?? ""
        let clean = details.replacingOccurrences(of: Self.calendarDestination, with: "", options: options)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
        let match = detector?.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean))
        start = match?.date ?? Calendar.current.dateInterval(of: .hour, for: now)?.end ?? now
        let duration = match?.duration ?? 0
        end = start.addingTimeInterval(duration > 0 ? duration : 3600)

        let dateRange = match.flatMap { Range($0.range, in: clean) }
        let name = dateRange.map { String(clean[..<$0.lowerBound]) } ?? clean
        let trimmed = name
            .replacingOccurrences(of: #"^(?:an?|the)\s+"#, with: "", options: options)
            .replacingOccurrences(of: #"\s+(?:at|for|on)$"#, with: "", options: options)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
        title = ["event", "appointment", "meeting"].contains(trimmed.lowercased()) ? "" : trimmed
    }
}

struct AppleCalendarEditor: View {
    @State var draft: AppleCalendarDraft
    let onSaved: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var eventStore = EKEventStore()
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelTitle("New Calendar Event", subtitle: "Save to the default calendar in Apple Calendar.", symbol: "calendar.badge.plus")
            TextField("Event title", text: $draft.title)
                .textFieldStyle(.roundedBorder)
            DatePicker("Starts", selection: $draft.start)
                .onChange(of: draft.start) { previous, start in
                    draft.end = start.addingTimeInterval(draft.end.timeIntervalSince(previous))
                }
            DatePicker("Ends", selection: $draft.end)
            if draft.end <= draft.start {
                Text("Choose an end time after the start time.").foregroundStyle(.red)
            }
            PanelError(message: error)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(saving)
                Button("Save Event", action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(saving || draft.end <= draft.start || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 445)
        .interactiveDismissDisabled(saving)
    }

    private func save() {
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let start = draft.start
        let end = draft.end
        guard !saving, !title.isEmpty, end > start else { return }
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                guard try await eventStore.requestWriteOnlyAccessToEvents() else {
                    error = "Allow Kai to add events in System Settings under Privacy & Security → Calendars."
                    return
                }
                guard let calendar = eventStore.defaultCalendarForNewEvents else {
                    error = "Choose a default calendar in the Calendar app and try again."
                    return
                }
                let event = EKEvent(eventStore: eventStore)
                event.title = title
                event.startDate = start
                event.endDate = end
                event.calendar = calendar
                try eventStore.save(event, span: .thisEvent)
                onSaved(title)
                dismiss()
            } catch {
                self.error = "Apple Calendar couldn’t save the event. \(error.localizedDescription)"
            }
        }
    }
}
