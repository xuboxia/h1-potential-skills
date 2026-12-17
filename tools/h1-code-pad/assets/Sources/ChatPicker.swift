import AppKit

/// The picker reads only list metadata. It never sends a turn or auto-selects a row.
final class ChatPicker: NSObject, NSTableViewDelegate, NSTableViewDataSource {
  let sheet = NSPanel(
    contentRect: NSRect(x: 0, y: 0, width: 592, height: 498),
    styleMask: [.titled], backing: .buffered, defer: false)
  private let targetApp = NSSegmentedControl(
    labels: ["Codex", "Claude Code"], trackingMode: .selectOne, target: nil, action: nil)
  private var isClaude: Bool { targetApp.selectedSegment == 1 }
  private let inbox: ClaudeHandoff
  private var watcher: Timer?
  private let query = NSSearchField()
  private let results = NSTableView()
  private let note = NSTextField(wrappingLabelWithString: "")
  private let search = NSButton(title: L("Search", "搜索"), target: nil, action: nil)
  private let more = NSButton(title: L("Show more", "加载更多"), target: nil, action: nil)
  private let use = NSButton(title: L("Use this chat", "使用这条对话"), target: nil, action: nil)
  private var chats = [Chat]()
  private var cursor: String?
  private var lastTerm = ""
  private var generation = 0
  private var onPick: ((Chat?) -> Void)?
  private let formatter: DateFormatter = {
    let f = DateFormatter()
    f.dateStyle = .short
    f.timeStyle = .short
    return f
  }()

  init(root: URL = BoardStore.shared.root, provider: Provider = .codex) {
    inbox = ClaudeHandoff(root: root)
    super.init()
    sheet.title = L("Choose a chat", "选择对话")
    targetApp.selectedSegment = provider == .claude ? 1 : 0
    targetApp.target = self
    targetApp.action = #selector(changeApp)
    targetApp.segmentStyle = .rounded
    targetApp.setAccessibilityLabel(L("Destination app", "接收应用"))
    sheet.isReleasedWhenClosed = false
    let heading = NSTextField(labelWithString: L("Where should your code go?", "选择接收代码的对话"))
    heading.font = .systemFont(ofSize: 20, weight: .semibold)
    query.placeholderString = L("Chat title, local chat link or ID", "输入标题、本机对话链接或 ID")
    query.target = self
    query.action = #selector(findChats)
    query.sendsWholeSearchString = true
    query.sendsSearchStringImmediately = false
    query.setContentHuggingPriority(.defaultLow, for: .horizontal)
    search.target = self
    search.action = #selector(findChats)
    more.target = self
    more.action = #selector(loadMore)
    use.target = self
    use.action = #selector(pick)
    use.bezelColor = .systemBlue
    use.isEnabled = false
    let cancel = NSButton(title: L("Cancel", "取消"), target: self, action: #selector(closePicker))
    cancel.keyEquivalent = "\u{1B}"
    let row = NSStackView(views: [query, search])
    let column = NSTableColumn(identifier: .init("chat"))
    column.resizingMask = .autoresizingMask
    column.width = 515
    results.addTableColumn(column)
    results.headerView = nil
    results.rowHeight = 44
    results.usesAlternatingRowBackgroundColors = true
    results.allowsMultipleSelection = false
    results.allowsEmptySelection = true
    results.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    results.dataSource = self
    results.delegate = self
    results.target = self
    results.doubleAction = #selector(pick)
    let scroll = NSScrollView()
    scroll.borderType = .bezelBorder
    scroll.hasVerticalScroller = true
    scroll.documentView = results
    note.textColor = .secondaryLabelColor
    note.font = .systemFont(ofSize: 12)
    note.maximumNumberOfLines = 2
    let spacer = NSView()
    let footer = NSStackView(views: [more, spacer, cancel, use])
    let stack = NSStackView(views: [heading, targetApp, row, scroll, note, footer])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    let root = sheet.contentView!
    root.addSubview(stack)
    NSLayoutConstraint.activate(
      [
        stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
        stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
        stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
        stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
        note.heightAnchor.constraint(equalToConstant: 33),
      ] + [row, scroll, note, footer].map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) })
  }

  func show(on parent: NSWindow, warning: String? = nil, completion: @escaping (Chat?) -> Void) {
    onPick = completion
    parent.beginSheet(sheet)
    sheet.makeFirstResponder(query)
    configureApp()
    reload(term: "", warning: warning)
  }

  private func configureApp() {
    query.placeholderString =
      isClaude
      ? L("Last 8 characters of the session ID", "会话编号末 8 位")
      : L("Chat title, local chat link or ID", "输入标题、本机对话链接或 ID")
    search.title = isClaude ? L("Refresh", "刷新") : L("Search", "搜索")
    more.isHidden = isClaude
    watcher?.invalidate()
    if isClaude {
      watcher = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
        guard let self, self.onPick != nil, self.isClaude else { return }
        let items = self.inbox.list(search: self.lastTerm)
        if items != self.chats { self.reload(term: self.lastTerm) }
      }
    }
  }
  @objc private func changeApp() {
    query.stringValue = ""
    configureApp()
    reload(term: "")
  }

  @objc private func findChats() { reload(term: query.stringValue) }
  @objc private func loadMore() {
    guard let cursor else { return }
    reload(term: lastTerm, after: cursor)
  }

  private func reload(term: String, after: String? = nil, warning: String? = nil) {
    generation += 1
    let token = generation
    lastTerm = term
    if after == nil {
      chats.removeAll()
      results.deselectAll(nil)
      results.reloadData()
      cursor = nil
    }
    use.isEnabled = false
    more.isEnabled = false
    if isClaude {
      chats = inbox.list(search: term)
      results.reloadData()
      note.stringValue =
        chats.isEmpty
        ? L(
          "Run /h1-code-pad in the Claude Code chat on this Mac. Keep the receiver open. Waiting chats appear here.",
          "在这台 Mac 的 Claude Code 目标对话中运行 /h1-code-pad。保持接收窗口打开，对话会在这里出现。")
        : L(
          "Match the final 8 characters shown in Claude Code. Only waiting sessions appear. Selecting sends nothing.",
          "核对 Claude Code 显示的会话编号末 8 位。这里只列出正在等待的对话。选中时不会发送。")
      return
    }
    note.stringValue = L("Reading local chats…", "正在读取本机对话…")
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let result = Result {
        try CodexClient(executable: Desktop.locate().cli).list(search: term, cursor: after)
      }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.generation == token, self.onPick != nil else { return }
        switch result {
        case .success(let page):
          var ids = Set(self.chats.map(\.id))
          self.chats.append(contentsOf: page.items.filter { ids.insert($0.id).inserted })
          self.cursor = page.next
          self.results.reloadData()
          self.note.stringValue =
            warning
            ?? (self.chats.isEmpty
              ? L(
                "No match. Start a local Codex chat, send a question, then search again.",
                "没有匹配的对话。在本机 Codex 发一道题，再回来搜索。")
              : L(
                "Select a chat. Each chat has its own draft. Nothing is sent when you choose.",
                "选中一条对话，草稿按对话分开保存。选择时不会发送。"))
        case .failure(let error):
          self.note.stringValue = error.localizedDescription
        }
        self.use.isEnabled = self.chats.indices.contains(self.results.selectedRow)
        self.more.isEnabled = self.cursor != nil
      }
    }
  }

  func numberOfRows(in tableView: NSTableView) -> Int { chats.count }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    guard chats.indices.contains(row) else { return nil }
    let c = chats[row]
    let cell = NSTableCellView()
    let title = NSTextField(labelWithString: c.title)
    title.lineBreakMode = .byTruncatingTail
    title.font = .systemFont(ofSize: 14, weight: .medium)
    let date = NSTextField(labelWithString: formatter.string(from: c.date) + "  ·  …" + c.suffix)
    date.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    date.textColor = .secondaryLabelColor
    let stack = NSStackView(views: [title, date])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 2
    stack.translatesAutoresizingMaskIntoConstraints = false
    cell.addSubview(stack)
    cell.textField = title
    cell.toolTip = c.title
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
      stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
      stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
      title.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])
    return cell
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    use.isEnabled = chats.indices.contains(results.selectedRow)
  }
  @objc private func pick() {
    guard chats.indices.contains(results.selectedRow) else { return }
    let target = chats[results.selectedRow]
    if target.provider == .claude && !inbox.waiting(target.id) {
      reload(term: lastTerm)
      return
    }
    finish(target)
  }
  @objc private func closePicker() { finish(nil) }
  private func finish(_ chat: Chat?) {
    let completion = onPick
    onPick = nil
    watcher?.invalidate()
    watcher = nil
    generation += 1
    sheet.sheetParent?.endSheet(sheet)
    completion?(chat)
  }
}
