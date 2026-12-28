// Path construction for the Decant support directory and Steam

import Foundation

enum SupportPaths {

    static let supportDirName = "decant"
    static let dylibName = "decant.dylib"

    static var home: URL {
        URL(filePath: NSHomeDirectory())
    }

    static var applicationSupport: URL {
        home.appending(path: "Library/Application Support")
    }

    // ~/Library/Application Support/decant
    static var support: URL {
        applicationSupport.appending(path: supportDirName)
    }

    static var bridge: URL { support.appending(path: "bridge") }
    static var runners: URL { support.appending(path: "runners") }
    static var backups: URL { support.appending(path: "backups") }
    static var plugins: URL { support.appending(path: "plugins") }
    static var variants: URL { support.appending(path: "variants") }

    // Kept in sync with np_config_path in file.c.
    static var config: URL { config(environment: ProcessInfo.processInfo.environment, home: home) }

    static func config(environment: [String: String], home: URL) -> URL {
        if let xdg = environment["XDG_CONFIG_HOME"], xdg.hasPrefix("/") {
            return URL(filePath: xdg).appending(path: supportDirName)
        }
        return home.appending(path: ".config/\(supportDirName)")
    }

    static var configPlugins: URL { config.appending(path: "plugins") }
    static var launchers: URL { support.appending(path: "launchers") }

    static var signatures: URL {
        support.appending(path: "signatures/macos.arm64")
    }

    static var fonts: URL { support.appending(path: "fonts") }
    static var overlayShim: URL { support.appending(path: "overlay-shim.dylib") }
    static var pluginHost: URL { support.appending(path: "plugin-host.dylib") }
    static var iconmaker: URL { support.appending(path: "iconmaker") }
    static var appinfo: URL { support.appending(path: "appinfo") }
    static var ownlaunch: URL { support.appending(path: "ownlaunch") }

    static var packageDownloads: URL {
        home.appending(path: "Library/Caches/\(supportDirName)/valve-packages")
    }

    static var winetricksDownloads: URL {
        home.appending(path: "Library/Caches/\(supportDirName)/winetricks")
    }

    static var deployedVersion: URL { support.appending(path: "dylib.version") }

    static var rumbleOff: URL { support.appending(path: "rumble-off") }
    static var inputgenOff: URL { support.appending(path: "inputgen-off") }

    // Read by the dylib at Steam launch, in np_compat_load_tool_list.
    static var toolList: URL { support.appending(path: "tools") }

    // Only a copy made from the user's CrossOver is named for it. The bundled Wine is just Wine.
    static func runnerFolderName(forBuild build: String) -> String {
        SupportedRunners.isDecantWine(build) ? "wine-\(build)" : "crossover-\(build)"
    }

    static func runnerPayloadName(forBuild build: String) -> String {
        SupportedRunners.isDecantWine(build) ? "Wine" : "CrossOver"
    }

    static func runnerBuild(fromFolderName name: String) -> String? {
        for prefix in ["crossover-", "wine-"] where name.hasPrefix(prefix) {
            let build = String(name.dropFirst(prefix.count))
            // Only a folder that maps back to the same name is one of ours.
            if runnerFolderName(forBuild: build) == name { return build }
        }
        return nil
    }

    static func runnerRoot(forBuild build: String, runners: URL = SupportPaths.runners) -> URL {
        runners.appending(path: runnerFolderName(forBuild: build))
    }

    static func crossOverRoot(inBundle bundle: URL) -> URL {
        bundle.appending(path: "Contents/SharedSupport/CrossOver")
    }

    static func clonedRoot(forBuild build: String, runners: URL = SupportPaths.runners) -> URL {
        runnerRoot(forBuild: build, runners: runners).appending(path: runnerPayloadName(forBuild: build))
    }

    static func prefixTemplates(forBuild build: String, in library: SteamLibrary) -> [URL] {
        CompatTool.Flavor.allCases.map { prefixTemplate(forBuild: build, flavor: $0, in: library) }
    }

    static func prefixTemplate(forBuild build: String, flavor: CompatTool.Flavor, in library: SteamLibrary) -> URL {
        library.compatdata.appending(path: prefixTemplateFolder).appending(path: prefixTemplateName(forBuild: build, flavor: flavor))
    }

    static func prefixTemplateName(forBuild build: String, flavor: CompatTool.Flavor) -> String {
        "\(runnerFolderName(forBuild: build))-\(flavor.unixDir)"
    }

    static let prefixTemplateFolder = "decant-template"
    static let prefixTemplateLock = ".decant-template.lock"

    // Variant templates are named <slot>+<variant names>.
    static func isPrefixTemplateName(_ name: String) -> Bool {
        let slot = name.prefix { $0 != "+" }
        return slot.wholeMatch(of: #/(crossover|wine)-[A-Za-z0-9.-]+-(x86_64|aarch64)-unix/#) != nil
            && (slot.count == name.count || name.dropFirst(slot.count).wholeMatch(of: #/(\+[A-Za-z0-9._-]+)+/#) != nil)
    }
    static let bridgeCacheFolder = "bridge"

    enum Steam {
        static let defaultApp = URL(filePath: "/Applications/Steam.app")
        static let appPathKey = "steamAppPath"

        static var app: URL {
            UserDefaults.standard.string(forKey: appPathKey).map { URL(filePath: $0) } ?? defaultApp
        }
        static func isUnreachable(_ bundle: URL = app) -> Bool {
            !FileManager.default.fileExists(atPath: bundle.deletingLastPathComponent().path(percentEncoded: false))
        }
        static var infoPlist: URL { infoPlist(inBundle: app) }
        static var executable: URL { app.appending(path: "Contents/MacOS/steam_osx") }
        static var deployedDylib: URL { deployedDylib(inBundle: app) }

        static func infoPlist(inBundle bundle: URL) -> URL {
            bundle.appending(path: "Contents/Info.plist")
        }

        static func deployedDylib(inBundle bundle: URL) -> URL {
            bundle.appending(path: "Contents/MacOS/\(dylibName)")
        }

        static var userData: URL {
            SupportPaths.applicationSupport.appending(path: "Steam")
        }

        static var configFile: URL { userData.appending(path: "steam.cfg") }

        static var innerApp: URL { userData.appending(path: "Steam.AppBundle/Steam") }
        static var innerInfoPlist: URL { innerApp.appending(path: "Contents/Info.plist") }

        static var innerClient: URL { innerApp.appending(path: "Contents/MacOS") }

        static var innerConfigFile: URL { innerClient.appending(path: "steam.cfg") }
        static var legacyCompat: URL { innerClient.appending(path: "legacycompat") }

        static var compatTools: URL { userData.appending(path: "compatibilitytools.d") }

        // Not decant*, or remove_unlisted_tools would delete it.
        static let nativeToolName = "dc-native"

        static func decantTools(in directory: URL = compatTools) -> [URL] {
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
            )) ?? []
            return entries.filter {
                $0.lastPathComponent.hasPrefix("decant")
                    || $0.lastPathComponent == nativeToolName
            }
        }

        static var libraryFoldersVDF: URL { userData.appending(path: "steamapps/libraryfolders.vdf") }
    }
}
