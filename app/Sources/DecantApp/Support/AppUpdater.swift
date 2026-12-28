import Sparkle

@MainActor
final class AppUpdater {

    private let controller: SPUStandardUpdaterController
    private let hasFeed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil

    init() {
        // The feed is this fork's own, so upstream releases can't replace it.
        #if DEBUG
        let scheduling = false
        #else
        let scheduling = hasFeed
        #endif
        controller = SPUStandardUpdaterController(
            startingUpdater: scheduling,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    func check() {
        #if !DEBUG
        if hasFeed {
            controller.checkForUpdates(nil)
        }
        #endif
    }
}
