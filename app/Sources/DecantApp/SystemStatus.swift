// Logic behind Status view

import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

enum AppVersion {
    static let fallback = "0.1.0-dev"

    static var bundled: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? fallback
    }
}

struct StatusSnapshot: Sendable {
    var steam: SteamDeployment
    var steamRunning: Bool
    var steamCannotUpdate = false
    var updateBlocked: Bool
    var crossOver: [CrossOverInstall]
    var crossOverLicense: [String: CrossOverLicense.Status] = [:]
    var runner: RunnerState
    var payload: PayloadState
    var installedRunners: [RunnerBuild] = []
    var orphanedRunners: [String] = []
    var damagedRunners: [String] = []
    var installContent: DeploymentContent.Status = .unchecked
    var rumbleEnabled = true
    var inputgenEnabled = true

    static func capture(bundledVersion: String) -> StatusSnapshot {
        let installs = CrossOverSource.discover()
        var licenses: [String: CrossOverLicense.Status] = [:]
        for install in installs where install.isUsable {
            licenses[install.id] = CrossOverLicense.check(crossOverRoot: install.crossOverRoot)
        }

        let runner = RunnerStore.state()
        let installed = RunnerStore.installedBuilds()

        return StatusSnapshot(
            steam: SteamBundle.deployment(bundledVersion: bundledVersion),
            steamRunning: SteamBundle.isRunning,
            steamCannotUpdate: SteamBundle.cannotUpdate(),
            updateBlocked: UpdateBlock.isPresent(),
            crossOver: installs,
            crossOverLicense: licenses,
            runner: runner,
            payload: PayloadInspector.inspect(builds: installed),
            installedRunners: installed,
            orphanedRunners: RunnerStore.orphanedClones(),
            damagedRunners: RunnerStore.damagedClones(),
            installContent: DeploymentContent.current(version: bundledVersion),
            rumbleEnabled: OffSwitch.isEnabled(marker: SupportPaths.rumbleOff),
            inputgenEnabled: OffSwitch.isEnabled(marker: SupportPaths.inputgenOff)
        )
    }
}

@MainActor
@Observable
final class SystemStatus {

    var snapshot: StatusSnapshot?
    var isRefreshing = false
    var activity: String?
    var outcome: String?
    var showsSteamInputNotice = false
    private(set) var highlightedRow: String?
    @ObservationIgnored private var highlightReset: Task<Void, Never>?
    private(set) var failure: String?
    private(set) var failureRemedy: Remedy?

    private var runInFlight = false
    // Tests replace the refresh so a run does not modify the real Steam/support folders
    // if run on an actual user's machine.
    @ObservationIgnored var refreshAfterRun: @MainActor (SystemStatus) async -> Void = { await $0.refresh() }
    private var checkingLicense = false

    var isBusy: Bool { activity != nil || runInFlight || checkingLicense }
    var isIdle: Bool { !isBusy && !isRefreshing }
    var canInstall: Bool { isIdle && snapshot?.installContent.blocksInstallation != true }

    enum Confirmation: Identifiable, Hashable {
        case replaceSteam
        case blockUpdates
        case installUnlicensed
        case toolUnlicensed
        case removeBuild
        case removeEverything

        var id: Self { self }
    }

    var pendingConfirmation: Confirmation?
    var generation = 0

    func beginRun(_ label: String) -> Int {
        activity = label
        AppLog.note("run begin: \(label)")
        return generation
    }

    func report(_ run: Int, _ label: String) {
        guard run == generation else { return }
        activity = label
        AppLog.note("run step: \(label)")
    }

    func endRun() {
        generation += 1
        activity = nil
        AppLog.note("run end\(failure == nil ? "" : " (failed)")")
    }

    private func record(_ error: Error) {
        setFailure(error)
        if let refusal = error as? WriteRefused {
            AppLog.note("run failed: cannot write \(refusal.path)")
        } else {
            AppLog.note("run failed: \(error.localizedDescription)")
        }
    }

    func setFailure(_ message: String) {
        failure = message
        failureRemedy = nil
    }

    func setFailure(_ error: Error) {
        let report = FailureReport([error])
        failure = report?.message
        failureRemedy = report?.remedy
    }

    func clearFailure() {
        failure = nil
        failureRemedy = nil
    }

    var usableCrossOver: CrossOverInstall? {
        snapshot?.crossOver.first(where: \.isUsable)
    }

    var usableCrossOvers: [CrossOverInstall] {
        snapshot?.crossOver.filter(\.isUsable) ?? []
    }

    var decantInSteam: Bool {
        switch snapshot?.steam {
        case .installed, .outdated: true
        default: false
        }
    }

    var crossOverRows: [CrossOverRow] {
        guard let snapshot else { return [] }
        var unpatched: [String] = []
        if case .unpatched(let builds, _) = snapshot.runner { unpatched = builds }
        return CrossOverRow.rows(
            installs: snapshot.crossOver,
            licenses: snapshot.crossOverLicense,
            installed: snapshot.installedRunners,
            damaged: snapshot.damagedRunners,
            orphaned: snapshot.orphanedRunners,
            unpatched: unpatched,
            bundled: WineRunner.bundledArchive != nil
        )
    }

    var repairSource: CrossOverInstall? {
        let builds = snapshot?.runner.builds ?? []
        for wanted in builds {
            let found = usableCrossOvers.first { install in
                if case .supported(let build) = install.support { return build.id == wanted }
                return false
            }
            if let found { return found }
        }
        return nil
    }

    var setupSource: CrossOverInstall? { repairSource ?? usableCrossOver }

    func checkLicense(for chosen: CrossOverInstall? = nil) async -> CrossOverLicense.Status? {
        guard let install = chosen ?? usableCrossOver else { return nil }
        let status = await Task.detached(priority: .userInitiated) {
            CrossOverLicense.check(crossOverRoot: install.crossOverRoot)
        }.value
        snapshot?.crossOverLicense[install.id] = status
        return status
    }

    enum Request {
        case install
        case compatibilityTool
    }

    nonisolated static func activationQuestion(
        _ request: Request, licensed: Bool?, runner: RunnerState
    ) -> Confirmation? {
        guard licensed == false else { return nil }
        switch request {
        case .install: return runner == RunnerState.none ? .installUnlicensed : nil
        case .compatibilityTool: return .toolUnlicensed
        }
    }

    func requestInstall() async {
        guard canInstall else { return }
        checkingLicense = true
        defer { checkingLicense = false }
        if WineRunner.bundledArchive == nil, let question = Self.activationQuestion(
            .install,
            licensed: await checkLicense()?.licensed,
            runner: snapshot?.runner ?? RunnerState.none
        ) {
            pendingConfirmation = question
        } else {
            await installIntoSteam()
        }
    }

    func requestCompatibilityTool(
        from chosen: CrossOverInstall? = nil, replacingExisting: Bool = false
    ) async {
        guard canInstall else { return }
        checkingLicense = true
        defer { checkingLicense = false }
        let install = chosen ?? setupSource
        if let question = Self.activationQuestion(
            .compatibilityTool,
            licensed: await checkLicense(for: install)?.licensed,
            runner: snapshot?.runner ?? RunnerState.none
        ) {
            pendingConfirmation = question
        } else {
            await setUpRunner(from: install, replacingExisting: replacingExisting)
        }
    }

    private(set) var pendingRemoval: String?

    func requestBuildRemoval(_ build: String) {
        guard canInstall else { return }
        pendingRemoval = build
        pendingConfirmation = .removeBuild
    }

    func cancelBuildRemoval() {
        pendingRemoval = nil
    }

    func removePendingBuild() async {
        guard let build = pendingRemoval else { return }
        pendingRemoval = nil
        await perform(from: RunnerInstaller.removeStep) { _ in
            let lock = try DeploymentContent.acquireInstallationLock()
            defer { lock.release() }
            try await requireUnblockedContent()
            let changed = try await Task.detached(priority: .userInitiated) {
                try RunnerInstaller.removeClone(forBuild: build)
            }.value
            let removed = String(localized: "Removed build \(SupportedRunners.displayVersion(forID: build)).")
            return changed && SteamBundle.isRunning ? "\(removed) \(Self.toolsRestartHint)" : removed
        }
    }

    func addCrossOver() async {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.prompt = String(localized: "Add")
        panel.message = String(localized: "Select a copy of CrossOver.")
        panel.directoryURL = URL(filePath: "/Applications", directoryHint: .isDirectory)

        guard panel.runModal() == .OK, let picked = panel.url else { return }

        clearFailure()
        outcome = nil

        guard CrossOverSource.looksLikeCrossOver(picked) else {
            setFailure(String(localized: "\(picked.lastPathComponent) is not a valid copy of CrossOver."))
            AppLog.note("crossOver choice refused: \(picked.path(percentEncoded: false))")
            return
        }

        await refresh()
        if let row = CrossOverRow.listing(CrossOverSource.inspect(bundle: picked), in: crossOverRows) {
            AppLog.note("crossOver already listed: \(picked.path(percentEncoded: false))")
            highlight(row)
            return
        }
        CrossOverSource.addManualBundle(picked)
        AppLog.note("crossOver added: \(picked.path(percentEncoded: false))")
        await refresh()
    }

    private(set) var d3dmetalImported = D3DMetal.isImported()
    // Looked up on refresh, so that drawing the pane does not search the Applications folders.
    private(set) var crossOverD3DMetal = D3DMetal.crossOverCopy()
    // Set while NotProton is installed and not yet backed up. Empty when its version is unknown.
    private(set) var notProtonInstalled: String?

    // The one place a row's Set Up, Repair and Reinstall decide which kind of runner it is.
    func setUp(_ row: CrossOverRow, replacingExisting: Bool = false) async {
        if row.isDecantWine {
            await setUpDecantWine(replacingExisting: replacingExisting)
        } else {
            await requestCompatibilityTool(from: row.install, replacingExisting: replacingExisting)
        }
    }

    func setUpDecantWine(replacingExisting: Bool = false) async {
        await perform(from: String(localized: "Setting up compatibility tool")) { progress in
            _ = try await Task.detached(priority: .userInitiated) {
                try WineRunner.install(replacingExisting: replacingExisting) { progress($0.label) }
            }.value
            return SteamBundle.isRunning
                ? "\(String(localized: "Compatibility tool ready.")) \(Self.toolsRestartHint)"
                : String(localized: "Compatibility tool ready.")
        }
    }

    private static func confirmReplacingCrossOverD3DMetal() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "CrossOver already supplies a working D3DMetal")
        alert.informativeText = String(localized: "An imported version replaces it for Decant Wine and for Decant's CrossOver tool, and may cause problems in games that work now. The CrossOver app itself is not changed.")
        alert.addButton(withTitle: String(localized: "Import"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func importD3DMetal() async {
        if !d3dmetalImported, D3DMetal.inCrossOver(), !Self.confirmReplacingCrossOverD3DMetal() { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Import")
        panel.message = String(localized: "Choose Apple's Game Porting Toolkit disk image or its mounted disk.")

        guard panel.runModal() == .OK, let picked = panel.url else { return }
        clearFailure()
        outcome = nil
        activity = D3DMetal.step
        defer { activity = nil }
        do {
            let image = try await Task.detached(priority: .userInitiated) {
                let image = D3DMetal.diskImage(behind: picked)
                try D3DMetal.importToolkit(from: picked)
                return image
            }.value
            d3dmetalImported = true
            outcome = String(localized: "D3DMetal imported. It is used from the next game launch.")
            AppLog.note("d3dmetal imported from \(picked.path(percentEncoded: false))")
            if let image { await offerToTrash(image) }
        } catch {
            setFailure(error)
        }
    }

    func deleteD3DMetal() {
        let alert = NSAlert()
        if D3DMetal.inCrossOver() {
            alert.messageText = String(localized: "Revert to CrossOver's D3DMetal?")
            alert.informativeText = String(localized: "The imported copy is moved to the Trash, and CrossOver's is used from the next game launch.")
            alert.addButton(withTitle: String(localized: "Revert"))
        } else {
            alert.messageText = String(localized: "Delete the imported D3DMetal?")
            alert.informativeText = String(localized: "It is moved to the Trash. An installed CrossOver's copy is used when there is one.")
            alert.addButton(withTitle: String(localized: "Delete"))
        }
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        clearFailure()
        outcome = nil
        do {
            try D3DMetal.remove()
            d3dmetalImported = false
            AppLog.note("d3dmetal deleted")
        } catch {
            setFailure(error)
        }
    }

    // Only once Decant is in Steam, so it never greets someone who has not installed yet.
    func warnIfD3DMetalMissing() async {
        guard SteamBundle.currentInsert()?.hasSuffix(SupportPaths.dylibName) == true,
              WineRunner.bundledArchive != nil, !D3DMetal.isImported(), !D3DMetal.inCrossOver() else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "D3DMetal is missing")
        alert.informativeText = String(localized: "Without Apple's D3DMetal, performance can suffer greatly, and some DirectX 12 games may not start.\n\nDownload the Game Porting Toolkit from Apple, then import its disk image here.")
        alert.addButton(withTitle: String(localized: "Download from Apple"))
        alert.addButton(withTitle: String(localized: "Import\u{2026}"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(D3DMetal.downloadPage)
        case .alertSecondButtonReturn: await importD3DMetal()
        default: break
        }
    }

    private func offerToTrash(_ image: (file: URL, mount: URL?)) async {
        let alert = NSAlert()
        alert.messageText = String(localized: "Move \(image.file.lastPathComponent) to the Trash?")
        alert.informativeText = String(localized: "D3DMetal has been copied, so the disk image is no longer needed. The space is freed when you empty the Trash.")
        alert.addButton(withTitle: String(localized: "Keep"))
        alert.addButton(withTitle: String(localized: "Move to Trash"))
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            try await Task.detached(priority: .userInitiated) { try D3DMetal.trash(image) }.value
            AppLog.note("d3dmetal disk image trashed")
        } catch {
            setFailure(error)
        }
    }

    func chooseSteam() async {
        let current = SupportPaths.Steam.app
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Select your copy of Steam.")
        panel.directoryURL = current.deletingLastPathComponent()

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let picked = URL(filePath: url.path)

        clearFailure()
        outcome = nil

        func same(_ a: URL, _ b: URL) -> Bool {
            a.standardizedFileURL.path(percentEncoded: false) == b.standardizedFileURL.path(percentEncoded: false)
        }
        guard !same(picked, current) else { return }
        if SupportPaths.Steam.isUnreachable(current) {
            let alert = NSAlert()
            alert.messageText = String(localized: "Steam at \(current.path(percentEncoded: false)) isn't connected.")
            alert.informativeText = String(localized: "If Decant is installed there, it will stay installed. Continue anyway?")
            alert.addButton(withTitle: String(localized: "Continue Anyway"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        do {
            let lock = try DeploymentContent.acquireInstallationLock()
            defer { lock.release() }
            if let refusal = Self.steamChoiceRefusal(picked, current: current) {
                setFailure(refusal)
                AppLog.note("steam choice refused: \(picked.path(percentEncoded: false))")
                return
            }

            if same(picked, SupportPaths.Steam.defaultApp) {
                UserDefaults.standard.removeObject(forKey: SupportPaths.Steam.appPathKey)
            } else {
                UserDefaults.standard.set(picked.path(percentEncoded: false), forKey: SupportPaths.Steam.appPathKey)
            }
        } catch {
            setFailure(error)
            return
        }
        AppLog.note("steam chosen: \(picked.path(percentEncoded: false))")
        await refresh()
    }

    static func steamChoiceRefusal(
        _ picked: URL, current: URL, insert: String? = SteamBundle.currentInsert()
    ) -> String? {
        guard Bundle(url: picked)?.bundleIdentifier == SteamRepair.valveIdentifier else {
            return String(localized: "\(picked.lastPathComponent) is not Steam.")
        }
        guard !picked.path(percentEncoded: false).contains(":") else {
            return String(localized: "Decant cannot use Steam from a folder with a colon in its name.")
        }
        let deployed = SupportPaths.Steam.deployedDylib(inBundle: current).path(percentEncoded: false)
        if let insert, insert.split(separator: ":").contains(Substring(deployed)) {
            return String(localized: "Decant is installed in \(current.path(percentEncoded: false)). Use Repair Steam to remove it before choosing another copy of Steam.")
        }
        return nil
    }

    private func highlight(_ row: CrossOverRow) {
        AccessibilityNotification.Announcement(String(localized: "\(row.title) is already listed.")).post()
        highlightReset?.cancel()
        highlightedRow = row.id
        highlightReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.highlightedRow = nil
        }
    }

    func removeFromList(_ install: CrossOverInstall) async {
        guard isIdle else { return }
        clearFailure()
        outcome = nil
        CrossOverSource.removeManualBundle(install.bundle)
        AppLog.note("crossOver removed from list: \(install.id)")
        await refresh()
    }

    private static let toolsRestartHint = String(localized: "Restart Steam to update its list of compatibility tools.")

    private func runnerOutcome(_ result: RunnerSetup.Outcome) -> String {
        if result.stagedNothing { return String(localized: "Compatibility tool is already set up.") }
        guard result.toolsChanged, SteamBundle.isRunning else { return String(localized: "Compatibility tool ready.") }
        return String(localized: "Compatibility tool ready. \(Self.toolsRestartHint)")
    }

    func perform(
        from first: String,
        _ body: (_ progress: @escaping @Sendable (String) -> Void) async throws -> String?
    ) async {
        guard !runInFlight else {
            AppLog.note("run refused: '\(first)' overlaps a run already in flight")
            return
        }
        runInFlight = true
        defer { runInFlight = false }

        clearFailure()
        outcome = nil
        let run = beginRun(first)
        defer { endRun() }

        do {
            outcome = try await body { label in
                Task { @MainActor in self.report(run, label) }
            }
        } catch {
            record(error)
        }

        await refreshAfterRun(self)
    }

    private func setUpRunner(from install: CrossOverInstall?, replacingExisting: Bool = false) async {
        guard let install else {
            setFailure(String(localized: "No supported copy of CrossOver found."))
            AppLog.note("run refused: no supported CrossOver")
            outcome = nil
            return
        }

        await perform(from: RunnerSetup.Phase.cloning.label) { progress in
            // Cached sizes outlive a recopy of the same build
            if case .supported(let build) = install.support { runnerSizes[build.id] = nil }
            let lock = try DeploymentContent.acquireInstallationLock()
            defer { lock.release() }
            try await requireInstallableContent()
            let result = try await Task.detached(priority: .userInitiated) {
                try RunnerSetup.run(from: install, replacingExisting: replacingExisting) {
                    progress($0.label)
                }
            }.value

            return runnerOutcome(result)
        }
    }

    func fetchValveBinaries() async {
        guard canInstall else { return }
        await perform(from: ValveFetcher.Phase.verifying.label) { progress in
            let lock = try DeploymentContent.acquireInstallationLock()
            defer { lock.release() }
            try await requireInstallableContent()
            let result = try await ValveFetcher.run { progress($0.label) }
            return result.wroteNothing ? nil : String(localized: "Downloaded missing components.")
        }
    }

    static let steamInputNoticeTitle = String(localized: "Steam Input needs a permission!")
    static let steamInputNotice = String(localized: """
            Steam Input needs your help in order to function. If you use controllers, please read this!

            You need to go to System Settings - Privacy & Security - System & App Protection Override and add Steam to the list. Steam Input requires this permission with or without Decant. Prior to 27.3, this permission request was shown to the user as a system dialog when Steam requested it and was presented as being for Input Monitoring and for Accessibility. 27.3 changes that.

            When Decant is installed, previously granted permissions for Steam are reset. So…please grant this permission if you want Steam Input to work. Otherwise, you can skip this.
            """)

    private static let steamInputNoticeKey = "steamInputNoticeShown"
    private static let steamInputNoticePendingKey = "steamInputNoticePending"

    func dismissSteamInputNotice() {
        showsSteamInputNotice = false
    }

    private static let restartHint = String(localized: "Steam was stopped, so start it again.")
    private static let permissionsHint = String(localized: "macOS did not reset Steam's permissions, so Steam Input and Remote Play may not work. Reset them in Status.")

    private static let toolNotActivated =
        String(localized: "The compatibility tool was not set up because CrossOver is not activated.")

    private func requireInstallableContent() async throws {
        try await requireUnblockedContent()
        let running = await Task.detached(priority: .utility) {
            RunnerStore.clonedBuilds().contains {
                RunnerInstaller.isRunning(from: SupportPaths.runnerRoot(forBuild: $0))
            }
        }.value
        guard !running else {
            throw StepFailure(step: SteamInstaller.step, detail: String(localized: "A game or Wine tool is running. Quit it before updating Decant."))
        }
    }

    private func requireUnblockedContent() async throws {
        let version = AppVersion.bundled
        let content = await Task.detached(priority: .utility) {
            DeploymentContent.current(version: version)
        }.value
        snapshot?.installContent = content
        guard !content.blocksInstallation else {
            throw StepFailure(step: SteamInstaller.step,
                              detail: String(localized: "Installation is blocked. Refresh Status and use the Decant app that installed this build."))
        }
    }

    private static func confirmReplacingNotProton() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Replace NotProton with Decant?")
        alert.informativeText = String(localized: "Steam is closed, and NotProton is removed from it. The NotProton app, its files and a copy of your prefixes are saved in a backup. Decant takes over your prefixes, database and tool choices. You can restore NotProton later from this screen.")
        alert.addButton(withTitle: String(localized: "Replace NotProton"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func installIntoSteam() async {
        if NotProtonBackup.needed(), !Self.confirmReplacingNotProton() { return }
        defer {
            let defaults = UserDefaults.standard
            if failure == nil, defaults.bool(forKey: Self.steamInputNoticePendingKey),
               !defaults.bool(forKey: Self.steamInputNoticeKey) {
                defaults.set(true, forKey: Self.steamInputNoticeKey)
                defaults.removeObject(forKey: Self.steamInputNoticePendingKey)
                AppLog.note("steam input: permission notice shown")
                showsSteamInputNotice = true
            }
        }
        await perform(from: InstallPhase.checkingPayload.label) { progress in
            if NotProtonBackup.needed() {
                try Self.requireNotProtonClosed()
                try await Task.detached(priority: .userInitiated) {
                    _ = try SteamBundle.stopClient(app: SupportPaths.Steam.app, step: NotProtonBackup.step, onStopping: {})
                    try NotProtonBackup.setAside()
                }.value
                AppLog.note("notproton set aside")
            }
            let lock = try DeploymentContent.acquireInstallationLock()
            defer { lock.release() }
            let result = try await Task.detached(priority: .userInitiated) {
                try SteamInstaller.run(holdingInstallationLock: true, report: { progress($0.label) })
            }.value

            if result.permissionsReset {
                UserDefaults.standard.set(true, forKey: Self.steamInputNoticePendingKey)
            }
            var parts = [String(localized: "Decant successfully installed.")]
            if result.stoppedClient { parts.append(Self.restartHint) }
            if result.permissionsResetFailed { parts.append(Self.permissionsHint) }
            let install = usableCrossOver
            let state = await Task.detached(priority: .userInitiated) {
                (runner: RunnerStore.state(),
                 payload: PayloadInspector.inspect(),
                 license: install.map { CrossOverLicense.check(crossOverRoot: $0.crossOverRoot) })
            }.value

            let hasCrossOver = state.runner.builds.contains { $0 != SupportedRunners.wine.id }
            // Decant Wine goes in by itself only where there is no CrossOver to use. A copy
            // already there is kept current.
            if WineRunner.bundledArchive != nil,
               state.runner.builds.contains(SupportedRunners.wine.id)
                || (!hasCrossOver && state.license?.licensed != true) {
                progress(String(localized: "Setting up compatibility tool"))
                _ = try await Task.detached(priority: .userInitiated) {
                    try WineRunner.install { progress($0.label) }
                }.value
            }
            if let install, state.license?.licensed == true, !hasCrossOver {
                progress(String(localized: "Setting up compatibility tool"))
                // A tool that came up is the expected case and goes unsaid. Failure
                // throws, and an unactivated CrossOver is reported below.
                _ = try await Task.detached(priority: .userInitiated) {
                    try RunnerSetup.run(from: install) { progress($0.label) }
                }.value
            } else if install != nil, state.license?.licensed == false, !hasCrossOver {
                // Not a failure, Decant was installed but without a compatibility tool
                parts.append(Self.toolNotActivated)
            }

            // Fetch binaries from Valve
            let valve = try ValvePackageManifest.bundled()
            let needsValve = await Task.detached(priority: .utility) {
                valve.files.contains { Digest.sha256IfPresent(SupportPaths.bridge.appending(path: $0.bridgePath)) != $0.sha256 }
            }.value
            if needsValve {
                progress(String(localized: "Downloading missing components"))
                _ = try await ValveFetcher.run { progress($0.label) }
            }

            try await Task.detached(priority: .userInitiated) {
                try SteamInstaller.finish(result)
            }.value

            return parts.joined(separator: " ")
        }
        if failure == nil { await warnIfD3DMetalMissing() }
    }

    func setUpdateBlock(_ blocked: Bool) async {
        await perform(from: blocked ? String(localized: "Blocking Steam client updates")
                                    : String(localized: "Allowing Steam client updates")) { _ in
            if blocked {
                try UpdateBlock.write()
                return String(localized: "Steam client updates are blocked.")
            }

            try UpdateBlock.remove()
            return String(localized: "Steam client updates are allowed.")
        }
    }

    func setRumble(_ enabled: Bool) async {
        await perform(from: enabled ? String(localized: "Turning on rumble support")
                                    : String(localized: "Turning off rumble support")) { _ in
            try OffSwitch.set(enabled, marker: SupportPaths.rumbleOff)
            return enabled
                ? String(localized: "Rumble support is on.")
                : String(localized: "Rumble support is off.")
        }
    }

    func setInputgen(_ enabled: Bool) async {
        await perform(from: enabled ? String(localized: "Turning on support for multiple simultaneous controllers")
                                    : String(localized: "Turning off support for multiple simultaneous controllers")) { _ in
            try OffSwitch.set(enabled, marker: SupportPaths.inputgenOff)
            return enabled
                ? String(localized: "Support for multiple simultaneous controllers is on.")
                : String(localized: "Support for multiple simultaneous controllers is off.")
        }
    }

    func repairSteam() async {
        await perform(from: RepairPhase.checking.label) { progress in
            let lock = try DeploymentContent.acquireInstallationLock()
            defer { lock.release() }
            let result = try await SteamRepair.run(report: { progress($0.label) })

            var parts = [String(localized: "Steam restored to its original state.")]
            if result.stoppedClient { parts.append(Self.restartHint) }
            if result.permissionsResetFailed { parts.append(Self.permissionsHint) }
            return parts.joined(separator: " ")
        }
    }

    func resetSteamPermissions() async {
        await perform(from: String(localized: "Resetting Steam's permissions")) { _ in
            guard SteamBundle.resetPermissions() else {
                throw StepFailure(
                    step: String(localized: "Reset Steam's permissions"),
                    detail: String(localized: "macOS did not reset Steam's permissions.")
                )
            }
            return SteamBundle.isRunning
                ? String(localized: "Steam's permissions were reset. Restart Steam so macOS asks again.")
                : String(localized: "Steam's permissions were reset. Steam asks for them again when it needs them.")
        }
    }

    private(set) var notProtonBackedUp = NotProtonBackup.available()

    private static func requireNotProtonClosed() throws {
        let open = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .contains { $0.bundleURL?.lastPathComponent == "NotProton.app" }
        if open {
            throw StepFailure(step: NotProtonBackup.step, detail: String(localized: "NotProton is open. Quit it, then try again."))
        }
    }

    func restoreNotProton() async {
        let alert = NSAlert()
        alert.messageText = String(localized: "Restore NotProton?")
        alert.informativeText = String(localized: "Decant is removed from Steam, and NotProton is put back into it with its files. You can keep your prefixes as they are now, or go back to how they were when Decant took over, which moves the current ones to the Trash.")
        // The first button is the default.
        alert.addButton(withTitle: String(localized: "Restore and Keep Current Prefixes"))
        alert.addButton(withTitle: String(localized: "Restore Old Prefixes"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let choice = alert.runModal()
        guard choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn else { return }
        let keepingPrefixes = choice == .alertFirstButtonReturn
        var restored: URL?
        await perform(from: UninstallPhase.stoppingClient.label) { progress in
            try Self.requireNotProtonClosed()
            let result = try await Uninstall.run { progress($0.label) }
            if let partial = result.partialRemoval { return partial }
            restored = try await Task.detached(priority: .userInitiated) {
                try NotProtonBackup.putBack(keepingPrefixes: keepingPrefixes)
            }.value
            return result.steamNeedsRedownload
                ? String(localized: "NotProton's files are back. Steam could not be restored, so reinstall it from steampowered.com first.")
                : NotProtonBackup.isHooked
                    ? String(localized: "NotProton is restored.")
                    : String(localized: "NotProton's files are back. Open NotProton and install it into Steam.")
        }
        notProtonBackedUp = NotProtonBackup.available()
        if let restored { offerNotProton(at: restored, keptPrefixes: keepingPrefixes) }
    }

    // What came back, for the popup. The hook is checked rather than assumed.
    private static func restoredSummary(keptPrefixes: Bool) -> String {
        var lines = [
            String(localized: "\u{2022} The NotProton app, its settings and database"),
            String(localized: "\u{2022} Its compatibility tools and your tool choices for each game"),
            keptPrefixes
                ? String(localized: "\u{2022} Your prefixes, kept as they are now with your saves")
                : String(localized: "\u{2022} Your prefixes as they were before Decant; the newer ones are in the Trash"),
        ]
        lines.append(NotProtonBackup.isHooked
            ? String(localized: "\u{2022} NotProton's install in Steam")
            : String(localized: "NotProton is not in Steam yet. Open it and press Install."))
        lines.append("")
        lines.append(String(localized: "Decant is removed from Steam."))
        return lines.joined(separator: "\n")
    }

    private func offerNotProton(at app: URL, keptPrefixes: Bool) {
        let alert = NSAlert()
        alert.messageText = String(localized: "NotProton is restored")
        alert.informativeText = Self.restoredSummary(keptPrefixes: keptPrefixes)
        alert.addButton(withTitle: String(localized: "Quit Decant and Open NotProton"))
        alert.addButton(withTitle: String(localized: "Quit Decant"))
        alert.addButton(withTitle: String(localized: "Close"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if error == nil { Task { @MainActor in NSApp.terminate(nil) } }
            }
        case .alertSecondButtonReturn:
            NSApp.terminate(nil)
        default:
            break
        }
    }

    func deleteNotProtonBackup() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Delete the NotProton backup?")
        alert.informativeText = String(localized: "The saved NotProton app, its files and its copy of your prefixes are moved to the Trash, and NotProton can no longer be restored from Decant. Decant and the prefixes in use are not changed.")
        alert.addButton(withTitle: String(localized: "Delete")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        clearFailure()
        outcome = nil
        discardNotProtonBackup()
    }

    private func discardNotProtonBackup() {
        do {
            try NotProtonBackup.discard()
        } catch {
            setFailure(error)
        }
        notProtonBackedUp = NotProtonBackup.available()
    }

    func removeDecantAndNotProton() async {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Remove Decant and NotProton?")
        alert.informativeText = String(localized: "Decant is removed from Steam and the saved NotProton setup, including its copy of your prefixes, is moved to the Trash. Windows games and the prefixes in use are not removed.")
        alert.addButton(withTitle: String(localized: "Remove Both")).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        await removeEverything()
        guard failure == nil else { return }
        discardNotProtonBackup()
    }

    func removeEverything() async {
        await perform(from: UninstallPhase.stoppingClient.label) { progress in
            let result = try await Uninstall.run { progress($0.label) }
            UserDefaults.standard.removeObject(forKey: Self.steamInputNoticeKey)
            UserDefaults.standard.removeObject(forKey: Self.steamInputNoticePendingKey)

            if let partial = result.partialRemoval { return partial }
            let removed = result.steamNeedsRedownload
                ? String(localized: "Decant has been removed. Steam could not be restored. Reinstall Steam from steampowered.com before using it again.")
                : String(localized: "Decant has been removed.")
            return result.permissionsResetFailed ? [removed, Self.permissionsHint].joined(separator: " ") : removed
        }
    }

    func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }

        let version = AppVersion.bundled
        let captured = await Task.detached(priority: .userInitiated) {
            StatusSnapshot.capture(bundledVersion: version)
        }.value
        snapshot = captured
        notProtonBackedUp = NotProtonBackup.available()
        notProtonInstalled = NotProtonBackup.needed() ? NotProtonBackup.installedVersion() ?? "" : nil
        d3dmetalImported = D3DMetal.isImported()
        crossOverD3DMetal = D3DMetal.crossOverCopy()
        AppLog.note(captured)
        await refreshRunnerStorage(cleanTemplates: !captured.installContent.blocksInstallation)
    }

    private(set) var runnerSizes: [String: Int64] = [:]
    private(set) var templateSizes: [String: [CompatTool.Flavor: Int64]] = [:]
    private(set) var templateCleanupFailure: String?
    private(set) var bridgeCopyBytes: Int64 = 0

    func refreshRunnerStorage(
        runners: URL = SupportPaths.runners, libraries: [SteamLibrary] = PrefixStore.libraries(),
        cleanTemplates: Bool = true,
        acquireInstallationLock: @escaping @Sendable () throws -> DeploymentContent.InstallationLock = {
            try DeploymentContent.acquireInstallationLock()
        }
    ) async {
        let known = runnerSizes
        let measured = await Task.detached(priority: .utility) {
            let failures: [StepFailure]
            if cleanTemplates, let lock = try? acquireInstallationLock() {
                defer { lock.release() }
                RunnerInstaller.removeLeftoverRemovals(runners: runners)
                failures = RunnerInstaller.removeStalePrefixTemplates(
                    runners: runners, libraries: libraries, reportBusy: false)
            } else {
                failures = []
            }
            var sizes: [String: Int64] = [:]
            var templates: [String: [CompatTool.Flavor: Int64]] = [:]
            let bridgeCopies = libraries.reduce(Int64(0)) { total, library in
                let folder = library.compatdata.appending(path: SupportPaths.prefixTemplateFolder)
                var info = stat()
                guard lstat(folder.path(percentEncoded: false), &info) == 0,
                    info.st_mode & S_IFMT == S_IFDIR else { return total }
                return total + PrefixStore.directoryBytes(
                    folder.appending(path: SupportPaths.bridgeCacheFolder), metric: .allocated)
            }
            for build in RunnerStore.clonedBuilds(in: runners) {
                sizes[build] = known[build] ?? RunnerStore.cloneSize(forBuild: build, runners: runners)
                templates[build] = libraries.reduce(into: [:]) { totals, library in
                    let folder = library.compatdata.appending(path: SupportPaths.prefixTemplateFolder)
                    var info = stat()
                    guard lstat(folder.path(percentEncoded: false), &info) == 0,
                        info.st_mode & S_IFMT == S_IFDIR else { return }
                    for flavor in CompatTool.Flavor.allCases {
                        let template = SupportPaths.prefixTemplate(forBuild: build, flavor: flavor, in: library)
                        totals[flavor, default: 0] += PrefixStore.directoryBytes(template, metric: .allocated)
                    }
                }
            }
            return (sizes, templates, failures, bridgeCopies)
        }.value
        runnerSizes = measured.0
        templateSizes = measured.1
        templateCleanupFailure = measured.2.isEmpty ? nil : measured.2.map(\.detail).joined(separator: "\n")
        bridgeCopyBytes = measured.3
    }
}
