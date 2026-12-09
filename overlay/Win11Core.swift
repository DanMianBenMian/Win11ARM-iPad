// Win11ARM-iPad kiosk layer — injected into UTM SE (iOS-SE target).
// Everything here is compiled inside the UTM app target so it can use UTM's
// internal configuration, VM data and display APIs directly.

import AVFoundation
import Foundation
import SwiftUI
import UIKit

// MARK: - Settings

struct Win11Settings: Codable, Equatable {
    var memoryMiB: Int = 6144
    var cpuCount: Int = 2
    var resolution: String = "1280x800"
    var bridgeNetwork: Bool = true
    var audioEnabled: Bool = true
    var tpmEnabled: Bool = true
    var forceMulticore: Bool = true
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

    /// Returns the built-in image shipped inside the app, if present.
    func bundledImageURL() -> URL? {
        Bundle.main.url(forResource: "Win11ARM", withExtension: "iso")
            ?? Bundle.main.url(forResource: "Win11ARM", withExtension: "img")
            ?? Bundle.main.url(forResource: "Win11ARM", withExtension: "qcow2")
    }

    /// Resolves the image the VM should boot from, copying the bundled image
    /// into the app's Documents on first run so UTM can save it into the VM bundle.
    func resolvedImageURL() throws -> URL? {
        let dir = try imagesDirectory()
        if let name = settings.imageName {
            let url = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        if let bundled = bundledImageURL() {
            let name = "Win11ARM." + bundled.pathExtension
            let target = dir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.copyItem(at: bundled, to: target)
            }
            settings.imageName = name
            if let data = try? JSONEncoder().encode(settings) {
                defaults.set(data, forKey: settingsKey)
            }
            return target
        }
        return nil
    }

    /// Imports a user-provided image into the app sandbox.
    func importImage(from url: URL) throws -> URL {
        let didStart = url.startAccessingSecurityScopedResource()
        defer { if didStart { url.stopAccessingSecurityScopedResource() } }
        let dir = try imagesDirectory()
        let name = "Win11ARM-imported." + url.pathExtension.lowercased()
        let target = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) {
            try FileManager.default.removeItem(at: target)
        }
        try FileManager.default.copyItem(at: url, to: target)
        settings.imageName = name
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: settingsKey)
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
    private var lastVolume: Float = 0
    private var activated = false

    func start() {
        guard !activated else { return }
        activated = true
        let session = AVAudioSession.sharedInstance()
        #if !os(visionOS)
        try? session.setCategory(.playback, options: [.mixWithOthers])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif
        lastVolume = session.outputVolume
        observation = session.observe(\.outputVolume, options: [.old, .new]) { [weak self] audioSession, change in
            let newValue = audioSession.outputVolume
            let oldValue = change.oldValue ?? self?.lastVolume ?? newValue
            guard abs(newValue - oldValue) > 0.005 else { return }
            self?.lastVolume = newValue
            DispatchQueue.main.async {
                self?.didPress = true
            }
        }
    }

    func consume() {
        didPress = false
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
                Win11GateView(message: statusMessage, countdown: countdown)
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
                showConfig = true
            }
        }
        .onDisappear {
            bootTask?.cancel()
            bootTask = nil
        }
        .onChange(of: volume.didPress) { pressed in
            guard pressed else { return }
            volume.consume()
            // A volume press cancels the pending 5-second auto boot and opens config.
            bootTask?.cancel()
            bootTask = nil
            countdown = nil
            showConfig = true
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
                statusMessage = "Starting Windows 11 Pro ARM64…"
                data.run(vm: vm)
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func ensureVM() async throws {
        if data.virtualMachines.contains(where: {
            $0.config?.information.name == Win11Kiosk.vmName
        }) {
            return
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
