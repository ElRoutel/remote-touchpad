import SwiftUI
import TouchpadCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Vibración", isOn: $model.settings.haptics.enabled)
                    LabeledSlider(title: "Fuerza", value: $model.settings.haptics.intensity, range: 0.2...1,
                                  format: { "\(Int($0 * 100)) %" })
                    LabeledSlider(title: "Golpe", value: $model.settings.haptics.sharpness, range: 0...1,
                                  format: { $0 < 0.34 ? "Suave" : ($0 < 0.67 ? "Medio" : "Seco") })
                    Toggle("Refuerzo (vibra un poco más)", isOn: $model.settings.haptics.boost)
                    if model.settings.haptics.boost {
                        LabeledSlider(title: "Duración del refuerzo", value: $model.settings.haptics.boostDuration,
                                      range: 0.01...0.08, format: { "\(Int($0 * 1000)) ms" })
                    }
                    HStack {
                        Button("Clic") { model.haptics.play(.click, force: true) }
                        Spacer()
                        Button("Derecho") { model.haptics.play(.rightClick, force: true) }
                        Spacer()
                        Button("Mantener") { model.haptics.play(.hold, force: true) }
                        Spacer()
                        Button("Soltar") { model.haptics.play(.release, force: true) }
                    }
                    .buttonStyle(.bordered)
                } header: {
                    Text("Vibración")
                } footer: {
                    Text("Toca los botones para probar cómo se siente cada evento.")
                }

                Section("Vibrar al") {
                    Toggle("Hacer clic", isOn: $model.settings.haptics.onClick)
                    Toggle("Sostener el clic", isOn: $model.settings.haptics.onHold)
                    Toggle("Soltar el clic sostenido", isOn: $model.settings.haptics.onRelease)
                    Toggle("Gestos de 3 y 4 dedos", isOn: $model.settings.haptics.onGesture)
                    Toggle("Botones de la app", isOn: $model.settings.haptics.onButtons)
                }

                Section {
                    LabeledSlider(title: "Velocidad del puntero", value: $model.settings.moveSpeed, range: 0.3...3,
                                  format: { String(format: "%.1f×", $0) })
                    LabeledSlider(title: "Velocidad del scroll", value: $model.settings.scrollSpeed, range: 0.3...3,
                                  format: { String(format: "%.1f×", $0) })
                    Toggle("Dejar el dedo quieto sostiene el clic", isOn: $model.settings.holdToClick)
                    if model.settings.holdToClick {
                        LabeledSlider(title: "Tiempo quieto", value: $model.settings.holdDelay, range: 0.3...1.2,
                                      format: { "\(Int($0 * 1000)) ms" })
                    }
                    Toggle("Lectura precisa de los dedos", isOn: $model.settings.preciseTouches)
                } header: {
                    Text("Touchpad")
                } footer: {
                    Text("La lectura precisa usa cada muestra del dedo (hasta 120 por segundo) en vez de una por cuadro.")
                }

                Section {
                    LabeledSlider(title: "Aceleración", value: $model.settings.acceleration, range: 0...2,
                                  format: { $0 < 0.05 ? "Lineal" : String(format: "%.1f", $0) })
                    Toggle("Scroll con inercia", isOn: $model.settings.scrollInertia)
                    Toggle("Ignorar la palma y los bordes", isOn: $model.settings.palmRejection)
                    if model.settings.palmRejection {
                        LabeledSlider(title: "Tamaño de palma", value: $model.settings.palmRadius, range: 20...60,
                                      format: { "\(Int($0)) pt" })
                        LabeledContent("Tu último dedo",
                                       value: model.filter.lastFingerRadius > 0
                                           ? "\(Int(model.filter.lastFingerRadius.rounded())) pt" : "Toca el pad")
                    }
                } header: {
                    Text("Como en la Mac")
                } footer: {
                    Text("Con aceleración, los movimientos lentos son precisos y los rápidos cruzan la pantalla. Lo que toque más grande que el tamaño de palma se ignora, igual que un dedo quieto en la orilla. Si el scroll sigue de más en alguna app, apaga la inercia.")
                }

                Section("Pantalla negra") {
                    Toggle("Bajar el brillo al mínimo", isOn: $model.settings.dimInBlackMode)
                }

                Section("Gestos") {
                    gestureRow("1 dedo, toque", "Clic izquierdo")
                    gestureRow("1 dedo, toque y arrastrar", "Arrastrar")
                    gestureRow("1 dedo quieto", "Clic sostenido")
                    gestureRow("2 dedos, toque", "Clic derecho")
                    gestureRow("2 dedos, mover", "Scroll")
                    gestureRow("2 dedos, deslizar y soltar", "Scroll con inercia")
                    gestureRow("3 dedos, toque", "Clic central")
                    if model.serverConfig.hyprland {
                        gestureRow("3 o 4 dedos a los lados", "Cambiar de escritorio")
                        gestureRow("3 dedos arriba o abajo", "Pantalla completa")
                        gestureRow("4 dedos arriba / abajo", "Zoom")
                        gestureRow("4 dedos, doble toque", "Ventanas")
                    }
                }

                Section("Servidor") {
                    LabeledContent("PC", value: model.address?.displayName ?? "")
                    LabeledContent("Hyprland", value: model.serverConfig.hyprland ? "Sí" : "No")
                    Button("Reconectar") {
                        model.reconnect()
                        dismiss()
                    }
                    Button("Olvidar este servidor", role: .destructive) {
                        model.forgetServer()
                    }
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
    }

    private func gestureRow(_ gesture: String, _ result: String) -> some View {
        LabeledContent(gesture, value: result)
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range)
        }
    }
}
