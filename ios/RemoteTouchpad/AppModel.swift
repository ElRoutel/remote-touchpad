import SwiftUI
import UIKit
import TouchpadCore

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case connecting
        case connected
        case disconnected(String)
    }

    enum Sheet: String, Identifiable {
        case keys, text, deck, settings
        var id: String { rawValue }
    }

    enum DeckTab: String {
        case windows, binds
    }

    @Published private(set) var address: ServerAddress? = nil
    @Published private(set) var phase: Phase = .connecting
    @Published private(set) var serverConfig = ServerConfig()
    @Published private(set) var windows: [HyprWindow] = []
    @Published private(set) var binds: [HyprBind] = []
    @Published var sheet: Sheet? = nil
    @Published var deckTab: DeckTab = .windows
    @Published private(set) var blackMode = UserDefaults.standard.bool(forKey: "black-mode")
    @Published private(set) var toast: String? = nil
    @Published var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            applySettings()
        }
    }

    let haptics: HapticPlayer
    let engine: TouchpadEngine
    /// What the screen talks to: keeps palms and resting fingers away from the engine
    let filter: TouchFilter
    private let scheduler: DispatchScheduler
    private let client: WebSocketClient
    private let sender: InputSender
    private var receivedConfig = false
    private var reconnectAttempts = 0
    private var toastTask: Task<Void, Never>?
    private var savedBrightness: CGFloat?

    init() {
        settings = AppSettings.load()
        haptics = HapticPlayer()
        let scheduler = DispatchScheduler()
        self.scheduler = scheduler
        let client = WebSocketClient()
        self.client = client
        let engine = TouchpadEngine(scheduler: scheduler)
        self.engine = engine
        filter = TouchFilter(engine: engine)
        sender = InputSender(scheduler: scheduler) { text in
            MainActor.assumeIsolated {
                client.send(text)
            }
        }
        engine.delegate = self
        client.onEvent = { [weak self] event in
            self?.handle(event)
        }
        applySettings()
        if let saved = AddressStore.load() {
            address = saved
            connect()
        }
    }

    var hyprland: Bool { serverConfig.hyprland && phase == .connected }

    private func applySettings() {
        haptics.settings = settings.haptics
        engine.settings.moveSpeed = serverConfig.moveSpeed * settings.moveSpeed
        engine.settings.scrollSpeed = serverConfig.scrollSpeed * settings.scrollSpeed
        engine.settings.holdToClick = settings.holdToClick
        engine.settings.holdTimeout = settings.holdDelay
        engine.settings.pointerAcceleration = settings.acceleration
        engine.settings.inertia = settings.scrollInertia
        filter.settings.enabled = settings.palmRejection
        filter.settings.palmRadius = settings.palmRadius
        updateBrightness()
    }

    // MARK: Connection

    func use(_ newAddress: ServerAddress) {
        AddressStore.save(newAddress)
        address = newAddress
        connect()
    }

    func forgetServer() {
        client.close()
        filter.reset()
        AddressStore.save(nil)
        reconnectAttempts = 0
        sheet = nil
        setBlackMode(false)
        address = nil
        phase = .connecting
    }

    /// Connects again by hand, counting the automatic retries from zero.
    func reconnect() {
        reconnectAttempts = 0
        connect()
    }

    func connect() {
        guard let address else { return }
        filter.reset()
        sender.reset()
        receivedConfig = false
        phase = .connecting
        client.connect(to: address)
    }

    private func handle(_ event: WebSocketClient.Event) {
        switch event {
        case .message(let message):
            switch message {
            case .config(let config):
                receivedConfig = true
                reconnectAttempts = 0
                serverConfig = config
                sender.updateRate = config.updateRate
                applySettings()
                phase = .connected
                UIApplication.shared.isIdleTimerDisabled = true
            case .windows(let list):
                if list != windows { windows = list }
            case .binds(let list):
                binds = list
            case .error(let text):
                showToast(text)
            }
        case .closed(let reason):
            filter.reset()
            UIApplication.shared.isIdleTimerDisabled = false
            if (receivedConfig || reconnectAttempts > 0) && reconnectAttempts < 3 &&
                UIApplication.shared.applicationState == .active {
                // The connection worked before: try again on our own,
                // e.g. after the phone was locked for a moment
                reconnectAttempts += 1
                phase = .connecting
                scheduler.schedule(after: Double(reconnectAttempts)) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.phase == .connecting, !self.client.isOpen else { return }
                        self.connect()
                    }
                }
            } else if receivedConfig || reconnectAttempts > 0 {
                phase = .disconnected(reason ?? "Se cerró la conexión")
            } else if let reason {
                phase = .disconnected("No se pudo conectar: \(reason)")
            } else {
                phase = .disconnected("El servidor rechazó la conexión. Revisa que la clave sea la de ahora.")
            }
        }
    }

    func scenePhaseChanged(_ scenePhase: ScenePhase) {
        switch scenePhase {
        case .active:
            haptics.start()
            updateBrightness()
            if case .disconnected = phase {
                reconnect()
            } else if address != nil && !client.isOpen {
                reconnect()
            }
        case .background:
            filter.reset()
            restoreBrightness()
            haptics.stop()
        default:
            break
        }
    }

    // MARK: Commands

    private func send(_ text: String) {
        guard phase == .connected else { return }
        client.send(text)
    }

    func key(_ key: Key) {
        haptics.play(.button)
        send(Command.key(key))
    }

    func text(_ text: String) {
        haptics.play(.button)
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        send(Command.text(normalized))
    }

    func requestWindows() { send(Command.windowList) }
    func requestBinds() { send(Command.bindList) }

    func focus(_ window: HyprWindow) {
        haptics.play(.button)
        send(Command.windowFocus(window.address))
    }

    func run(_ bind: HyprBind) {
        haptics.play(.button)
        send(Command.bindRun(bind.id))
    }

    func newWorkspace() {
        haptics.play(.button)
        send(Command.workspaceNew)
    }

    func showDeck(_ tab: DeckTab? = nil) {
        guard hyprland else { return }
        if let tab { deckTab = tab }
        sheet = .deck
    }

    func open(_ newSheet: Sheet) {
        haptics.play(.button)
        filter.reset()
        sheet = newSheet
    }

    // MARK: Black screen

    func setBlackMode(_ enabled: Bool) {
        guard enabled != blackMode else { return }
        blackMode = enabled
        UserDefaults.standard.set(enabled, forKey: "black-mode")
        haptics.play(.button)
        if enabled {
            showToast("Mantén presionada la esquina superior derecha para salir")
        }
        updateBrightness()
    }

    private func updateBrightness() {
        if blackMode && settings.dimInBlackMode && address != nil {
            if savedBrightness == nil {
                savedBrightness = UIScreen.main.brightness
            }
            UIScreen.main.brightness = 0
        } else {
            restoreBrightness()
        }
    }

    private func restoreBrightness() {
        if let savedBrightness {
            UIScreen.main.brightness = savedBrightness
            self.savedBrightness = nil
        }
    }

    // MARK: Messages

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }
}

extension AppModel: @preconcurrency TouchpadEngineDelegate {
    func touchpadMove(dx: Double, dy: Double) {
        guard phase == .connected else { return }
        sender.pointerMove(dx, dy)
    }

    func touchpadScroll(dx: Double, dy: Double, finish: Bool) {
        guard phase == .connected else { return }
        sender.pointerScroll(dx, dy, finish: finish)
    }

    func touchpadButton(_ button: PointerButton, pressed: Bool) {
        guard phase == .connected else { return }
        sender.pointerButton(button, pressed: pressed)
    }

    func touchpadHaptic(_ kind: HapticKind) {
        haptics.play(kind)
    }

    func touchpadGesture(_ gesture: PadGesture) {
        guard hyprland else { return }
        switch gesture {
        case .fourFingerDoubleTap:
            showDeck(.windows)
        case .threeFingerSwipeUp, .threeFingerSwipeDown:
            send(Command.fullscreenToggle)
        case .fourFingerSwipeUp:
            send(Command.zoom(true))
        case .fourFingerSwipeDown:
            send(Command.zoom(false))
        case .threeFingerSwipeLeft, .fourFingerSwipeLeft:
            // Like spaces on a Mac: the fingers push the desktop to the left
            // and the next workspace comes in from the right
            switchWorkspace(next: true)
        case .threeFingerSwipeRight, .fourFingerSwipeRight:
            switchWorkspace(next: false)
        }
    }

    private func switchWorkspace(next: Bool) {
        // Older servers close the connection on a command they do not know
        guard serverConfig.workspaceSwitch else {
            showToast("Actualiza el servidor de la PC para cambiar de escritorio con los dedos")
            return
        }
        send(Command.workspaceSwitch(next: next))
    }
}
