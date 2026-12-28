import Foundation
import TinyClipboardCore

public enum UpdateCheckResult: Sendable {
    case upToDate(current: String)
    case updateAvailable(latest: String, url: URL)
    case failed
}

/// Lightweight zero-dependency update checker querying GitHub Releases API (direct builds only).
public enum UpdateCheckerService {
    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/aluoapp/tiny-clipboard/releases/latest")!

    public static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
    }

    public static func checkLatest() async -> UpdateCheckResult {
        var req = URLRequest(url: latestReleaseAPI)
        req.timeoutInterval = 8
        req.setValue("Clipo/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = obj["tag_name"] as? String else {
                return .failed
            }
            let latest = tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            let htmlURL = (obj["html_url"] as? String).flatMap(URL.init(string:))
                ?? URL(string: "https://github.com/aluoapp/tiny-clipboard/releases/latest")!

            if isNewerVersion(latest, than: currentVersion) {
                return .updateAvailable(latest: latest, url: htmlURL)
            }
            return .upToDate(current: currentVersion)
        } catch {
            DiagnosticLog.shared.record("Update", "Check failed: \(error.localizedDescription)")
            return .failed
        }
    }

    public static func isNewerVersion(_ lhs: String, than rhs: String) -> Bool {
        let a = lhs.split(separator: ".").compactMap { Int($0) }
        let b = rhs.split(separator: ".").compactMap { Int($0) }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}
