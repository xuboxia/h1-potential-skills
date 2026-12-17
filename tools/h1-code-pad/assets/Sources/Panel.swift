import AppKit

final class AnswerWindow: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
  var submitShortcut: (() -> Void)?

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let keys = event.modifierFlags.intersection([.shift, .option, .command, .control])
    if event.type == .keyDown, keys == [.command], event.keyCode == 36 || event.keyCode == 76 {
      if !event.isARepeat && attachedSheet == nil { submitShortcut?() }
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

final class Panel: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate {
  let store: BoardStore
  let window = AnswerWindow(
    contentRect: NSRect(x: 0, y: 0, width: 665, height: 435),
    styleMask: [.titled, .closable, .resizable, .miniaturizable],
    backing: .buffered, defer: false)
  let editor = CodeEditor()
  let choose = NSButton(title: L("Choose chat", "选择对话"), target: nil, action: nil)
  let chatTitle = NSTextField(labelWithString: "")
  let viewChat = NSButton(title: L("Open chat", "打开对话"), target: nil, action: nil)
  let language = NSPopUpButton(frame: .zero, pullsDown: false)
  let pin = NSButton(checkboxWithTitle: L("Pin", "置顶"), target: nil, action: nil)
  let sendButton = NSButton(title: L("Send code", "提交代码"), target: nil, action: nil)
  let status = NSTextField(labelWithString: "")
  let counter = NSTextField(labelWithString: "")
  private var picker: ChatPicker?
  private var watcher: Timer?
  private var available = false
  private var changed = false
  private var updating = false
  private var saveWork: DispatchWorkItem?
  private var sending = false
  private(set) var chat: Chat?
  private(set) var draft = Draft()
  private var inbox: ClaudeHandoff { ClaudeHandoff(root: store.root) }
  private let ready = L("Draft saved on this Mac.", "草稿已保存在这台 Mac 上。")
  private let waiting = L(
    "Run /h1-code-pad in this Claude Code chat.", "请在这条 Claude Code 对话里输入 /h1-code-pad。")
  private let noTarget = L("Choose the chat that asked the question.", "请选择刚才出题的对话。")

  init(store: BoardStore = .shared) { self.store = store }

  func applicationDidFinishLaunching(_ notification: Notification) {
    buildWindow()
    if !window.setFrameUsingName("H1CodePad") { window.center() }
    window.setFrameAutosaveName("H1CodePad")
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    pick(CommandLine.arguments.contains("--claude") ? .claude : .codex)
  }

  func buildWindow() {
    window.title = "H1 Code Pad"
    window.submitShortcut = { [weak self] in
      if self?.sendButton.isEnabled == true { self?.send() }
    }
    window.isReleasedWhenClosed = false
    window.isFloatingPanel = true
    window.hidesOnDeactivate = false
    window.minSize = NSSize(width: 512, height: 268)
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.delegate = self
    pin.state = .on
    window.level = .floating
    let bindings: [(NSControl, Selector)] = [
      (choose, #selector(chooseChat)), (viewChat, #selector(openChat)),
      (pin, #selector(togglePin)), (sendButton, #selector(send)),
      (language, #selector(setLanguage)),
    ]
    for (v, a) in bindings {
      v.target = self
      v.action = a
      v.setContentCompressionResistancePriority(.required, for: .horizontal)
      v.setContentHuggingPriority(.defaultHigh, for: .horizontal)
    }
    choose.keyEquivalent = ","
    choose.keyEquivalentModifierMask = [.command]
    language.addItems(withTitles: CodeLanguage.allCases.map(\.title))
    language.setAccessibilityLabel(L("Code language", "编程语言"))
    language.toolTip = L(
      "Syntax highlighting and indentation only. No code runs here.", "只控制语法高亮和缩进。这里不会运行代码。")
    chatTitle.font = .systemFont(ofSize: 13, weight: .semibold)
    for v in [chatTitle, status] {
      v.lineBreakMode = .byTruncatingMiddle
      v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      v.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.drawsBackground = true
    scroll.backgroundColor = .textBackgroundColor
    scroll.wantsLayer = true
    scroll.layer?.cornerRadius = 8
    scroll.layer?.borderColor = NSColor.separatorColor.cgColor
    scroll.layer?.borderWidth = 1
    editor.isRichText = false
    editor.importsGraphics = false
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.isContinuousSpellCheckingEnabled = false
    editor.isGrammarCheckingEnabled = false
    editor.smartInsertDeleteEnabled = false
    editor.allowsUndo = true
    editor.isAutomaticLinkDetectionEnabled = false
    editor.isAutomaticDataDetectionEnabled = false
    editor.isAutomaticTextCompletionEnabled = false
    editor.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
    editor.textColor = .textColor
    editor.backgroundColor = .textBackgroundColor
    editor.textContainerInset = NSSize(width: 12, height: 14)
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = false
    editor.minSize = .zero
    editor.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    editor.autoresizingMask = [.width]
    editor.textContainer?.containerSize = NSSize(
      width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
    editor.textContainer?.widthTracksTextView = true
    editor.setAccessibilityLabel(L("Your answer", "编程答题区"))
    editor.delegate = self
    scroll.documentView = editor
    status.font = .systemFont(ofSize: 12)
    status.textColor = .secondaryLabelColor
    counter.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    counter.textColor = .secondaryLabelColor
    counter.setContentCompressionResistancePriority(.required, for: .horizontal)
    sendButton.bezelColor = .systemBlue
    sendButton.keyEquivalent = "\r"
    sendButton.keyEquivalentModifierMask = [.command]
    sendButton.toolTip = L(
      "Send the entire draft to the selected chat (⌘ Return)", "将完整草稿提交到所选对话（⌘ 回车）")
    let keys = NSTextField(labelWithString: "⌘ ↵")
    keys.font = .systemFont(ofSize: 12)
    keys.textColor = .secondaryLabelColor
    let top = NSStackView(views: [choose, chatTitle, viewChat, pin])
    let details = NSStackView(views: [status, counter])
    let bottom = NSStackView(views: [language, NSView(), keys, sendButton])
    for row in [top, details, bottom] {
      row.distribution = .fill
      row.spacing = 10
      row.alignment = .centerY
      row.orientation = .horizontal
    }
    let root = NSView()
    window.contentView = root
    for field in [top, scroll, details, bottom] {
      field.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(field)
      field.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14).isActive = true
      field.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14).isActive = true
    }
    NSLayoutConstraint.activate([
      top.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
      scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 10),
      details.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 9),
      bottom.topAnchor.constraint(equalTo: details.bottomAnchor, constant: 10),
      bottom.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -13),
    ])
    say(noTarget)
    refresh()
  }

  private func say(_ text: String) {
    status.stringValue = text
    status.toolTip = text
  }
  private func refresh() {
    let hasChat = chat != nil
    choose.isEnabled = !sending && picker == nil
    choose.title = hasChat ? L("Switch chat", "切换对话") : L("Choose chat", "选择对话")
    viewChat.isHidden = chat?.provider != .codex
    viewChat.isEnabled = picker == nil && !sending
    editor.isEditable = hasChat && picker == nil
    language.isEnabled = editor.isEditable
    sendButton.isEnabled =
      editor.isEditable && !editor.hasMarkedText() && !sending && draft.ready && available
    if let c = chat {
      chatTitle.stringValue = (c.provider == .codex ? "Codex · " : "") + c.title + " · …" + c.suffix
      chatTitle.toolTip = chatTitle.stringValue
    }
    position()
  }
  func textViewDidChangeSelection(_ notification: Notification) { position() }
  private func position() {
    let source = editor.string as NSString
    let offset = min(source.length, editor.selectedRange().location)
    let prefix = source.substring(to: offset) as NSString
    var n = 1
    var start = 0
    while start < prefix.length {
      var end = 0
      var contents = 0
      prefix.getLineStart(
        nil, end: &end, contentsEnd: &contents, for: NSRange(location: start, length: 0))
      guard end > start else { break }
      if contents < end { n += 1 }
      start = end
    }
    let col = offset - source.lineRange(for: NSRange(location: offset, length: 0)).location + 1
    counter.stringValue = L("Ln \(n), Col \(col)", "第 \(n) 行，第 \(col) 列")
  }

  @objc func togglePin() { window.level = pin.state == .on ? .floating : .normal }
  @objc func setLanguage() {
    guard chat != nil, CodeLanguage.allCases.indices.contains(language.indexOfSelectedItem) else {
      return
    }
    editor.language = CodeLanguage.allCases[language.indexOfSelectedItem]
    updateDraft()
  }
  @objc func chooseChat() { pick(chat?.provider ?? .codex) }
  private func pick(_ provider: Provider) {
    guard !sending, picker == nil else { return }
    do { try flush() } catch {
      say(error.localizedDescription)
      return
    }
    let sheet = ChatPicker(root: store.root, provider: provider)
    picker = sheet
    refresh()
    sheet.show(on: window) { [weak self] c in
      guard let self else { return }
      self.picker = nil
      if let c { self.activate(c) } else if self.chat == nil { self.say(self.noTarget) }
      self.refresh()
      if self.chat != nil { self.window.makeFirstResponder(self.editor) }
    }
  }

  func activate(_ next: Chat) {
    guard !sending else { return }
    do {
      try flush()
      let saved = try store.load(next)
      watcher?.invalidate()
      watcher = nil
      updating = true
      defer { updating = false }
      editor.breakUndoCoalescing()
      editor.undoManager?.removeAllActions()
      editor.string = saved.code
      editor.language = saved.language
      editor.setSelectedRange(NSRange(location: (saved.code as NSString).length, length: 0))
      editor.undoManager?.removeAllActions()
      language.selectItem(withTitle: saved.language.title)
      chat = next
      draft = saved
      changed = false
      available = next.provider == .codex
      say(
        saved.submitted
          ? L("This version has been submitted.", "这版代码已提交。")
          : L("Your draft saves automatically on this Mac.", "草稿自动保存在这台 Mac 上。"))
      if next.provider == .claude {
        checkReceiver(force: true)
        watcher = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
          self?.checkReceiver()
        }
      }
      refresh()
      window.makeFirstResponder(editor)
      editor.scrollRangeToVisible(editor.selectedRange())
    } catch { say(L("Cannot switch chats. Check the saved draft.", "无法切换对话，请检查本地草稿。")) }
  }

  func checkReceiver(force: Bool = false) {
    guard let chat, chat.provider == .claude, !sending else { return }
    let active = inbox.waiting(chat.id)
    guard force || active != available else { return }
    available = active
    if !draft.submitted { say(active ? L("Claude Code is ready.", "Claude Code 已就绪。") : waiting) }
    refresh()
  }
  @objc func openChat() {
    guard let chat, chat.provider == .codex else { return }
    do {
      try Desktop.locate().open(chat) { [weak self] ok in
        if !ok { self?.say(L("Open this chat in Codex.", "请在 Codex 中打开这条对话。")) }
      }
    } catch { say(error.localizedDescription) }
  }

  func textDidChange(_ notification: Notification) {
    guard !updating, chat != nil else { return }
    if editor.hasMarkedText() {
      sendButton.isEnabled = false
      return
    }
    editor.highlight()
    updateDraft()
  }
  private func updateDraft() {
    let old = draft.revision
    draft.replace(editor.string, editor.language)
    guard old != draft.revision else {
      refresh()
      return
    }
    changed = true
    saveWork?.cancel()
    let task = DispatchWorkItem { [weak self] in
      guard let self else { return }
      do {
        try self.flush()
        if self.sending { return }
        if self.draft.code.utf8.count > Draft.byteLimit || self.draft.code.utf8.contains(0) {
          self.say(L("Send plain text up to 128 KB.", "请提交不超过 128 KB 的纯文本。"))
        } else {
          self.say(self.available ? self.ready : self.waiting)
        }
      } catch { self.say(error.localizedDescription) }
    }
    saveWork = task
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: task)
    refresh()
  }
  func flush() throws {
    saveWork?.cancel()
    saveWork = nil
    guard let chat, changed else { return }
    try store.save(draft, for: chat)
    changed = false
  }

  @objc func send() {
    guard !sending, let target = chat, picker == nil, !editor.hasMarkedText(), draft.ready,
      draft.code.utf8.elementsEqual(editor.string.utf8)
    else { return }
    let receiver = inbox
    if target.provider == .claude && !receiver.waiting(target.id) {
      checkReceiver(force: true)
      return
    }
    let snapshot = draft
    do { try flush() } catch {
      say(error.localizedDescription)
      return
    }
    sending = true
    refresh()
    say(L("Sending the current version…", "正在提交当前版本…"))
    DispatchQueue.global(qos: .userInitiated).async {
      let result = Result { () throws -> Desktop? in
        if target.provider == .claude {
          try receiver.send(snapshot, to: target)
          return nil
        }
        let desktop = try Desktop.locate()
        try CodexClient(executable: desktop.cli).enqueue(snapshot, to: target)
        return desktop
      }
      DispatchQueue.main.async {
        self.sending = false
        switch result {
        case .success(let desktop):
          let current = self.draft.confirm(snapshot.revision)
          if target.provider == .claude { self.available = false }
          var message =
            current
            ? (desktop == nil
              ? L(
                "Received locally. Check Claude Code for feedback.", "本机已收到代码，请在 Claude Code 查看讲评。")
              : L("Queued. Check Codex for feedback.", "已排队，请在 Codex 里看讲评。"))
            : L("Previous code submitted. New edits are unsent.", "已提交上一版，刚才的修改尚未发出。")
          if current {
            self.changed = true
            do { try self.flush() } catch {
              message = L(
                "Sent, but the receipt could not be saved. Check the chat.", "已发送，但本机回执保存失败，请先检查对话。"
              )
            }
          }
          self.say(message)
          desktop?.open(target, wake: true) { _ in }
        case .failure(let e):
          self.say(e.localizedDescription)
        }
        self.refresh()
      }
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if sending {
      sender.miniaturize(nil)
      return false
    }
    do {
      try flush()
      return true
    } catch {
      say(error.localizedDescription)
      return false
    }
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard !sending else { return .terminateCancel }
    do {
      try flush()
      return .terminateNow
    } catch {
      let alert = NSAlert(error: error)
      alert.addButton(withTitle: L("Keep open", "保持打开"))
      alert.addButton(withTitle: L("Quit without saving", "退出且不保存"))
      return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
