// Configuration screen shown on first launch and whenever the gate is tapped.

import SwiftUI
import UIKit

// SwiftUI's .fileImporter can be swallowed by a fullScreenCover on iPadOS 27.
// Present UIDocumentPickerViewController directly instead.
private final class Win11DocumentPickerDelegate: NSObject, UIDocumentPickerDelegate, ObservableObject {
    var onPick: ((URL) -> Void)?

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        onPick?(url)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {}
}

private extension UIApplication {
    var winTopViewController: UIViewController? {
        connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }?
            .rootViewController
    }
}

@MainActor
struct Win11ConfigView: View {
    @ObservedObject var kiosk: Win11Kiosk
    let data: UTMData
    @Binding var isPresented: Bool

    @State private var draft: Win11Settings
    @State private var importError: String?
    @State private var isBusy = false
    @StateObject private var pickerDelegate = Win11DocumentPickerDelegate()

    private let resolutions = ["1024x768", "1280x800", "1600x900", "1920x1080"]
    private let maxMemoryMiB: Int

    init(kiosk: Win11Kiosk, data: UTMData, isPresented: Binding<Bool>) {
        self.kiosk = kiosk
        self.data = data
        self._isPresented = isPresented
        self._draft = State(initialValue: kiosk.settings)
        // Leave headroom for iPadOS; cap at 16 GiB (UTM's practical ceiling).
        let physicalMiB = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
        self.maxMemoryMiB = max(256, min(physicalMiB - 1024, 16384))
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
                        ), in: 256...Double(maxMemoryMiB), step: 256)
                        Text("Higher values are safer for Windows; the iPad may terminate the app if overallocated.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("Disk capacity", selection: $draft.diskSizeGiB) {
                        ForEach([32, 64, 128, 256], id: \.self) { Text("\($0) GiB").tag($0) }
                    }
                    Text("Virtual disk size, allocated on first boot. 32 GiB minimum for Windows 11.")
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
                    Button("Choose firmware / image…") { presentPicker() }
                    Text("Select a Windows 11 ARM64 .iso, .img or .qcow2 from the Files app. The image is copied into the app sandbox.")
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
        }
    }

    private func presentPicker() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = pickerDelegate
        pickerDelegate.onPick = { url in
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
        }
        UIApplication.shared.winTopViewController?.present(picker, animated: true)
    }

    private func save() {
        isBusy = true
        kiosk.commit(draft)
        isBusy = false
        isPresented = false
    }
}
