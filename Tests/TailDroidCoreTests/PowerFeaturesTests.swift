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
        #expect(calls.contains { $0.arguments == ["-s", "10.147.15.231:5555", "shell", "input", "keyevent", "79"] })
        #expect(!calls.contains { $0.arguments == ["-s", "10.147.15.231:5555", "shell", "input", "keyevent", "5"] })
        #expect(calls.contains { $0.arguments == ["-s", "10.147.15.231:5555", "shell", "input", "text", "1"] })
        #expect(calls.contains { $0.arguments == ["-s", "10.147.15.231:5555", "shell", "am", "force-stop", "com.whatsapp"] })
        #expect(calls.contains { $0.arguments == ["-s", "10.147.15.231:5555", "uninstall", "com.example.test"] })
        #expect(calls.contains { $0.arguments == ["-s", "10.147.15.231:5555", "logcat", "-d", "-t", "50"] })
    }

    @Test
    func adbClientAnswerCallRefusesToRedialWhenIdle() async throws {
        let runner = MockProcessRunner()
        runner.setRunHandler { _, args, _ in
            if args.contains("telephony.registry") {
                return ProcessResult(exitCode: 0, stdout: "mCallState=0\n", stderr: "")
            }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }
        let adb = ADBClient(processRunner: runner, adbPath: "/opt/homebrew/bin/adb")

        await #expect(throws: TailDroidError.self) {
            try await adb.answerCall(target: "10.147.15.231:5555")
        }
        #expect(!runner.runCalls.contains { $0.arguments.contains("keyevent") })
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

    @Test
    func adbClientParseServiceCallParcelRejectsErrorParcelsAndExtractsValidClipboard() {
        let multilineErrorParcel = """
        Result: Parcel(\t
        0x00000000: fffffffd 00000008 006f004e 00690020 '........N.o. .i.'
        0x00000010: 00650074 0073006d 00000000 000003a4 't.e.m.s.........'
        )
        """
        #expect(ADBClient.parseServiceCallParcelString(multilineErrorParcel) == nil)

        let memoryLimitParcel = """
        Result: Parcel(\t
        0x00000000: fffffffc 00000000 00000048 006f0041 '........A.l.l.o.'
        0x00000010: 006c006c 0063006f 00740061 006f0069 'c.a.t.i.o.n. .o.'
        0x00000020: 0020006e 0066006f 00730020 007a0069 'f. .s.i.z.e. .7.'
        0x00000030: 00200065 00320037 00390030 00350030 '2.0.9.0.5.7. .i.'
        0x00000040: 00200037 00730069 00610020 006f0062 's. .a.b.o.v.e. .'
        0x00000050: 00650076 00610020 006c006c 0077006f 'a.l.l.o.w.e.d. .'
        0x00000060: 00640065 006c0020 006d0069 00740069 'l.i.m.i.t.?.a.t.'
        0x00000070: 00610074 00610020 0064006e 006f0072 ' .a.n.d.r.o.i.d.'
        0x00000080: 00640069 006f002e 002e0073 00610050 '..o.s...P.a.r.c.'
        0x00000090: 00630072 006c0065 0065002e 0073006e 'e.l...e.n.s.u.r.'
        )
        """
        #expect(ADBClient.parseServiceCallParcelString(memoryLimitParcel) == nil)

        let validParcel = """
        Result: Parcel(
        0x00000000: 00000000 00000001 00000005 00480069 '..............Hi'
        0x00000010: 00210000                            '!...............'
        )
        """
        #expect(ADBClient.parseServiceCallParcelString(validParcel) == "Hi!")
    }

    @Test
    func adbClientParseNotificationsPrefersFullBigTextAndSpannableStringBuilder() {
        let dump = """
          NotificationRecord(0x1234abcd: pkg=com.whatsapp user=UserHandle{0} id=1 key=0|com.whatsapp|1|null|10123: )
            postTime=1735200000000
            android.title=String (Alice)
            android.title.big=SpannableStringBuilder (Alice (Work))
            android.text=String (Hey, are you...)
            android.bigText=SpannableStringBuilder (Hey, are you free for the architecture sync at 4 PM?)
            android.subText=SpannedString (2 unread)
          NotificationRecord(0xdeadbeef: pkg=com.slack user=UserHandle{0} id=2 key=0|com.slack|2|null|10124: )
            postTime=1735200060000
            android.title=StringBuilder (DevOps)
            android.text=String (3 new messages)
            android.textLines=[SpannableString (Deploy started), SpannableStringBuilder (Tests passed)]
        """

        let notifications = ADBClient.parseNotifications(from: dump)
        #expect(notifications.count == 2)

        #expect(notifications[0].id == "0|com.whatsapp|1|null|10123")
        #expect(notifications[0].packageName == "com.whatsapp")
        #expect(notifications[0].title == "Alice (Work)")
        #expect(notifications[0].text == "2 unread\nHey, are you free for the architecture sync at 4 PM?")

        #expect(notifications[1].id == "0|com.slack|2|null|10124")
        #expect(notifications[1].packageName == "com.slack")
        #expect(notifications[1].title == "DevOps")
        #expect(notifications[1].text == "Deploy started\nTests passed")
    }
}
