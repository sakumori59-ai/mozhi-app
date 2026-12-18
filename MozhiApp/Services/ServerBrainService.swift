import Foundation

/// Server brain (0.4.2): she can borrow a bigger model
/// over the network — the home PC's Ollama, or a rented
/// GPU serving an OpenAI-compatible endpoint (vLLM /
/// llama.cpp server). The prompt assembly is untouched:
/// ServerEngine sends the exact ChatML text PromptBuilder
/// built (raw completion), so fact card, core card,
/// examples, classification, structured think and every
/// guard behave identically on both brains. When the
/// server is unreachable the turn falls back to the
/// local model and the bubble says so — never silently.
enum BrainSource: String, CaseIterable, Codable {
    case local
    case server

    static let defaultsKey = "brain.source"

    static var current: BrainSource {
        BrainSource(rawValue: UserDefaults.standard
            .string(forKey: defaultsKey) ?? "") ?? .local
    }

    var label: String {
        switch self {
        case .local: return "本地 4B"
        case .server: return "服务器"
        }
    }
}

enum ServerAPIKind: String, CaseIterable, Codable {
    case ollama
    case openAI

    var label: String {
        switch self {
        case .ollama: return "Ollama"
        case .openAI: return "OpenAI 兼容"
        }
    }
}

/// One server endpoint configuration. The API key never
/// lives here — it stays in the Keychain under
/// `keychainAccount`.
struct ServerBrainConfig: Equatable {
    var kind: ServerAPIKind = .ollama
    var baseURL: String = ""
    var model: String = ""
    var keychainAccount: String = "server-brain-api-key"

    var apiKey: String? { KeychainStore.get(account: keychainAccount) }

    var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !model.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Normalized base: scheme added when missing,
    /// trailing slash and a pasted /v1 or /api suffix
    /// trimmed so endpoint joins never double up.
    var normalizedBase: String {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.hasSuffix("/v1") { base = String(base.dropLast(3)) }
        if base.hasSuffix("/api") { base = String(base.dropLast(4)) }
        while base.hasSuffix("/") { base.removeLast() }
        if !base.contains("://") { base = "http://" + base }
        return base
    }

    func endpoint(_ path: String) -> URL? {
        URL(string: normalizedBase + path)
    }
}

struct ServerTestResult {
    var reachable: Bool
    var latencyMs: Double?
    var modelPresent: Bool?
    var modelLoaded: Bool?
    var detail: String
}

enum ServerEngineError: LocalizedError {
    case notConfigured
    case unreachable(String)
    case httpStatus(Int, String)
    case badResponse(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "服务器还没填好（地址和模型名）。"
        case .unreachable(let detail):
            return "服务器连不上：\(detail)"
        case .httpStatus(let code, let body):
            return "服务器回了 \(code)：\(String(body.prefix(160)))"
        case .badResponse(let detail):
            return "服务器返回看不懂：\(detail)"
        }
    }
}

/// Settings-backed brain configuration + connection
/// test. The chat brain config persists in
/// UserDefaults (address/model/kind only); the key
/// goes to the Keychain.
@MainActor
final class ServerBrainService: ObservableObject {
    static let shared = ServerBrainService()

    @Published var source: BrainSource {
        didSet { UserDefaults.standard.set(source.rawValue,
                                           forKey: BrainSource.defaultsKey) }
    }
    @Published var config: ServerBrainConfig {
        didSet { saveConfig() }
    }
    @Published private(set) var lastTest: ServerTestResult?
    @Published private(set) var testing = false

    private init() {
        source = BrainSource.current
        let defaults = UserDefaults.standard
        config = ServerBrainConfig(
            kind: ServerAPIKind(rawValue: defaults
                .string(forKey: "brain.server.kind") ?? "") ?? .ollama,
            baseURL: defaults.string(forKey: "brain.server.baseURL") ?? "",
            model: defaults.string(forKey: "brain.server.model") ?? "")
    }

    private func saveConfig() {
        let defaults = UserDefaults.standard
        defaults.set(config.kind.rawValue, forKey: "brain.server.kind")
        defaults.set(config.baseURL, forKey: "brain.server.baseURL")
        defaults.set(config.model, forKey: "brain.server.model")
    }

    func setAPIKey(_ key: String) {
        KeychainStore.set(key.isEmpty ? nil : key,
                          account: config.keychainAccount)
    }

    var hasAPIKey: Bool { config.apiKey != nil }

    /// The engine ChatStore should use for a turn:
    /// server when selected and configured, else nil
    /// (local path). Configuration alone never
    /// switches the brain — the source picker does.
    var serverEngineIfSelected: ServerEngine? {
        guard source == .server, config.isConfigured else { return nil }
        return ServerEngine(config: config)
    }

    func testConnection() async {
        testing = true
        defer { testing = false }
        lastTest = await Self.test(config: config)
    }

    /// One-shot connectivity + model check, shared by
    /// Settings and the server management page.
    static func test(config: ServerBrainConfig) async -> ServerTestResult {
        guard config.isConfigured else {
            return ServerTestResult(reachable: false, latencyMs: nil,
                                    modelPresent: nil, modelLoaded: nil,
                                    detail: "地址和模型名还没填。")
        }
        let started = Date()
        do {
            switch config.kind {
            case .ollama:
                let tags = try await getJSON(config: config, path: "/api/tags")
                let latency = Date().timeIntervalSince(started) * 1000
                let names = (tags["models"] as? [[String: Any]] ?? [])
                    .compactMap { $0["name"] as? String }
                let present = names.contains {
                    $0 == config.model || $0.hasPrefix(config.model + ":")
                        || config.model.hasPrefix($0)
                }
                var loaded: Bool? = nil
                if let ps = try? await getJSON(config: config, path: "/api/ps") {
                    let running = (ps["models"] as? [[String: Any]] ?? [])
                        .compactMap { $0["name"] as? String }
                    loaded = running.contains {
                        $0 == config.model || $0.hasPrefix(config.model + ":")
                    }
                }
                return ServerTestResult(
                    reachable: true, latencyMs: latency,
                    modelPresent: present, modelLoaded: loaded,
                    detail: present
                        ? "通了，模型在（共 \(names.count) 个模型）。"
                        : "通了，但没找到模型「\(config.model)」（服务器上有：\(names.prefix(4).joined(separator: "、"))）。")
            case .openAI:
                let models = try await getJSON(config: config, path: "/v1/models")
                let latency = Date().timeIntervalSince(started) * 1000
                let ids = (models["data"] as? [[String: Any]] ?? [])
                    .compactMap { $0["id"] as? String }
                let present = ids.contains(config.model)
                return ServerTestResult(
                    reachable: true, latencyMs: latency,
                    modelPresent: present, modelLoaded: present,
                    detail: present
                        ? "通了，模型在。"
                        : "通了，但模型列表里没有「\(config.model)」（有：\(ids.prefix(4).joined(separator: "、"))）。")
            }
        } catch let error as ServerEngineError {
            return ServerTestResult(reachable: false, latencyMs: nil,
                                    modelPresent: nil, modelLoaded: nil,
                                    detail: error.errorDescription ?? "连不上。")
        } catch {
            return ServerTestResult(reachable: false, latencyMs: nil,
                                    modelPresent: nil, modelLoaded: nil,
                                    detail: "连不上：\(error.localizedDescription)")
        }
    }

    static func getJSON(config: ServerBrainConfig,
                        path: String) async throws -> [String: Any] {
        guard let url = config.endpoint(path) else {
            throw ServerEngineError.unreachable("地址不对：\(config.baseURL)")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        if let key = config.apiKey, !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ServerEngineError.unreachable(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw ServerEngineError.httpStatus(
                http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else {
            throw ServerEngineError.badResponse("不是 JSON")
        }
        return dict
    }
}
