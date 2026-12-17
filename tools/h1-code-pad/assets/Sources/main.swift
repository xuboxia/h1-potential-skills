import AppKit

signal(SIGPIPE, SIG_IGN)
umask(0o077)
let args = CommandLine.arguments
if args.count >= 2 && ["--receive", "--finish"].contains(args[1]) {
  guard args.count == (args[1] == "--receive" ? 3 : 4),
    let session = UUID(uuidString: args[2])
  else {
    print("Use an expanded Claude Code session UUID in the current local chat.")
    exit(2)
  }
  let handoff = ClaudeHandoff(root: BoardStore.shared.root)
  do {
    if args[1] == "--receive" {
      if let result = try handoff.receive(session) {
        var json = try JSONEncoder().encode(result)
        json.append(10)
        FileHandle.standardOutput.write(json)
      } else {
        print(#"{"status":"timeout"}"#)
      }
    } else {
      guard let id = UUID(uuidString: args[3]) else { exit(2) }
      try handoff.finish(session, receipt: id)
      print(#"{"status":"cleaned"}"#)
    }
  } catch {
    print(
      (error as? ChatDeliveryError)?.message
        ?? "Claude Code handoff unavailable. Check the local folder.")
    exit(1)
  }
  exit(0)
}
if CommandLine.arguments.contains("--doctor") {
  do {
    let desktop = try Desktop.locate()
    let client = try CodexClient(executable: desktop.cli)
    let list = try client.list()
    if let chat = list.items.first { _ = try client.resolve(chat.id) }
    print(
      list.items.isEmpty
        ? "Connected. Create a local Codex chat and send it a prompt first."
        : "Connected. Chat listing and exact ID lookup work. No code sent.")
    exit(0)
  } catch {
    print(error.localizedDescription)
    exit(1)
  }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
if let icon = NSImage(
  systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: "Code")
{
  let appIcon = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { _ in
    NSColor(calibratedRed: 0.12, green: 0.31, blue: 0.81, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 7, y: 7, width: 114, height: 114), xRadius: 26, yRadius: 26)
      .fill()
    let symbol = icon.withSymbolConfiguration(.init(paletteColors: [.white])) ?? icon
    symbol.draw(in: NSRect(x: 21, y: 32, width: 86, height: 64))
    return true
  }
  app.applicationIconImage = appIcon
}
let menu = NSMenu()
let applicationMenu = NSMenu()
let mainItem = NSMenuItem()
mainItem.submenu = applicationMenu
menu.addItem(mainItem)
applicationMenu.addItem(
  withTitle: L("Quit H1 Code Pad", "退出 H1 Code Pad"),
  action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
let edit = NSMenu(title: L("Edit", "编辑"))
let item = NSMenuItem(title: edit.title, action: nil, keyEquivalent: "")
item.submenu = edit
menu.addItem(item)
for (name, action, key) in [
  (L("Undo", "撤销"), "undo:", "z"), (L("Redo", "重做"), "redo:", "Z"),
  (L("Cut", "剪切"), "cut:", "x"), (L("Copy", "复制"), "copy:", "c"),
  (L("Paste", "粘贴"), "paste:", "v"), (L("Select All", "全选"), "selectAll:", "a"),
] {
  edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
}
app.mainMenu = menu
let panel = Panel()
app.delegate = panel
app.run()
