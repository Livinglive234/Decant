// The runner built from stock Wine plus CrossOver's published changes, which ships inside the app.
// See wine/package.sh for what the archive holds.

import Foundation

enum WineRunner {

    static let step = String(localized: "Install Wine")

    static var bundledArchive: URL? {
        guard let archive = try? InstallPayload.root().appending(path: "runtime.tar.xz"),
              FileManager.default.fileExists(atPath: archive.path(percentEncoded: false))
        else { return nil }
        return archive
    }

    // Where a user puts their own CrossOver game-fix database. The launch script reads it.
    static var databaseFolder: URL { SupportPaths.support.appending(path: "database") }

    private static let databaseReadme = """
        CrossOver's per-game fixes are not part of Decant. They are taken from your activated CrossOver 26
        when it is installed. To supply or override them, put these files here:

          cxcompatdb.so    from CrossOver.app/Contents/SharedSupport/CrossOver/lib/wine/x86_64-unix
          tie.pub          from CrossOver.app/Contents/SharedSupport/CrossOver/share/crossover/data
          compatdb-26.dat  from ~/Library/Application Support/CrossOver
          cxfixes.xml      from ~/Library/Application Support/CrossOver
          plus the .sha256 file beside each of the last two

        They are used from the next game launch. Games run without them.

        """

    static func makeDatabaseFolder(_ folder: URL = databaseFolder) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let readme = folder.appending(path: "README.txt")
        if !FileManager.default.fileExists(atPath: readme.path(percentEncoded: false)) {
            try Data(databaseReadme.utf8).write(to: readme)
        }
    }

    // Unpacks the archive when the runner is missing or came from a different archive.
    static func unpack(
        _ archive: URL, replacingExisting: Bool = false, runners: URL = SupportPaths.runners
    ) throws {
        let fm = FileManager.default
        let target = SupportPaths.runnerRoot(forBuild: SupportedRunners.wine.id, runners: runners)
        guard let digest = Digest.sha256IfPresent(archive) else {
            throw StepFailure(step: step, detail: String(localized: "This build of Decant carries no components at all."))
        }
        let stamp = target.appending(path: "archive.sha256")
        if !replacingExisting,
           RunnerInstaller.hasClone(forBuild: SupportedRunners.wine.id, runners: runners),
           (try? String(contentsOf: stamp, encoding: .utf8)) == digest {
            return
        }

        let staging = runners.appending(path: ".\(target.lastPathComponent).new")
        try? fm.removeItem(at: staging)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let result = try Shell.run("/usr/bin/tar", [
            "-xf", archive.path(percentEncoded: false), "-C", staging.path(percentEncoded: false),
        ])
        guard result.status == 0 else {
            throw StepFailure(step: step, detail: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        RunnerInstaller.scrubDownloadMarkers(at: staging)
        try Data(digest.utf8).write(to: staging.appending(path: "archive.sha256"))
        if fm.fileExists(atPath: target.path(percentEncoded: false)) {
            _ = try fm.replaceItemAt(target, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: target)
        }
    }

    static func install(
        replacingExisting: Bool = false, report: @Sendable (RunnerSetup.Phase) -> Void = { _ in }
    ) throws -> RunnerSetup.Outcome {
        guard let archive = bundledArchive else {
            throw StepFailure(step: step, detail: String(localized: "This build of Decant carries no components at all."))
        }
        report(.unpacking)
        try unpack(archive, replacingExisting: replacingExisting)
        try makeDatabaseFolder()
        // No CrossOver is involved, so there is no license or loader pin to check.
        return try RunnerSetup.prepare(
            SupportedRunners.wine,
            license: { _ in CrossOverLicense.Status(licensed: true, detail: "", diagnostic: "bundled Wine") },
            verify: { _, _ in },
            report: report
        )
    }
}
