// Decant takes NotProton's place, since both hook the same Steam. Everything of NotProton's is
// moved aside first, with a copy of the prefixes as they were, so that it can all be put back.
// The "notproton" names here are NotProton's own.

import Foundation

enum NotProtonBackup {

    static let step = String(localized: "Restore NotProton")

    struct Places {
        var steamApp = SupportPaths.Steam.app
        var support = SupportPaths.support
        var legacySupport = SupportPaths.applicationSupport.appending(path: "notproton")
        var config = URL.homeDirectory.appending(path: ".config/decant")
        var legacyConfig = URL.homeDirectory.appending(path: ".config/notproton")
        var compatTools = SupportPaths.Steam.compatTools
        var steamConfig = SupportPaths.Steam.userData.appending(path: "config/config.vdf")
        // Read from Steam's library list only when asked for, which most uses never do.
        var chosenPrefixFolders: [URL]?
        var prefixFolders: [URL] {
            get { chosenPrefixFolders ?? PrefixStore.libraries().map(\.compatdata) }
            set { chosenPrefixFolders = newValue }
        }
        var applications = [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")]
        var backup = SupportPaths.applicationSupport.appending(path: "Decant-NotProton-backup")

        var savedHook: URL { backup.appending(path: NotProtonBackup.dylibName) }
        var savedSupport: URL { backup.appending(path: "notproton") }
        var savedConfig: URL { backup.appending(path: "config") }
        var savedTools: URL { backup.appending(path: "compatibilitytools.d") }
        var savedPrefixes: URL { backup.appending(path: "compatdata") }
        var savedApp: URL { backup.appending(path: "NotProton.app") }
        // Where things were, so they go back to the same folders.
        var record: URL { backup.appending(path: "locations.json") }
    }

    private struct Locations: Codable {
        var app: String?
        var prefixFolders: [String]
    }

    static let dylibName = "notproton.dylib"

    static var isHooked: Bool { SteamBundle.currentInsert()?.hasSuffix(dylibName) == true }

    // Unhooks NotProton from Steam. Its files are already saved by then.
    typealias Detach = () throws -> Void

    static func detachFromSteam() throws {
        _ = try Uninstall.detach(from: SupportPaths.Steam.app, innerPlist: SupportPaths.Steam.innerInfoPlist,
                                 updateBlocks: [], dylibName: dylibName)
    }

    // Puts NotProton's hook back into Steam, so NotProton reads as installed again.
    typealias Attach = (_ savedHook: URL) throws -> Void

    static func attachToSteam(_ savedHook: URL) throws {
        let app = SupportPaths.Steam.app
        let dylib = app.appending(path: "Contents/MacOS/\(dylibName)")
        let plist = SupportPaths.Steam.infoPlist(inBundle: app)
        var resetFailed = false
        try SteamBundle.resettingPermissions(of: app, reset: { SteamBundle.resetPermissions() },
                                             failed: &resetFailed) {
            try SteamInstaller.install(savedHook, at: dylib)
            try SteamInstaller.setInsert(at: plist, to: dylib)
            try SteamInstaller.signInserted(dylib, app: app, step: step)
        }
        SteamBundle.register(app)
    }

    struct Summary {
        let folder: URL
        let made: Date?
        let prefixes: Int
    }

    // What Prefix Backups lists. Templates and lock files are not prefixes.
    static func summary(_ places: Places = Places()) -> Summary? {
        guard available(places) else { return nil }
        let prefixes = contents(places.savedPrefixes).flatMap(contents).filter { !$0.lastPathComponent.isEmpty && UInt64($0.lastPathComponent) != nil }
        let made = try? places.record.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        return Summary(folder: places.backup, made: made, prefixes: prefixes.count)
    }

    static func installedVersion(_ places: Places = Places()) -> String? {
        if let app = originalApp(places), let version = CrossOverSource.releaseVersion(of: app) {
            return version
        }
        let recorded = try? String(contentsOf: places.legacySupport.appending(path: "dylib.version"), encoding: .utf8)
        return recorded?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Data of the user's own that Decant carries on with.
    private static let carriedOver = ["database", "plugins", "variants", "show-all-plugins",
                                      "dismissed-fixes", "dismissed-marks"]

    private static var fm: FileManager { .default }

    private static func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path(percentEncoded: false)) }

    static func available(_ places: Places = Places()) -> Bool { exists(places.record) }

    private static func originalApp(_ places: Places) -> URL? {
        places.applications.map { $0.appending(path: "NotProton.app") }.first(where: exists)
    }

    static func needed(_ places: Places = Places()) -> Bool {
        !available(places)
            && (originalApp(places) != nil || exists(places.legacySupport.appending(path: "dylib.version")))
    }

    // Copies are APFS clones where the disk allows it, so they take next to no space.
    private static func clone(_ source: URL, to destination: URL) throws {
        let result = try Shell.run("/bin/cp", [
            "-c", "-R", "-p", source.path(percentEncoded: false), destination.path(percentEncoded: false),
        ])
        guard result.status == 0 else {
            throw StepFailure(step: step, detail: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func contents(_ folder: URL) -> [URL] {
        (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    private static func legacyTools(_ folder: URL) -> [URL] {
        contents(folder).filter { $0.lastPathComponent.hasPrefix("notproton") || $0.lastPathComponent == "np-native" }
    }

    // Which tool each game uses is written by name in Steam's config.
    private static let toolNames = [("\"notproton-", "\"decant-proton-"), ("\"notproton\"", "\"decant-proton\""), ("\"np-native\"", "\"dc-native\"")]

    private static func renameTools(in config: URL, back: Bool) throws {
        guard exists(config) else { return }
        var text = try String(contentsOf: config, encoding: .utf8)
        for (theirs, ours) in toolNames {
            text = text.replacingOccurrences(of: back ? ours : theirs, with: back ? theirs : ours)
        }
        try text.write(to: config, atomically: true, encoding: .utf8)
    }

    private static func renameTemplate(in folder: URL, back: Bool) {
        let theirs = folder.appending(path: "notproton-template")
        let ours = folder.appending(path: SupportPaths.prefixTemplateFolder)
        let (from, to) = back ? (ours, theirs) : (theirs, ours)
        if exists(from), !exists(to) { try? fm.moveItem(at: from, to: to) }
    }

    // The marker files inside a prefix say which tool made it.
    private static func renameMarkers(in folder: URL, back: Bool = false, depth: Int = 0) {
        let (from, to) = back ? (".decant-", ".notproton-") : (".notproton-", ".decant-")
        for entry in contents(folder) {
            let name = entry.lastPathComponent
            if name.hasPrefix(from) {
                let renamed = folder.appending(path: name.replacingOccurrences(of: from, with: to))
                try? fm.moveItem(at: entry, to: renamed)
            } else if depth < 2, name != "drive_c",
                      (try? entry.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true {
                renameMarkers(in: entry, back: back, depth: depth + 1)
            }
        }
    }

    // Valve's files that NotProton already fetched. Only exact matches, so anything else is
    // downloaded as usual.
    private static func carryValveFiles(from: URL, to: URL, _ files: [ValveFile]) {
        for file in files {
            let source = from.appending(path: file.bridgePath)
            let target = to.appending(path: file.bridgePath)
            guard !exists(target), Digest.sha256IfPresent(source) == file.sha256 else { continue }
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? clone(source, to: target)
        }
    }

    // The old folder is only deleted once the new one is in its place.
    static func replace(_ folder: URL, with new: URL) throws {
        guard exists(folder) else { return try fm.moveItem(at: new, to: folder) }
        let old = folder.appendingPathExtension("old")
        try? fm.removeItem(at: old)
        try fm.moveItem(at: folder, to: old)
        do {
            try fm.moveItem(at: new, to: folder)
        } catch {
            try? fm.moveItem(at: old, to: folder)
            throw error
        }
        try? fm.removeItem(at: old)
    }

    static func setAside(_ places: Places = Places(), detach: Detach = detachFromSteam,
                         valveFiles: [ValveFile] = (try? ValvePackageManifest.bundled().files) ?? []) throws {
        guard needed(places) else { return }
        let staging = places.backup.appendingPathExtension("new")
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        // The same layout as the finished backup, so one set of names serves both.
        var staged = places
        staged.backup = staging
        for folder in [staged.savedTools, staged.savedPrefixes] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        // Everything is copied before anything is taken away.
        if exists(places.legacySupport) { try clone(places.legacySupport, to: staged.savedSupport) }
        if exists(places.legacyConfig) { try clone(places.legacyConfig, to: staged.savedConfig) }
        for tool in legacyTools(places.compatTools) {
            try clone(tool, to: staged.savedTools.appending(path: tool.lastPathComponent))
        }
        var locations = Locations(app: nil, prefixFolders: [])
        for folder in places.prefixFolders where exists(folder) {
            try clone(folder, to: staged.savedPrefixes.appending(path: "\(locations.prefixFolders.count)"))
            locations.prefixFolders.append(folder.path(percentEncoded: false))
        }

        try fm.createDirectory(at: places.support, withIntermediateDirectories: true)
        for name in carriedOver {
            let source = places.legacySupport.appending(path: name)
            let target = places.support.appending(path: name)
            if exists(source), !exists(target) { try clone(source, to: target) }
        }
        if exists(places.legacyConfig), !exists(places.config) { try clone(places.legacyConfig, to: places.config) }

        let hook = places.steamApp.appending(path: "Contents/MacOS/\(dylibName)")
        if exists(hook) { try clone(hook, to: staged.savedHook) }

        carryValveFiles(from: places.legacySupport.appending(path: "bridge"),
                        to: places.support.appending(path: "bridge"), valveFiles)

        try detach()

        // Moved, so that its own updater cannot put it back over Decant.
        let app = originalApp(places)
        if let app {
            locations.app = app.path(percentEncoded: false)
            try fm.moveItem(at: app, to: staged.savedApp)
        }
        do {
            try JSONEncoder().encode(locations).write(to: staged.record)
            try replace(places.backup, with: staging)
        } catch {
            if let app { try? fm.moveItem(at: staged.savedApp, to: app) }
            throw error
        }

        try renameTools(in: places.steamConfig, back: false)
        for folder in places.prefixFolders {
            // NotProton's prefix template is Decant's now, so it is not rebuilt.
            renameTemplate(in: folder, back: false)
            renameMarkers(in: folder)
        }
        for folder in [places.legacySupport, places.legacyConfig] + legacyTools(places.compatTools) where exists(folder) {
            try fm.removeItem(at: folder)
        }
    }

    // Run after Decant has been removed from Steam. Returns the restored app, if there was one.
    @discardableResult
    static func putBack(_ places: Places = Places(), keepingPrefixes: Bool = true,
                        attach: Attach = attachToSteam) throws -> URL? {
        guard available(places) else {
            throw StepFailure(step: step, detail: String(localized: "There is no NotProton backup to restore."))
        }
        let locations = try JSONDecoder().decode(Locations.self, from: Data(contentsOf: places.record))

        func restore(_ saved: URL, to target: URL) throws {
            guard exists(saved) else { return }
            if exists(target) { try fm.trashItem(at: target, resultingItemURL: nil) }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try clone(saved, to: target)
        }
        try restore(places.savedSupport, to: places.legacySupport)
        try restore(places.savedConfig, to: places.legacyConfig)
        for tool in contents(places.savedTools) {
            try restore(tool, to: places.compatTools.appending(path: tool.lastPathComponent))
        }
        if keepingPrefixes {
            // The prefixes stay as they are now, under NotProton's names again.
            for path in locations.prefixFolders {
                let folder = URL(filePath: path)
                renameTemplate(in: folder, back: true)
                renameMarkers(in: folder, back: true)
            }
        } else {
            // Each prefix goes back as it was. The one Decant used goes to the Trash, and prefixes
            // made since are left where they are.
            for (index, path) in locations.prefixFolders.enumerated() {
                for prefix in contents(places.savedPrefixes.appending(path: "\(index)")) {
                    try restore(prefix, to: URL(filePath: path).appending(path: prefix.lastPathComponent))
                }
            }
            for path in locations.prefixFolders {
                let renamed = URL(filePath: path).appending(path: SupportPaths.prefixTemplateFolder)
                if exists(URL(filePath: path).appending(path: "notproton-template")), exists(renamed) {
                    try? fm.trashItem(at: renamed, resultingItemURL: nil)
                }
            }
        }
        try renameTools(in: places.steamConfig, back: true)

        var restored: URL?
        if let path = locations.app, exists(places.savedApp), !exists(URL(filePath: path)) {
            try fm.moveItem(at: places.savedApp, to: URL(filePath: path))
            restored = URL(filePath: path)
        }
        if exists(places.savedHook) {
            do {
                try attach(places.savedHook)
            } catch {
                // The files are back either way, and NotProton can install its hook itself.
                AppLog.note("notproton hook not put back: \(error.localizedDescription)")
            }
        }
        try fm.trashItem(at: places.backup, resultingItemURL: nil)
        return restored
    }

    // For someone who wants neither. To the Trash, not erased.
    static func discard(_ places: Places = Places()) throws {
        if exists(places.backup) { try fm.trashItem(at: places.backup, resultingItemURL: nil) }
    }
}
