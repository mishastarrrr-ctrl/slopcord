import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct AIModel: Identifiable, Hashable, Sendable {
    public let id: String
    public let label: String
    public static let all = [
        AIModel(id: "gemma3:1b", label: "Light: Gemma 1B (815 MB)"),
        AIModel(id: "gemma3:270m", label: "Featherweight: Gemma 270M (292 MB, much dumber)"),
    ]
}

public struct OllamaError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Talks to Ollama, which runs the AI on this computer.
public struct Ollama: Sendable {
    public let base: URL
    public init(base: URL = URL(string: "http://127.0.0.1:11434")!) { self.base = base }

    private struct Tags: Decodable {
        struct Model: Decodable { let name: String }
        let models: [Model]
    }
    private struct ChatRequest: Encodable {
        struct Options: Encodable {
            let num_ctx = 2048
            let num_predict = 80
            let temperature = 0.8
        }
        let model: String
        let messages: [AIMessage]
        let stream = false
        let options = Options()
    }
    private struct ChatResponse: Decodable { let message: AIMessage }
    private struct Failure: Decodable { let error: String }
    private struct Unload: Encodable {
        let model: String
        let keep_alive = 0
    }
    private struct Pull: Encodable { let model: String }
    private struct PullLine: Decodable {
        let error: String?
        let total: Double?
        let completed: Double?
    }

    private func request(_ path: String, body: (some Encodable)?) throws -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.timeoutInterval = 120
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func load(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let reason = try? JSONDecoder().decode(Failure.self, from: data).error
            throw OllamaError(reason ?? "Ollama gave an unexpected answer.")
        }
        return data
    }

    public func installedModels() async throws -> [String] {
        let data = try await load(request("api/tags", body: nil as String?))
        return try JSONDecoder().decode(Tags.self, from: data).models.map(\.name)
    }

    public func reply(model: String, messages: [AIMessage]) async throws -> String {
        let body = ChatRequest(model: model, messages: messages)
        let data = try await load(request("api/chat", body: body))
        return Prompt.clean(try JSONDecoder().decode(ChatResponse.self, from: data).message.content)
    }

    /// Frees the memory the model is using.
    public func unload(model: String) async throws {
        _ = try await load(request("api/generate", body: Unload(model: model)))
    }

    public func pullRequest(model: String) throws -> URLRequest {
        var request = try request("api/pull", body: Pull(model: model))
        request.timeoutInterval = 3600
        return request
    }

    /// Reads one line of download progress: a 0...1 fraction, or nil if the line has none.
    public static func pullProgress(line: String) throws -> Double? {
        let line = try JSONDecoder().decode(PullLine.self, from: Data(line.utf8))
        if let error = line.error { throw OllamaError(error) }
        guard let total = line.total, total > 0 else { return nil }
        return (line.completed ?? 0) / total
    }
}
