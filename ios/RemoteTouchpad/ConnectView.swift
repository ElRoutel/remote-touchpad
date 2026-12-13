import SwiftUI
import UIKit
import TouchpadCore

struct ConnectView: View {
    @EnvironmentObject private var model: AppModel
    @State private var text = ""
    @State private var scanning = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("En tu PC corre remote-touchpad. Escanea el código QR que muestra o pega la dirección que imprime, por ejemplo http://192.168.1.235:47100/#clave.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Section("Dirección") {
                    TextField("http://IP:47100/#clave", text: $text, axis: .vertical)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                    Button {
                        if let pasted = UIPasteboard.general.string {
                            text = pasted
                        }
                    } label: {
                        Label("Pegar", systemImage: "doc.on.clipboard")
                    }
                    Button {
                        scanning = true
                    } label: {
                        Label("Escanear QR", systemImage: "qrcode.viewfinder")
                    }
                }
                if let problem {
                    Section {
                        Text(problem).foregroundStyle(.red)
                    }
                }
                Section {
                    Button("Conectar") { connect(text) }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Remote Touchpad")
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    QRScannerView { code in
                        scanning = false
                        text = code
                        connect(code)
                    }
                    .ignoresSafeArea()
                    .navigationTitle("Escanear QR")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancelar") { scanning = false }
                        }
                    }
                }
            }
        }
    }

    private func connect(_ value: String) {
        guard let address = ServerAddress(string: value) else {
            problem = "No entiendo esa dirección. Debe verse como http://IP:PUERTO/#clave, con la clave después del #."
            return
        }
        problem = nil
        model.use(address)
    }
}
