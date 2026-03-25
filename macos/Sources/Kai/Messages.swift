import SwiftUI

enum MessageChannel: String, CaseIterable, Codable, Identifiable {
    case gmail, whatsapp

    var id: Self { self }
    var label: String {
        switch self {
        case .gmail: "Gmail"
        case .whatsapp: "WhatsApp"
        }
    }
}

struct OutboundDraft: Encodable {
    var action = "prepare"
    var channel: MessageChannel = .gmail
    var recipient = ""
    var subject = ""
    var body = ""

    static func parse(_ input: String) -> Self? {
        let pattern = #"^(?:please\s+)?(email|send\s+(?:an?\s+)?email\s+to|whatsapp|send\s+(?:an?\s+)?whatsapp\s+(?:message\s+)?to|send\s+(?:a\s+)?message\s+to)\b\s*([\s\S]*)$"#
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let commandRange = Range(match.range(at: 1), in: text),
              let draftRange = Range(match.range(at: 2), in: text) else { return nil }

        let command = String(text[commandRange]).lowercased()
        let content = String(text[draftRange])
        var result = Self(channel: command.contains("email") ? .gmail : .whatsapp)
        if let delimiter = content.range(of: #"\s*(?::|\s+(?:saying|that says|with the message)\s+)\s*"#,
                                         options: [.regularExpression, .caseInsensitive]) {
            result.recipient = String(content[..<delimiter.lowerBound]).trimmingCharacters(in: .whitespaces)
            result.body = String(content[delimiter.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            result.recipient = content
        }
        return result
    }
}

struct MessagePreview: Decodable {
    struct Review: Decodable {
        let channel: MessageChannel
        let to: String
        let from: String?
        let subject: String?
        let body: String
    }
    let ticket: String
    let review: Review
}

struct NativeMessages: View {
    let store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State var draft: OutboundDraft
    @State private var preview: MessagePreview?
    @State private var error: String?
    @State private var sentTo: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Messages", systemImage: "paperplane")
                    .font(.title2.weight(.semibold))
                Spacer()
                Link("Connect messaging accounts", destination: KaiClient.origin.appending(queryItems: [
                    URLQueryItem(name: "integration", value: "messages")
                ]))
            }
            if let preview {
                review(preview)
            } else {
                compose
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            }
            if let sentTo {
                Label("Sent to \(sentTo).", systemImage: "checkmark.circle").foregroundStyle(.green)
            }
        }
        .padding(24)
        .frame(width: 535)
    }

    private var compose: some View {
        Form {
            Picker("Channel", selection: $draft.channel) {
                ForEach(MessageChannel.allCases) { channel in Text(channel.label).tag(channel) }
            }
            TextField(draft.channel == .gmail ? "Email address" : "International phone number", text: $draft.recipient)
            if draft.channel == .gmail { TextField("Subject", text: $draft.subject) }
            LabeledContent("Message") {
                TextEditor(text: $draft.body).frame(minHeight: 110)
                    .font(.body)
                    .accessibilityLabel("Message")
            }
        }
        .formStyle(.columns)
        .textFieldStyle(.roundedBorder)
        .disabled(working)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Spacer()
                Button("Done") { dismiss() }.disabled(working)
                Button("Review Message") {
                    let request = draft
                    run {
                        preview = try await store.reviewMessage(request)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(working || draft.recipient.isEmpty || draft.body.isEmpty
                          || (draft.channel == .gmail && draft.subject.isEmpty))
            }
        }
    }

    private func review(_ preview: MessagePreview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Review before sending").font(.headline)
            Text("To \(preview.review.to)").textSelection(.enabled)
            if let from = preview.review.from { Text("From \(from)").foregroundStyle(.secondary) }
            if let subject = preview.review.subject { Text(subject).fontWeight(.medium) }
            ScrollView {
                Text(preview.review.body).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 55, maxHeight: 150)
            HStack {
                Spacer()
                Button("Back") { self.preview = nil }.disabled(working)
                Button(working ? "Sending…" : "Send Now") {
                    run {
                        defer { self.preview = nil }
                        sentTo = try await store.sendMessage(preview.ticket)
                        draft = OutboundDraft(channel: preview.review.channel)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(working)
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        error = nil
        sentTo = nil
        Task {
            defer { working = false }
            do { try await operation() }
            catch { self.error = error.localizedDescription }
        }
    }
}
