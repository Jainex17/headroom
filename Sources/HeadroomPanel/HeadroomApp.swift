import AppKit
import ServiceManagement

/// Started by the menu bar program: with the position of its icon for the panel, with the name of the window to show, or for the welcome window.
@main
@MainActor
enum HeadroomPanel {
    private static var delegate: (any NSApplicationDelegate)?

    static func main() {
        let arguments = CommandLine.arguments
        #if DEBUG
        if DebugSnapshots.findIfAsked() || DebugSnapshots.uninstallIfAsked() { return }
        #endif
        if arguments.count >= 2, arguments[1] == "--welcome" {
            delegate = WelcomeProcess(first: arguments.dropFirst(2).first == "first")
        } else if arguments.count >= 3, arguments[1] == "--pick", let kind = PickerKind(rawValue: arguments[2]) {
            delegate = PickerProcess(kind)
        } else if arguments.count > 3, arguments[1] == "--panel", let x = Double(arguments[2]), let y = Double(arguments[3]) {
            delegate = PanelProcess(anchor: NSPoint(x: x, y: y), waits: arguments.dropFirst(4).first == "wait")
        } else {
            FileHandle.standardError.write(Data("Usage: HeadroomPanel --panel <x> <y> [wait] | --pick clipboard|emoji|apps|snippets|awake | --welcome [first]\n".utf8))
            exit(2)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
