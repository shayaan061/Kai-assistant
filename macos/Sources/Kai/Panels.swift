import SwiftUI

struct MemoryPanel: View {
    let store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    @State private var nameDraft: String?

    var body: some View {
        let savedName = store.memory?.preferredName ?? ""
        let name = nameDraft ?? savedName
        VStack(alignment: .leading, spacing: 17) {
            PanelTitle("Memory", subtitle: "Save facts for later conversations.", symbol: "tray.full")
            Toggle("Use memory across chats", isOn: Binding(
                get: { store.memory?.enabled ?? false },
                set: { enabled in
                    Task { await store.changeMemory(Mutation(action: "toggle", enabled: enabled)) }
                }
            ))
            .disabled(store.memory == nil || store.saving)

            HStack {
                TextField("What should Kai call you?", text: Binding(
                    get: { nameDraft ?? store.memory?.preferredName ?? "" },
                    set: { nameDraft = String($0.prefix(80)) }
                ))
                .textFieldStyle(.roundedBorder)
                .onSubmit(saveName)
                Button("Save Name", action: saveName)
                    .disabled(store.memory == nil || store.saving || name.trimmingCharacters(in: .whitespacesAndNewlines) == savedName)
            }

            HStack {
                TextField("Something Kai should remember", text: $note)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
                Button("Save", action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.saving)
            }

            Toggle("Share my name and saved notes with cloud models", isOn: Binding(
                get: { store.memory?.shareWithCloud ?? false },
                set: { enabled in
                    Task { await store.changeMemory(Mutation(action: "share", enabled: enabled)) }
                }
            ))
            .disabled(store.memory?.enabled != true || store.saving)
            Text("Cloud models receive this chat. When sharing is on, they also receive your name and recent saved notes. Past-chat excerpts stay local.")
                .font(.callout)
                .foregroundStyle(.secondary)

            if let notes = store.memory?.notes, !notes.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(notes) { item in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(item.text).frame(maxWidth: .infinity, alignment: .leading)
                                Button("Forget") {
                                    Task { await store.changeMemory(Mutation(action: "delete", id: item.id)) }
                                }
                                .buttonStyle(.borderless)
                                .disabled(store.saving)
                            }
                            .padding(.vertical, 9)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 250)
            } else {
                Text("No saved notes")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 10)
            }

            PanelError(message: store.errorMessage)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
            }
        }
        .padding(24)
        .frame(width: 490)
    }

    private func saveName() {
        guard let memory = store.memory, !store.saving, let nameDraft else { return }
        let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != (memory.preferredName ?? "") else { return }
        Task {
            await store.changeMemory(Mutation(action: "name", text: name))
            if store.errorMessage == nil { self.nameDraft = nil }
        }
    }

    private func save() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !store.saving else { return }
        Task {
            await store.changeMemory(Mutation(action: "save", text: text))
            if store.errorMessage == nil { note = "" }
        }
    }
}

struct ConnectionsPanel: View {
    let store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var entry = ConnectionForm()
    @State private var removing: ModelConnection?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            PanelTitle("Model Connections", subtitle: "Add a model from another provider.", symbol: "switch.2")
            if !store.connections.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(store.connections) { connection in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(connection.label).font(.callout.weight(.medium))
                                    Text(connection.model).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Edit") { entry = ConnectionForm(connection) }
                                Button("Remove", role: .destructive) { removing = connection }
                            }
                            .padding(.vertical, 7)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 125)
            }

            Form {
                Picker("Provider", selection: $entry.provider) {
                    Text("OpenAI").tag("openai")
                    Text("Gemini").tag("gemini")
                    Text("Anthropic").tag("anthropic")
                    Text("OpenAI-compatible").tag("compatible")
                }
                if entry.provider == "compatible" {
                    TextField("API base URL", text: $entry.baseUrl, prompt: Text("https://example.com/v1"))
                }
                TextField("Model ID", text: $entry.model)
                TextField("Display name", text: $entry.label, prompt: Text("Optional"))
                SecureField(
                    "API key", text: $entry.apiKey,
                    prompt: Text(entry.id == nil ? "Provider API key" : "Leave blank to keep the saved key")
                )
            }
            .formStyle(.columns)
            .textFieldStyle(.roundedBorder)

            PanelError(message: store.errorMessage)
            HStack {
                if entry.id != nil {
                    Button("Cancel Edit") { entry = ConnectionForm() }
                }
                Spacer()
                Button("Done") { dismiss() }
                Button(entry.id == nil ? "Add Model" : "Save Changes") {
                    let form = entry
                    Task {
                        if await store.saveConnection(form) { entry = ConnectionForm() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.saving || entry.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 500)
        .confirmationDialog("Remove model connection?", isPresented: Binding(
            get: { removing != nil },
            set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible) {
            if let connection = removing {
                Button("Remove \(connection.label)", role: .destructive) {
                    Task { await store.removeConnection(connection.id) }
                }
            }
        }
    }
}

struct CallPanel: View {
    let store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var phone = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PanelTitle("Place a Call", subtitle: "Enter the phone number Kai should dial.", symbol: "phone")
            TextField("Phone number", text: $phone)
                .textFieldStyle(.roundedBorder)
            PanelError(message: store.errorMessage)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Call", systemImage: "phone") {
                    let number = phone
                    Task {
                        if await store.call(number) { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.saving || phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 400)
    }
}

struct PanelTitle: View {
    let title: String
    let subtitle: String
    let symbol: String
    @Environment(\.kaiPalette) private var palette

    init(_ title: String, subtitle: String, symbol: String) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
    }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .foregroundStyle(palette.accent)
                .font(.title2.weight(.medium))
                .frame(width: 43, height: 43)
                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.weight(.semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}


struct PanelError: View {
    let message: String?

    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.callout)
                .foregroundStyle(.red)
        }
    }
}
