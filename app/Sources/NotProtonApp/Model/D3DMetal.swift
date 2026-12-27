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
