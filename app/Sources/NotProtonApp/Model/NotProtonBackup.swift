// Decant takes NotProton's place, since both hook the same Steam. What was there is set aside
// first, outside the support folder so that removing Decant leaves it alone, and can be put back.

import AppKit

enum NotProtonBackup {

    static let step = String(localized: "Restore NotProton")

    struct Places {
        var support = SupportPaths.support
        var compatTools = SupportPaths.Steam.compatTools
        var applications = [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")]
        var backup = SupportPaths.applicationSupport.appending(path: "Decant-NotProton-backup")

        var marker: URL { support.appending(path: "decant") }
        var savedSupport: URL { backup.appending(path: "notproton") }
        var savedTools: URL { backup.appending(path: "compatibilitytools.d") }
        var savedApp: URL { backup.appending(path: "NotProton.app") }
        // Where the app was, so it goes back to the same folder.
        var savedAppHome: URL { backup.appending(path: "app-location") }
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    static func available(_ places: Places = Places()) -> Bool {
        exists(places.savedSupport) || exists(places.savedApp)
    }

    private static func originalApps(_ places: Places) -> [URL] {
        places.applications.map { $0.appending(path: "NotProton.app") }.filter(exists)
    }

    // Once Decant has marked the folder, what is installed is its own.
    static func needed(_ places: Places = Places()) -> Bool {
        !exists(places.marker) && !available(places)
            && (!originalApps(places).isEmpty || exists(places.support.appending(path: "dylib.version")))
    }

    // Copies are APFS clones, so they take next to no space.
    private static func clone(_ source: URL, to destination: URL) throws {
        let result = try Shell.run("/bin/cp", [
            "-c", "-R", "-p", source.path(percentEncoded: false), destination.path(percentEncoded: false),
        ])
        guard result.status == 0 else {
            throw StepFailure(step: step, detail: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    static func setAside(_ places: Places = Places()) throws {
        let fm = FileManager.default
        guard needed(places) else { return try mark(places) }
        let staging = places.backup.appendingPathExtension("new")
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging.appending(path: "compatibilitytools.d"), withIntermediateDirectories: true)
        if exists(places.support) { try clone(places.support, to: staging.appending(path: "notproton")) }
        for tool in SupportPaths.Steam.notprotonTools(in: places.compatTools) {
            try clone(tool, to: staging.appending(path: "compatibilitytools.d").appending(path: tool.lastPathComponent))
        }
        // Moved, so that its own updater cannot put it back over Decant.
        if let app = originalApps(places).first {
            try Data(app.deletingLastPathComponent().path(percentEncoded: false).utf8)
                .write(to: staging.appending(path: "app-location"))
            try fm.moveItem(at: app, to: staging.appending(path: "NotProton.app"))
        }
        do {
            try fm.moveItem(at: staging, to: places.backup)
        } catch {
            if let app = originalApps(places).first { try? fm.moveItem(at: staging.appending(path: "NotProton.app"), to: app) }
            throw error
        }
        // NotProton's version record would otherwise read as a newer Decant.
        let version = places.support.appending(path: "dylib.version")
        try? fm.removeItem(at: version)
        try? fm.removeItem(at: DeploymentContent.record(beside: version))
        try mark(places)
    }

    private static func mark(_ places: Places) throws {
        try FileManager.default.createDirectory(at: places.support, withIntermediateDirectories: true)
        try Data().write(to: places.marker)
    }

    // Run after Decant has been removed from Steam. Returns the restored app, if there was one.
    @discardableResult
    static func putBack(_ places: Places = Places()) throws -> URL? {
        let fm = FileManager.default
        guard available(places) else {
            throw StepFailure(step: step, detail: String(localized: "There is no NotProton backup to restore."))
        }
        func replace(in folder: URL, from saved: URL) throws {
            guard exists(saved) else { return }
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in try fm.contentsOfDirectory(atPath: saved.path(percentEncoded: false)) {
                let target = folder.appending(path: name)
                if exists(target) { try fm.removeItem(at: target) }
                try clone(saved.appending(path: name), to: target)
            }
        }
        try replace(in: places.support, from: places.savedSupport)
        try replace(in: places.compatTools, from: places.savedTools)
        try? fm.removeItem(at: places.marker)
        var restored: URL?
        if exists(places.savedApp) {
            let home = (try? String(contentsOf: places.savedAppHome, encoding: .utf8)) ?? "/Applications"
            let app = URL(filePath: home).appending(path: "NotProton.app")
            if !exists(app) {
                try fm.moveItem(at: places.savedApp, to: app)
                restored = app
            }
        }
        // To the Trash, so nothing is lost if the restore was not what was wanted.
        try fm.trashItem(at: places.backup, resultingItemURL: nil)
        return restored
    }
}
