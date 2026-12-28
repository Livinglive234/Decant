// One row per CrossOver build on the Status pane

import Foundation

struct CrossOverRow: Identifiable, Equatable {

    enum Copy: Equatable {
        case none
        case ready
        case unpatched
        case damaged
        case unsupported
    }

    let buildID: String
    let install: CrossOverInstall?
    let copy: Copy
    let licensed: Bool?
    let unsupportedVersion: String?

    var id: String { install?.id ?? buildID }
    var build: RunnerBuild? { SupportedRunners.build(id: buildID) }

    var title: String {
        if let install { return install.name }
        if isDecantWine {
            return buildID == SupportedRunners.wine.id ? "Decant Wine" : "Decant Wine \(buildID)"
        }
        return "CrossOver \(SupportedRunners.displayVersion(forID: buildID))"
    }

    var isDecantWine: Bool { SupportedRunners.isDecantWine(buildID) }
    var canSetUp: Bool { (install != nil || isDecantWine) && unsupportedVersion == nil }
    var isManual: Bool { install?.isManual ?? false }

    static func == (a: CrossOverRow, b: CrossOverRow) -> Bool {
        a.buildID == b.buildID && a.install?.id == b.install?.id && a.copy == b.copy
            && a.licensed == b.licensed && a.unsupportedVersion == b.unsupportedVersion
    }

    static func rows(
        installs: [CrossOverInstall],
        licenses: [String: CrossOverLicense.Status],
        installed: [RunnerBuild],
        damaged: [String],
        orphaned: [String],
        unpatched: [String],
        bundled: Bool = false
    ) -> [CrossOverRow] {
        var rows: [CrossOverRow] = []
        var seen: Set<String> = []

        func copy(of build: String) -> Copy {
            if unpatched.contains(build) { return .unpatched }
            if installed.contains(where: { $0.id == build }) { return .ready }
            if damaged.contains(build) { return .damaged }
            return .none
        }

        for install in installs {
            switch install.support {
            case .supported(let build):
                guard seen.insert(build.id).inserted else { continue }
                rows.append(CrossOverRow(
                    buildID: build.id, install: install, copy: copy(of: build.id),
                    licensed: licenses[install.id]?.licensed, unsupportedVersion: nil
                ))
            case .unsupportedBuild(let version):
                rows.append(CrossOverRow(
                    buildID: "", install: install, copy: .none, licensed: nil, unsupportedVersion: version
                ))
            case .unreadable:
                continue
            }
        }

        let copies = installed.map(\.id) + damaged
        for build in copies where seen.insert(build).inserted {
            rows.append(CrossOverRow(
                buildID: build, install: nil, copy: copy(of: build), licensed: nil, unsupportedVersion: nil
            ))
        }
        for build in orphaned where seen.insert(build).inserted {
            rows.append(CrossOverRow(
                buildID: build, install: nil, copy: .unsupported, licensed: nil, unsupportedVersion: nil
            ))
        }
        if bundled, seen.insert(SupportedRunners.wine.id).inserted {
            rows.append(CrossOverRow(
                buildID: SupportedRunners.wine.id, install: nil, copy: .none, licensed: nil,
                unsupportedVersion: nil
            ))
        }
        return rows
    }

    // Decant Wine not yet added stays off the Status pane while there is a CrossOver to use.
    // It is added from the Add Wine/CrossOver list.
    static func onStatus(_ rows: [CrossOverRow]) -> [CrossOverRow] {
        let other = rows.contains { !$0.isDecantWine && ($0.canSetUp || $0.copy != .none) }
        return rows.filter { !(other && $0.isDecantWine && $0.copy == .none) }
    }

    // The row a picked copy already shows up under. Supported copies match by build, since
    // the app at a listed path can be swapped for another build.
    static func listing(_ install: CrossOverInstall, in rows: [CrossOverRow]) -> CrossOverRow? {
        if case .supported(let build) = install.support {
            return rows.first { $0.buildID == build.id && $0.install != nil }
        }
        return rows.first { $0.install.map { CrossOverSource.same($0.bundle, install.bundle) } ?? false }
    }
}
