import XCTest

final class RunCommandTests: XCTestCase {
    // MARK: - Validation and paths

    func testExecutableResolutionAndValidation() {
        XCTAssertEqual(
            RunCommandValidator.resolvedExecutablePath("/usr/bin/echo", homeDirectory: "/Users/test"),
            "/usr/bin/echo"
        )
        XCTAssertEqual(
            RunCommandValidator.resolvedExecutablePath("~/bin/tool", homeDirectory: "/Users/test"),
            "/Users/test/bin/tool"
        )
        XCTAssertEqual(
            RunCommandValidator.resolvedExecutablePath("~", homeDirectory: "/Users/test/"),
            "/Users/test/"
        )
        XCTAssertEqual(
            RunCommandValidator.resolvedExecutablePath("  /bin/echo  ", homeDirectory: "/Users/test"),
            "/bin/echo"
        )
        XCTAssertNil(RunCommandValidator.resolvedExecutablePath("", homeDirectory: "/Users/test"))
        XCTAssertNil(RunCommandValidator.resolvedExecutablePath("   ", homeDirectory: "/Users/test"))
        XCTAssertNil(RunCommandValidator.resolvedExecutablePath("bin/echo", homeDirectory: "/Users/test"))
        XCTAssertNil(RunCommandValidator.resolvedExecutablePath("~other/bin/tool", homeDirectory: "/Users/test"))
        XCTAssertNil(RunCommandValidator.resolvedExecutablePath("/", homeDirectory: "/Users/test"))
        XCTAssertNil(RunCommandValidator.resolvedExecutablePath("/bin/ec\0ho", homeDirectory: "/Users/test"))
        XCTAssertNil(RunCommandValidator.resolvedExecutablePath("~/bin/tool\nx", homeDirectory: "/Users/test"))

        let home = "/Users/test"
        func validate(_ command: RunCommand) -> RunCommandValidationError? {
            RunCommandValidator.validate(command, homeDirectory: home)
        }
        XCTAssertNil(validate(RunCommand(id: "cmd-1", name: "Echo", executable: "/bin/echo", arguments: ["hello"])))

        XCTAssertEqual(validate(RunCommand(id: "", name: "Echo", executable: "/bin/echo")), .emptyId)
        XCTAssertEqual(validate(RunCommand(id: "bad id", name: "Echo", executable: "/bin/echo")), .invalidId)
        XCTAssertEqual(validate(RunCommand(id: String(repeating: "a", count: 129), name: "Echo", executable: "/bin/echo")), .invalidId)
        XCTAssertEqual(validate(RunCommand(id: "cmd", name: "   ", executable: "/bin/echo")), .emptyName)
        XCTAssertEqual(validate(RunCommand(id: "cmd", name: "a\u{0}b", executable: "/bin/echo")), .nullByteInName)
        XCTAssertEqual(validate(RunCommand(id: "cmd", name: String(repeating: "a", count: 129), executable: "/bin/echo")), .nameTooLong(limit: 128))
        XCTAssertEqual(validate(RunCommand(id: "cmd", name: "Echo", executable: "   ")), .emptyExecutable)
        XCTAssertEqual(validate(RunCommand(id: "cmd", name: "Echo", executable: "/bin/ec\u{0}ho")), .nullByteInExecutable)
        XCTAssertEqual(
            validate(RunCommand(id: "cmd", name: "Echo", executable: "/" + String(repeating: "a", count: 4096))),
            .executableTooLong(limit: 4096)
        )
        XCTAssertEqual(validate(RunCommand(id: "cmd", name: "Echo", executable: "relative/tool")), .invalidExecutablePath)
        XCTAssertEqual(
            validate(RunCommand(id: "cmd", name: "Echo", executable: "/bin/echo", arguments: Array(repeating: "x", count: 65))),
            .tooManyArguments(limit: 64)
        )
        XCTAssertEqual(
            validate(RunCommand(id: "cmd", name: "Echo", executable: "/bin/echo", arguments: ["ok", "a\u{0}b"])),
            .nullByteInArgument(index: 1)
        )
        XCTAssertEqual(
            validate(RunCommand(id: "cmd", name: "Echo", executable: "/bin/echo", arguments: [String(repeating: "a", count: 4097)])),
            .argumentTooLong(index: 0, limit: 4096)
        )
        XCTAssertEqual(
            validate(RunCommand(id: "cmd", name: "Echo", executable: "/bin/echo", arguments: Array(repeating: String(repeating: "a", count: 4000), count: 9))),
            .argumentsTooLarge(limit: 32768)
        )
    }

    // MARK: - Store persistence

    func testStoreCRUDPersistenceAndCorruptionHandling() throws {
        let directory = try makeTestTempDirectory("run-command-store-tests")
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("commands.json")
        let store = RunCommandStore(fileURL: fileURL, homeDirectory: "/Users/test")

        let added = store.add(
            name: "  Echo  ",
            executable: "  /bin/echo  ",
            arguments: ["hello", "world"],
            requiresConfirmation: true
        )
        guard case .success(let command) = added else {
            XCTFail("Valid command should be added")
            return
        }
        XCTAssertEqual(command.name, "Echo")
        XCTAssertEqual(command.executable, "/bin/echo")
        XCTAssertEqual(command.arguments, ["hello", "world"])
        XCTAssertTrue(command.requiresConfirmation)
        XCTAssertEqual(store.all, [command])
        XCTAssertEqual(store.command(withId: command.id), command)
        XCTAssertEqual(
            store.add(RunCommand(id: command.id, name: "Duplicate", executable: "/bin/echo")),
            .failure(.duplicateId(command.id))
        )
        XCTAssertEqual(
            store.add(RunCommand(name: "Bad", executable: "relative")),
            .failure(.validation(.invalidExecutablePath))
        )

        let updatedCommand = RunCommand(
            id: command.id, name: " Updated ", executable: " /bin/ls ", arguments: [], requiresConfirmation: false
        )
        guard case .success(let updated) = store.update(updatedCommand) else {
            XCTFail("Existing command should update")
            return
        }
        XCTAssertEqual(updated.name, "Updated")
        XCTAssertEqual(updated.executable, "/bin/ls")
        XCTAssertFalse(updated.requiresConfirmation)
        XCTAssertEqual(
            store.update(RunCommand(id: "missing", name: "Missing", executable: "/bin/echo")),
            .failure(.notFound("missing"))
        )

        let reloaded = RunCommandStore(fileURL: fileURL, homeDirectory: "/Users/test")
        XCTAssertEqual(reloaded.all, [updated])
        XCTAssertTrue(reloaded.remove(id: updated.id))
        XCTAssertFalse(reloaded.remove(id: updated.id))
        XCTAssertTrue(reloaded.all.isEmpty)
        XCTAssertEqual(RunCommandStore(fileURL: fileURL, homeDirectory: "/Users/test").all, [])

        // Corrupt JSON loads safely as empty without crashing.
        try Data("not json".utf8).write(to: fileURL)
        XCTAssertTrue(RunCommandStore(fileURL: fileURL, homeDirectory: "/Users/test").all.isEmpty)

        // Invalid entries in a stored array are dropped while valid ones survive.
        let mixed: [RunCommand] = [
            RunCommand(id: "valid", name: "Valid", executable: "/bin/echo"),
            RunCommand(id: "invalid", name: "Bad path", executable: "relative/path"),
            RunCommand(id: "valid", name: "Duplicate", executable: "/bin/ls")
        ]
        try JSONEncoder().encode(mixed).write(to: fileURL)
        let salvaged = RunCommandStore(fileURL: fileURL, homeDirectory: "/Users/test")
        XCTAssertEqual(salvaged.all.map(\.id), ["valid"])
        XCTAssertEqual(salvaged.all.first?.name, "Valid")
    }

    // MARK: - Protocol, policy, confirmation, execution

    func testProtocolCodecPolicyAndConfirmationStateMachine() throws {
        let commands = [
            RunCommand(id: "safe", name: "Echo", executable: "/bin/echo", arguments: ["hi"]),
            RunCommand(id: "danger", name: "Delete", executable: "/bin/rm", arguments: ["-rf"], requiresConfirmation: true),
            RunCommand(id: "dup1", name: "SameName", executable: "/bin/echo"),
            RunCommand(id: "dup2", name: "SameName", executable: "/bin/echo")
        ]
        let encoded = RunCommandPacketCodec.encodeListBody(commands)
        XCTAssertEqual(encoded["canAddCommand"] as? Bool, false)
        let listJSON = try XCTUnwrap(encoded["commandList"] as? String)
        let data = try XCTUnwrap(listJSON.data(using: .utf8))
        let map = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: String]])
        XCTAssertEqual(map.count, 4)
        XCTAssertEqual(map["safe"]?["name"], "Echo")
        XCTAssertEqual(map["safe"]?["command"], "/bin/echo hi")
        XCTAssertEqual(map["danger"]?["name"], "Delete")
        XCTAssertEqual(map["danger"]?["command"], "/bin/rm -rf")
        XCTAssertEqual(map["dup1"]?["name"], "SameName")
        XCTAssertEqual(map["dup2"]?["name"], "SameName")
        let decodedList = RunCommandPacketCodec.parseListBody(encoded)
        XCTAssertEqual(decodedList.map(\.id), commands.map(\.id).sorted())
        XCTAssertEqual(
            RunCommandPacketCodec.parseListBody([
                "commandList": "{\"a\":{\"name\":\"Aye\",\"command\":\"/bin/echo a\"},\"b\":{\"name\":\"Bee\",\"command\":\"/bin/echo b\"}}"
            ]),
            [.init(id: "a", name: "Aye"), .init(id: "b", name: "Bee")]
        )
        XCTAssertEqual(
            RunCommandPacketCodec.parseListBody(["commandList": "not json"]),
            []
        )
        XCTAssertEqual(
            RunCommandPacketCodec.displayCommandString(for: RunCommand(
                name: "Quoted", executable: "/bin/echo", arguments: ["hello world", "a;b", "it's"]
            )),
            "/bin/echo 'hello world' 'a;b' 'it'\\''s'"
        )

        let nestedMap = RunCommandPacketCodec.parseListBody([
            "commands": ["b": "Bee", "a": "Aye", "bad id": "Nope", "c": "  ", "d": 5]
        ])
        XCTAssertEqual(nestedMap, [
            .init(id: "a", name: "Aye"),
            .init(id: "b", name: "Bee"),
            .init(id: "bad id", name: "Nope")
        ])

        let nestedArray = RunCommandPacketCodec.parseListBody([
            "commandlist": [
                ["id": "x", "name": "Ex"],
                ["key": "y", "label": "Why"],
                ["id": "x", "name": "Duplicate"],
                ["id": "z", "name": String(repeating: "a", count: 257)],
                "not a dict"
            ]
        ])
        XCTAssertEqual(nestedArray, [.init(id: "x", name: "Ex"), .init(id: "y", name: "Why")])
        XCTAssertTrue(RunCommandPacketCodec.parseListBody([:]).isEmpty)

        XCTAssertEqual(RunCommandPacketCodec.parseRequestIdentifier(["command": " safe "]), "safe")
        XCTAssertEqual(RunCommandPacketCodec.parseRequestIdentifier(["key": " safe "]), "safe")
        XCTAssertEqual(RunCommandPacketCodec.parseRequest(["key": "safe"]), .run("safe"))
        XCTAssertEqual(RunCommandPacketCodec.parseRequest(["command": "safe"]), .run("safe"))
        XCTAssertEqual(RunCommandPacketCodec.parseRequest(["requestCommandList": true]), .requestCommandList)
        XCTAssertEqual(RunCommandPacketCodec.parseRequest(["stop": true]), .stop)
        XCTAssertEqual(RunCommandPacketCodec.parseRequest(["setup": true]), .setup)
        XCTAssertEqual(RunCommandPacketCodec.parseRequest(["key": 5]), .invalid)
        XCTAssertEqual(RunCommandPacketCodec.parseRequest([:]), .invalid)
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier(["requestCommandList": true]))
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier(["stop": true]))
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier(["setup": true]))
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier(["command": ""]))
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier(["key": ""]))
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier(["command": "bad\nid"]))
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier(["command": "bad\u{0}id"]))
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier(["key": "bad\u{0}id"]))
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier(["command": 5]))
        XCTAssertNil(RunCommandPacketCodec.parseRequestIdentifier([:]))
        XCTAssertNil(RunCommandPacketCodec.sanitizeIdentifier(String(repeating: "a", count: 257)))
        XCTAssertNil(RunCommandPacketCodec.sanitizeIdentifier("a\u{7F}b"))
        XCTAssertEqual(RunCommandPacketCodec.sanitizeIdentifier("  ok  "), "ok")

        XCTAssertEqual(RunCommandPolicy.decision(body: [:], commands: commands), .rejectInvalid)
        XCTAssertEqual(RunCommandPolicy.decision(body: ["command": "missing"], commands: commands), .rejectUnknown)
        XCTAssertEqual(
            RunCommandPolicy.decision(body: ["command": "safe"], commands: commands),
            .execute(commands[0])
        )
        XCTAssertEqual(
            RunCommandPolicy.decision(body: ["key": "safe"], commands: commands),
            .execute(commands[0])
        )
        XCTAssertEqual(
            RunCommandPolicy.decision(body: ["command": "danger"], commands: commands),
            .requireConfirmation(commands[1])
        )
        XCTAssertEqual(
            RunCommandPolicy.decision(body: ["command": "Delete"], commands: commands),
            .requireConfirmation(commands[1])
        )
        XCTAssertEqual(
            RunCommandPolicy.decision(body: ["command": "Echo"], commands: commands),
            .execute(commands[0])
        )
        XCTAssertEqual(
            RunCommandPolicy.decision(body: ["command": "SameName"], commands: commands),
            .rejectUnknown,
            "Ambiguous display names are rejected instead of guessed"
        )

        var machine = RunCommandStateMachine(commands: commands)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(
            machine.handleRequest(isPaired: false, isConnected: true, body: ["command": "safe"], deviceId: "device-a", now: now),
            .ignoredUnpaired
        )
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: false, body: ["command": "safe"], deviceId: "device-a", now: now),
            .ignoredDisconnected
        )
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: [:], deviceId: "device-a", now: now),
            .rejectedInvalid
        )
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["command": "missing"], deviceId: "device-a", now: now),
            .rejectedUnknown
        )
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["requestCommandList": true], deviceId: "device-a", now: now),
            .requestCommandList
        )
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["stop": true], deviceId: "device-a", now: now),
            .stopRequested
        )
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["setup": true], deviceId: "device-a", now: now),
            .setupIgnored
        )
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["command": "safe"], deviceId: "device-a", now: now),
            .execute(commands[0])
        )
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["key": "safe"], deviceId: "device-a", now: now),
            .execute(commands[0])
        )

        let pendingExpected = RunCommandPendingConfirmation(
            commandId: "danger", commandName: "Delete", deviceId: "device-a", requestedAt: now
        )
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["command": "danger"], deviceId: "device-a", now: now),
            .awaitingConfirmation(pendingExpected)
        )
        XCTAssertEqual(machine.pendingConfirmation, pendingExpected)
        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["command": "danger"], deviceId: "device-a", now: now),
            .rejectedConfirmationPending,
            "A second confirmation request cannot bypass an existing pending confirmation"
        )
        XCTAssertEqual(machine.resolvePending(allow: false), .cancelled(pendingExpected))
        XCTAssertNil(machine.pendingConfirmation)
        XCTAssertEqual(machine.resolvePending(allow: true), .noPending)

        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["command": "danger"], deviceId: "device-a", now: now),
            .awaitingConfirmation(pendingExpected)
        )
        XCTAssertEqual(machine.resolvePending(allow: true), .execute(commands[1]))
        XCTAssertNil(machine.pendingConfirmation)

        XCTAssertEqual(
            machine.handleRequest(isPaired: true, isConnected: true, body: ["command": "danger"], deviceId: "device-a", now: now),
            .awaitingConfirmation(pendingExpected)
        )
        XCTAssertEqual(machine.clearPending(), pendingExpected)
        XCTAssertNil(machine.pendingConfirmation)

        let outcome = RunCommandOutcome(
            commandId: "safe", exitCode: 0, stdout: "ok\n", stderr: "", truncated: false,
            timedOut: false, cancelled: false, timeoutSeconds: 0
        )
        machine.recordOutcome(outcome)
        XCTAssertEqual(machine.lastOutcome, outcome)
        XCTAssertTrue(outcome.succeeded)
        let started = RunCommandPacketCodec.encodeStartedBody(
            commandDisplay: RunCommandPacketCodec.displayCommandString(for: commands[0]),
            executionId: 4
        )
        XCTAssertEqual(started["commandStarted"] as? Bool, true)
        XCTAssertEqual(started["command"] as? String, "/bin/echo hi")
        XCTAssertEqual(started["id"] as? Int, 4)

        let finished = RunCommandPacketCodec.encodeFinishedBody(outcome: outcome, executionId: 4)
        XCTAssertEqual(finished["commandFinished"] as? Bool, true)
        XCTAssertEqual(finished["success"] as? Bool, true)
        XCTAssertEqual(finished["exitCode"] as? Int, 0)
        XCTAssertEqual(finished["id"] as? Int, 4)

        let outputs = RunCommandPacketCodec.encodeOutputBodies(outcome: outcome, executionId: 4)
        XCTAssertEqual(outputs.count, 1)
        XCTAssertEqual(outputs[0]["commandOutput"] as? Bool, true)
        XCTAssertEqual(outputs[0]["stdout"] as? [String], ["ok"])
        XCTAssertEqual(outputs[0]["stderr"] as? [String], [])
        XCTAssertEqual(outputs[0]["id"] as? Int, 4)
    }

    func testExactArgumentsNoShellOutputBoundsAndExitCodes() throws {
        let echo = RunCommand(id: "echo", name: "Echo", executable: "/bin/echo", arguments: [
            "hello world", "$HOME", "a;b", "`id`", "$(whoami)"
        ])
        let spec = try XCTUnwrap(RunCommandProcessSpec.make(for: echo, homeDirectory: "/Users/test"))
        XCTAssertEqual(spec.executableURL.path, "/bin/echo")
        XCTAssertEqual(spec.arguments, ["hello world", "$HOME", "a;b", "`id`", "$(whoami)"])
        XCTAssertNil(RunCommandProcessSpec.make(
            for: RunCommand(id: "bad", name: "Bad", executable: "relative"),
            homeDirectory: "/Users/test"
        ))

        let echoOutcome = RunCommandProcessRunner.run(spec: spec, commandId: echo.id)
        XCTAssertTrue(echoOutcome.succeeded)
        XCTAssertEqual(echoOutcome.exitCode, 0)
        XCTAssertEqual(echoOutcome.stdout, "hello world $HOME a;b `id` $(whoami)\n")
        XCTAssertEqual(echoOutcome.stderr, "")
        XCTAssertFalse(echoOutcome.truncated)
        XCTAssertFalse(echoOutcome.timedOut)
        XCTAssertEqual(echoOutcome.outputText, echoOutcome.stdout)

        let failureSpec = RunCommandProcessSpec(
            executableURL: URL(fileURLWithPath: "/bin/ls"),
            arguments: ["/definitely/not/a/real/path-apfelbindung-test"]
        )
        let failure = RunCommandProcessRunner.run(spec: failureSpec, commandId: "ls")
        XCTAssertFalse(failure.succeeded)
        XCTAssertNotEqual(failure.exitCode, 0)
        XCTAssertFalse(failure.stderr.isEmpty)
        let failureBody = RunCommandPacketCodec.encodeFinishedBody(outcome: failure, executionId: 2)
        XCTAssertEqual(failureBody["exitCode"] as? Int, Int(failure.exitCode))
        XCTAssertEqual(failureBody["success"] as? Bool, false)
        let failureOutputs = RunCommandPacketCodec.encodeOutputBodies(outcome: failure, executionId: 2)
        XCTAssertTrue(failureOutputs.contains { !(($0["stderr"] as? [String]) ?? []).isEmpty })
        XCTAssertTrue(failure.outputText.contains(failure.stderr))

        let missingSpec = RunCommandProcessSpec(
            executableURL: URL(fileURLWithPath: "/nonexistent/apfelbindung-binary"),
            arguments: []
        )
        let launchFailed = RunCommandProcessRunner.run(spec: missingSpec, commandId: "missing")
        XCTAssertFalse(launchFailed.succeeded)
        XCTAssertEqual(launchFailed.exitCode, RunCommandExitCodes.launchFailed)
        XCTAssertFalse(launchFailed.stderr.isEmpty)

        let boundedSpec = RunCommandProcessSpec(
            executableURL: URL(fileURLWithPath: "/bin/echo"),
            arguments: [String(repeating: "a", count: 500)]
        )
        let bounded = RunCommandProcessRunner.run(spec: boundedSpec, commandId: "bounded", maxOutputBytes: 16)
        XCTAssertTrue(bounded.truncated)
        XCTAssertEqual(bounded.stdout.utf8.count, 16)
        XCTAssertTrue(bounded.outputText.contains(String(localized: "[output truncated]")))
        XCTAssertEqual(bounded.stdout, String(repeating: "a", count: 16))

        let timeoutSpec = RunCommandProcessSpec(
            executableURL: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["5"]
        )
        let started = Date()
        let timedOut = RunCommandProcessRunner.run(spec: timeoutSpec, commandId: "sleep", timeout: 0.15)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertTrue(timedOut.timedOut)
        XCTAssertEqual(timedOut.exitCode, RunCommandExitCodes.timedOut)
        XCTAssertFalse(timedOut.succeeded)
        XCTAssertEqual(timedOut.timeoutSeconds, 1)
        XCTAssertGreaterThanOrEqual(timedOut.timeoutSeconds, 1)
        XCTAssertLessThan(elapsed, 3.0)
        XCTAssertEqual(
            RunCommandPacketCodec.encodeFinishedBody(outcome: timedOut, executionId: 3)["exitCode"] as? Int,
            Int(RunCommandExitCodes.timedOut)
        )
        XCTAssertEqual(
            RunCommandPacketCodec.encodeFinishedBody(outcome: timedOut, executionId: 3)["success"] as? Bool,
            false
        )

        let handle = RunCommandProcessHandle()
        handle.cancel()
        let cancelled = RunCommandProcessRunner.run(spec: spec, commandId: "echo", handle: handle)
        XCTAssertTrue(cancelled.cancelled)
        XCTAssertEqual(cancelled.exitCode, RunCommandExitCodes.cancelledByUser)
        XCTAssertFalse(cancelled.succeeded)
        XCTAssertFalse(RunCommandTimeoutPolicy.shouldTerminate(elapsed: 10, timeout: 0))
        XCTAssertFalse(RunCommandTimeoutPolicy.shouldTerminate(elapsed: 10, timeout: .nan))
        XCTAssertTrue(RunCommandTimeoutPolicy.shouldTerminate(elapsed: 1, timeout: 1))
        XCTAssertFalse(RunCommandTimeoutPolicy.shouldTerminate(elapsed: 0.9, timeout: 1))

        XCTAssertEqual(
            RunCommandOutputFormatter.combinedOutput(stdout: "out", stderr: "err", truncated: true, timedOut: true, timeoutSeconds: 3),
            "out\nerr\n\(String(localized: "[output truncated]"))\n\(String(format: String(localized: "[command timed out after %llds]"), 3))"
        )
        XCTAssertEqual(
            RunCommandOutputFormatter.combinedOutput(stdout: "", stderr: "", truncated: false, timedOut: false, timeoutSeconds: 0),
            ""
        )
        let cancelledOutcome = RunCommandOutcome.cancelledByUser(commandId: "c")
        XCTAssertTrue(cancelledOutcome.cancelled)
        XCTAssertFalse(cancelledOutcome.succeeded)
        XCTAssertEqual(
            RunCommandPacketCodec.encodeFinishedBody(outcome: cancelledOutcome, executionId: 5)["exitCode"] as? Int,
            Int(RunCommandExitCodes.cancelledByUser)
        )
        XCTAssertEqual(
            RunCommandPacketCodec.encodeFinishedBody(outcome: cancelledOutcome, executionId: 5)["success"] as? Bool,
            false
        )
        let notConfigured = RunCommandOutcome.notConfigured(commandId: "n")
        XCTAssertEqual(notConfigured.exitCode, RunCommandExitCodes.notConfigured)
        let launchOutcome = RunCommandOutcome.launchFailed(commandId: "l", message: "boom")
        XCTAssertEqual(launchOutcome.exitCode, RunCommandExitCodes.launchFailed)
        XCTAssertEqual(launchOutcome.stderr, "boom")
    }

    func testOutputBufferBoundsMemory() {
        let buffer = RunCommandOutputBuffer(maxBytes: 5)
        XCTAssertEqual(buffer.byteCount, 0)
        XCTAssertEqual(buffer.string, "")
        XCTAssertFalse(buffer.isTruncated)
        buffer.append(Data())
        XCTAssertFalse(buffer.isTruncated)
        buffer.append(Data("abc".utf8))
        XCTAssertEqual(buffer.byteCount, 3)
        buffer.append(Data("defgh".utf8))
        XCTAssertTrue(buffer.isTruncated)
        XCTAssertEqual(buffer.byteCount, 5)
        XCTAssertEqual(buffer.string, "abcde")
        let snapshot = buffer.snapshot()
        XCTAssertEqual(snapshot.data, Data("abcde".utf8))
        XCTAssertTrue(snapshot.truncated)
        buffer.append(Data("more".utf8))
        XCTAssertEqual(buffer.byteCount, 5)
        let zero = RunCommandOutputBuffer(maxBytes: 0)
        zero.append(Data("x".utf8))
        XCTAssertTrue(zero.isTruncated)
        XCTAssertEqual(zero.byteCount, 0)
    }
    // MARK: - Android RunCommand packet flow and mock request path

    func testAndroidOutputChunkingLineSplittingAndExecutionIDs() {
        let outcome = RunCommandOutcome(
            commandId: "many",
            exitCode: 0,
            stdout: (1...11).map { "line\($0)" }.joined(separator: "\n") + "\n",
            stderr: "err1\r\nerr2\n",
            truncated: false,
            timedOut: false,
            cancelled: false,
            timeoutSeconds: 0
        )
        let bodies = RunCommandPacketCodec.encodeOutputBodies(outcome: outcome, executionId: 42)
        XCTAssertEqual(bodies.map { ($0["stdout"] as? [String])?.count ?? 0 }, [5, 5, 1, 0])
        XCTAssertEqual(bodies.map { ($0["stderr"] as? [String])?.count ?? 0 }, [0, 0, 0, 2])
        XCTAssertEqual(bodies.prefix(3).flatMap { ($0["stdout"] as? [String]) ?? [] }, (1...11).map { "line\($0)" })
        XCTAssertEqual(bodies[3]["stderr"] as? [String], ["err1", "err2"])
        XCTAssertTrue(bodies.allSatisfy { ($0["commandOutput"] as? Bool) == true && ($0["id"] as? Int) == 42 })

        XCTAssertEqual(RunCommandPacketCodec.lineChunks(""), [])
        XCTAssertEqual(RunCommandPacketCodec.lineChunks("a\nb\nc"), [["a", "b", "c"]])
        XCTAssertEqual(RunCommandPacketCodec.lineChunks("a\nb\nc\n", maxLines: 2), [["a", "b"], ["c"]])

        var ids = RunCommandExecutionIDGenerator()
        XCTAssertEqual([ids.allocate(), ids.allocate(), ids.allocate()], [1, 2, 3])

        let denied = RunCommandPacketCodec.encodeFinishedBody(
            outcome: .cancelledByUser(commandId: "x"),
            executionId: 7
        )
        XCTAssertEqual(denied["commandFinished"] as? Bool, true)
        XCTAssertEqual(denied["success"] as? Bool, false)
        XCTAssertEqual(denied["exitCode"] as? Int, Int(RunCommandExitCodes.cancelledByUser))
        let launch = RunCommandPacketCodec.encodeFinishedBody(
            outcome: .launchFailed(commandId: "x", message: "missing"),
            executionId: 8
        )
        XCTAssertEqual(launch["success"] as? Bool, false)
        XCTAssertEqual(launch["exitCode"] as? Int, Int(RunCommandExitCodes.launchFailed))
    }

    @MainActor
    func testRunCommandPluginHandlesMockPhoneRequestThroughSamePath() async throws {
        let suiteId = UUID().uuidString
        let deviceId = "runcommand-mock-\(suiteId)"
        let tempDirectory = try makeTestTempDirectory("runcommand-mock")
        defer {
            Config.shared.removePairedDevice(id: deviceId)
            try? FileManager.default.removeItem(at: tempDirectory)
        }
        XCTAssertTrue(Config.shared.savePairedDevice(id: deviceId, certData: Data([0x30, 0x00])))

        let store = RunCommandStore(
            fileURL: tempDirectory.appendingPathComponent("commands.json"),
            homeDirectory: "/Users/test"
        )
        let safe = try XCTUnwrap(store.add(
            name: "Echo sample",
            executable: "/bin/echo",
            arguments: ["Hola desde Apfelbindung"],
            requiresConfirmation: false
        ).get())
        let guarded = try XCTUnwrap(store.add(
            name: "Confirm sample",
            executable: "/bin/echo",
            arguments: ["Confirmado"],
            requiresConfirmation: true
        ).get())

        let device = Device(id: deviceId, name: "Mock Phone")
        device.connectionState = .paired
        let conn = KDEConnection(host: "127.0.0.1", port: 1, isIncoming: true)
        conn.running = true
        device.kdeConn = conn

        let plugin = RunCommandPlugin(device: device, store: store)
        plugin.start()

        // Control requests use the same handle path and do not log/reject as invalid commands.
        plugin.handle(packet: NetworkPacket(type: RunCommandPacketCodec.requestType, body: ["requestCommandList": AnyCodable(true)]))
        plugin.handle(packet: NetworkPacket(type: RunCommandPacketCodec.requestType, body: ["setup": AnyCodable(true)]))
        XCTAssertNil(plugin.pendingConfirmation)
        XCTAssertNil(plugin.lastResult)

        // Mock request: exact Android key packet through plugin.handle.
        plugin.handle(packet: NetworkPacket(
            type: RunCommandPacketCodec.requestType,
            body: ["key": AnyCodable(safe.id)]
        ))
        let deadline = Date().addingTimeInterval(5)
        while plugin.lastResult == nil && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let result = try XCTUnwrap(plugin.lastResult)
        XCTAssertEqual(result.commandId, safe.id)
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "Hola desde Apfelbindung")

        // Confirmation sample still gates: no execution, pending surfaced, deny records cancelled.
        plugin.handle(packet: NetworkPacket(
            type: RunCommandPacketCodec.requestType,
            body: ["key": AnyCodable(guarded.id)]
        ))
        let pending = try XCTUnwrap(plugin.pendingConfirmation)
        XCTAssertEqual(pending.commandId, guarded.id)
        XCTAssertEqual(plugin.lastResult?.commandId, safe.id, "Guarded command must not execute before allow")
        XCTAssertTrue(plugin.confirmPending(allow: false))
        XCTAssertNil(plugin.pendingConfirmation)
        XCTAssertEqual(plugin.lastResult?.commandId, guarded.id)
        XCTAssertEqual(plugin.lastResult?.exitCode, RunCommandExitCodes.cancelledByUser)
        XCTAssertFalse(plugin.lastResult?.succeeded ?? true)

        plugin.stop()
    }

}
