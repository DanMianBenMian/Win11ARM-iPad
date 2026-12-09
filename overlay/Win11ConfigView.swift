// Configuration screen shown on first launch and whenever a volume key is pressed.

import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct Win11ConfigView: View {
    @ObservedObject var kiosk: Win11Kiosk
    let data: UTMData
    @Binding var isPresented: Bool

    @State private var draft: Win11Settings
    @State private var showImporter = false
    @State private var importError: String?
    @State private var isBusy = false

    private let resolutions = ["1024x768", "1280x800", "1600x900", "1920x1080"]

    init(kiosk: Win11Kiosk, data: UTMData, isPresented: Binding<Bool>) {
        self.kiosk = kiosk
        self.data = data
        self._isPresented = isPresented
        self._draft = State(initialValue: kiosk.settings)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Guest") {
                        Text("Windows 11 Pro (ARM64)").fontWeight(.semibold)
                    }
                    LabeledContent("Engine") {
                        Text("QEMU TCG interpreter · no JIT")
                    }
                    LabeledContent("Target") {
                        Text("iPadOS 27+ · A14+")
                    }
                } header: {
                    Text("SYSTEM")
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Memory")
                            Spacer()
                            Text("\(draft.memoryMiB) MiB").foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(
                            get: { Double(draft.memoryMiB) },
                            set: { draft.memoryMiB = Int(($0 / 512).rounded()) * 512 }
                        ), in: 2048...16384, step: 512)
                        Text("Higher values are safer for Windows; the iPad may terminate the app if overallocated.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("CPU cores", selection: $draft.cpuCount) {
                        Text("Auto (1)").tag(0)
                        Text("1 core").tag(1)
                        Text("2 cores").tag(2)
                        Text("3 cores").tag(3)
                        Text("4 cores").tag(4)
                    }
                    Toggle("Force multicore (TCG)", isOn: $draft.forceMulticore)
                    Picker("Resolution", selection: $draft.resolution) {
                        ForEach(resolutions, id: \.self) { Text($0).tag($0) }
                    }
                } header: {
                    Text("HARDWARE")
                }

                Section {
                    Toggle("Bridged network (NAT + port forwards)", isOn: $draft.bridgeNetwork)
                    Text("Guest ports 3389 (RDP) and 22 (SSH) are forwarded to the iPad host. External keyboards and mice are handled by UTM's USB/HID layer.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Audio (VirtIO sound)", isOn: $draft.audioEnabled)
                    Toggle("TPM 2.0 + Secure Boot keys", isOn: $draft.tpmEnabled)
                } header: {
                    Text("DEVICES")
                }

                Section {
                    LabeledContent("Image") {
                        Text(kiosk.settings.imageName ?? "Not configured")
                            .lineLimit(1).foregroundStyle(.secondary)
                    }
                    Button("Import guest image…") { showImporter = true }
                    Text("A Windows 11 ARM64 image is bundled with the app when available. You can replace it with a local .img or .qcow2 file.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let importError {
                        Text(importError).font(.caption).foregroundStyle(.red)
                    }
                } header: {
                    Text("IMAGE")
                }

                Section {
                    Button("Reset configuration") {
                        kiosk.resetConfiguration()
                        isPresented = false
                    }
                    .foregroundStyle(.red)
                }
            }
            .navigationTitle("Configure Windows 11")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save & Boot") { save() }
                        .fontWeight(.semibold)
                        .disabled(isBusy)
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [
                UTType(filenameExtension: "img") ?? .data,
                UTType(filenameExtension: "qcow2") ?? .data
            ], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        let name = try kiosk.importImage(from: url).lastPathComponent
                        draft.imageName = name
                        importError = nil
                    } catch {
                        importError = error.localizedDescription
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
        }
    }

    private func save() {
        isBusy = true
        kiosk.commit(draft)
        isBusy = false
        isPresented = false
    }
}
