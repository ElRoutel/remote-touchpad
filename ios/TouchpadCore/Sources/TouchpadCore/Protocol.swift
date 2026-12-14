import Foundation

public enum PointerButton: Int, Sendable {
    case left = 0
    case right = 1
    case middle = 2
}

/// Keys the server knows, same numbers as inputcontrol/controller.go.
public enum Key: Int, CaseIterable, Sendable {
    case volumeMute = 0
    case volumeDown = 1
    case volumeUp = 2
    case mediaPlayPause = 3
    case mediaPrevTrack = 4
    case mediaNextTrack = 5
    case browserBack = 6
    case browserForward = 7
    case superKey = 8
    case left = 9
    case right = 10
    case up = 11
    case down = 12
    case home = 13
    case end = 14
    case backSpace = 15
    case delete = 16
    case returnKey = 17
}

/// Text messages sent over the websocket, same format as inputcontroller.mjs.
public enum Command {
    public static func pointerMove(_ x: Int, _ y: Int) -> String { "m\(x);\(y)" }
    public static func scrollInProgress(_ h: Int, _ v: Int) -> String { "s\(h);\(v)" }
    public static func scrollFinished(_ h: Int, _ v: Int) -> String { "S\(h);\(v)" }
    public static let scrollFinishedEmpty = "S"
    public static func pointerButton(_ button: PointerButton, pressed: Bool) -> String {
        "b\(button.rawValue);\(pressed ? 1 : 0)"
    }
    public static func key(_ key: Key) -> String { "k\(key.rawValue)" }
    public static func text(_ text: String) -> String { "t\(text)" }
    public static let windowList = "w"
    public static func windowFocus(_ address: String) -> String { "f\(address)" }
    public static let bindList = "B"
    public static func bindRun(_ id: Int) -> String { "x\(id)" }
    public static let workspaceNew = "n"
    public static let fullscreenToggle = "F"
    public static func zoom(_ zoomIn: Bool) -> String { zoomIn ? "Z+" : "Z-" }
    /// Next or previous open workspace on the monitor (needs a server with this command)
    public static func workspaceSwitch(next: Bool) -> String { next ? "W+" : "W-" }
}

public struct ServerConfig: Decodable, Equatable, Sendable {
    public var updateRate: Int
    public var scrollSpeed: Double
    public var moveSpeed: Double
    public var mouseScrollSpeed: Double
    public var mouseMoveSpeed: Double
    public var hyprland: Bool
    /// The server knows the workspace switch command (older ones drop the connection)
    public var workspaceSwitch: Bool

    public init(updateRate: Int = 30, scrollSpeed: Double = 1, moveSpeed: Double = 1,
                mouseScrollSpeed: Double = 1, mouseMoveSpeed: Double = 1, hyprland: Bool = false,
                workspaceSwitch: Bool = false) {
        self.updateRate = updateRate
        self.scrollSpeed = scrollSpeed
        self.moveSpeed = moveSpeed
        self.mouseScrollSpeed = mouseScrollSpeed
        self.mouseMoveSpeed = mouseMoveSpeed
        self.hyprland = hyprland
        self.workspaceSwitch = workspaceSwitch
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updateRate = try c.decodeIfPresent(Int.self, forKey: .updateRate) ?? 30
        scrollSpeed = try c.decodeIfPresent(Double.self, forKey: .scrollSpeed) ?? 1
        moveSpeed = try c.decodeIfPresent(Double.self, forKey: .moveSpeed) ?? 1
        mouseScrollSpeed = try c.decodeIfPresent(Double.self, forKey: .mouseScrollSpeed) ?? 1
        mouseMoveSpeed = try c.decodeIfPresent(Double.self, forKey: .mouseMoveSpeed) ?? 1
        hyprland = try c.decodeIfPresent(Bool.self, forKey: .hyprland) ?? false
        workspaceSwitch = try c.decodeIfPresent(Bool.self, forKey: .workspaceSwitch) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case updateRate, scrollSpeed, moveSpeed, mouseScrollSpeed, mouseMoveSpeed, hyprland, workspaceSwitch
    }
}

public struct HyprWindow: Decodable, Equatable, Identifiable, Sendable {
    public var address: String
    public var windowClass: String
    public var title: String
    public var workspace: String
    public var focused: Bool
    public var id: String { address }

    public init(address: String, windowClass: String, title: String, workspace: String, focused: Bool) {
        self.address = address
        self.windowClass = windowClass
        self.title = title
        self.workspace = workspace
        self.focused = focused
    }

    private enum CodingKeys: String, CodingKey {
        case address, windowClass = "class", title, workspace, focused
    }
}

public struct HyprBind: Decodable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var label: String
    public var keys: String

    public init(id: Int, label: String, keys: String) {
        self.id = id
        self.label = label
        self.keys = keys
    }
}

public enum ServerMessage: Equatable, Sendable {
    case config(ServerConfig)
    case windows([HyprWindow])
    case binds([HyprBind])
    case error(String)

    private struct WindowsBody: Decodable { var windows: [HyprWindow]? }
    private struct BindsBody: Decodable { var binds: [HyprBind]? }

    /// Sorts a JSON message the way socket.mjs does: windows, binds, error, otherwise config.
    public static func parse(_ text: String) -> ServerMessage? {
        let data = Data(text.utf8)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let decoder = JSONDecoder()
        if object.keys.contains("windows") {
            guard let body = try? decoder.decode(WindowsBody.self, from: data) else { return nil }
            return .windows(body.windows ?? [])
        }
        if object.keys.contains("binds") {
            guard let body = try? decoder.decode(BindsBody.self, from: data) else { return nil }
            return .binds(body.binds ?? [])
        }
        if let error = object["error"] as? String {
            return .error(error)
        }
        guard let config = try? decoder.decode(ServerConfig.self, from: data) else { return nil }
        return .config(config)
    }
}

/// Where the server runs, read from the address it prints, e.g. "http://192.168.1.10:47100/#secret".
public struct ServerAddress: Codable, Equatable, Sendable {
    public var host: String
    public var port: Int
    public var secret: String
    public var tls: Bool

    public init(host: String, port: Int, secret: String, tls: Bool = false) {
        self.host = host
        self.port = port
        self.secret = secret
        self.tls = tls
    }

    public init?(string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        let lower = text.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            text = "http://" + text
        }
        guard let components = URLComponents(string: text),
              let host = components.host, !host.isEmpty,
              let secret = components.fragment, !secret.isEmpty
        else { return nil }
        let tls = components.scheme?.lowercased() == "https"
        self.init(host: host, port: components.port ?? (tls ? 443 : 80), secret: secret, tls: tls)
    }

    private var hostForURL: String {
        host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    }

    public var webSocketURL: URL? {
        URL(string: "\(tls ? "wss" : "ws")://\(hostForURL):\(port)/ws")
    }

    /// The Go websocket library rejects connections without an Origin header.
    public var origin: String {
        "\(tls ? "https" : "http")://\(hostForURL):\(port)"
    }

    /// Short text to show, without the secret.
    public var displayName: String {
        "\(hostForURL):\(port)"
    }
}
