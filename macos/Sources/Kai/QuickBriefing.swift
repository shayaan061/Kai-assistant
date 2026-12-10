import SwiftUI

struct QuickBriefing: View {
    let agenda: KaiAgenda
    @State private var briefing: DailyBriefing?
    @State private var refresh = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text((briefing?.day ?? .now).formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(.callout.weight(.semibold))
                Spacer()
                Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh daily briefing")
                    .accessibilityLabel("Refresh daily briefing")
            }
            .buttonStyle(.plain)

            if let briefing {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        section("Meetings", briefing.meetings, day: briefing.day,
                                unavailable: "Allow Calendar access to see your meetings.")
                        Divider()
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            section("Reminders and timers", briefing.alerts.filter { $0.date > context.date },
                                    day: briefing.day, unavailable: "")
                        }
                        Divider()
                        section("Tasks", briefing.tasks, day: briefing.day,
                                unavailable: "Allow Reminders access to see your Apple Reminders tasks.")
                    }
                }
            } else {
                ProgressView("Loading your briefing…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: refresh) {
            let updated = await agenda.briefing()
            if !Task.isCancelled { briefing = updated }
        }
    }

    private func section(_ title: String, _ items: [BriefingItem]?, day: Date, unavailable: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if let items, !items.isEmpty {
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.title)
                        Spacer(minLength: 8)
                        Group {
                            if item.timer {
                                Text(item.date, style: .timer).monospacedDigit()
                            } else {
                                Text(item.time(on: day))
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
            } else {
                Text(items == nil ? unavailable : "None today.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
