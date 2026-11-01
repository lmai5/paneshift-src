import Cocoa

/// 14-day free trial, then a Lemon Squeezy license key.
/// Deliberately light: a key is checked online when entered and re-checked about weekly;
/// network problems never lock a paying user out.
final class Licensing {
    // The website's buy section links to the Lemon Squeezy checkout, so the store can change without an app update.
    static let purchaseURL = URL(string: "https://lmai5.github.io/paneshift/#buy")!
    /// When set, only keys for this Lemon Squeezy product are accepted.
    static let productID: Int? = nil

    static let trialDays = 14
    private static let recheckInterval: TimeInterval = 7 * 24 * 60 * 60

    enum State: Equatable {
        case licensed
        case trial(daysLeft: Int)
        case expired
    }

    private enum Keys {
        static let trialStart = "trialStart"
        static let licenseKey = "licenseKey"
        static let instanceID = "licenseInstanceID"
        static let lastCheck = "licenseLastCheck"
    }

    private let defaults = UserDefaults.standard

    init() {
        if defaults.object(forKey: Keys.trialStart) == nil { defaults.set(Date(), forKey: Keys.trialStart) }
    }

    var state: State {
        #if OWNER_BUILD
        // The owner's local builds (./build.sh) never expire; release builds never define this flag.
        return .licensed
        #else
        if licenseKey != nil { return .licensed }
        let start = defaults.object(forKey: Keys.trialStart) as? Date ?? Date()
        let daysUsed = max(0, Calendar.current.dateComponents([.day], from: start, to: Date()).day ?? 0)
        let daysLeft = Self.trialDays - daysUsed
        return daysLeft > 0 ? .trial(daysLeft: daysLeft) : .expired
        #endif
    }

    var isUsable: Bool { state != .expired }

    var licenseKey: String? { defaults.string(forKey: Keys.licenseKey) }

    /// Activates a key on this Mac. Calls back on the main queue with nil on success, or a message to show.
    func activate(_ key: String, completion: @escaping (String?) -> Void) {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let message: String?
            do {
                let response = try await Self.post("activate", ["license_key": key, "instance_name": Host.current().localizedName ?? "Mac"])
                let meta = response["meta"] as? [String: Any]
                if response["activated"] as? Bool != true {
                    let error = response["error"] as? String ?? ""
                    message = error.contains("not found")
                        ? "That license key wasn't found. Copy it exactly from your purchase email."
                        : error.isEmpty ? "That license key couldn't be activated." : error
                } else if let productID = Self.productID, meta?["product_id"] as? Int != productID {
                    message = "That license key is for a different product."
                } else {
                    let instance = response["instance"] as? [String: Any]
                    defaults.set(key, forKey: Keys.licenseKey)
                    defaults.set(instance?["id"] as? String, forKey: Keys.instanceID)
                    defaults.set(Date(), forKey: Keys.lastCheck)
                    message = nil
                }
            } catch {
                message = "Couldn't reach the license server. Check your internet connection and try again."
            }
            await MainActor.run { completion(message) }
        }
    }

    /// Re-validates the stored key about once a week. Only an explicit "invalid" from the server
    /// (e.g. a refunded or disabled key) removes it; being offline doesn't.
    func recheckIfDue(onRevoked: @escaping () -> Void) {
        guard let key = licenseKey else { return }
        let lastCheck = defaults.object(forKey: Keys.lastCheck) as? Date ?? .distantPast
        guard Date().timeIntervalSince(lastCheck) > Self.recheckInterval else { return }
        var fields = ["license_key": key]
        if let instance = defaults.string(forKey: Keys.instanceID) { fields["instance_id"] = instance }
        Task {
            guard let response = try? await Self.post("validate", fields), let valid = response["valid"] as? Bool else { return }
            await MainActor.run {
                defaults.set(Date(), forKey: Keys.lastCheck)
                if !valid {
                    defaults.removeObject(forKey: Keys.licenseKey)
                    defaults.removeObject(forKey: Keys.instanceID)
                    onRevoked()
                }
            }
        }
    }

    private static func post(_ endpoint: String, _ fields: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://api.lemonsqueezy.com/v1/licenses/\(endpoint)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
}
