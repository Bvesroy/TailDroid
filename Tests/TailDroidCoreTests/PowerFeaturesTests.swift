import Foundation
import Testing
@testable import TailDroidCore

@Suite("PowerFeaturesTests")
struct PowerFeaturesTests {
    @Test
    func scrcpyBuildArgumentsVirtualDisplayUHIDAndGamepad() {
        var prefs = DisplayPreferences.default
        prefs.virtualDisplayEnabled = true
        prefs.hidInputMode = .uhid
        prefs.gamepadEnabled = true

        let args = ScrcpyManager.buildArguments(target: "10.147.15.231:5555", preferences: prefs)
        #expect(args.contains("--new-display=1920x1080/240"))
        #expect(args.contains("--keyboard=uhid"))
        #expect(args.contains("--mouse=uhid"))
        #expect(args.contains("--gamepad=uhid"))
    }

    @Test
    func adbClientParsesCallLogContactsAndCallState() {
        let callLogOutput = """
        Row: 0 _id=42, number=+15551234567, name=Alice, type=1, date=1735200000000
        Row: 1 _id=41, number=9876543210, name=NULL, type=2, date=1735190000000
        """
        let logs = ADBClient.parseCallLog(from: callLogOutput, limit: 10)
        #expect(logs.count == 2)
        #expect(logs[0].name == "Alice")
        #expect(logs[0].number == "+15551234567")
        #expect(logs[1].name == nil)

        let contactsOutput = """
        Row: 0 _id=10, display_name=Bob Smith, data1=+15559876543
        Row: 1 _id=11, display_name=Alice, data1=+15551234567
        """
        let contacts = ADBClient.parseContacts(from: contactsOutput, limit: 20)
        #expect(contacts.count == 2)
        #expect(contacts[0].name == "Alice")
        #expect(contacts[1].name == "Bob Smith")

        let ringingDump = """
          mCallState=1
          mCallIncomingNumber=+15550001111
        """
        #expect(ADBClient.parseCallState(from: ringingDump) == .ringing(number: "+15550001111"))
        #expect(ADBClient.parseCallState(from: "mCallState=2") == .offhook)
        #expect(ADBClient.parseCallState(from: "mCallState=0") == .idle)
    }

    @Test
    func adbClientCallControlAndAppManagerCommands() async throws {
        let runner = MockProcessRunner()
        let adb = ADBClient(processRunner: runner, adbPath: "/opt/homebrew/bin/adb")

        try await adb.answerCall(target: "10.147.15.231:5555")
        try await adb.sendDTMF(target: "10.147.15.231:5555", digit: "1")
        try await adb.forceStopPackage(target: "10.147.15.231:5555", packageName: "com.whatsapp")
        try await adb.uninstallPackage(target: "10.147.15.231:5555", packageName: "com.example.test")
        _ = try await adb.fetchLogcat(target: "10.147.15.231:5555", lines: 50)

        let calls = runner.runCalls
        #expect(calls.count == 5)
        #expect(calls[0].arguments == ["-s", "10.147.15.231:5555", "shell", "input", "keyevent", "5"])
        #expect(calls[1].arguments == ["-s", "10.147.15.231:5555", "shell", "input", "text", "1"])
        #expect(calls[2].arguments == ["-s", "10.147.15.231:5555", "shell", "am", "force-stop", "com.whatsapp"])
        #expect(calls[3].arguments == ["-s", "10.147.15.231:5555", "uninstall", "com.example.test"])
        #expect(calls[4].arguments == ["-s", "10.147.15.231:5555", "logcat", "-d", "-t", "50"])
    }

    @Test
    func adbClientParseCallLogDeduplicatesDualSIMRows() {
        let callLogOutput = """
        Row: 0 _id=1782, number=+15551234567, name=Alice, type=1, date=1735200001000
        Row: 1 _id=1783, number=5551234567, name=Alice, type=1, date=1735200002500
        Row: 2 _id=1781, number=+15551234567, name=Alice, type=2, date=1735200001000
        Row: 3 _id=1780, number=+15559876543, name=Bob, type=1, date=1735190000000
        """
        let logs = ADBClient.parseCallLog(from: callLogOutput, limit: 10)
        #expect(logs.count == 3)
        #expect(logs[0].id == "1782")
        #expect(logs[1].id == "1781")
        #expect(logs[2].id == "1780")
    }

    @Test
    func adbClientMimeTypeMapping() {
        #expect(ADBClient.mimeType(forPath: "/sdcard/DCIM/photo.png") == "image/png")
        #expect(ADBClient.mimeType(forPath: "/sdcard/DCIM/photo.jpg") == "image/jpeg")
        #expect(ADBClient.mimeType(forPath: "/sdcard/DCIM/photo.JPEG") == "image/jpeg")
        #expect(ADBClient.mimeType(forPath: "/sdcard/DCIM/photo.webp") == "image/webp")
        #expect(ADBClient.mimeType(forPath: "/sdcard/DCIM/anim.gif") == "image/gif")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Movies/clip.mp4") == "video/mp4")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Movies/clip.mov") == "video/quicktime")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Movies/clip.m4v") == "video/quicktime")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Music/song.mp3") == "audio/mpeg")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Music/sound.wav") == "audio/wav")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Music/voice.m4a") == "audio/mp4")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Download/doc.pdf") == "application/pdf")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Download/notes.txt") == "text/plain")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Download/app.log") == "text/plain")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Download/readme.md") == "text/plain")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Download/archive.bin") == "*/*")
        #expect(ADBClient.mimeType(forPath: "/sdcard/Download/noext") == "*/*")
    }

    @Test
    func adbClientParseKeyguardLockedDetectsLockedAndUnlockedStates() {
        let lockedOutput = """
          mDreamingLockscreen=false mShowingLockscreen=true
          isStatusBarKeyguard=false
        """
        #expect(ADBClient.parseKeyguardLocked(from: lockedOutput) == true)

        let dreamingOutput = """
          mDreamingLockscreen=true mShowingLockscreen=false
        """
        #expect(ADBClient.parseKeyguardLocked(from: dreamingOutput) == true)

        let unlockedOutput = """
          mDreamingLockscreen=false mShowingLockscreen=false
          isStatusBarKeyguard=false mKeyguardShowing=false
        """
        #expect(ADBClient.parseKeyguardLocked(from: unlockedOutput) == false)
    }
}
