import Foundation
import Security

/// The user's own Anthropic API key, if they'd rather pay per use than use a Claude plan. Kept in the Mac's keychain
/// and only handed to Claude Code (see Shell).
enum APIKey {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Cutroom Anthropic API key",
                                                 kSecAttrAccount: "default"]
    /// Read once; the keychain may ask the user each time.
    private(set) static var current: String? = read()

    private static func read() -> String? {
        var q = query, out: CFTypeRef?
        q[kSecReturnData] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func save(_ key: String?) -> Bool {
        SecItemDelete(query as CFDictionary)
        current = nil
        guard let key else { return true }
        var q = query
        q[kSecValueData] = Data(key.utf8)
        guard SecItemAdd(q as CFDictionary, nil) == errSecSuccess else { return false }
        current = key
        return true
    }

    /// Asks Anthropic whether the key works (free: it lists the models). nil = it does, else what's wrong.
    static func problem(_ key: String) async -> String? {
        guard key.hasPrefix("sk-ant-"), key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { return "That doesn't look like an Anthropic API key. They start with sk-ant-." }
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=1")!, timeoutInterval: 20)
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        guard let (_, res) = try? await URLSession.shared.data(for: r), let code = (res as? HTTPURLResponse)?.statusCode else {
            return "Couldn't reach Anthropic. Check your connection and try again."
        }
        switch code {
        case 200: return nil
        case 401, 403: return "Anthropic didn't accept that key."
        default: return "Anthropic answered with an error (\(code)). Try again in a moment."
        }
    }
}
