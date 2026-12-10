// Configuration screen shown on first launch and whenever the gate is tapped.

import SwiftUI
import UniformTypeIdentifiers
import Foundation

@MainActor
struct Win11ConfigView: View {
    @ObservedObject var kiosk: Win11Kiosk
    let data: UTMData
    @Binding var isPresented: Bool

    @State private var draft: Win11Settings
    @State private var showImporter = false
    @State private var importError: String?
    @State private var isBusy = false
    // UTM's shim must live in the topmost presented screen; an importer on
    // the covered root view silently does nothing on iPadOS 27 beta 2.
    @StateObject private var fileShim = GlobalFileImporterShim()

    private let resolutions = ["1024x768", "1280x800", "1600x900", "1920x1080"]
    private let maxMemoryMiB: Int

    init(kiosk: Win11Kiosk, data: UTMData, isPresented: Binding<Bool>) {
        self.kiosk = kiosk
        self.data = data
        self._isPresented = isPresented
        self._draft = State(initialValue: kiosk.settings)
        let physicalMiB = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
        self.maxMemoryMiB = max(256, min(physicalMiB - 1024, 16384))
    }

    /// Never below 16 GiB, and never below the selected firmware's own size.
    private var minDiskGiB: Int {
        var minimum = 16
        if let name = draft.imageName ?? kiosk.settings.imageName,
           let url = try? kiosk.imagesDirectory().appendingPathComponent(name),
           let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let bytes = attrs[.size] as? NSNumber {
            minimum = max(minimum, Int(ceil(bytes.doubleValue / (1024 * 1024 * 1024))))
        }
        return minimum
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
                            set: { draft.memoryMiB = Int(($0 / 256).rounded()) * 256 }
                        ), in: 256...Double(maxMemoryMiB), step: 256)
                        Text("256 MiB minimum; maximum \(maxMemoryMiB) MiB from this device's RAM.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("Disk capacity", selection: $draft.diskSizeGiB) {
                        ForEach([32, 64, 128, 256], id: \.self) { Text("\($0) GiB").tag($0) }
                    }
                    HStack {
                        Text("Custom (GiB)")
                        TextField("\(minDiskGiB)", value: $draft.diskSizeGiB, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                    }
                    Text("Minimum \(minDiskGiB) GiB: at least 16 GiB and never smaller than the selected image.")
                        .font(.caption).foregroundStyle(.secondary)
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
                    Text("Guest ports 3389 (RDP) and 22 (SSH) are forwarded to the iPad host.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Audio (VirtIO sound)", isOn: $draft.audioEnabled)
                    Text("TPM is always off: UTM SE on iPadOS cannot provide swtpm reliably. The tiny11 installer bypasses the TPM check.")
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
                    Text("Select a Windows 11 ARM64 .iso, .img or .qcow2 from the Files app.")
                        .font(.caption).foregroundStyle(.secondary)
                    if isBusy {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Copying image into the sandbox… keep this screen open.")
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
            // UTM's own GlobalFileImporter workaround for iPadOS beta 2.
            .globalFileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
                switch result {
                case .success(let url):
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
        // The importer itself must be presented by this fullScreenCover's
        // topmost view, not by the covered root view.
        .environmentObject(fileShim)
        .fileImporter(isPresented: $fileShim.isPresented,
                      allowedContentTypes: fileShim.allowedContentTypes,
                      onCompletion: fileShim.onCompletion)
    }

    private func save() {
        var fixed = draft
        fixed.memoryMiB = min(max(fixed.memoryMiB, 256), maxMemoryMiB)
        fixed.diskSizeGiB = min(max(fixed.diskSizeGiB, minDiskGiB), 512)
        isBusy = true
        kiosk.commit(fixed)
        isBusy = false
        isPresented = false
    }
}
