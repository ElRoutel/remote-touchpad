import XCTest
@testable import TouchpadCore

final class ProtocolTests: XCTestCase {
    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    func testSHA256KnownValues() {
        XCTAssertEqual(hex(SHA256.hash([])),
                       "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(hex(SHA256.hash(Array("abc".utf8))),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(hex(SHA256.hash([UInt8](repeating: UInt8(ascii: "a"), count: 1000))),
                       "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
    }

    // Expected values computed with Python's hmac module, the same math as main.go
    func testChallengeResponse() {
        XCTAssertEqual(challengeResponse(challenge: "YWJjZGVmZ2hpamts", secret: "s3cr3tS3cr3t"),
                       "uhoIBN+xWv/RneEDafTddGB+K0UasFkvOBcJ4CDsLR0=")
        XCTAssertEqual(challengeResponse(challenge: "", secret: "x"),
                       "TLyWCZpkZ84AJGHxBUm0iYJl6+YYi0XvrMRCk1FuYsQ=")
        XCTAssertEqual(challengeResponse(challenge: String(repeating: "k", count: 100), secret: "hello world"),
                       "oZAeCHELZxKC9/4GT7Q4KbXXbtJtT26Z4Pv4+/Ni3jI=")
    }

    func testAddressFromPrintedURL() throws {
        let address = try XCTUnwrap(ServerAddress(string: " http://192.168.1.235:47100/#Ab+c/d12EfGh34== \n"))
        XCTAssertEqual(address.host, "192.168.1.235")
        XCTAssertEqual(address.port, 47100)
        XCTAssertEqual(address.secret, "Ab+c/d12EfGh34==")
        XCTAssertFalse(address.tls)
        XCTAssertEqual(address.webSocketURL?.absoluteString, "ws://192.168.1.235:47100/ws")
        XCTAssertEqual(address.origin, "http://192.168.1.235:47100")
    }

    func testAddressWithoutScheme() throws {
        let address = try XCTUnwrap(ServerAddress(string: "pc.local:47100/#secret"))
        XCTAssertEqual(address.host, "pc.local")
        XCTAssertEqual(address.port, 47100)
        XCTAssertEqual(address.secret, "secret")
    }

    func testAddressTLSDefaultPort() throws {
        let address = try XCTUnwrap(ServerAddress(string: "https://pc.example/#s"))
        XCTAssertTrue(address.tls)
        XCTAssertEqual(address.port, 443)
        XCTAssertEqual(address.webSocketURL?.absoluteString, "wss://pc.example:443/ws")
    }

    func testAddressNeedsSecret() {
        XCTAssertNil(ServerAddress(string: "http://192.168.1.2:47100/"))
        XCTAssertNil(ServerAddress(string: ""))
    }

    func testCommands() {
        XCTAssertEqual(Command.pointerMove(-3, 4), "m-3;4")
        XCTAssertEqual(Command.scrollInProgress(0, -2), "s0;-2")
        XCTAssertEqual(Command.scrollFinished(1, 0), "S1;0")
        XCTAssertEqual(Command.pointerButton(.right, pressed: true), "b1;1")
        XCTAssertEqual(Command.pointerButton(.left, pressed: false), "b0;0")
        XCTAssertEqual(Command.key(.returnKey), "k17")
        XCTAssertEqual(Command.key(.superKey), "k8")
        XCTAssertEqual(Command.text("hola ñ"), "thola ñ")
        XCTAssertEqual(Command.windowFocus("0x55d1"), "f0x55d1")
        XCTAssertEqual(Command.bindRun(7), "x7")
        XCTAssertEqual(Command.zoom(true), "Z+")
        XCTAssertEqual(Command.zoom(false), "Z-")
        XCTAssertEqual(Command.workspaceSwitch(next: true), "W+")
        XCTAssertEqual(Command.workspaceSwitch(next: false), "W-")
    }

    func testParseConfig() {
        let message = ServerMessage.parse(
            #"{"updateRate":30,"scrollSpeed":1,"moveSpeed":1.5,"mouseScrollSpeed":1,"mouseMoveSpeed":1,"hyprland":true}"#)
        XCTAssertEqual(message, .config(ServerConfig(updateRate: 30, scrollSpeed: 1, moveSpeed: 1.5, hyprland: true)))
        let newer = ServerMessage.parse(#"{"updateRate":30,"hyprland":true,"workspaceSwitch":true}"#)
        XCTAssertEqual(newer, .config(ServerConfig(updateRate: 30, hyprland: true, workspaceSwitch: true)))
    }

    func testParseWindowsBindsError() {
        XCTAssertEqual(
            ServerMessage.parse(#"{"windows":[{"address":"0x1","class":"kitty","title":"zsh","workspace":"2","focused":true}]}"#),
            .windows([HyprWindow(address: "0x1", windowClass: "kitty", title: "zsh", workspace: "2", focused: true)]))
        XCTAssertEqual(ServerMessage.parse(#"{"windows":null}"#), .windows([]))
        XCTAssertEqual(
            ServerMessage.parse(#"{"binds":[{"id":0,"label":"Terminal","keys":"SUPER + Q"}]}"#),
            .binds([HyprBind(id: 0, label: "Terminal", keys: "SUPER + Q")]))
        XCTAssertEqual(ServerMessage.parse(#"{"error":"hyprctl failed"}"#), .error("hyprctl failed"))
        XCTAssertNil(ServerMessage.parse("not json"))
    }
}
