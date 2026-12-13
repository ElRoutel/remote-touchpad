import Foundation
import TouchpadCore

/// Talks to the Go server: answers the login challenge, then sends commands
/// and passes on the JSON messages the server sends back.
@MainActor
final class WebSocketClient: NSObject {
    enum Event {
        case message(ServerMessage)
        case closed(String?)
    }

    var onEvent: ((Event) -> Void)?

    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var secret = ""
    private var answeredChallenge = false

    var isOpen: Bool { task != nil }

    func connect(to address: ServerAddress) {
        close()
        guard let url = address.webSocketURL else {
            onEvent?(.closed("La dirección no es válida"))
            return
        }
        secret = address.secret
        answeredChallenge = false
        var request = URLRequest(url: url, timeoutInterval: 8)
        // golang.org/x/net/websocket refuses connections without an Origin
        request.setValue(address.origin, forHTTPHeaderField: "Origin")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        let task = session.webSocketTask(with: request)
        self.session = session
        self.task = task
        task.resume()
        receive(on: task)
    }

    /// Closes without reporting it, for a close the app asked for.
    func close() {
        let oldTask = task
        task = nil
        oldTask?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
        session = nil
    }

    func send(_ text: String) {
        guard let task else { return }
        task.send(.string(text)) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in
                self?.fail(task, reason: error.localizedDescription)
            }
        }
    }

    private func receive(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self, task === self.task else { return }
                switch result {
                case .failure(let error):
                    self.fail(task, reason: error.localizedDescription)
                case .success(let message):
                    switch message {
                    case .string(let text):
                        self.handle(text)
                    case .data(let data):
                        self.handle(String(decoding: data, as: UTF8.self))
                    @unknown default:
                        break
                    }
                    self.receive(on: task)
                }
            }
        }
    }

    private func handle(_ text: String) {
        if !answeredChallenge {
            answeredChallenge = true
            send(challengeResponse(challenge: text, secret: secret))
            return
        }
        if let message = ServerMessage.parse(text) {
            onEvent?(.message(message))
        }
    }

    private func fail(_ failedTask: URLSessionWebSocketTask, reason: String?) {
        guard failedTask === task else { return }
        close()
        onEvent?(.closed(reason))
    }
}

extension WebSocketClient: URLSessionWebSocketDelegate {
    nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                                didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        MainActor.assumeIsolated {
            fail(webSocketTask, reason: nil)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            guard let webSocketTask = task as? URLSessionWebSocketTask else { return }
            fail(webSocketTask, reason: error?.localizedDescription)
        }
    }
}
