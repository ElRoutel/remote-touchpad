import SwiftUI
import TouchpadCore

struct KeysView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @AppStorage("keys-page") private var page = 0

    /// In landscape the sheet is short, so the keys get shorter.
    private var compact: Bool { verticalSizeClass == .compact }

    private let decimal = Locale.current.decimalSeparator ?? "."

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                grid([
                    [.key(.browserBack, "arrow.left"), .key(.superKey, "command"), .key(.browserForward, "arrow.right")],
                    [.key(.mediaPrevTrack, "backward.end.fill"), .key(.mediaPlayPause, "playpause.fill"),
                     .key(.mediaNextTrack, "forward.end.fill")],
                    [.key(.volumeDown, "speaker.wave.1.fill"), .key(.volumeMute, "speaker.slash.fill"),
                     .key(.volumeUp, "speaker.wave.3.fill")],
                ])
                .tag(0)
                grid([
                    [.key(.backSpace, "delete.left"), .key(.returnKey, "return"), .key(.delete, "delete.right")],
                    [.key(.home, "arrow.left.to.line"), .key(.up, "arrow.up"), .key(.end, "arrow.right.to.line")],
                    [.key(.left, "arrow.left"), .key(.down, "arrow.down"), .key(.right, "arrow.right")],
                ])
                .tag(1)
                grid([
                    [.text("7"), .text("8"), .text("9"), .key(.backSpace, "delete.left")],
                    [.text("4"), .text("5"), .text("6"), .text("+")],
                    [.text("1"), .text("2"), .text("3"), .text("-")],
                    [.text("0"), .text(decimal), .text("*"), .text("/")],
                    [.text("="), .key(.returnKey, "return")],
                ])
                .tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .navigationTitle("Teclas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    enum Item {
        case key(Key, String)
        case text(String)
    }

    private func grid(_ rows: [[Item]]) -> some View {
        // A scroll view keeps every key inside the page, so taps reach it
        // even when the page is shorter than the keys (landscape).
        ScrollView {
            VStack(spacing: compact ? 8 : 12) {
                ForEach(rows.indices, id: \.self) { r in
                    HStack(spacing: compact ? 8 : 12) {
                        ForEach(rows[r].indices, id: \.self) { c in
                            button(rows[r][c])
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, compact ? 8 : 16)
            .padding(.bottom, 40)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private func button(_ item: Item) -> some View {
        switch item {
        case .key(let key, let symbol):
            Button { model.key(key) } label: {
                Image(systemName: symbol)
                    .font(.title2)
                    .frame(maxWidth: .infinity, minHeight: compact ? 40 : 56)
            }
            .buttonStyle(.bordered)
        case .text(let value):
            Button { model.text(value) } label: {
                Text(value)
                    .font(.title2.monospacedDigit())
                    .frame(maxWidth: .infinity, minHeight: compact ? 40 : 56)
            }
            .buttonStyle(.bordered)
        }
    }
}

struct TextInputView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("text-input") private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextEditor(text: $text)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 12))
                HStack(spacing: 12) {
                    Button { model.key(.backSpace) } label: {
                        Image(systemName: "delete.left").frame(minWidth: 44, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    Button { model.key(.returnKey) } label: {
                        Image(systemName: "return").frame(minWidth: 44, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        model.text(text)
                        text = ""
                    } label: {
                        Label("Enviar", systemImage: "paperplane.fill")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(text.isEmpty)
                }
            }
            .padding(16)
            .navigationTitle("Escribir en la PC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
            .onAppear { focused = true }
        }
    }
}
