import Foundation
import Security
import TouchpadCore

struct HapticSettings: Codable, Equatable {
    var enabled = true
    /// 0...1, multiplied per kind of event
    var intensity = 1.0
    /// 0 is a soft thud, 1 a sharp knock
    var sharpness = 0.55
    /// Adds a short rumble under the knock, it feels stronger than the knock alone
    var boost = true
    var boostDuration = 0.035
    var onClick = true
    var onHold = true
    var onRelease = true
    var onGesture = true
    var onButtons = true

    func allows(_ kind: HapticKind) -> Bool {
        guard enabled else { return false }
        switch kind {
        case .click, .rightClick, .middleClick: return onClick
        case .hold: return onHold
        case .release: return onRelease
        case .gesture: return onGesture
        case .button: return onButtons
        }
    }
}

struct AppSettings: Codable, Equatable {
    var haptics = HapticSettings()
    /// Multiplied with the speed the server sends
    var moveSpeed = 1.0
    var scrollSpeed = 1.0
    var holdToClick = true
    var holdDelay = 0.5
    /// Read every finger sample (up to 120 per second) instead of one per screen refresh
    var preciseTouches = true
    var dimInBlackMode = true
    /// How much the pointer speeds up with the finger, like macOS: 0 is linear
    var acceleration = 1.0
    /// Two finger scrolling keeps going after a flick
    var scrollInertia = true
    /// Ignore the palm, big contacts and fingers resting on the edge
    var palmRejection = true
    /// Contacts with a bigger radius, in points, are a palm
    var palmRadius = 35.0

    private static let key = "settings.v1"

    init() {}

    // Reads saved settings from older versions too: what is missing keeps its default
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        haptics = try c.decodeIfPresent(HapticSettings.self, forKey: .haptics) ?? defaults.haptics
        moveSpeed = try c.decodeIfPresent(Double.self, forKey: .moveSpeed) ?? defaults.moveSpeed
        scrollSpeed = try c.decodeIfPresent(Double.self, forKey: .scrollSpeed) ?? defaults.scrollSpeed
        holdToClick = try c.decodeIfPresent(Bool.self, forKey: .holdToClick) ?? defaults.holdToClick
        holdDelay = try c.decodeIfPresent(Double.self, forKey: .holdDelay) ?? defaults.holdDelay
        preciseTouches = try c.decodeIfPresent(Bool.self, forKey: .preciseTouches) ?? defaults.preciseTouches
        dimInBlackMode = try c.decodeIfPresent(Bool.self, forKey: .dimInBlackMode) ?? defaults.dimInBlackMode
        acceleration = try c.decodeIfPresent(Double.self, forKey: .acceleration) ?? defaults.acceleration
        scrollInertia = try c.decodeIfPresent(Bool.self, forKey: .scrollInertia) ?? defaults.scrollInertia
        palmRejection = try c.decodeIfPresent(Bool.self, forKey: .palmRejection) ?? defaults.palmRejection
        palmRadius = try c.decodeIfPresent(Double.self, forKey: .palmRadius) ?? defaults.palmRadius
    }

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
        else { return AppSettings() }
        return settings
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

/// Keeps the server address, with its secret, in the keychain.
enum AddressStore {
    private static let service = "remote-touchpad.server"
    private static let account = "default"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> ServerAddress? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return try? JSONDecoder().decode(ServerAddress.self, from: data)
    }

    static func save(_ address: ServerAddress?) {
        SecItemDelete(query as CFDictionary)
        guard let address, let data = try? JSONEncoder().encode(address) else { return }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}
