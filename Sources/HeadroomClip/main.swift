// The menu bar part starts this for one task, and it quits right after. So large pictures and the texts of
// the snippets never stay in the memory of a program that is always running.
import AppKit
import HeadroomCore

let arguments = CommandLine.arguments.dropFirst()
switch arguments.first {
case "--save": save()
case "--expand": await expand(arguments.dropFirst().first ?? "")
default:
    FileHandle.standardError.write(Data("Usage: HeadroomClip --save | --expand <keyword>\n".utf8))
    exit(2)
}

/// Saves what was just copied, with the app in front as the one it comes from.
/// The menu bar part does not ask for that app itself, because the answer stays in its memory as 1.5 MB.
func save() {
    let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    let pasteboard = NSPasteboard.general
    let types = Set((pasteboard.types ?? []).map(\.rawValue))
    guard types.isDisjoint(with: ClipContent.privateMarks) else { return }

    let copied = pasteboard.changeCount
    var items: [ClipContent.Item] = []
    for item in (pasteboard.pasteboardItems ?? []).prefix(500) {
        var parts: ClipContent.Item = [:]
        for type in ClipContent.wanted where item.types.contains(.init(type)) {
            // Pictures often come as PNG and as TIFF, which is many times larger.
            if type == "public.tiff" {
                guard parts[ClipContent.png] == nil, parts[ClipContent.text] == nil, let tiff = item.data(forType: .tiff) else { continue }
                parts[ClipContent.png] = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
            } else {
                parts[type] = item.data(forType: .init(type))
            }
        }
        items.append(parts)
    }
    // Something newer was copied while this was reading, so the data can be a mix. The menu bar part starts this again.
    guard pasteboard.changeCount == copied, let content = ClipContent(items) else { return }
    do { try ClipStore().add(content, app: app) } catch { fail("could not save a copy", error) }
}

/// Takes back the keyword the user typed and puts the text of the snippet there.
@MainActor func expand(_ keyword: String) async {
    do {
        guard let snippet = try SnippetStore().snippets.first(where: { $0.keyword == keyword }) else { return }
        await Keyboard.insert(snippet.filled { NSPasteboard.general.string(forType: .string) ?? "" }, replacing: keyword.count)
        // macOS drops key presses it has not delivered yet when the program that made them quits.
        try? await Task.sleep(for: .milliseconds(500))
    } catch { fail("could not read the snippets", error) }
}

func fail(_ what: String, _ error: any Error) {
    NSLog("Headroom \(what): \(error)")
    exit(1)
}
