// Builds a Windows 11 Pro ARM64 QEMU machine using UTM's own configuration
// model. UTM automatically adds virtualization=on / gic-version=3 / split-wx=on
// for aarch64 TCG guests, which is what Windows ARM needs to boot without JIT.

import Foundation

@MainActor
enum Win11VMBuilder {
    static func makeConfiguration(settings: Win11Settings, imageURL: URL?) -> UTMQemuConfiguration {
        let config = UTMQemuConfiguration()

        var info = config.information
        info.name = Win11Kiosk.vmName
        info.notes = "Windows 11 Pro ARM64 · iPadOS 27 · TCG interpreter · JIT disabled"
        config.information = info

        var system = config.system
        system.architecture = .aarch64
        system.target = QEMUTarget_aarch64.virt
        // UTM's ARM default is cortex-a72; TCI cannot safely run thread=multi.
        system.cpu = QEMUCPU_aarch64.`default`
        system.cpuCount = min(max(settings.cpuCount, 1), 4)
        system.memorySize = min(max(settings.memoryMiB, 256), 16384)
        system.isForceMulticore = false
        // 64 MiB TCG translation buffer: large tb-size values fail to allocate
        // on iPadOS even when guest RAM itself is small.
        system.jitCacheSize = 64
        config.system = system

        var qemu = config.qemu
        qemu.hasUefiBoot = true
        // UTM SE on iPadOS cannot reliably provide swtpm; enabling it makes
        // the guest fail TPM access and kills the process. tiny11 does not
        // need TPM because LabConfig bypass is baked into the installer.
        qemu.hasTPMDevice = false
        qemu.hasRNGDevice = true
        qemu.hasBalloonDevice = true
        qemu.hasPreloadedSecureBootKeys = false
        qemu.hasPS2Controller = false
        qemu.hasHypervisor = false
        qemu.hasTSO = false
        // Leave highmem alone: UTM's iOS 27 path intentionally keeps the
        // default and its QEMU fork already patches the PCIe MMIO window.
        qemu.machinePropertyOverride = nil
        // Avoid emitting refresh_rate=... onto virtio-ramfb while debugging.
        qemu.hostRefreshRate = nil
        qemu.additionalArguments = []
        config.qemu = qemu

        var disk = UTMQemuConfigurationDrive()
        disk.imageType = .disk
        // UTM's aarch64 virt default. NVMe is non-migratable and blocks
        // savevm/loadvm, so it cannot be used with the desktop snapshot.
        disk.interface = .virtio
        disk.interfaceVersion = UTMQemuConfigurationDrive.latestInterfaceVersion
        disk.sizeMib = min(max(settings.diskSizeGiB, 16), 512) * 1024
        disk.isReadOnly = false
        disk.isExternal = false
        disk.isRawImage = false
        disk.imageURL = nil

        // Firmware is chosen by the user in the config screen. Never add a CD
        // drive without an image: an internal drive with no imageName cannot
        // be decoded from config.plist and is a likely launch-crash source.
        var drives = [disk]
        if let imageURL {
            // Same initializer UTM's own Windows wizard uses: correct CD
            // interface and external-drive flags for aarch64 virt.
            var installer = UTMQemuConfigurationDrive(
                forArchitecture: .aarch64,
                target: QEMUTarget_aarch64.virt,
                isExternal: true
            )
            installer.imageURL = imageURL
            drives.append(installer)
        }
        config.drives = drives

        var display = UTMQemuConfigurationDisplay()
        // UTM's own default for aarch64 virt. virtio-gpu-device on TCG makes
        // SPICE fail with QEMU exit -1; virtio-ramfb is the supported path.
        display.hardware = QEMUDisplayDevice_aarch64.virtio_ramfb
        // Must stay nil: UTM emits vgamem_mb when this is non-nil, but
        // virtio-ramfb does not register that property in the TCI QEMU.
        display.vgaRamMib = nil
        display.isDynamicResolution = false
        display.upscalingFilter = .linear
        display.downscalingFilter = .linear
        config.displays = [display]

        var network = UTMQemuConfigurationNetwork()
        network.mode = settings.bridgeNetwork ? .emulated : .emulated
        // virt machine default in UTM; e1000e is a PCI NIC not present on virt.
        network.hardware = QEMUNetworkDevice_aarch64.virtio_net_pci
        network.isIsolateFromHost = false
        if settings.bridgeNetwork {
            var rdp = UTMQemuConfigurationPortForward()
            rdp.protocol = .tcp
            rdp.hostPort = 3389
            rdp.guestPort = 3389
            var ssh = UTMQemuConfigurationPortForward()
            ssh.protocol = .tcp
            ssh.hostPort = 2222
            ssh.guestPort = 22
            network.portForward = [rdp, ssh]
        } else {
            network.portForward = []
        }
        config.networks = [network]

        if settings.audioEnabled {
            var sound = UTMQemuConfigurationSound()
            // virt machine default; virtio-sound-device is not available here.
            sound.hardware = QEMUSoundDevice_aarch64.intel_hda
            config.sound = [sound]
        } else {
            config.sound = []
        }

        var input = config.input
        input.usbBusSupport = .usb3_0
        input.hasUsbSharing = false
        config.input = input

        return config
    }
}
