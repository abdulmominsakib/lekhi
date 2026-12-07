//
//  VoicePolisher.swift
//  SharedKit
//
//  Sends a dictation's text to the language model the user set up and returns
//  it written out properly. Only that text is sent: no audio, nothing else in
//  the field, nothing typed on the keys.
//
//  This is the only code in Lekhi that uses the network.
//

import Foundation

public struct VoicePolishModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// US dollars per million tokens in and out, when the provider says.
    public let price: String?
}

public enum VoicePolishError: Error, Equatable {
    case notSetUp
    case badKey
    case noCredit
    case unknownModel
    case busy
    case timedOut
    case offline
    case emptyReply
    case server(Int)

    /// Short enough for the keyboard's bar.
    public var message: String {
        switch self {
        case .notSetUp: return "AI clean-up isn't set up"
        case .badKey: return "The API key was refused"
        case .noCredit: return "The AI account is out of credit"
        case .unknownModel: return "The AI model or address wasn't found"
        case .busy: return "The AI service is busy"
        case .timedOut: return "AI clean-up took too long"
        case .offline: return "Couldn't reach the AI service"
        case .emptyReply: return "The AI sent no usable text"
        case .server(let code): return "The AI service failed (\(code))"
        }
    }
}

public struct VoicePolisher: Sendable {

    /// What the text should come out as.
    public enum Script: Sendable {
        case bangla(bengaliDigits: Bool)
        case banglish
    }

    let settings: VoicePolishSettings
    let apiKey: String
    let session: URLSession

    public init(settings: VoicePolishSettings, apiKey: String, session: URLSession = VoicePolisher.privateSession) {
        self.settings = settings
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.session = session
    }

    /// The user's own settings, or `nil` while clean-up is off or not set up.
    public static func current() -> VoicePolisher? {
        let settings = VoicePolishStore.current()
        guard settings.isEnabled else { return nil }
        let apiKey = VoicePolishKeychain.key(for: settings.provider)
        guard settings.isReady(apiKey: apiKey) else { return nil }
        return VoicePolisher(settings: settings, apiKey: apiKey)
    }

    /// No cookies, cache or anything else on disk.
    public static let privateSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: SameHostRedirects(), delegateQueue: nil)
    }()

    // MARK: Polishing

    /// `transcript` — the Banglish the speech model wrote — cleaned up, within
    /// the user's time limit.
    public func polish(_ transcript: String, as script: Script) async throws -> String {
        guard let base = settings.baseURL, settings.isReady(apiKey: apiKey) else {
            throw VoicePolishError.notSetUp
        }
        let url = base.appending(path: "chat/completions")
        return try await withDeadline(settings.timeout) {
            do {
                return try await complete(url, transcript, script, skipReasoning: true)
            } catch VoicePolishError.server(400), VoicePolishError.server(422) {
                // Some endpoints and models refuse to be told not to reason.
                return try await complete(url, transcript, script, skipReasoning: false)
            }
        }
    }

    private func complete(_ url: URL, _ transcript: String, _ script: Script, skipReasoning: Bool) async throws -> String {
        var request = request(url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: body(transcript, script, skipReasoning: skipReasoning)
        )
        let reply = try JSONDecoder().decodeReply(Completion.self, from: try await send(request))
        guard let choice = reply.choices.first, choice.finishReason != "length",
              let text = Self.cleaned(choice.message.content ?? "") else {
            throw VoicePolishError.emptyReply
        }
        return text
    }

    func body(_ transcript: String, _ script: Script, skipReasoning: Bool) -> [String: Any] {
        var body: [String: Any] = [
            "model": settings.model,
            "stream": false,
            "messages": [
                ["role": "system", "content": Self.systemPrompt(settings.instructions, script)],
                ["role": "user", "content": "<transcript>\n\(transcript)\n</transcript>"],
            ],
        ]
        switch settings.provider {
        case .openRouter:
            // Without a cap OpenRouter holds credit for the model's longest
            // possible reply, and refuses accounts with only a little left.
            body["max_tokens"] = 4096
            if skipReasoning { body["reasoning"] = ["effort": "none", "exclude": true] as [String: Any] }
        case .custom:
            if skipReasoning { body["reasoning_effort"] = "none" }
        }
        return body
    }

    /// The user's prompt, then the one thing it can't know: which script the
    /// keyboard is set to.
    static func systemPrompt(_ instructions: String, _ script: Script) -> String {
        let output: String
        switch script {
        case .bangla(let bengaliDigits):
            output = "Write Bangla words in Bengali script (আমি ভালো আছি), ending sentences with । or ? as fits. "
                + "Write English words in Bengali script where Bangla speakers usually do (মোবাইল, রেজাল্ট); "
                + "keep brands and code as they are normally written. "
                + "Write digits as \(bengaliDigits ? "০-৯" : "0-9")."
        case .banglish:
            output = "Write Banglish: Bangla in everyday Latin letters, the way people chat (ami bhalo achi). "
                + "Keep English words in English. Do not use Bengali script."
        }
        return "\(instructions)\n\nScript, unless the instructions above ask for another:\n\(output)"
    }

    /// The reply without what some models wrap around it; `nil` if nothing is
    /// left.
    static func cleaned(_ reply: String) -> String? {
        var text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        // Some local servers put the model's reasoning in the reply.
        if text.hasPrefix("<think>") {
            guard let end = text.range(of: "</think>") else { return nil }
            text = String(text[end.upperBound...])
        }
        for tag in ["<transcript>", "</transcript>"] {
            text = text.replacingOccurrences(of: tag, with: "")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: Models

    /// The models the endpoint offers, for the picker.
    public func models() async throws -> [VoicePolishModel] {
        guard let base = settings.baseURL else { throw VoicePolishError.notSetUp }
        let data = try await withDeadline(20) { try await send(request(base.appending(path: "models"))) }
        let list = try JSONDecoder().decodeReply(ModelList.self, from: data)
        return list.data
            // Batch models answer hours later; others make pictures or sound.
            .filter { !$0.id.hasSuffix(":batch") && ($0.architecture?.outputs?.contains("text") ?? true) }
            .map { VoicePolishModel(id: $0.id, name: $0.name ?? $0.id, price: $0.pricing?.summary) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Requests

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw VoicePolishError.timedOut
            default: throw VoicePolishError.offline
            }
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: return data
        case 401, 403: throw VoicePolishError.badKey
        case 402: throw VoicePolishError.noCredit
        case 404: throw VoicePolishError.unknownModel
        case 429: throw VoicePolishError.busy
        default: throw VoicePolishError.server(code)
        }
    }

    /// Runs `work`, giving up after `seconds` in all, retries included.
    private func withDeadline<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw VoicePolishError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw VoicePolishError.timedOut }
            return first
        }
    }
}

/// Follows a redirect only within the host the user chose, so the key and the
/// text never go anywhere else.
private final class SameHostRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? {
        let from = task.originalRequest?.url, to = request.url
        return from?.host() == to?.host() && from?.scheme == to?.scheme ? request : nil
    }
}

// MARK: - Replies

private extension JSONDecoder {
    func decodeReply<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do { return try decode(type, from: data) } catch { throw VoicePolishError.emptyReply }
    }
}

private struct Completion: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message
        let finishReason: String?
        enum CodingKeys: String, CodingKey {
            case message
            case finishReason = "finish_reason"
        }
    }
    let choices: [Choice]
}

private struct ModelList: Decodable {
    struct Model: Decodable {
        struct Architecture: Decodable {
            let outputs: [String]?
            enum CodingKeys: String, CodingKey { case outputs = "output_modalities" }
        }
        struct Pricing: Decodable {
            let prompt: String?
            let completion: String?

            /// "$0.10 in · $0.50 out", per million tokens.
            var summary: String? {
                guard let input = prompt.flatMap(Double.init), let output = completion.flatMap(Double.init),
                      input >= 0, output >= 0 else { return nil }
                if input == 0, output == 0 { return "Free" }
                return String(format: "$%.2f in · $%.2f out", input * 1_000_000, output * 1_000_000)
            }
        }
        let id: String
        let name: String?
        let architecture: Architecture?
        let pricing: Pricing?

        enum CodingKeys: String, CodingKey { case id, name, architecture, pricing }

        // Other endpoints use these names for other things; only `id` counts.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            name = try? c.decode(String.self, forKey: .name)
            architecture = try? c.decode(Architecture.self, forKey: .architecture)
            pricing = try? c.decode(Pricing.self, forKey: .pricing)
        }
    }
    let data: [Model]
}
