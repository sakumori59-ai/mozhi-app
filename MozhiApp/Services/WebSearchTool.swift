import Foundation

/// One web search hit she can cite (title + link + snippet).
struct SearchResult: Identifiable, Equatable {
var id: String { url}
let title: String
let url: String
let snippet: String
}

/// The web-lookup boundary the engine calls: search the public
/// web and get back citable results; tapping a result opens it
/// in the 小电脑 browser. Offline is reported honestly, never
/// faked with made-up results.
protocol SearchTooling: AnyObject {
func search(query: String) async -> [SearchResult]
/// Last failure in her words (nil when the last search ran).
var lastSearchError: String? { get}
}

enum SearchError: LocalizedError {
case offline
case http(Int)
case parseFailed
var errorDescription: String? {
switch self {
case.offline: return "现在没网，查不了。联网了我再帮你查。"
case.http(let code): return "查证的站回了 \(code)，这次没查成。"
case.parseFailed: return "查到了页面但没解析出结果，换个说法再试试。"
}
}
}

/// DuckDuckGo HTML endpoint (html.duckduckgo.com) fetched with
/// URLSession — no API key, no login, results parse from the
/// plain HTML. Chosen over Bing because the HTML endpoint is
/// stable, keyless, and its result markup (result__a /
/// result__snippet) is simple to parse reliably.
@MainActor
final class WebSearchTool: ObservableObject, SearchTooling {
static let shared = WebSearchTool()

@Published private(set) var results: [SearchResult] = []
@Published private(set) var isSearching = false
@Published private(set) var lastSearchError: String?
@Published private(set) var lastQuery = ""

private init() {}

func search(query: String) async -> [SearchResult] {
let trimmed = query.trimmingCharacters(in:.whitespacesAndNewlines)
guard !trimmed.isEmpty else { return []}
isSearching = true
lastQuery = trimmed
defer { isSearching = false}
do {
let fetched = try await Self.fetchResults(query: trimmed)
results = fetched
lastSearchError = nil
return fetched
} catch let error as SearchError {
lastSearchError = error.errorDescription
results = []
return []
} catch {
lastSearchError = SearchError.offline.errorDescription
results = []
return []
}
}

/// Citations block for chat: numbered title + snippet + link,
/// so her answer carries its sources.
static func citationText(query: String, results: [SearchResult]) -> String {
guard !results.isEmpty else {
return "「\(query)」没查到结果。"
}
var lines = ["查了「\(query)」，来源在这儿："]
for (index, result) in results.prefix(5).enumerated() {
lines.append("\(result.title)")
if !result.snippet.isEmpty {
lines.append(result.snippet)
}
lines.append(result.url)
}
return lines.joined(separator: "\n")
}

/// Parses ```search:关键词``` blocks from her reply.
static func extractSearchBlocks(from text: String)
-> (cleaned: String, queries: [String]) {
var queries: [String] = []
var cleaned = text
let pattern = #"```search:([^\n`]+)\n?```"#
guard let regex = try? NSRegularExpression(pattern: pattern) else { return (text, [])}
let nsText = text as NSString
let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
for match in matches.reversed() {
let query = nsText.substring(with: match.range(at: 1))
.trimmingCharacters(in:.whitespaces)
if !query.isEmpty { queries.insert(query, at: 0)}
cleaned = (cleaned as NSString).replacingCharacters(in: match.range, with: "")
}
return (cleaned.trimmingCharacters(in:.whitespacesAndNewlines), queries)
}

// MARK: - Fetch + parse

private static func fetchResults(query: String) async throws -> [SearchResult] {
var components = URLComponents(string: "https://html.duckduckgo.com/html/")!
components.queryItems = [URLQueryItem(name: "q", value: query)]
guard let url = components.url else { throw SearchError.parseFailed}
var request = URLRequest(url: url, timeoutInterval: 20)
request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
forHTTPHeaderField: "User-Agent")
request.setValue("zh-CN,zh;q=0.9,en;q=0.6", forHTTPHeaderField: "Accept-Language")

let data: Data
let response: URLResponse
do {
(data, response) = try await URLSession.shared.data(for: request)
} catch {
throw SearchError.offline
}
if let http = response as? HTTPURLResponse, http.statusCode != 200 {
throw SearchError.http(http.statusCode)
}
guard let html = String(data: data, encoding:.utf8) else {
throw SearchError.parseFailed
}
let parsed = parse(html: html)
if parsed.isEmpty { throw SearchError.parseFailed}
return parsed
}

/// Parses DuckDuckGo HTML results: anchors with class
/// result__a (title + /l/?uddg= redirect href) followed by
/// result__snippet text. Pure function — unit-testable.
static func parse(html: String) -> [SearchResult] {
let anchorPattern = #"<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>"#
let snippetPattern = #"class="result__snippet"[^>]*>([\s\S]*?)</a>"#
guard let anchorRegex = try? NSRegularExpression(pattern: anchorPattern),
let snippetRegex = try? NSRegularExpression(pattern: snippetPattern) else {
return []
}
let nsHTML = html as NSString
let full = NSRange(location: 0, length: nsHTML.length)
let anchors = anchorRegex.matches(in: html, range: full)
let snippets = snippetRegex.matches(in: html, range: full)

var results: [SearchResult] = []
for (index, anchor) in anchors.enumerated() {
let href = nsHTML.substring(with: anchor.range(at: 1))
let title = stripTags(nsHTML.substring(with: anchor.range(at: 2)))
guard !title.isEmpty, let url = decodeRedirect(href) else { continue}
var snippet = ""
if index < snippets.count {
snippet = stripTags(nsHTML.substring(with: snippets[index].range(at: 1)))
}
results.append(SearchResult(title: title, url: url, snippet: snippet))
if results.count >= 10 { break}
}
return results
}

/// DDG wraps targets as //duckduckgo.com/l/?uddg=<encoded>.
private static func decodeRedirect(_ href: String) -> String? {
let unescaped = href.replacingOccurrences(of: "&amp;", with: "&")
if let components = URLComponents(string: unescaped),
let uddg = components.queryItems?.first(where: { $0.name == "uddg"})?.value {
return uddg
}
if unescaped.hasPrefix("http") { return unescaped}
if unescaped.hasPrefix("//") { return "https:" + unescaped}
return nil
}

private static func stripTags(_ html: String) -> String {
var text = html.replacingOccurrences(of: "<[^>]+>", with: "",
options:.regularExpression)
text = text.replacingOccurrences(of: "&amp;", with: "&")
text = text.replacingOccurrences(of: "&lt;", with: "<")
text = text.replacingOccurrences(of: "&gt;", with: ">")
text = text.replacingOccurrences(of: "&quot;", with: "\"")
text = text.replacingOccurrences(of: "&#x27;", with: "'")
text = text.replacingOccurrences(of: "&nbsp;", with: " ")
return text.trimmingCharacters(in:.whitespacesAndNewlines)
}
}
