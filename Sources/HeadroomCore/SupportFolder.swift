import Foundation

enum SupportFolder {
    /// Debug builds can use another folder, so tests and pictures do not touch the user's data: HEADROOM_SUPPORT=<folder>
    static var url: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["HEADROOM_SUPPORT"] { return URL(filePath: path) }
        #endif
        return URL.applicationSupportDirectory.appending(path: "Headroom")
    }
}
