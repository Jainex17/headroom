import AppKit
import ServiceManagement

/// Started by the menu bar program with the position of its icon.
@main
@MainActor
enum HeadroomPanel {
    private static var delegate: PanelProcess?

    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--open-at-login") {
            try? SMAppService.mainApp.register()
            return
        }
        guard arguments.count > 3, arguments[1] == "--panel", let x = Double(arguments[2]), let y = Double(arguments[3]) else {
            FileHandle.standardError.write(Data("Usage: HeadroomPanel --panel <x> <y>\n".utf8))
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        delegate = PanelProcess(anchor: NSPoint(x: x, y: y))
        app.delegate = delegate
        app.run()
    }
}
