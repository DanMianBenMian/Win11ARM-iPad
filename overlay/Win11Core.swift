// Win11ARM-iPad kiosk layer — injected into UTM SE (iOS-SE target).
// Everything here is compiled inside the UTM app target so it can use UTM's
// internal configuration, VM data and display APIs directly.

import AVFoundation
import Foundation
import SwiftUI
import UIKit

// MARK: - Settings

struct Win11Settings: Codable, Equatable {
    var memoryMiB: Int = 2048
    var diskSizeGiB: Int = 64
    var cpuCount: Int = 1
    var resolution: String = "1280x800"
    var bridgeNetwork: Bool = true
    var audioEnabled: Bool = false
    var tpmEnabled: Bool = false
    var forceMulticore: Bool = false
    var imageName: String?
}

@MainActor
final class Win11Kiosk: ObservableObject {
    static let vmName = "Windows 11 Pro ARM64"
    private let defaults = UserDefaults.standard
    private let configuredKey = "Win11ARM.isConfigured"
    private let settingsKey = "Win11ARM.settings"

    @Published var settings: Win11Settings
    @Published var isConfigured: Bool
    @Published var configRevision: Int = 0
    @Published var lastMessage: String?

    init() {
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(Win11Settings.self, from: data) {
            settings = decoded
        } else {
            settings = Win11Settings()
        }
        isConfigured = UserDefaults.standard.bool(forKey: configuredKey)
    }

    func commit(_ newSettings: Win11Settings) {
        settings = newSettings
        if let data = try? JSONEncoder().encode(newSettings) {
            defaults.set(data, forKey: settingsKey)
        }
        defaults.set(true, forKey: configuredKey)
        isConfigured = true
        configRevision += 1
    }

    func resetConfiguration() {
        defaults.removeObject(forKey: configuredKey)
        isConfigured = false
        configRevision += 1
    }

    /// Location for a user-imported or app-bundled guest image.
    func imagesDirectory() throws -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Win11ARMImages", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// Firmware is no longer bundled. The user selects it in the config screen.
    func resolvedImageURL() throws -> URL? {
        guard let name = settings.imageName else { return nil }
        let url = try imagesDirectory().appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Imports a user-provided image into the app sandbox. The copy runs off
    /// the MainActor: a multi-gigabyte synchronous copy blocks SwiftUI and
    /// gets the process killed by the iOS watchdog (looks like "no response").
    func importImage(from url: URL) async throws -> URL {
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        let dir = try imagesDirectory()
        let ext = url.pathExtension.lowercased()
        let name = "Win11ARM-imported." + (ext.isEmpty ? "iso" : ext)
        let target = dir.appendingPathComponent(name)
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: url, to: target)
        }.value
        await MainActor.run {
            settings.imageName = name
            if let data = try? JSONEncoder().encode(settings) {
                defaults.set(data, forKey: settingsKey)
            }
        }
        return target
    }
}

// MARK: - Volume-key gate

/// Detects hardware volume button presses without private APIs by observing
/// the shared audio session's outputVolume. Works on iPadOS with a hardwired
/// keyboard as well as with the on-screen音量 controls.
@MainActor
final class Win11VolumeKeyDetector: NSObject, ObservableObject {
    @Published var didPress = false
    private var observation: NSKeyValueObservation?
    private var volumeNote: NSObjectProtocol?
    private var lastButtonPress: Date?
    private var activated = false

    func start() {
        guard !activated else { return }
        activated = true
        let session = AVAudioSession.sharedInstance()
        #if !os(visionOS)
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        // Primary: the system volume-change notification carries a reason.
        // "VolumeChangeViaVolumeButton" is emitted only by physical buttons.
        volumeNote = NotificationCenter.default.addObserver(
            forName: Notification.Name("AVSystemController_SystemVolumeDidChangeNotification"),
            object: nil, queue: .main
        ) { [weak self] note in
            let reason = note.userInfo?["AVSystemController_ChangeReason"] as? String ?? ""
            guard reason.contains("VolumeButton") else { return }
            Task { @MainActor in
                self?.lastButtonPress = Date()
                self?.didPress = true
            }
        }

        // Fallback for beta builds that omit the reason key: volume delta.
        // Suppressed for 1s after a confirmed physical-button event.
        observation = session.observe(\.outputVolume, options: [.old, .new]) { [weak self] audioSession, change in
            guard let oldValue = change.oldValue else { return }
            let newValue = audioSession.outputVolume
            guard abs(newValue - oldValue) > 0.005 else { return }
            Task { @MainActor in
                guard let self else { return }
                if let last = self.lastButtonPress, Date().timeIntervalSince(last) < 1.0 { return }
                self.didPress = true
            }
        }
    }

    func consume() {
        didPress = false
    }

    deinit {
        if let volumeNote {
            NotificationCenter.default.removeObserver(volumeNote)
        }
    }
}

// MARK: - Root flow

@MainActor
struct Win11RootView: View {
    let data: UTMData
    @StateObject private var kiosk = Win11Kiosk()
    @StateObject private var volume = Win11VolumeKeyDetector()
    @State private var showConfig = false
    @State private var session: VMSessionState?
    @State private var identifier: VMSessionState.WindowID?
    @State private var bootstrapped = false
    @State private var statusMessage = "Booting Windows 11 Pro ARM64…"
    @State private var countdown: Int? = nil
    @State private var bootTask: Task<Void, Never>?

    private let created = NotificationCenter.default.publisher(for: .vmSessionCreated)
    private let ended = NotificationCenter.default.publisher(for: .vmSessionEnded)

    var body: some View {
        ZStack {
            if let session, let identifier {
                VMWindowView(id: identifier, isInteractive: true)
                    .environmentObject(session)
            } else {
                Win11GateView(message: statusMessage, countdown: countdown, onConfigure: openConfig)
            }
        }
        .fullScreenCover(isPresented: $showConfig) {
            Win11ConfigView(kiosk: kiosk, data: data, isPresented: $showConfig)
                .environmentObject(data)
        }
        .onAppear {
            volume.start()
            if kiosk.isConfigured {
                scheduleBoot(after: 5)
            } else {
                statusMessage = "Press any volume button to configure."
                // Presenting a fullScreenCover from within onAppear can crash
                // SwiftUI on iPadOS 27; defer to the next run-loop turn.
                Task { @MainActor in
                    showConfig = true
                }
            }
        }
        .onDisappear {
            bootTask?.cancel()
            bootTask = nil
        }
        .onChange(of: volume.didPress) { pressed in
            guard pressed else { return }
            volume.consume()
            openConfig()
        }
        .onChange(of: kiosk.configRevision) { _ in
            bootTask?.cancel()
            bootTask = nil
            countdown = nil
            bootstrapped = false
            bootstrap()
        }
        .onReceive(created) { output in
            guard let newSession = output.userInfo?["Session"] as? VMSessionState else { return }
            withAnimation {
                session = newSession
                identifier = newSession.newWindow().windowID
            }
        }
        .onReceive(ended) { output in
            guard let oldSession = output.userInfo?["Session"] as? VMSessionState,
                  oldSession == session else { return }
            withAnimation {
                session = nil
                identifier = nil
            }
            statusMessage = "Windows stopped. Press any volume button to configure."
        }
    }

    /// Tap, on-screen button, or volume-key fallback all land here.
    private func openConfig() {
        bootTask?.cancel()
        bootTask = nil
        countdown = nil
        showConfig = true
    }

    /// Waits for a volume-key interruption before booting. Each tick updates
    /// the black gate screen so the user can see the deadline.
    private func scheduleBoot(after seconds: Int) {
        bootTask?.cancel()
        bootTask = Task { @MainActor in
            for remaining in stride(from: seconds, through: 1, by: -1) {
                guard !Task.isCancelled else { return }
                countdown = remaining
                do {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            countdown = nil
            bootTask = nil
            bootstrap()
        }
    }

    private func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        if !kiosk.isConfigured {
            statusMessage = "Press any volume button to configure."
            showConfig = true
            return
        }
        Task { @MainActor in
            do {
                try await ensureVM()
                guard let vm = data.virtualMachines.first(where: {
                    $0.config?.information.name == Win11Kiosk.vmName
                }) ?? data.virtualMachines.first else {
                    statusMessage = "No virtual machine is available."
                    return
                }
                // A snapshot taken at the desktop resumes instead of booting.
                // This skips the slow interpreter path on every later launch.
                let snapshotList = VMSnapshotList.list(for: vm)
                if let ready = snapshotList.snapshots.first(where: { $0.title == "DesktopReady" }) {
                    statusMessage = "Restoring Windows desktop snapshot…"
                    try? await snapshotList.restore(ready)
                }
                statusMessage = "Starting Windows 11 Pro ARM64…"
                data.run(vm: vm)
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func ensureVM() async throws {
        // A VM created by an older build may still have TPM enabled and will
        // crash the app on launch. Drop it so the corrected config is rebuilt.
        if let stale = data.virtualMachines.first(where: {
            $0.config?.information.name == Win11Kiosk.vmName
        }) {
            let oldConfig = stale.config as? UTMQemuConfiguration
            let badTPM = oldConfig?.qemu.hasTPMDevice == true
            let badDisplay = oldConfig?.displays.first?.hardware.rawValue != QEMUDisplayDevice_aarch64.virtio_ramfb.rawValue
            if badTPM || badDisplay {
                // Old VMs carry the broken virtio-gpu/e1000e device combo.
                try await data.delete(vm: stale)
            } else {
                return
            }
        }
        let image = try kiosk.resolvedImageURL()
        let config = Win11VMBuilder.makeConfiguration(settings: kiosk.settings, imageURL: image)
        _ = try await data.create(config: config)
    }
}

// MARK: - Black gate screen

@MainActor
struct Win11GateView: View {
    let message: String
    let countdown: Int?
    let onConfigure: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "windows")
                    .font(.system(size: 46, weight: .thin))
                    .foregroundStyle(.white.opacity(0.55))
                Text("Press any volume button to configure.")
                    .font(.system(size: 20, weight: .semibold, design: .default))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                if let countdown {
                    Text("Booting in \(countdown)s")
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                }
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                Text("Windows 11 Pro (ARM64) · iPadOS 27+ · A14+\nAOT + interpreter · JIT disabled")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.35))
                    .multilineTextAlignment(.center)
                    .padding(.top, 24)
            }
            .padding(32)
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
    }
}
