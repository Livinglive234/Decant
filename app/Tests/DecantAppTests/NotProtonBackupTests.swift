import Foundation
import Testing
@testable import DecantApp

@Suite("Setting NotProton aside and putting it back")
struct NotProtonBackupTests {
    private let fm = FileManager.default

    private func write(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path(percentEncoded: false)) }

    private func places() throws -> NotProtonBackup.Places {
        let root = fm.temporaryDirectory.appending(path: "np-backup-\(UUID().uuidString)")
        var places = NotProtonBackup.Places()
        places.steamApp = root.appending(path: "Steam.app")
        places.support = root.appending(path: "decant")
        places.legacySupport = root.appending(path: "notproton")
        places.config = root.appending(path: "config/decant")
        places.legacyConfig = root.appending(path: "config/notproton")
        places.compatTools = root.appending(path: "compatibilitytools.d")
        places.steamConfig = root.appending(path: "config.vdf")
        places.prefixFolders = [root.appending(path: "compatdata")]
        places.applications = [root.appending(path: "Applications")]
        places.backup = root.appending(path: "backup")
        try write("1.3.3", places.legacySupport.appending(path: "dylib.version"))
        try write("db", places.legacySupport.appending(path: "database/cxfixes.xml"))
        try write("run", places.compatTools.appending(path: "notproton-26.3/run"))
        try write("\"name\" \"notproton-26.3\"", places.steamConfig)
        try write("save", places.prefixFolders[0].appending(path: "1/pfx/save"))
        try write("", places.prefixFolders[0].appending(path: "1/.notproton-seeded"))
        try write("app", places.applications[0].appending(path: "NotProton.app/app"))
        return places
    }

    @Test("Everything of NotProton's moves aside and comes back as it was")
    func roundTrip() throws {
        let places = try places()
        let app = places.applications[0].appending(path: "NotProton.app")
        let prefix = places.prefixFolders[0].appending(path: "1")
        #expect(NotProtonBackup.needed(places))
        var detached = false
        var attached: String?
        try write("hook", places.steamApp.appending(path: "Contents/MacOS/notproton.dylib"))
        #expect(NotProtonBackup.installedVersion(places) == "1.3.3")
        try NotProtonBackup.setAside(places, detach: { detached = true })

        #expect(detached)
        #expect(!exists(app))
        #expect(!exists(places.legacySupport))
        #expect(!exists(places.compatTools.appending(path: "notproton-26.3")))
        #expect(text(places.support.appending(path: "database/cxfixes.xml")) == "db")
        #expect(text(places.steamConfig) == "\"name\" \"decant-proton-26.3\"")
        #expect(exists(prefix.appending(path: ".decant-seeded")))
        #expect(!NotProtonBackup.needed(places))
        #expect(NotProtonBackup.summary(places)?.prefixes == 1)

        try write("changed", prefix.appending(path: "pfx/save"))
        #expect(try NotProtonBackup.putBack(places, keepingPrefixes: false, attach: { attached = text($0) })?.lastPathComponent == "NotProton.app")
        #expect(attached == "hook")
        #expect(exists(app))
        #expect(text(places.legacySupport.appending(path: "dylib.version")) == "1.3.3")
        #expect(text(places.compatTools.appending(path: "notproton-26.3/run")) == "run")
        #expect(text(places.steamConfig) == "\"name\" \"notproton-26.3\"")
        #expect(text(prefix.appending(path: "pfx/save")) == "save")
        #expect(exists(prefix.appending(path: ".notproton-seeded")))
        #expect(!NotProtonBackup.available(places))
    }

    @Test("Restoring can keep the prefixes as they are now")
    func keepsPrefixes() throws {
        let places = try places()
        let prefix = places.prefixFolders[0].appending(path: "1")
        try NotProtonBackup.setAside(places, detach: {})
        try write("changed", prefix.appending(path: "pfx/save"))
        try NotProtonBackup.putBack(places, attach: { _ in })
        #expect(text(prefix.appending(path: "pfx/save")) == "changed")
        #expect(exists(prefix.appending(path: ".notproton-seeded")))
        #expect(!exists(prefix.appending(path: ".decant-seeded")))
    }

    @Test("A folder is kept when its replacement cannot be moved in")
    func keepsTheOldFolder() throws {
        let places = try places()
        let folder = places.backup
        try write("first", folder.appending(path: "a"))
        #expect(throws: (any Error).self) {
            try NotProtonBackup.replace(folder, with: folder.appendingPathExtension("missing"))
        }
        #expect(text(folder.appending(path: "a")) == "first")

        let new = folder.appendingPathExtension("new")
        try write("second", new.appending(path: "a"))
        try NotProtonBackup.replace(folder, with: new)
        #expect(text(folder.appending(path: "a")) == "second")
        #expect(!exists(folder.appendingPathExtension("old")))
    }

    @Test("Valve files NotProton fetched are reused only when they match")
    func carriesValveFiles() throws {
        let places = try places()
        let bridge = places.legacySupport.appending(path: "bridge")
        try write("good", bridge.appending(path: "a/good.dll"))
        try write("stale", bridge.appending(path: "a/stale.dll"))
        let digest = try #require(Digest.sha256IfPresent(bridge.appending(path: "a/good.dll")))
        let files = ["a/good.dll", "a/stale.dll"].map {
            ValveFile(bridgePath: $0, package: "p", innerPath: "i", sha256: digest)
        }
        try NotProtonBackup.setAside(places, detach: {}, valveFiles: files)
        #expect(text(places.support.appending(path: "bridge/a/good.dll")) == "good")
        #expect(!exists(places.support.appending(path: "bridge/a/stale.dll")))
    }

    @Test("A Mac without NotProton gets no backup")
    func nothingToSave() throws {
        var places = try places()
        places.legacySupport = places.legacySupport.appending(path: "none")
        places.applications = []
        try NotProtonBackup.setAside(places, detach: {})
        #expect(!NotProtonBackup.available(places))
    }
}
