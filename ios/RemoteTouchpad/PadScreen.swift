import SwiftUI
import TouchpadCore

struct PadScreen: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            (model.blackMode ? Color.black : Color(white: 0.07))
                .ignoresSafeArea()

            if !model.blackMode {
                Text("Touchpad")
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.06))
                    .allowsHitTesting(false)
            }

            TouchpadSurface(engine: model.engine, preciseTouches: model.settings.preciseTouches)
                .ignoresSafeArea()

            if model.blackMode {
                blackExitCorner
            } else {
                controls
            }

            if model.phase != .connected {
                ConnectionBanner()
            }

            if let toast = model.toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 110)
                        .padding(.horizontal, 24)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .keys: KeysView()
            case .text: TextInputView()
            case .deck: DeckView()
            case .settings: SettingsView()
            }
        }
    }

    private var controls: some View {
        VStack {
            HStack {
                PadButton(systemImage: "line.3.horizontal", label: "Teclas") { model.open(.keys) }
                Spacer()
                PadButton(systemImage: "circle.lefthalf.filled", label: "Pantalla negra") {
                    model.setBlackMode(true)
                }
                Spacer()
                if model.hyprland {
                    PadButton(systemImage: "macwindow.on.rectangle", label: "Ventanas") {
                        model.haptics.play(.button)
                        model.showDeck()
                    }
                } else {
                    Color.clear.frame(width: 56, height: 56)
                }
            }
            Spacer()
            HStack {
                PadButton(systemImage: "gearshape", label: "Ajustes") { model.open(.settings) }
                Spacer()
                PadButton(systemImage: "keyboard", label: "Escribir") { model.open(.text) }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // Holding the top right corner turns the black screen off
    private var blackExitCorner: some View {
        VStack {
            HStack {
                Spacer()
                Color.clear
                    .frame(width: 90, height: 90)
                    .contentShape(Rectangle())
                    .onLongPressGesture(minimumDuration: 0.8) {
                        model.setBlackMode(false)
                    }
            }
            Spacer()
        }
        .ignoresSafeArea()
    }
}

struct PadButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .medium))
                .frame(width: 56, height: 56)
                .background(.ultraThinMaterial, in: Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.85))
        .accessibilityLabel(label)
    }
}

struct ConnectionBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            switch model.phase {
            case .connecting:
                ProgressView()
                Text("Conectando a \(model.address?.displayName ?? "")…")
            case .disconnected(let reason):
                Image(systemName: "wifi.exclamationmark")
                    .font(.largeTitle)
                Text(reason)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("Reconectar") { model.reconnect() }
                        .buttonStyle(.borderedProminent)
                    Button("Cambiar servidor") { model.forgetServer() }
                        .buttonStyle(.bordered)
                }
            case .connected:
                EmptyView()
            }
        }
        .padding(24)
        .frame(maxWidth: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }
}
