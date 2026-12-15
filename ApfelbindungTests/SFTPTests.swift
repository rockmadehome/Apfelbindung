import XCTest

final class SFTPTests: XCTestCase {
    func testSFTPValidationRules() {
        XCTAssertTrue(SFTPValidation.isValidHost("192.168.1.5"))
        XCTAssertTrue(SFTPValidation.isValidHost("example.com"))
        XCTAssertTrue(SFTPValidation.isValidHost("2001:db8::1"))
        XCTAssertFalse(SFTPValidation.isValidHost(""))
        XCTAssertFalse(SFTPValidation.isValidHost("-oProxyCommand=evil"))
        XCTAssertFalse(SFTPValidation.isValidHost("."))
        XCTAssertFalse(SFTPValidation.isValidHost("host..name"))
        XCTAssertFalse(SFTPValidation.isValidHost("host name"))
        XCTAssertFalse(SFTPValidation.isValidHost("host_name"))
        XCTAssertFalse(SFTPValidation.isValidHost("host\nname"))
        XCTAssertFalse(SFTPValidation.isValidHost(String(repeating: "a", count: 256)))
        XCTAssertFalse(SFTPValidation.isValidHost("---"))
        XCTAssertTrue(SFTPValidation.isValidHost(String(repeating: "a", count: 255)))

        XCTAssertTrue(SFTPValidation.isValidUser("user-1"))
        XCTAssertTrue(SFTPValidation.isValidUser("user.name_1"))
        XCTAssertFalse(SFTPValidation.isValidUser(""))
        XCTAssertFalse(SFTPValidation.isValidUser("-user"))
        XCTAssertFalse(SFTPValidation.isValidUser("."))
        XCTAssertFalse(SFTPValidation.isValidUser(".."))
        XCTAssertFalse(SFTPValidation.isValidUser("bad user"))
        XCTAssertFalse(SFTPValidation.isValidUser("user\n"))
        XCTAssertFalse(SFTPValidation.isValidUser(String(repeating: "u", count: 129)))

        XCTAssertTrue(SFTPValidation.isValidPassword(nil))
        XCTAssertTrue(SFTPValidation.isValidPassword(""))
        XCTAssertTrue(SFTPValidation.isValidPassword("p@ss word!"))
        XCTAssertFalse(SFTPValidation.isValidPassword("bad\nline"))
        XCTAssertFalse(SFTPValidation.isValidPassword("bad\u{0}line"))
        XCTAssertFalse(SFTPValidation.isValidPassword(String(repeating: "p", count: 4097)))

        XCTAssertTrue(SFTPValidation.isValidRemotePath("/"))
        XCTAssertTrue(SFTPValidation.isValidRemotePath("/home/user/files"))
        XCTAssertFalse(SFTPValidation.isValidRemotePath(""))
        XCTAssertFalse(SFTPValidation.isValidRemotePath("relative/path"))
        XCTAssertFalse(SFTPValidation.isValidRemotePath("/home/../etc"))
        XCTAssertFalse(SFTPValidation.isValidRemotePath("/home/bad\u{0}"))
        XCTAssertFalse(SFTPValidation.isValidRemotePath("/home\n"))
        XCTAssertFalse(SFTPValidation.isValidRemotePath("/" + String(repeating: "a", count: 4096)))
        XCTAssertTrue(SFTPValidation.containsControlOrNUL("a\u{0}b"))
        XCTAssertTrue(SFTPValidation.containsControlOrNUL("a\u{7F}b"))
        XCTAssertFalse(SFTPValidation.containsControlOrNUL("normal/path"))
    }

    func testSFTPPacketParserShapesAndRejections() {
        XCTAssertEqual(SFTPPacketParser.parse(type: "kdeconnect.other", body: [:]), .unsupportedType)
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.requestType, body: ["startBrowsing": true]), .startBrowsingRequest)
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.requestType, body: ["start_browsing": 1]), .startBrowsingRequest)
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.requestType, body: [:]), .startBrowsingRequest)
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.requestType, body: ["startBrowsing": "maybe"]), .malformed(.malformed))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["startBrowsing": true]), .startBrowsingRequest)
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: [:]), .malformed(.missingHost))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": 42]), .malformed(.invalidHost))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "-bad"]), .malformed(.invalidHost))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "port": 0]), .malformed(.invalidPort))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "port": "abc"]), .malformed(.invalidPort))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "port": true]), .malformed(.invalidPort))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "port": 70000]), .malformed(.invalidPort))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "user": 5]), .malformed(.invalidUser))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "user": "-root"]), .malformed(.invalidUser))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "password": 5]), .malformed(.invalidPassword))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "password": "bad\n"]), .malformed(.invalidPassword))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "path": 5]), .malformed(.invalidPath))
        XCTAssertEqual(SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "path": "../etc"]), .malformed(.invalidPath))

        let minimal = SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "192.168.1.5"])
        XCTAssertEqual(minimal, .session(SFTPConnectionInfo(host: "192.168.1.5", port: 22, user: "", password: nil, remotePath: "/")))
        let full = SFTPPacketParser.parse(type: SFTPProtocol.requestType, body: [
            "ip": "example.com",
            "port": "2222",
            "username": "alice",
            "password": "secret-pass",
            "path": "/home/alice"
        ])
        XCTAssertEqual(full, .session(SFTPConnectionInfo(host: "example.com", port: 2222, user: "alice", password: "secret-pass", remotePath: "/home/alice")))
        let emptyPath = SFTPPacketParser.parse(type: SFTPProtocol.responseType, body: ["host": "example.com", "password": "", "path": "   "])
        XCTAssertEqual(emptyPath, .session(SFTPConnectionInfo(host: "example.com", port: 22, user: "", password: nil, remotePath: "/")))
        XCTAssertEqual(SFTPProtocol.browseRequestBody()["startBrowsing"] as? Bool, true)
        XCTAssertEqual(SFTPProtocol.handledTypes, ["kdeconnect.sftp.request", "kdeconnect.sftp"])
        XCTAssertEqual(SFTPProtocol.outgoingTypes, ["kdeconnect.sftp.request"])
    }

    func testSFTPPathPolicyConfinementAndLocator() throws {
        let root = URL(fileURLWithPath: "/Users/test/Library/Application Support", isDirectory: true)
        let base = SFTPPathPolicy.sftpBaseDirectory(appSupportRoot: root)
        XCTAssertEqual(base.path, "/Users/test/Library/Application Support/Apfelbindung/SFTP")
        let mount = SFTPPathPolicy.mountDirectory(for: "device/a..b:c", appSupportRoot: root)
        XCTAssertTrue(SFTPPathPolicy.isConfined(mount, under: base))
        XCTAssertEqual(mount.lastPathComponent, "device_a__b_c")
        XCTAssertEqual(SFTPPathPolicy.sanitizedDeviceId("abc-123_DEF"), "abc-123_DEF")
        XCTAssertEqual(SFTPPathPolicy.sanitizedDeviceId(""), SFTPPathPolicy.invalidDeviceId)
        XCTAssertEqual(SFTPPathPolicy.sanitizedDeviceId("../.."), "_____")
        XCTAssertFalse(SFTPPathPolicy.sanitizedDeviceId("../../etc").contains("/"))
        XCTAssertFalse(SFTPPathPolicy.sanitizedDeviceId("bad\\device:ü").contains("\\"))
        XCTAssertEqual(SFTPPathPolicy.sanitizedDeviceId(String(repeating: "a", count: 200)).count, SFTPPathPolicy.maxDeviceIdBytes)

        XCTAssertTrue(SFTPPathPolicy.isConfined(base.appendingPathComponent("child"), under: base))
        XCTAssertTrue(SFTPPathPolicy.isConfined(base.appendingPathComponent("a/b/c"), under: base))
        XCTAssertFalse(SFTPPathPolicy.isConfined(base, under: base))
        XCTAssertFalse(SFTPPathPolicy.isConfined(base.deletingLastPathComponent().appendingPathComponent("sibling"), under: base))
        XCTAssertFalse(SFTPPathPolicy.isConfined(base.appendingPathComponent("../escape"), under: base))
        XCTAssertFalse(SFTPPathPolicy.isConfined(URL(fileURLWithPath: "/etc/passwd"), under: base))

        XCTAssertEqual(SSHFSLocator.standardPaths, ["/opt/homebrew/bin/sshfs", "/usr/local/bin/sshfs", "/usr/bin/sshfs"])
        XCTAssertEqual(SSHFSLocator.locate { $0 == "/usr/bin/sshfs" }, "/usr/bin/sshfs")
        XCTAssertEqual(SSHFSLocator.locate { $0 == "/usr/local/bin/sshfs" || $0 == "/usr/bin/sshfs" }, "/usr/local/bin/sshfs")
        XCTAssertEqual(SSHFSLocator.locate { _ in true }, "/opt/homebrew/bin/sshfs")
        XCTAssertNil(SSHFSLocator.locate { _ in false })
    }

    func testSFTPPolicyLifecycleAndRedactedSummary() {
        let info = SFTPConnectionInfo(
            host: "example.com", port: 2222, user: "alice", password: "super-secret-password", remotePath: "/home/alice"
        )
        XCTAssertTrue(info.hasPassword)
        XCTAssertTrue(info.redactedSummary.contains("<redacted>"))
        XCTAssertFalse(info.redactedSummary.contains("super-secret-password"))
        XCTAssertFalse(info.description.contains("super-secret-password"))
        XCTAssertFalse(info.debugDescription.contains("super-secret-password"))
        let noPassword = SFTPConnectionInfo(host: "example.com")
        XCTAssertFalse(noPassword.hasPassword)
        XCTAssertFalse(noPassword.redactedSummary.contains("super-secret"))
        XCTAssertTrue(noPassword.redactedSummary.contains("<none>"))

        XCTAssertEqual(SFTPPolicy.incomingDecision(for: .session(info), isPaired: false, isPluginEnabled: true), .ignoreUnpaired)
        XCTAssertEqual(SFTPPolicy.incomingDecision(for: .session(info), isPaired: true, isPluginEnabled: false), .ignoreDisabled)
        XCTAssertEqual(SFTPPolicy.incomingDecision(for: .startBrowsingRequest, isPaired: true, isPluginEnabled: true), .unsupportedServerRequest)
        XCTAssertEqual(
            SFTPPolicy.incomingDecision(for: .session(info), isPaired: true, isPluginEnabled: true),
            .storeSession,
            "Incoming sessions are stored as pending and never auto-mounted"
        )
        XCTAssertEqual(
            SFTPPolicy.incomingDecision(for: .malformed(.invalidHost), isPaired: true, isPluginEnabled: true),
            .rejectMalformed(.invalidHost)
        )
        XCTAssertEqual(
            SFTPPolicy.incomingDecision(for: .unsupportedType, isPaired: true, isPluginEnabled: true),
            .ignoreUnsupportedType
        )
        XCTAssertEqual(SFTPPolicy.requestBrowsingDecision(isPaired: false, isPluginEnabled: true, sshfsPath: "/bin/sshfs"), .ignoreUnpaired)
        XCTAssertEqual(SFTPPolicy.requestBrowsingDecision(isPaired: true, isPluginEnabled: false, sshfsPath: "/bin/sshfs"), .ignoreDisabled)
        XCTAssertEqual(
            SFTPPolicy.requestBrowsingDecision(isPaired: true, isPluginEnabled: true, sshfsPath: nil),
            .unavailable(reason: SFTPMessages.sshfsMissing)
        )
        XCTAssertEqual(SFTPPolicy.requestBrowsingDecision(isPaired: true, isPluginEnabled: true, sshfsPath: "/bin/sshfs"), .sendBrowseRequest)
        XCTAssertEqual(SFTPPolicy.mountDecision(isPaired: true, isPluginEnabled: true, sshfsPath: nil, hasSession: true), .unavailable(reason: SFTPMessages.sshfsMissing))
        XCTAssertEqual(SFTPPolicy.mountDecision(isPaired: true, isPluginEnabled: true, sshfsPath: "/bin/sshfs", hasSession: false), .unavailable(reason: SFTPMessages.noSession))
        XCTAssertEqual(SFTPPolicy.mountDecision(isPaired: true, isPluginEnabled: true, sshfsPath: "/bin/sshfs", hasSession: true), .mount)

        var lifecycle = SFTPLifecycle(sshfsPath: nil)
        XCTAssertEqual(lifecycle.state, .unavailable(reason: SFTPMessages.sshfsMissing))
        lifecycle.acceptSession(info)
        XCTAssertTrue(lifecycle.hasSession)
        XCTAssertEqual(lifecycle.session, info)
        XCTAssertEqual(lifecycle.state, .unavailable(reason: SFTPMessages.sshfsMissing))
        XCTAssertFalse(lifecycle.beginMount(at: URL(fileURLWithPath: "/tmp/mount")))
        XCTAssertEqual(lifecycle.state, .unavailable(reason: SFTPMessages.sshfsMissing))

        lifecycle.refreshAvailability(sshfsPath: "/opt/homebrew/bin/sshfs")
        XCTAssertEqual(lifecycle.state, .ready)
        let mountPoint = URL(fileURLWithPath: "/Users/test/Library/Application Support/Apfelbindung/SFTP/device")
        XCTAssertTrue(lifecycle.beginMount(at: mountPoint))
        XCTAssertEqual(lifecycle.state, .mounting)
        XCTAssertEqual(lifecycle.mountPath, mountPoint.path)
        lifecycle.markMounted(path: mountPoint.path)
        XCTAssertEqual(lifecycle.state, .mounted(path: mountPoint.path))
        XCTAssertTrue(lifecycle.state.isMounted)
        XCTAssertEqual(lifecycle.markUnsupportedServerRequest(), .mounted(path: mountPoint.path), "Mounted state is not overwritten")
        lifecycle.refreshAvailability(sshfsPath: nil)
        XCTAssertEqual(lifecycle.state, .mounted(path: mountPoint.path), "Mounted state survives availability refresh")
        lifecycle.refreshAvailability(sshfsPath: "/usr/bin/sshfs")
        lifecycle.markMountFailed(reason: "boom")
        XCTAssertEqual(lifecycle.state, .failed(reason: "boom"))
        XCTAssertNil(lifecycle.mountPath)
        XCTAssertEqual(lifecycle.markUnsupportedServerRequest(), .unavailable(reason: SFTPMessages.incomingServerUnsupported))
        lifecycle.refreshAvailability(sshfsPath: "/usr/bin/sshfs")
        XCTAssertEqual(lifecycle.state, .ready)
        XCTAssertEqual(lifecycle.cleanup(), .ready)
        XCTAssertFalse(lifecycle.hasSession)
        XCTAssertNil(lifecycle.mountPath)
        XCTAssertNil(lifecycle.session)

        var unavailable = SFTPLifecycle(sshfsPath: nil)
        unavailable.acceptSession(info)
        XCTAssertFalse(unavailable.beginMount(at: mountPoint))
        unavailable.refreshAvailability(sshfsPath: "/usr/bin/sshfs")
        XCTAssertTrue(unavailable.beginMount(at: mountPoint))
        XCTAssertEqual(unavailable.cleanup(), .ready)
        var cleanupNil = SFTPLifecycle(sshfsPath: nil)
        cleanupNil.acceptSession(info)
        XCTAssertEqual(cleanupNil.cleanup(), .unavailable(reason: SFTPMessages.sshfsMissing))
    }

    func testSFTPMountCommandsNoShellAndRedaction() {
        let mountPoint = URL(fileURLWithPath: "/Users/test/Library/Application Support/Apfelbindung/SFTP/device")
        let info = SFTPConnectionInfo(host: "example.com", port: 2222, user: "alice", password: "secret", remotePath: "/home/alice")
        let command = SSHFSCommandBuilder.build(info: info, mountPoint: mountPoint, sshfsPath: "/opt/homebrew/bin/sshfs")
        XCTAssertNotNil(command)
        XCTAssertEqual(command?.executablePath, "/opt/homebrew/bin/sshfs")
        XCTAssertEqual(command?.mountPoint, mountPoint.path)
        XCTAssertEqual(command?.usesPasswordStdin, true)
        XCTAssertEqual(command?.arguments.first, "alice@example.com:/home/alice")
        let args = command?.arguments ?? []
        if let portIndex = args.firstIndex(of: "-p") {
            XCTAssertEqual(args[portIndex + 1], "2222", "Session port must be passed to sshfs")
        } else {
            XCTFail("sshfs arguments must include -p <port>")
        }
        XCTAssertTrue(command?.arguments.contains("StrictHostKeyChecking=accept-new") ?? false)
        XCTAssertTrue(command?.arguments.contains("password_stdin") ?? false)
        XCTAssertFalse(command?.arguments.contains("secret") ?? true, "Password never appears in arguments")
        XCTAssertFalse(command?.arguments.contains("-oShell") ?? true)
        XCTAssertEqual(SSHFSCommandBuilder.passwordStdinData(for: info), Data("secret\n".utf8))

        let noPasswordInfo = SFTPConnectionInfo(host: "example.com", user: "alice", remotePath: "/")
        let noPassword = SSHFSCommandBuilder.build(info: noPasswordInfo, mountPoint: mountPoint, sshfsPath: "/usr/bin/sshfs")
        XCTAssertEqual(noPassword?.usesPasswordStdin, false)
        XCTAssertFalse(noPassword?.arguments.contains("password_stdin") ?? true)
        XCTAssertNil(SSHFSCommandBuilder.passwordStdinData(for: noPasswordInfo))

        let ipv6 = SFTPConnectionInfo(host: "2001:db8::1", user: "", remotePath: "/x")
        XCTAssertEqual(SSHFSCommandBuilder.sourceSpec(user: ipv6.user, host: ipv6.host, remotePath: ipv6.remotePath), "[2001:db8::1]:/x")
        XCTAssertEqual(SSHFSCommandBuilder.sourceSpec(user: "bob", host: "[2001:db8::1]", remotePath: "/"), "bob@[2001:db8::1]:/")

        XCTAssertNil(SSHFSCommandBuilder.build(
            info: SFTPConnectionInfo(host: "-bad"),
            mountPoint: mountPoint,
            sshfsPath: "/usr/bin/sshfs"
        ))
        XCTAssertNil(SSHFSCommandBuilder.build(info: info, mountPoint: URL(string: "relative")!, sshfsPath: "/usr/bin/sshfs"))
        XCTAssertNil(SSHFSCommandBuilder.build(info: info, mountPoint: mountPoint, sshfsPath: "relative/sshfs"))
        XCTAssertNil(SSHFSCommandBuilder.build(info: info, mountPoint: mountPoint, sshfsPath: "/usr/bin/sshfs\n"))
        XCTAssertNil(SSHFSCommandBuilder.build(
            info: SFTPConnectionInfo(host: "example.com", remotePath: "relative"),
            mountPoint: mountPoint,
            sshfsPath: "/usr/bin/sshfs"
        ))

        let unmount = SFTPUnmountCommandBuilder.build(mountPoint: mountPoint)
        XCTAssertEqual(unmount?.executablePath, "/sbin/umount")
        XCTAssertEqual(unmount?.arguments, [mountPoint.path])
        XCTAssertNil(SFTPUnmountCommandBuilder.build(mountPoint: URL(string: "relative")!))
        XCTAssertNil(SFTPUnmountCommandBuilder.build(mountPoint: URL(fileURLWithPath: "/tmp/evil\npath")))

        let redacted = SFTPRedactor.redact(
            "mount failed password=super-secret token=abc123 host=example.com",
            secrets: ["super-secret", "abc123", ""]
        )
        XCTAssertFalse(redacted.contains("super-secret"))
        XCTAssertFalse(redacted.contains("abc123"))
        XCTAssertTrue(redacted.contains(SFTPRedactor.placeholder))
        XCTAssertTrue(redacted.contains("host=example.com"))
        XCTAssertEqual(SFTPRedactor.redact("short", secrets: [], maxLength: 100), "short")
        let long = String(repeating: "a", count: 600)
        let bounded = SFTPRedactor.redact(long, secrets: [], maxLength: 512)
        XCTAssertEqual(bounded.utf8.count, 512)
        let utf8Text = String(repeating: "ü", count: 10)
        let boundedUTF8 = SFTPRedactor.redact(utf8Text, secrets: [], maxLength: 5)
        XCTAssertLessThanOrEqual(boundedUTF8.utf8.count, 5)
        XCTAssertFalse(boundedUTF8.contains("�"))
    }
}
