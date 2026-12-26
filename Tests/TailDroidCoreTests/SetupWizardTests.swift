import Foundation
import Testing
@testable import TailDroidCore

@MainActor
final class SetupWizardTests {
    private let tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidSetupWizardTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    @Test
    func fullNineStepUSBInitialSetupAndWirelessVerificationAfterUSBRemoval() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )
        let connectionManager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )
        let wizard = SetupWizardCoordinator(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            connectionManager: connectionManager
        )

        let usbSerial = "USB_PIXEL_001"
        let tailscaleIP = "100.88.77.66"
        let wirelessTarget = "\(tailscaleIP):5555"

        let androidPeer = TailscalePeer(
            id: "node-android",
            hostName: "pixel-8",
            dnsName: "pixel-8.tailnet.ts.net.",
            tailscaleIPs: [tailscaleIP],
            online: true,
            os: "android"
        )
        tailscale.setStatus(
            TailscaleStatus(
                backendState: "Running",
                selfPeer: TailscalePeer(
                    id: "node-mac",
                    hostName: "macbook",
                    dnsName: "macbook.tailnet.ts.net.",
                    tailscaleIPs: ["100.64.0.2"],
                    online: true,
                    os: "macOS"
                ),
                peers: [androidPeer]
            )
        )

        adb.setDevices([
            ADBDeviceInfo(serial: usbSerial, authState: .authorized, model: "Pixel_8")
        ])
        adb.setProperty(usbSerial, for: usbSerial, property: "ro.serialno")
        adb.setProperty("Pixel 8", for: usbSerial, property: "ro.product.model")
        adb.setProperty(usbSerial, for: wirelessTarget, property: "ro.serialno")
        adb.setProperty("Pixel 8", for: wirelessTarget, property: "ro.product.model")
        adb.setBootID("boot-uuid-1", for: wirelessTarget)

        // Step 1: detectUSB
        #expect(wizard.currentStep == .detectUSB)
        #expect(await wizard.detectUSBDevice())
        #expect(wizard.currentStep == .verifyAuthorization)
        #expect(wizard.detectedUSBDevice?.serial == usbSerial)

        // Step 2: verifyAuthorization
        #expect(await wizard.verifyAuthorization())
        #expect(wizard.currentStep == .verifyTailscale)
        #expect(wizard.hardwareSerial == usbSerial)
        #expect(wizard.deviceModel == "Pixel 8")

        // Step 3: verifyTailscale
        #expect(await wizard.verifyTailscale())
        #expect(wizard.currentStep == .wirelessPairing)
        #expect(wizard.selectedTailscalePeer?.id == androidPeer.id)

        // Step 4: wirelessPairing (via USB `adb tcpip 5555`)
        #expect(await wizard.pairViaTCPIP(port: 5555))
        #expect(wizard.currentStep == .configureWirelessADB)
        #expect(adb.enableTCPIPCalls.count == 1)
        #expect(adb.enableTCPIPCalls.first?.serial == usbSerial)
        #expect(adb.enableTCPIPCalls.first?.port == 5555)

        // Step 5: configureWirelessADB
        #expect(await wizard.configureWirelessADB())
        #expect(wizard.currentStep == .saveConfiguration)
        #expect(wizard.wirelessTarget == wirelessTarget)
        #expect(adb.connectCalls.last?.host == tailscaleIP)
        #expect(adb.connectCalls.last?.port == 5555)

        // Step 6: saveConfiguration
        #expect(await wizard.saveConfiguration(customName: "My Pixel 8"))
        #expect(wizard.currentStep == .verifyScrcpy)
        #expect(wizard.savedDevice?.name == "My Pixel 8")
        #expect(wizard.savedDevice?.tailscaleIP == tailscaleIP)
        #expect(wizard.savedDevice?.lastBootID == "boot-uuid-1")

        // Step 7: verifyScrcpy
        #expect(await wizard.verifyScrcpy())
        #expect(wizard.currentStep == .verifyWirelessWithoutUSB)
        #expect(scrcpy.launchCalls.count == 1)
        #expect(scrcpy.launchCalls.first?.target == wirelessTarget)
        #expect(scrcpy.stopCalls == [wirelessTarget])

        // Step 8: verifyWirelessWithoutUSB must fail while USB is still attached.
        #expect(await !wizard.verifyWirelessWithoutUSB())
        #expect(wizard.isUSBPresent)
        #expect(wizard.currentStep == .verifyWirelessWithoutUSB)

        // Simulate unplugging USB while Tailscale wireless ADB remains connected.
        adb.setDevices([
            ADBDeviceInfo(serial: wirelessTarget, authState: .authorized)
        ])
        #expect(await wizard.verifyWirelessWithoutUSB())
        #expect(!wizard.isUSBPresent)
        #expect(wizard.currentStep == .complete)

        // Step 9: complete
        let completedDevice = try #require(await wizard.completeSetup(connectInManager: true))
        #expect(completedDevice.isPaired)
        #expect(connectionManager.devices.count == 1)
        #expect(
            connectionManager.states[completedDevice.id] ==
                .connected(mode: .tailscale, target: wirelessTarget)
        )

        // Persisted in EncryptedConfigStore
        let persisted = try store.loadDevices()
        #expect(persisted.count == 1)
        #expect(persisted.first?.id == completedDevice.id)
    }

    @Test
    func setupWizardRejectsPublicIPInWirelessCodePairing() async {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )
        let wizard = SetupWizardCoordinator(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store
        )

        let ok = await wizard.pairViaWirelessCode(
            host: "8.8.8.8",
            pairingPort: 37123,
            code: "123456"
        )
        #expect(!ok)
        #expect(adb.pairCalls.isEmpty)
        #expect(wizard.errorMessage != nil)
    }
}
