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
    static func captureTime(for filename: String) -> Date? {
        guard filename.hasPrefix("capture-"), filename.hasSuffix(".png") else { return nil }
        let token = String(filename.dropFirst("capture-".count).dropLast(".png".count))
        guard token.range(of: #"\A[0-9]{8}-[0-9]{6}-[0-9]{3}-[0-9]{1,9}\z"#, options: .regularExpression) != nil else { return nil }
        return timestamp.date(from: String(token.prefix(19)))
    }

    private static let timestamp: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return format
    }()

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
    struct Expired: Equatable {
        let filename: String
        let unreadable: Bool

        var message: String {
            if unreadable {
                return "\(filename) arrived but could not be opened as a complete PNG. Check Set Name and Save File in the Shortcut, then run it again."
            }
            return "Expected \(filename) in Translate Inbox. Check the saved filename and guest folder in the Shortcut, then run it again."
        }
    }

    private struct Request {
        var deadline: Date?
        var unreadable = false
    }

    private var pending: [String: Request] = [:]
    var names: Set<String> { Set(pending.keys) }

    mutating func enqueue(_ link: CaptureLink) {
        if pending[link.filename] == nil { pending[link.filename] = Request() }
    }

    mutating func sawUnreadable(_ filename: String) { pending[filename]?.unreadable = true }
    mutating func finish(_ filename: String) { pending.removeValue(forKey: filename) }

    mutating func expired(at now: Date) -> [Expired] {
        let names = pending.keys.sorted()
        var expired: [Expired] = []
        for name in names {
            guard var request = pending[name] else { continue }
            if let deadline = request.deadline, deadline <= now {
                expired.append(Expired(filename: name, unreadable: request.unreadable))
                finish(name)
            } else if request.deadline == nil {
                request.deadline = now.addingTimeInterval(5)
                pending[name] = request
            }
        }
        return expired
    }
}
