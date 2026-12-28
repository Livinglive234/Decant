// Apple's D3DMetal is not shipped. The user imports it from Apple's Game Porting Toolkit,
// or the launch script borrows the copy inside an installed CrossOver.

import Foundation

enum D3DMetal {

    static let step = String(localized: "Import D3DMetal")
    static let downloadPage = URL(string: "https://developer.apple.com/games/game-porting-toolkit/")!

    static var folder: URL { SupportPaths.runners.deletingLastPathComponent().appending(path: "gptk") }

    private static let framework = "external/D3DMetal.framework"

    static func isImported(_ folder: URL = folder) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: framework).path(percentEncoded: false))
    }

    // The places the launch script borrows a copy from when nothing was imported.
    static func crossOverCopy(
        applications: [URL] = [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")]
    ) -> URL? {
        for folder in applications {
            let apps = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            // The same order the script's glob takes them in.
            for app in apps.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where app.lastPathComponent.hasPrefix("CrossOver") && app.pathExtension == "app" {
                let copy = app.appending(path: "Contents/SharedSupport/CrossOver/lib64/apple_gptk")
                if isImported(copy) { return copy }
            }
        }
        return nil
    }

    static func inCrossOver(
        applications: [URL] = [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")]
    ) -> Bool {
        crossOverCopy(applications: applications) != nil
    }

    static func version(_ folder: URL = folder) -> String? {
        let plist = folder.appending(path: framework).appending(path: "Resources/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return info["CFBundleShortVersionString"] as? String
    }

    // Accepts the folder holding external/ and wine/, or anything above it.
    static func libraryFolder(in root: URL) -> URL? {
        let fm = FileManager.default
        func holds(_ url: URL) -> Bool {
            fm.fileExists(atPath: url.appending(path: framework).path(percentEncoded: false))
                && fm.fileExists(atPath: url.appending(path: "wine/x86_64-windows/d3d11.dll").path(percentEncoded: false))
        }
        for sub in ["", "lib", "redist/lib", "lib64/apple_gptk",
                    "Contents/SharedSupport/CrossOver/lib64/apple_gptk"] {
            let candidate = sub.isEmpty ? root : root.appending(path: sub)
            if holds(candidate) { return candidate }
        }
        return nil
    }

    // The disk image behind what was picked: the file itself, or the one mounted there.
    static func diskImage(behind source: URL) -> (file: URL, mount: URL?)? {
        if source.pathExtension.lowercased() == "dmg" { return (source, nil) }
        guard let result = try? Shell.run("/usr/bin/hdiutil", ["info", "-plist"]), result.status == 0 else { return nil }
        return diskImage(behind: source, info: Data(result.stdout.utf8))
    }

    static func diskImage(behind source: URL, info: Data) -> (file: URL, mount: URL?)? {
        guard let plist = try? PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
              let images = plist["images"] as? [[String: Any]] else { return nil }
        let picked = source.standardizedFileURL.pathComponents
        for image in images {
            guard let path = image["image-path"] as? String,
                  let entities = image["system-entities"] as? [[String: Any]] else { continue }
            for mount in entities.compactMap({ $0["mount-point"] as? String }) {
                let root = URL(filePath: mount).standardizedFileURL
                if picked.starts(with: root.pathComponents) { return (URL(filePath: path), root) }
            }
        }
        return nil
    }

    // To the Trash, not erased, so a wrong choice can be undone.
    static func trash(_ image: (file: URL, mount: URL?)) throws {
        if let mount = image.mount {
            _ = try? Shell.run("/usr/bin/hdiutil", ["detach", mount.path(percentEncoded: false)])
        }
        try FileManager.default.trashItem(at: image.file, resultingItemURL: nil)
    }

    // Removes the imported copy only. CrossOver's own is never touched.
    static func remove(_ folder: URL = folder) throws {
        try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
    }

    // Takes a folder, or Apple's disk image, which holds the toolkit in a second image.
    static func importToolkit(from source: URL, to destination: URL = folder) throws {
        var mounted: [URL] = []
        defer {
            for mount in mounted.reversed() {
                _ = try? Shell.run("/usr/bin/hdiutil", ["detach", "-force", mount.path(percentEncoded: false)])
            }
        }
        guard let found = try search(source, mounted: &mounted, depth: 0) else {
            throw StepFailure(step: step, detail: String(localized: "No D3DMetal was found there. Choose Apple's Game Porting Toolkit disk image."))
        }
        try copy(found, to: destination)
    }

    private static func search(_ source: URL, mounted: inout [URL], depth: Int) throws -> URL? {
        guard depth < 3 else { return nil }
        var root = source
        if source.pathExtension.lowercased() == "dmg" {
            let mount = FileManager.default.temporaryDirectory.appending(path: "decant-gptk-\(UUID().uuidString)")
            // No input is given, so an image with a license to accept fails here
            // and the user opens it in Finder, where they can read it.
            let result = try Shell.run("/usr/bin/hdiutil", [
                "attach", "-nobrowse", "-readonly", "-mountpoint", mount.path(percentEncoded: false),
                source.path(percentEncoded: false),
            ])
            guard result.status == 0 else {
                throw StepFailure(step: step, detail: String(localized: "That disk image could not be opened here. Open it in Finder, accept Apple's license, then choose the mounted disk."))
            }
            mounted.append(mount)
            root = mount
        }
        if let found = libraryFolder(in: root) { return found }
        let inner = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for image in inner where image.pathExtension.lowercased() == "dmg" {
            if let found = try search(image, mounted: &mounted, depth: depth + 1) { return found }
        }
        return nil
    }

    private static func copy(_ library: URL, to destination: URL) throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent().appending(path: ".gptk.new")
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        for name in ["external", "wine"] {
            try fm.copyItem(at: library.appending(path: name), to: staging.appending(path: name))
        }
        RunnerInstaller.scrubDownloadMarkers(at: staging)
        if fm.fileExists(atPath: destination.path(percentEncoded: false)) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: staging, to: destination)
    }
}
