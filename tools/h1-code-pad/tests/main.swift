import AppKit
import Darwin

signal(SIGPIPE, SIG_IGN)
let fm = FileManager.default
let env = ProcessInfo.processInfo.environment
typealias Object = [String: Any]

func check(_ b: @autoclosure () -> Bool, _ label: String) {
  if !b() { fatalError("FAILED: " + label) }
  print("ok · " + label)
}
func mustFail(_ label: String, _ f: () throws -> Void) {
  do {
    try f()
    fatalError("Expected failure: " + label)
  } catch { print("ok · " + label) }
}

// The test executable is its own stdio peer. No desktop service, user files,
// network, model invocation, or real Codex chat is needed.
if CommandLine.arguments.dropFirst().first == "app-server" {
  let a = env["TEST_A"]!
  let b = env["TEST_B"]!
  let mode = env["TEST_MODE"]!
  let path = URL(fileURLWithPath: env["TEST_RECORD"]!)
  func emit(_ obj: Object) {
    var bytes = try! JSONSerialization.data(withJSONObject: obj)
    bytes.append(10)
    FileHandle.standardOutput.write(bytes)
  }
  while let line = readLine() {
    let obj = try! JSONSerialization.jsonObject(with: Data(line.utf8)) as! Object
    let params = obj["params"] as! Object
    let method = obj["method"] as! String
    let number = obj["id"] as? Int ?? -1
    var res = Object()
    switch method {
    case "initialize":
      if mode == "broken" { exit(0) }
      emit(["method": "test", "params": ["data": String(repeating: "x", count: 130000)]])
    case "initialized": continue
    case "thread/list":
      precondition(
        params["currentAccountOnly"] as? Bool == true && params["archived"] as? Bool == false)
      let items: [Object] = [
        ["id": a, "name": "Practice"], ["id": b, "name": "Practice"],
        ["id": UUID().uuidString, "name": "Child", "parentThreadId": a],
        ["id": UUID().uuidString, "canAcceptDirectInput": false],
        ["id": "not a uuid"],
      ]
      if let ids = params["includedThreadIds"] as? [String] {
        if mode == "missing" {
          res = ["data": []]
        } else if mode == "different" {
          res = ["data": [items[1]]]
        } else {
          res = ["data": items.filter { ids.contains($0["id"] as! String) }]
        }
      } else if params["cursor"] as? String == "next" {
        res = ["data": [items[1]]]
      } else if let s = params["searchTerm"] as? String {
        res = ["data": s == "Practice" ? items : []]
      } else {
        res = ["data": items, "nextCursor": "next"]
      }
    case "thread/queue/add":

      precondition(params["threadId"] as? String == a)
      let input = params["input"] as! [[String: String]]
      precondition(input.count == 1 && input[0]["type"] == "text")
      try! Data(input[0]["text"]!.utf8).write(to: path)
      var item = params
      item["id"] = "test-receipt"
      if mode == "bad" { item["input"] = [["type": "text", "text": "different answer"]] }
      if mode == "mismatch" { item["clientUserMessageId"] = UUID().uuidString }
      if mode == "fail" {
        emit(["id": number, "error": ["message": "unavailable"]])
        continue
      }
      res = ["queuedSubmission": item]
    default: fatalError("Unexpected RPC " + method)
    }
    emit(["id": number, "result": res])
  }
  exit(0)
}

if CommandLine.arguments[1] == "--test-receiver" {
  let testRoot = URL(fileURLWithPath: CommandLine.arguments[2])
  let inbox = ClaudeHandoff(root: testRoot)
  if let delivery = try inbox.receive(UUID(uuidString: CommandLine.arguments[3])!, timeout: 12) {
    try JSONEncoder().encode(delivery).write(to: URL(fileURLWithPath: CommandLine.arguments[4]))
    exit(0)
  }
  exit(2)
}
let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Test Drafts")
let record = root.deletingLastPathComponent().appendingPathComponent("calls")
let idA = UUID()
let idB = UUID()
let a = Chat(["id": idA.uuidString, "name": "Practice"])!
let b = Chat(["id": idB.uuidString, "name": "Practice"])!
setenv("TEST_A", a.key, 1)
setenv("TEST_B", b.key, 1)
setenv("TEST_RECORD", record.path, 1)
func peer(_ mode: String) throws -> CodexClient {
  setenv("TEST_MODE", mode, 1)
  return try CodexClient(executable: URL(fileURLWithPath: CommandLine.arguments[0]))
}
let store = BoardStore(root: root)

check(Chat.parseID(" codex://threads/" + a.key + " ") == idA, "local deep link")
check(Chat.parseID("https://example.org/" + a.key) == nil, "ignore unrelated URLs")
let revision = UUID()
check(a.submissionID(revision: revision) == a.submissionID(revision: revision), "stable retry ID")
check(
  a.submissionID(revision: revision) != b.submissionID(revision: revision),
  "same title, distinct routes")
let listed = try peer("ok").list()
check(listed.items.map(\.id) == [idA, idB] && listed.next == "next", "filters and pagination")
let found = try peer("ok").list(search: "Practice")
check(found.items.count == 2, "title search")
let more = try peer("ok").list(cursor: "next")
check(more.items.first?.id == idB, "cursor forwarded")
let resolved = try peer("ok").resolve(idB)
check(resolved.id == idB, "exact destination")

let sample = Draft(
  code: "// sample answer\n" + String(repeating: "abc", count: 28000), language: .java)
for mode in ["missing", "different", "broken"] {
  mustFail("fails closed on " + mode) { try peer(mode).enqueue(sample, to: a) }
}
let claudeA = Chat(claude: idA)
let claudeB = Chat(claude: idB)
mustFail("wrong provider") { try peer("ok").enqueue(sample, to: claudeA) }
mustFail("empty answer") { try peer("ok").enqueue(Draft(code: "  \n "), to: a) }
mustFail("oversized answer") {
  try peer("ok").enqueue(Draft(code: String(repeating: "a", count: Draft.byteLimit + 1)), to: a)
}
check(!fm.fileExists(atPath: record.path), "no message to an unchecked target")
try peer("ok").enqueue(sample, to: a)
let transmitted = try String(contentsOf: record, encoding: .utf8)
let expected = try sample.message()
check(transmitted == expected, "exact multi-buffer text payload")
for mode in ["fail", "mismatch", "bad"] {
  mustFail("reject " + mode + " receipt") { try peer(mode).enqueue(sample, to: a) }
}
let inbox = ClaudeHandoff(root: root)
let old = try store.load(a)
check(old.isBlank, "no personal example on first run")
var x = Draft(code: "print('猫')\n# ````", language: .python)
let fenced = try x.message()
check(
  fenced.contains("`````python\n") && fenced.hasSuffix("\n`````"), "embedded fences remain content")
let oldRevision = x.revision
x.replace("return 2", .python)
check(
  !x.confirm(oldRevision) && x.ready, "receipt for an earlier version does not submit current edits"
)
check(x.confirm(x.revision) && !x.ready && !x.confirm(x.revision), "prevent accidental double send")
try store.save(x, for: a)
try store.save(sample, for: b)
let stored = try store.load(a)
let other = try store.load(b)
let separate = try store.load(claudeA)
check(stored == x && other == sample && separate.isBlank, "separate drafts by chat and host")
let attrs = try fm.attributesOfItem(
  atPath: root.appendingPathComponent("codex-" + a.key + ".json").path)
check((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600, "owner-only draft")
mustFail("inactive receiver") { try inbox.send(sample, to: claudeA) }
mustFail("no Claude handoff to a Codex chat") { try inbox.send(sample, to: a) }
let timedOut = try inbox.receive(idA, timeout: 0.03)
check(timedOut == nil && inbox.list().isEmpty, "expired connection omitted")
func receiver(_ c: Chat) throws -> (Process, URL) {
  let p = Process()
  let path = root.appendingPathComponent(UUID().uuidString)
  p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
  p.arguments = ["--test-receiver", root.path, c.key, path.path]
  try p.run()
  for _ in 0..<100 {
    if inbox.waiting(c.id) { break }
    Thread.sleep(forTimeInterval: 0.03)
  }
  check(inbox.waiting(c.id), "new receiver appears")
  return (p, path)
}
let (second, unused) = try receiver(claudeB)
let (first, delivered) = try receiver(claudeA)
check(
  inbox.list().count == 2 && inbox.list(search: claudeA.suffix).map(\.id) == [idA],
  "choose exact session by suffix")
mustFail("one receiver per session") { _ = try inbox.receive(idA, timeout: 0.03) }
mustFail("empty Claude handoff") { try inbox.send(Draft(), to: claudeA) }
mustFail("reject binary") { try inbox.send(Draft(code: "hi\u{0}"), to: claudeA) }
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
app.appearance = NSAppearance(named: env["TEST_DARK"] == "1" ? .darkAqua : .aqua)
let panel = Panel(store: store)
panel.buildWindow()
check(
  panel.chat == nil && !panel.sendButton.isEnabled && !panel.editor.isEditable,
  "explicit target required")
panel.activate(a)
check(panel.draft.submitted && !panel.sendButton.isEnabled, "restore sent status")
panel.activate(claudeA)
let editor = panel.editor
check(
  editor.string.isEmpty && editor.isEditable && !panel.sendButton.isEnabled, "empty per-chat editor"
)
editor.insertText("{", replacementRange: NSRange(location: 0, length: 0))
check(editor.string == "{}" && editor.selectedRange().location == 1, "paired braces")
editor.insertNewline(nil)
check(editor.string == "{\n    \n}" && editor.selectedRange().location == 6, "indent paired block")
editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
editor.insertText("if count > 0:", replacementRange: editor.selectedRange())
panel.language.selectItem(withTitle: "Python")
panel.setLanguage()
editor.insertNewline(nil)
check(editor.string == "if count > 0:\n    ", "Python block indentation")
editor.insertBacktab(nil)
check(editor.string == "if count > 0:\n", "Shift-Tab removes one indent")
editor.insertTab(nil)
check(editor.string == "if count > 0:\n    ", "tab width")
editor.insertText("print('🍵')", replacementRange: editor.selectedRange())
editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
let initial = editor.string
editor.insertTab(nil)
check(
  editor.string.hasPrefix("    if") && editor.string.contains("\n        print"),
  "indent selected lines")
editor.insertBacktab(nil)
check(editor.string == initial, "multi-line outdent with Unicode")
for lang in CodeLanguage.allCases {
  editor.language = lang
  editor.highlight()
}
panel.language.selectItem(withTitle: "Java")
panel.setLanguage()
let body = """
  static int countPositive(int[] values) {
      int count = 0;
      for (int n : values) {
          if (n > 0) {
              count++;
          }
      }
      return count;
  }
  """
editor.insertText(body, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
editor.highlight()
check(editor.string == body && panel.draft.code == body, "editable code with preserved whitespace")
check(
  panel.sendButton.isEnabled && panel.sendButton.keyEquivalent == "\r"
    && panel.sendButton.keyEquivalentModifierMask == [.command], "active receiver and shortcut")
panel.activate(claudeB)
check(
  editor.string.isEmpty && editor.undoManager?.canUndo != true,
  "undo stack cannot cross conversation")
panel.activate(claudeA)
check(editor.string == body && editor.language == .java, "restore language and answer")
let view = panel.window.contentView!
let original = panel.window.frame
panel.window.setFrame(NSRect(x: 0, y: 0, width: 512, height: 268), display: false)
view.layoutSubtreeIfNeeded()
check(
  panel.sendButton.frame.width > 72 && panel.choose.frame.width > 40
    && panel.chatTitle.frame.width > 46 && panel.language.frame.width > 45
    && editor.enclosingScrollView!.frame.height > 65, "compact floating window layout")
panel.window.setFrame(original, display: false)
panel.window.appearance = NSAppearance(named: env["TEST_DARK"] == "1" ? .darkAqua : .aqua)
view.layoutSubtreeIfNeeded()
check(view.bounds.width > 500 && editor.enclosingScrollView!.frame.height > 190, "editor layout")
if let capture = env["TEST_CAPTURE"] {
  view.wantsLayer = true
  view.layer?.backgroundColor =
    NSColor(calibratedWhite: env["TEST_DARK"] == "1" ? 0.14 : 0.954, alpha: 1).cgColor
  view.layoutSubtreeIfNeeded()
  RunLoop.current.run(until: Date().addingTimeInterval(0.08))
  guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
    fatalError("No snapshot")
  }
  view.cacheDisplay(in: view.bounds, to: rep)
  try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: capture))
}
let picker = ChatPicker(root: root, provider: .claude)
picker.show(on: panel.window) { _ in }
picker.sheet.contentView!.layoutSubtreeIfNeeded()
check(picker.sheet.contentView!.bounds.height > 400, "Claude Code picker layout")
panel.window.endSheet(picker.sheet)
RunLoop.current.run(until: Date().addingTimeInterval(0.28))
let submitKey = NSEvent.keyEvent(
  with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
  windowNumber: panel.window.windowNumber, context: nil, characters: "\r",
  charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
let sentWithKey = panel.window.performKeyEquivalent(with: submitKey)
check(sentWithKey, "Command-Return activates the submit button")
for _ in 0..<160 {
  if panel.draft.submitted { break }
  RunLoop.current.run(until: Date().addingTimeInterval(0.05))
}
first.waitUntilExit()
check(
  first.terminationStatus == 0 && panel.draft.submitted && !panel.sendButton.isEnabled,
  "one confirmed submission to simulated Claude")
try panel.flush()
let result = try JSONDecoder().decode(
  ClaudeHandoff.Delivery.self, from: Data(contentsOf: delivered))
let answer = try Data(contentsOf: URL(fileURLWithPath: result.file))
check(
  result.status == "received" && result.language == .java && answer == Data(body.utf8),
  "exact UTF-8 text handoff")
check(
  !fm.fileExists(atPath: unused.path) && inbox.waiting(idB), "second conversation receives nothing")
let access = try fm.attributesOfItem(atPath: result.file)
check((access[.posixPermissions] as? NSNumber)?.intValue == 0o600, "private text transfer")
mustFail("one submission per request") { try inbox.send(sample, to: claudeA) }
mustFail("cannot clean a different session") { try inbox.finish(idB, receipt: result.receipt) }
try inbox.finish(idA, receipt: result.receipt)
check(!fm.fileExists(atPath: result.file), "remove receipt-specific temporary files")
let preserved = try store.load(claudeA)
check(preserved.code == body && preserved.submitted, "the editable draft survives cleanup")
second.terminate()
second.waitUntilExit()
check(!inbox.waiting(idB) && inbox.list().isEmpty, "a dead receiver is absent")
editor.insertText("\n// change", replacementRange: editor.selectedRange())
panel.checkReceiver(force: true)
check(
  !panel.draft.submitted && !panel.sendButton.isEnabled && editor.string.contains("change"),
  "edits preserved while disconnected")
print("All H1 Code Pad checks passed.")
