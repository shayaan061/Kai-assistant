import CryptoKit
import Foundation

struct ChatMessage: Decodable, Equatable {
    enum Role: String, Decodable { case user, assistant }
    let role: Role
    let content: String
}

struct Conversation: Decodable, Identifiable {
    let conversationId: Int
    let title: String
    var messages: [ChatMessage]
    var id: Int { conversationId }
}

struct ChatReply: Decodable {
    let conversationId: Int
    let title: String
    let reply: String
    let preferredName: String?
}

struct CalendarPage: Decodable {
    struct Event: Decodable {
        struct Start: Decodable {
            let dateTime: String?
            let date: String?
        }

        let summary: String?
        let start: Start?

        var description: String {
            let title = summary ?? "Untitled event"
            if let dateTime = start?.dateTime, let startDate = try? Date(dateTime, strategy: .iso8601) {
                return "\(title) · \(startDate.formatted(date: .abbreviated, time: .shortened))"
            }
            if let date = start?.date { return "\(title) · \(date) · All day" }
            return title
        }
    }

    let items: [Event]?
}

struct ModelOption: Decodable, Identifiable {
    let id: String
    let label: String
    let local: Bool
    let available: Bool
}

struct ModelOptions: Decodable {
    let options: [ModelOption]
    let `default`: String
    let localError: String
}

struct Memory: Decodable {
    struct Note: Decodable, Identifiable {
        let id: Int
        let text: String
    }
    var enabled: Bool
    var preferredName: String?
    var shareWithCloud: Bool?
    var notes: [Note]
}

struct ModelConnection: Decodable, Identifiable {
    let id: Int
    let provider: String
    let label: String
    let model: String
    let baseUrl: String
    let hasKey: Bool
}

struct ConnectionForm: Encodable {
    var action = "save"
    var id: Int?
    var provider = "openai"
    var label = ""
    var model = ""
    var baseUrl = ""
    var apiKey = ""

    init() {}

    init(_ connection: ModelConnection) {
        id = connection.id
        provider = connection.provider
        label = connection.label
        model = connection.model
        baseUrl = connection.baseUrl
    }
}

struct Mutation: Encodable {
    let action: String
    var id: Int? = nil
    var text: String? = nil
    var enabled: Bool? = nil
}

struct DesktopSignIn {
    let id: String
    let verifier: String

    var code: String { String(id.prefix(6)).uppercased() }
    var webURL: URL {
        var components = URLComponents(url: KaiClient.origin.appending(path: "auth/desktop"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "request", value: id)]
        return components.url!
    }
}

struct CallResult: Decodable { let phone: String }

enum KaiError: LocalizedError {
    case unreachable
    case signInFailed
    case requestFailed(Int, String?)

    var errorDescription: String? {
        switch self {
        case .unreachable:
            "Kai’s local server is unavailable. Start the web and Django services, then try again."
        case .signInFailed:
            "Couldn’t unlock Kai. Check your local passphrase."
        case .requestFailed(let status, let message):
            message ?? "Kai couldn’t complete the request (\(status))."
        }
    }

    var isExpired: Bool {
        if case .requestFailed(401, _) = self { return true }
        return false
    }
}

actor KaiClient {
    static let origin = URL(string: "http://localhost:3000")!

    private struct CSRF: Decodable { let csrfToken: String }
    private struct Account: Decodable {
        struct User: Decodable { let id: String? }
        let user: User?
    }
    private struct ConnectionList: Decodable { let connections: [ModelConnection] }
    private struct Problem: Decodable { let error: String? }
    private struct Prompt: Encodable {
        let message: String
        let model: String
        let conversationId: Int?
    }
    private struct Phone: Encodable { let phone: String }
    private struct MessageSend: Encodable { let action = "send"; let ticket: String }
    private struct MessageSent: Decodable { let to: String }
    private struct DesktopAttempt: Decodable { let id: String }
    private struct DesktopExchange: Decodable { let token: String? }
    private struct DesktopAction: Encodable {
        let action: String
        var challenge: String? = nil
        var id: String? = nil
        var verifier: String? = nil
    }

    private let session: URLSession
    private var browserToken: String?

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 130
        configuration.httpShouldSetCookies = true
        session = URLSession(configuration: configuration)
    }

    func signIn(_ passphrase: String) async throws {
        let token: CSRF = try await request("auth/csrf")
        do {
            let _: [String: String] = try await form(
                "auth/callback/local",
                fields: [("csrfToken", token.csrfToken), ("password", passphrase),
                         ("callbackUrl", Self.origin.absoluteString), ("json", "true")]
            )
        } catch let error as KaiError {
            if error.isExpired { throw KaiError.signInFailed }
            throw error
        }
        let account: Account = try await request("auth/session")
        guard account.user?.id != nil else { throw KaiError.signInFailed }
    }

    func beginGoogleSignIn() async throws -> DesktopSignIn {
        let verifier = (UUID().uuidString + UUID().uuidString)
            .replacingOccurrences(of: "-", with: "").lowercased()
        let challenge = SHA256.hash(data: Data(verifier.utf8)).map { String(format: "%02x", $0) }.joined()
        let attempt: DesktopAttempt = try await post("auth/desktop", DesktopAction(action: "begin", challenge: challenge))
        return DesktopSignIn(id: attempt.id, verifier: verifier)
    }

    func finishGoogleSignIn(_ attempt: DesktopSignIn) async throws -> Bool {
        let exchange: DesktopExchange = try await post(
            "auth/desktop",
            DesktopAction(action: "exchange", id: attempt.id, verifier: attempt.verifier)
        )
        guard let token = exchange.token else { return false }
        browserToken = token
        return true
    }

    func signOut() async throws {
        if browserToken != nil {
            browserToken = nil
            return
        }
        let token: CSRF = try await request("auth/csrf")
        let _: [String: String] = try await form(
            "auth/signout", fields: [("csrfToken", token.csrfToken),
                                    ("callbackUrl", Self.origin.absoluteString), ("json", "true")]
        )
    }

    func history() async throws -> [Conversation] { try await request("kai/history") }
    func models() async throws -> ModelOptions { try await request("kai/providers") }
    func memory() async throws -> Memory { try await request("kai/memory") }
    func calendar() async throws -> CalendarPage { try await request("calendar/list") }
    func connections() async throws -> [ModelConnection] {
        let result: ConnectionList = try await request("kai/connections")
        return result.connections
    }

    func chat(_ text: String, model: String, conversationID: Int?) async throws -> ChatReply {
        try await post("kai/chat", Prompt(message: text, model: model, conversationId: conversationID))
    }

    func reviewMessage(_ draft: OutboundDraft) async throws -> MessagePreview {
        try await post("messages/send", draft)
    }

    func sendMessage(_ ticket: String) async throws -> String {
        let result: MessageSent = try await post("messages/send", MessageSend(ticket: ticket))
        return result.to
    }

    func call(_ number: String) async throws -> CallResult {
        try await post("kai/start-call", Phone(phone: number))
    }

    func updateMemory(_ change: Mutation) async throws -> Memory {
        try await post("kai/memory", change)
    }

    func saveConnection(_ change: ConnectionForm) async throws -> [ModelConnection] {
        let result: ConnectionList = try await post("kai/connections", change)
        return result.connections
    }

    func removeConnection(_ id: Int) async throws -> [ModelConnection] {
        let result: ConnectionList = try await post("kai/connections", Mutation(action: "delete", id: id))
        return result.connections
    }

    private func form<T: Decodable>(_ path: String, fields: [(String, String)]) async throws -> T {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = fields.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
        return try await request(path, body: Data(encoded.utf8), type: "application/x-www-form-urlencoded")
    }

    private func post<T: Decodable>(_ path: String, _ payload: some Encodable) async throws -> T {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        // Model connections use the browser API's camelCase field names.
        if path == "kai/connections" {
            encoder.keyEncodingStrategy = .useDefaultKeys
        }
        return try await request(path, body: encoder.encode(payload), type: "application/json")
    }

    private func request<T: Decodable>(
        _ path: String, body: Data? = nil, type: String? = nil
    ) async throws -> T {
        var request = URLRequest(url: Self.origin.appending(path: "api/\(path)"))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let browserToken {
            request.setValue("Bearer \(browserToken)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(type, forHTTPHeaderField: "Content-Type")
            request.setValue(Self.origin.absoluteString, forHTTPHeaderField: "Origin")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is URLError {
            throw KaiError.unreachable
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let response = response as? HTTPURLResponse else { throw KaiError.unreachable }
        guard (200..<300).contains(response.statusCode) else {
            throw KaiError.requestFailed(response.statusCode, try? decoder.decode(Problem.self, from: data).error)
        }
        return try decoder.decode(T.self, from: data)
    }
}
