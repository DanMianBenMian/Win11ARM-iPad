// Configuration screen. Firmware is picked from files already inside the
// app sandbox (Files app Share -> Windows, or Finder File Sharing).

import SwiftUI
import Foundation

@MainActor
struct Win11ConfigView: View {
    @ObservedObject var kiosk: Win11Kiosk
    let data: UTMData
    @Binding var isPresented: Bool

    @State private var draft: Win11Settings
    @State private var appFiles: [URL] = []
    @State private var scanInfo = "Not scanned yet"
    @State private var importError: String?
    @State private var snapshotInfo: String?
    @State private var isBusy = false

    private let resolutions = ["1024x768", "1280x800", "1600x900", "1920x1080"]
    private let maxMemoryMiB: Int
    private let allowed = ["iso", "img", "qcow2"]

    init(kiosk: Win11Kiosk, data: UTMData, isPresented: Binding<Bool>) {
        self.kiosk = kiosk
        self.data = data
        self._isPresented = isPresented
        self._draft = State(initialValue: kiosk.settings)
        let physicalMiB = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024))
        self.maxMemoryMiB = max(256, min(physicalMiB - 1024, 16384))
    }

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
                    LabeledContent("Guest") { Text("Windows 11 Pro (ARM64)").fontWeight(.semibold) }
                    LabeledContent("Engine") { Text("QEMU TCG interpreter · no JIT") }
                    LabeledContent("Target") { Text("iPadOS 27+ · A14+") }
                } header: { Text("SYSTEM") }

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
                } header: { Text("HARDWARE") }

                Section {
                    Toggle("Bridged network (NAT + port forwards)", isOn: $draft.bridgeNetwork)
                    Toggle("Audio (VirtIO sound)", isOn: $draft.audioEnabled)
                    Text("TPM is always off: UTM SE on iPadOS cannot provide swtpm reliably.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text("DEVICES") }

                Section {
                    LabeledContent("Firmware") {
                        Text(draft.imageName ?? kiosk.settings.imageName ?? "Not selected")
                            .lineLimit(1).foregroundStyle(.secondary)
                    }
                    Button("Refresh file list") { refreshFiles() }
                    Text(scanInfo).font(.caption2).foregroundStyle(.secondary)
                    if appFiles.isEmpty {
                        Text("No image found. In Files, share a .iso/.img/.qcow2 to Windows, or use Finder File Sharing to copy it into the Windows app, then Refresh.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(appFiles, id: \.self) { url in
                            Button {
                                use(url)
                            } label: {
                                HStack {
                                    Image(systemName: "opticaldisc")
                                    Text(url.lastPathComponent).lineLimit(1)
                                    Spacer()
                                    Text("\(sizeText(url))").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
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
                } header: { Text("FIRMWARE FILES") }

                Section {
                    Button("Save desktop snapshot") {
                        Task { @MainActor in
                            guard let vm = data.virtualMachines.first(where: {
                                $0.config?.information.name == Win11Kiosk.vmName
                            }), let wrapped = vm.wrapped else {
                                snapshotInfo = "No running VM to snapshot."
                                return
                            }
                            do {
                                _ = try await UTMSnapshotService.createSnapshot(title: "DesktopReady", on: wrapped)
                                snapshotInfo = "Saved. Next launch resumes at the desktop."
                            } catch {
                                snapshotInfo = error.localizedDescription
                            }
                        }
                    }
                    if let snapshotInfo {
                        Text(snapshotInfo).font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Reset configuration") {
                        kiosk.resetConfiguration()
                        isPresented = false
                    }
                    .foregroundStyle(.red)
                }
            }
            .navigationTitle("Windows")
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
            .onAppear { refreshFiles() }
        }
    }

    private func refreshFiles() {
        let fm = FileManager.default
        guard let docs = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            appFiles = []
            return
        }
        var found: [URL] = []
        for dir in [docs, docs.appendingPathComponent("Inbox", isDirectory: true)] {
            guard fm.fileExists(atPath: dir.path),
                  let subpaths = try? fm.subpathsOfDirectory(atPath: dir.path) else { continue }
            for sub in subpaths {
                let url = dir.appendingPathComponent(sub)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { continue }
                if allowed.contains(url.pathExtension.lowercased()), !found.contains(url) {
                    found.append(url)
                }
            }
        }
        appFiles = found.sorted { $0.lastPathComponent < $1.lastPathComponent }
        scanInfo = "Scanned Documents + Inbox recursively: \(appFiles.count) image file(s)"
    }

    private func sizeText(_ url: URL) -> String {
        guard let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber else { return "" }
        let gb = size.doubleValue / (1024 * 1024 * 1024)
        return gb >= 1 ? String(format: "%.1f GB", gb) : String(format: "%.0f MB", size.doubleValue / (1024 * 1024))
    }

    private func use(_ url: URL) {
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
