import Foundation

/// Test-only stand-in for the native presenter window manager, which lives in
/// the SwiftUI views layer. The unhosted test bundle compiles the Core,
/// Network, Pairing and Plugins sources directly; `DeviceManager` only needs
/// these presenter-window hooks to link. Presenter window behavior itself is
/// not exercised by the unit tests.
@MainActor
final class PresenterWindowManager: NSObject {
    static let shared = PresenterWindowManager()

    private override init() {
        super.init()
    }

    func open(deviceId: String) {}
    func closeIfDevice(_ id: String) {}
    func close(releasingInput: Bool) {}
    func windowWillClose(_ notification: Notification) {}
}

/// Creates a unique temporary directory for filesystem-bound tests.
func makeTestTempDirectory(_ label: String = "apfelbindung-tests") throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Repository root derived from the compiled source path of the calling test file.
func testRepoRoot(filePath: String = #filePath) -> URL {
    URL(fileURLWithPath: filePath)
        .deletingLastPathComponent() // ApfelbindungTests
        .deletingLastPathComponent() // repository root
}
