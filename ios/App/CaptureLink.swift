import Foundation

struct CaptureLink: Equatable {
    let token: String

    init?(url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "taplate", parts.host == "import",
              parts.path.isEmpty, parts.user == nil, parts.password == nil, parts.port == nil,
              parts.fragment == nil, let arguments = parts.queryItems, arguments.count == 1,
              arguments[0].name == "capture", let token = arguments[0].value,
              token.range(of: #"\A[0-9]{8}-[0-9]{6}-[0-9]{3}-[0-9]{1,9}\z"#, options: .regularExpression) != nil else { return nil }
        self.token = token
    }

    var filename: String { "capture-\(token).png" }
    var url: URL { URL(string: "taplate://import?capture=\(token)")! }
    var encodedPayload: String {
        Data(url.absoluteString.utf8).base64EncodedString()
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    static func launchPrefix(_ value: String) -> String? {
        guard var parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), scheme.hasPrefix("livecontainer"),
              parts.host == "livecontainer-launch", parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              var items = parts.queryItems,
              items.filter({ $0.name == "bundle-name" && $0.value?.isEmpty == false }).count == 1 else { return nil }
        items.removeAll { $0.name == "open-url" }
        parts.queryItems = items
        return parts.string.map { $0 + "&open-url=" }
    }
}

/// A URL can be delivered before the guest is active or before its file appears.
struct CaptureWakeups {
    private var pending: Set<String> = []
    private var deadlines: [String: Date] = [:]
    var names: Set<String> { pending }

    mutating func enqueue(_ link: CaptureLink) { pending.insert(link.filename) }

    mutating func finish(_ filename: String) {
        pending.remove(filename)
        deadlines.removeValue(forKey: filename)
    }

    mutating func expired(at now: Date) -> [String] {
        for name in pending where deadlines[name] == nil { deadlines[name] = now.addingTimeInterval(5) }
        let expired = pending.filter { (deadlines[$0] ?? .distantFuture) <= now }.sorted()
        for name in expired { finish(name) }
        return expired
    }
}
