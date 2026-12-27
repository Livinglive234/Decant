import Sparkle

@MainActor
final class AppUpdater {

    private let controller: SPUStandardUpdaterController

    init() {
        // This fork ships no update feed, so upstream releases can't replace it.
        #if DEBUG
        let scheduling = false
        #else
        let scheduling = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
        #endif
        controller = SPUStandardUpdaterController(
            startingUpdater: scheduling,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    func check() {
        #if !DEBUG
        if Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil {
            controller.checkForUpdates(nil)
        }
        #endif
    }
}
