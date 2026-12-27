import Foundation
import Testing
@testable import NotProtonApp

@Suite("Setting NotProton aside and putting it back")
struct NotProtonBackupTests {
    private let fm = FileManager.default

    private func places() throws -> NotProtonBackup.Places {
        let root = fm.temporaryDirectory.appending(path: "np-backup-\(UUID().uuidString)")
        var places = NotProtonBackup.Places()
        places.support = root.appending(path: "notproton")
        places.compatTools = root.appending(path: "compatibilitytools.d")
        places.applications = [root.appending(path: "Applications")]
        places.backup = root.appending(path: "backup")
        for folder in [places.support, places.compatTools.appending(path: "notproton-old"),
                       places.applications[0].appending(path: "NotProton.app")] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("1.3.3".utf8).write(to: places.support.appending(path: "dylib.version"))
        try Data("theirs".utf8).write(to: places.support.appending(path: "tools"))
        return places
    }

    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    @Test("What was installed comes back as it was")
    func roundTrip() throws {
        let places = try places()
        let app = places.applications[0].appending(path: "NotProton.app")
        #expect(NotProtonBackup.needed(places))
        try NotProtonBackup.setAside(places)
        #expect(!fm.fileExists(atPath: app.path(percentEncoded: false)))
        #expect(!NotProtonBackup.needed(places))
        try Data("ours".utf8).write(to: places.support.appending(path: "tools"))
        // A second install must not replace the backup with Decant's own files.
        try NotProtonBackup.setAside(places)
        #expect(text(places.savedSupport.appending(path: "tools")) == "theirs")

        #expect(try NotProtonBackup.putBack(places)?.lastPathComponent == "NotProton.app")
        #expect(text(places.support.appending(path: "tools")) == "theirs")
        #expect(text(places.support.appending(path: "dylib.version")) == "1.3.3")
        #expect(fm.fileExists(atPath: app.path(percentEncoded: false)))
        #expect(!NotProtonBackup.available(places))
    }

    @Test("A Mac without NotProton gets no backup")
    func nothingToSave() throws {
        var places = try places()
        places.support = places.support.appending(path: "none")
        places.applications = []
        try NotProtonBackup.setAside(places)
        #expect(!NotProtonBackup.available(places))
    }
}
