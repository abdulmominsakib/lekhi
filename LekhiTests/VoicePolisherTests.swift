//
//  VoicePolisherTests.swift
//  LekhiTests
//
//  AI clean-up of dictated text: what is sent and where, what is made of the
//  reply, and that nothing is sent to an address it shouldn't be.
//

import XCTest
@testable import Lekhi

final class VoicePolisherTests: XCTestCase {

    private func polisher(
        _ change: (inout VoicePolishSettings) -> Void = { _ in }, apiKey: String = "test-key"
    ) -> VoicePolisher {
        var settings = VoicePolishSettings()
        change(&settings)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return VoicePolisher(settings: settings, apiKey: apiKey, session: URLSession(configuration: configuration))
    }

    private func reply(_ text: String, finish: String = "stop") -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["role": "assistant", "content": text], "finish_reason": finish]],
        ])
    }

    override func tearDown() {
        StubProtocol.reset()
        super.tearDown()
    }

    // MARK: Request

    func testDefaultsToHaikuOnOpenRouterAndOff() {
        let settings = VoicePolishSettings()
        XCTAssertFalse(settings.isEnabled)
        XCTAssertEqual(settings.provider, .openRouter)
        XCTAssertEqual(settings.model, "anthropic/claude-haiku-5.5")
    }

    func testSendsTranscriptToOpenRouter() async throws {
        StubProtocol.answers = [(200, reply("আমি ভালো আছি।"))]
        let text = try await polisher().polish("ami bhalo achi", as: .bangla(bengaliDigits: false))
        XCTAssertEqual(text, "আমি ভালো আছি।")

        let (request, body) = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(body["model"] as? String, "anthropic/claude-haiku-5.5")
        XCTAssertEqual((body["reasoning"] as? [String: Any])?["effort"] as? String, "none")
        XCTAssertNil(body["temperature"], "Haiku 5.5 doesn't take one")
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        XCTAssertEqual(messages[1]["content"], "<transcript>\nami bhalo achi\n</transcript>")
    }

    func testRetriesWithoutReasoningWhenRefused() async throws {
        StubProtocol.answers = [(400, Data()), (200, reply("ok"))]
        let custom = polisher {
            $0.provider = .custom
            $0.customBaseURL = "https://api.example.com/v1/"
            $0.model = "small"
        }
        let text = try await custom.polish("ok", as: .banglish)
        XCTAssertEqual(text, "ok")
        XCTAssertEqual(StubProtocol.requests.map { $0.1["reasoning_effort"] as? String }, ["none", nil])
        XCTAssertEqual(StubProtocol.requests.last?.0.url?.absoluteString, "https://api.example.com/v1/chat/completions")
    }

    // MARK: Claude and OpenAI

    private func claudeReply(_ text: String, stop: String = "end_turn") -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": text]],
            "stop_reason": stop,
        ])
    }

    func testSendsTranscriptToClaude() async throws {
        StubProtocol.answers = [(200, claudeReply("আমি ভালো আছি।"))]
        let claude = polisher { $0.provider = .anthropic }
        XCTAssertEqual(claude.settings.model, "claude-haiku-5-5")
        let text = try await claude.polish("ami bhalo achi", as: .bangla(bengaliDigits: false))
        XCTAssertEqual(text, "আমি ভালো আছি।")

        let (request, body) = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2026-10-21")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(body["model"] as? String, "claude-haiku-5-5")
        XCTAssertEqual((body["thinking"] as? [String: Any])?["type"] as? String, "disabled")
        XCTAssertEqual((body["output_config"] as? [String: Any])?["effort"] as? String, "low")
        XCTAssertNotNil(body["system"] as? String)
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["user"])
        XCTAssertNil(body["temperature"])
    }

    /// Models that always think refuse to be told not to.
    func testClaudeRetriesWithThinkingOn() async throws {
        StubProtocol.answers = [(400, Data()), (200, claudeReply("ok"))]
        let text = try await polisher {
            $0.provider = .anthropic
            $0.model = "claude-opus-5-5"
        }.polish("ok", as: .banglish)
        XCTAssertEqual(text, "ok")
        XCTAssertEqual(StubProtocol.requests.map { $0.1["thinking"] == nil }, [false, true])
    }

    func testClaudeFailuresAreNamed() async {
        let cases: [(Int, Data, VoicePolishError)] = [
            (200, claudeReply("no", stop: "refusal"), .refused),
            (200, claudeReply("half", stop: "max_tokens"), .emptyReply),
            (529, Data(), .busy),
        ]
        for (code, data, expected) in cases {
            StubProtocol.answers = [(code, data)]
            await assertFails(polisher { $0.provider = .anthropic }, with: expected)
        }
    }

    func testClaudeModelListUsesDisplayNames() async throws {
        StubProtocol.answers = [(200, Data("""
        {"data":[{"type":"model","id":"claude-haiku-5-5","display_name":"Claude Haiku 5.5"}],"has_more":false}
        """.utf8))]
        let models = try await polisher { $0.provider = .anthropic }.models()
        XCTAssertEqual(models.map(\.name), ["Claude Haiku 5.5"])
        XCTAssertEqual(StubProtocol.requests.first?.0.url?.absoluteString, "https://api.anthropic.com/v1/models?limit=1000")
    }

    func testSendsTranscriptToOpenAI() async throws {
        StubProtocol.answers = [(200, reply("ok"))]
        let openAI = polisher { $0.provider = .openAI }
        _ = try await openAI.polish("ok", as: .banglish)
        let (request, body) = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(body["model"] as? String, "gpt-6-luna")
        XCTAssertEqual(body["reasoning_effort"] as? String, "none")
    }

    func testOpenAIModelListKeepsChatModels() async throws {
        StubProtocol.answers = [(200, Data("""
        {"object":"list","data":[{"id":"gpt-6-luna","object":"model"},{"id":"text-embedding-3-small","object":"model"},
        {"id":"gpt-6-realtime","object":"model"},{"id":"tts-1","object":"model"}]}
        """.utf8))]
        let models = try await polisher { $0.provider = .openAI }.models()
        XCTAssertEqual(models.map(\.id), ["gpt-6-luna"])
    }

    func testEveryProviderButCustomNeedsAKey() {
        for provider in VoicePolishProvider.allCases {
            var settings = VoicePolishSettings()
            settings.provider = provider
            settings.customBaseURL = "http://localhost:11434/v1"
            settings.model = "m"
            XCTAssertEqual(settings.isReady(apiKey: ""), provider == .custom, provider.rawValue)
            XCTAssertTrue(settings.isReady(apiKey: "k"), provider.rawValue)
        }
    }

    // MARK: Failure

    func testFailuresAreNamed() async {
        let cases: [(Int, Data, VoicePolishError)] = [
            (401, Data(), .badKey), (402, Data(), .noCredit), (404, Data(), .unknownModel),
            (429, Data(), .busy), (503, Data(), .server(503)),
            (200, Data("nonsense".utf8), .emptyReply),
            (200, reply("  "), .emptyReply),
            (200, reply("half a sent", finish: "length"), .emptyReply),
        ]
        for (code, data, expected) in cases {
            StubProtocol.answers = [(code, data)]
            await assertFails(polisher(), with: expected)
        }
    }

    func testGivesUpAtTheTimeLimit() async {
        StubProtocol.hangs = true
        let start = Date()
        await assertFails(polisher { $0.timeout = 0.3 }, with: .timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testSendsNothingWithoutAKey() async {
        await assertFails(polisher(apiKey: " "), with: .notSetUp)
        XCTAssertTrue(StubProtocol.requests.isEmpty)
    }

    private func assertFails(_ polisher: VoicePolisher, with expected: VoicePolishError, line: UInt = #line) async {
        do {
            let text = try await polisher.polish("ami", as: .banglish)
            XCTFail("Got \(text), expected \(expected)", line: line)
        } catch {
            XCTAssertEqual(error as? VoicePolishError, expected, line: line)
        }
    }

    // MARK: Reply

    func testReplyIsUnwrapped() {
        XCTAssertEqual(VoicePolisher.cleaned("<think>\nhmm\n</think>\n\nআমি"), "আমি")
        XCTAssertEqual(VoicePolisher.cleaned("<transcript>\nআমি\n</transcript>"), "আমি")
        XCTAssertNil(VoicePolisher.cleaned("<think>never finished"))
    }

    func testModelListSkipsWhatCannotBeUsed() async throws {
        StubProtocol.answers = [(200, Data("""
        {"data":[
          {"id":"b/text","name":"B","pricing":{"prompt":"0.0000001","completion":"0.0000005"},"architecture":{"output_modalities":["text"]}},
          {"id":"b/text:batch","name":"B batch"},
          {"id":"c/image","name":"C","architecture":{"output_modalities":["image"]}},
          {"id":"a-local"}
        ]}
        """.utf8))]
        let models = try await polisher().models()
        XCTAssertEqual(models.map(\.id), ["a-local", "b/text"])
        XCTAssertEqual(models.last?.price, "$0.10 in · $0.50 out")
    }

    // MARK: Prompts

    func testInstructionsAreAddedOnTopOfThePrompt() {
        var settings = VoicePolishSettings()
        XCTAssertEqual(settings.instructions, VoicePolishPrompt.cleanUp.text)
        settings.extraInstructions = "Use আপনি."
        XCTAssertTrue(settings.instructions.hasPrefix(VoicePolishPrompt.cleanUp.text))
        XCTAssertTrue(settings.instructions.hasSuffix("Use আপনি."))
    }

    func testBuiltInPromptCanBeEditedAndReset() {
        var settings = VoicePolishSettings()
        var edited = VoicePolishPrompt.cleanUp
        edited.text = "Mine."
        settings.save(edited)
        XCTAssertEqual(settings.instructions, "Mine.")
        XCTAssertEqual(settings.prompts.count, VoicePolishPrompt.builtIn.count)
        settings.save(.cleanUp)
        XCTAssertTrue(settings.savedPrompts.isEmpty)
        XCTAssertEqual(settings.instructions, VoicePolishPrompt.cleanUp.text)
    }

    func testDeletedPromptFallsBackToCleanUp() {
        var settings = VoicePolishSettings()
        let own = VoicePolishPrompt(name: "Own", text: "Own text")
        settings.save(own)
        settings.selectedPromptID = own.id
        XCTAssertEqual(settings.selectedPrompt, own)
        settings.remove(promptID: own.id)
        XCTAssertEqual(settings.selectedPrompt, .cleanUp)
    }

    func testScriptFollowsTheLayout() {
        XCTAssertTrue(VoicePolisher.systemPrompt("P", .bangla(bengaliDigits: true)).contains("০-৯"))
        XCTAssertTrue(VoicePolisher.systemPrompt("P", .banglish).contains("Do not use Bengali script"))
    }

    // MARK: Settings

    func testBaseURL() {
        let good = [
            "https://api.example.com/v1": "https://api.example.com/v1",
            " https://api.example.com/v1/ ": "https://api.example.com/v1",
            "https://api.example.com/v1/chat/completions": "https://api.example.com/v1",
            "http://localhost:11434/v1": "http://localhost:11434/v1",
            "http://192.168.1.5:1234/v1": "http://192.168.1.5:1234/v1",
            "http://my-mac.local:1234/v1": "http://my-mac.local:1234/v1",
        ]
        for (typed, expected) in good {
            XCTAssertEqual(VoicePolishSettings.baseURL(from: typed)?.absoluteString, expected, typed)
        }
        for bad in ["", "api.example.com/v1", "http://api.example.com/v1", "http://10.evil.com/v1",
                    "http://172.40.0.1/v1", "ftp://localhost", "https://user:pw@example.com/v1"] {
            XCTAssertNil(VoicePolishSettings.baseURL(from: bad), bad)
        }
    }

    func testSettingsSurviveUnknownAndMissingFields() throws {
        let data = Data(#"{"isEnabled":true,"provider":"somethingNew","extraInstructions":"x"}"#.utf8)
        let settings = try JSONDecoder().decode(VoicePolishSettings.self, from: data)
        XCTAssertTrue(settings.isEnabled)
        XCTAssertEqual(settings.provider, .openRouter)
        XCTAssertEqual(settings.extraInstructions, "x")
        XCTAssertEqual(try JSONDecoder().decode(VoicePolishSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    /// Puts back whatever key was there, in case this runs on a used device.
    func testKeychainRoundTrip() {
        let before = VoicePolishKeychain.key(for: .custom)
        defer { VoicePolishKeychain.set(before, for: .custom) }
        XCTAssertTrue(VoicePolishKeychain.set("one", for: .custom))
        XCTAssertTrue(VoicePolishKeychain.set(" two\n", for: .custom))
        XCTAssertEqual(VoicePolishKeychain.key(for: .custom), "two")
        XCTAssertTrue(VoicePolishKeychain.set("", for: .custom))
        XCTAssertEqual(VoicePolishKeychain.key(for: .custom), "")
    }
}

/// Answers requests from a list instead of the network.
private final class StubProtocol: URLProtocol {
    static var answers: [(Int, Data)] = []
    static var requests: [(URLRequest, [String: Any])] = []
    static var hangs = false

    static func reset() {
        answers = []
        requests = []
        hangs = false
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests.append((request, Self.body(of: request)))
        guard !Self.hangs, !Self.answers.isEmpty, let url = request.url else { return }
        let (code, data) = Self.answers.removeFirst()
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> [String: Any] {
        guard let stream = request.httpBodyStream else { return [:] }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(contentsOf: buffer[..<count])
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
}
