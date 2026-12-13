import Combine
import SwiftUI
import TouchpadCore

/// Windows and Hyprland shortcuts, read from hyprctl on the PC.
struct DeckView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var windowsPage = 0
    @State private var bindsPage = 0

    private let perPage = 8
    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private struct Item: Identifiable {
        let id: String
        let lines: [String]
        var active = false
        var isAdd = false
        let action: () -> Void
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Mostrar", selection: $model.deckTab) {
                    Text("Ventanas").tag(AppModel.DeckTab.windows)
                    Text("Atajos").tag(AppModel.DeckTab.binds)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                let items = currentItems
                if items.isEmpty {
                    Spacer()
                    Text(model.deckTab == .windows ? "No hay ventanas" : "No hay atajos")
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    TabView(selection: model.deckTab == .windows ? $windowsPage : $bindsPage) {
                        ForEach(pages(items).indices, id: \.self) { index in
                            page(pages(items)[index]).tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .always))
                }
            }
            .navigationTitle(model.deckTab == .windows ? "Ventanas" : "Atajos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .onAppear(perform: load)
        .onChange(of: model.deckTab) { _, _ in load() }
        .onReceive(refresh) { _ in
            if model.deckTab == .windows {
                model.requestWindows()
            }
        }
    }

    private func load() {
        // Shortcuts rarely change, they are only read when the tab is shown
        if model.deckTab == .windows {
            model.requestWindows()
        } else {
            model.requestBinds()
        }
    }

    private var currentItems: [Item] {
        switch model.deckTab {
        case .windows:
            var items = model.windows.map { window in
                Item(id: window.address,
                     lines: [window.windowClass.isEmpty ? window.title : window.windowClass,
                             window.title, "Escritorio \(window.workspace)"],
                     active: window.focused) {
                    model.focus(window)
                    dismiss()
                }
            }
            items.append(Item(id: "new-workspace", lines: ["+", "Escritorio nuevo"], isAdd: true) {
                model.newWorkspace()
                dismiss()
            })
            return items
        case .binds:
            return model.binds.map { bind in
                Item(id: "bind-\(bind.id)", lines: [bind.label, bind.keys]) {
                    model.run(bind)
                }
            }
        }
    }

    private func pages(_ items: [Item]) -> [[Item]] {
        stride(from: 0, to: items.count, by: perPage).map {
            Array(items[$0..<min($0 + perPage, items.count)])
        }
    }

    private func page(_ items: [Item]) -> some View {
        VStack {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                      spacing: 12) {
                ForEach(items) { item in
                    Button(action: item.action) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(item.lines.indices, id: \.self) { i in
                                line(item.lines[i], index: i, isAdd: item.isAdd)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                        .padding(12)
                        .background(item.active ? Color.accentColor.opacity(0.35) : Color(white: 0.15),
                                    in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 40)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func line(_ text: String, index: Int, isAdd: Bool) -> some View {
        switch index {
        case 0:
            Text(text)
                .font(isAdd ? .largeTitle : .headline)
                .lineLimit(1)
        case 1:
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        default:
            Text(text)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }
}
