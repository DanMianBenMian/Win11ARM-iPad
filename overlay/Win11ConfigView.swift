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
                    Text("TPM is disabled: UTM SE on iPadOS cannot provide swtpm reliably. The tiny11 installer bypasses the TPM check.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("DEVICES")
                }

                Section {
                    LabeledContent("Firmware") {
                        Text(draft.imageName ?? kiosk.settings.imageName ?? "Not selected")
                            .lineLimit(1).foregroundStyle(.secondary)
                    }
                    Button("Choose firmware / image…") { showImporter = true }
                    Text("Select a Windows 11 ARM64 .iso, .img or .qcow2 from the Files app. The image is copied into the app sandbox and is not bundled in the IPA.")
                        .font(.caption).foregroundStyle(.secondary)
                    if isBusy {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Copying image into the app sandbox… keep this screen open.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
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
        }
        // Attach the importer to the outermost view, not the Form inside the
        // NavigationStack. Inside a fullScreenCover the navigation layer can
        // swallow the presentation, which looks like "selecting does nothing".
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { @MainActor in
                    isBusy = true
                    defer { isBusy = false }
                    do {
                        let imported = try await kiosk.importImage(from: url)
                        draft.imageName = imported.lastPathComponent
                        importError = nil
                    } catch {
                        importError = error.localizedDescription
                    }
                }
            case .failure(let error):
                importError = error.localizedDescription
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
