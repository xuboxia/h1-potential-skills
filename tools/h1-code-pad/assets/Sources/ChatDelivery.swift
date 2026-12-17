import AppKit
import CryptoKit

struct ChatDeliveryError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
  init(_ message: String) { self.message = message }
}

enum Provider: String { case codex, claude }

struct Chat: Equatable {
  let provider: Provider
  let id: UUID
  let title: String
  let date: Date
  var key: String { id.uuidString.lowercased() }
  var suffix: String { String(key.suffix(provider == .claude ? 8 : 6)) }

  init?(_ row: [String: Any]) {
    guard let raw = row["id"] as? String, let uuid = UUID(uuidString: raw),
      row["parentThreadId"] as? String == nil,
      row["attachedToThreadId"] as? String == nil,
      row["ephemeral"] as? Bool != true,
      row["canAcceptDirectInput"] as? Bool != false
    else { return nil }
    provider = .codex
    id = uuid
    let name = (row["name"] as? String ?? "").split(whereSeparator: { $0.isWhitespace }).joined(
      separator: " ")
    title = name.isEmpty ? L("Untitled chat", "未命名对话") : String(name.prefix(160))
    date = Date(timeIntervalSince1970: row["updatedAt"] as? Double ?? 0)
  }

  init(claude id: UUID, date: Date = Date()) {
    provider = .claude
    self.id = id
    self.date = date
    title = "Claude Code"
  }

  var destination: String { provider == .codex ? key : "claude:" + key }

  // Only parse a UUID or an exact desktop deep link. Never open arbitrary pasted URLs.
  static func parseID(_ raw: String) -> UUID? {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let prefix = "codex://threads/"
    return UUID(uuidString: text.hasPrefix(prefix) ? String(text.dropFirst(prefix.count)) : text)
  }

  func submissionID(revision: UUID) -> String {
    var bytes = Array(
      SHA256.hash(data: Data((destination + "/" + revision.uuidString).utf8)).prefix(16))
    bytes[6] = (bytes[6] & 0x0f) | 0x80
    bytes[8] = (bytes[8] & 0x3f) | 0x80
    return bytes.withUnsafeBytes {
      NSUUID(uuidBytes: $0.bindMemory(to: UInt8.self).baseAddress!).uuidString.lowercased()
    }
  }
}

struct Desktop {
  let app: URL
  let cli: URL

  static func locate() throws -> Desktop {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")
    else {
      throw ChatDeliveryError(L("Install and open the Codex desktop app.", "请先安装并打开 Codex 桌面版。"))
    }
    let paths = [
      "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
      "Contents/Resources/codex-cli/bin/codex", "Contents/Resources/codex",
    ]
    for path in paths {
      let cli = url.appendingPathComponent(path)
      if FileManager.default.isExecutableFile(atPath: cli.path) {
        return Desktop(app: url, cli: cli)
      }
    }
    throw ChatDeliveryError(
      L(
        "Cannot find the bundled Codex CLI. Update the desktop app.",
        "未找到内置 Codex CLI，请更新桌面版。"))
  }

  func open(_ chat: Chat, wake: Bool = false, completion: @escaping (Bool) -> Void) {
    guard chat.provider == .codex else {
      completion(false)
      return
    }
    let path = wake ? "wake/" + chat.key : chat.key
    guard let url = URL(string: "codex://threads/\(path)") else {
      completion(false)
      return
    }
    let options = NSWorkspace.OpenConfiguration()
    options.activates = !wake
    options.addsToRecentItems = false
    NSWorkspace.shared.open([url], withApplicationAt: app, configuration: options) { _, error in
      DispatchQueue.main.async { completion(error == nil) }
    }
  }
}

struct ChatList {
  let items: [Chat]
  let next: String?
}

final class CodexClient {
  private let rpc: QueueConnection
  private var sequence = 1

  init(executable: URL) throws {
    rpc = try QueueConnection(executable: executable)
    do {
      try rpc.write([
        "id": 1, "method": "initialize",
        "params": [
          "clientInfo": ["name": "h1_code_pad", "title": "H1 Code Pad", "version": "1.0.0"],
          "capabilities": ["experimentalApi": true],
        ],
      ])
      _ = try rpc.response(id: 1)
      try rpc.write(["method": "initialized", "params": [:] as [String: Any]])
    } catch {
      rpc.close()
      throw error
    }
  }
  deinit { rpc.close() }

  private func request(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
    sequence += 1
    try rpc.write(["id": sequence, "method": method, "params": params])
    return try rpc.response(id: sequence)
  }

  func list(search: String = "", cursor: String? = nil) throws -> ChatList {
    var params: [String: Any] = [
      "currentAccountOnly": true, "archived": false,
      "sortKey": "updated_at", "limit": 50,
    ]
    let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
    let id = Chat.parseID(term)
    if let id {
      params["includedThreadIds"] = [id.uuidString.lowercased()]
      params["limit"] = 1
    } else if !term.isEmpty {
      params["searchTerm"] = term
    }
    if let cursor { params["cursor"] = cursor }
    let result = try request("thread/list", params)
    guard let rows = result["data"] as? [[String: Any]] else {
      throw ChatDeliveryError(L("Cannot read chat list.", "无法读取对话列表。"))
    }
    let chats = rows.compactMap(Chat.init).filter { id == nil || $0.id == id }
    return ChatList(items: chats, next: id == nil ? result["nextCursor"] as? String : nil)
  }

  func resolve(_ id: UUID) throws -> Chat {
    let matches = try list(search: id.uuidString).items
    guard matches.count == 1, let target = matches.first, target.id == id else {
      throw ChatDeliveryError(
        L(
          "Chat unavailable. Check your account or choose another chat.",
          "对话不可用。请检查账号或另选对话。"))
    }
    return target
  }

  // Every send includes one explicit target and one immutable snapshot.
  func enqueue(_ draft: Draft, to chat: Chat) throws {
    guard chat.provider == .codex else {
      throw ChatDeliveryError(L("Choose a Codex chat.", "请选择 Codex 对话。"))
    }
    let message = try draft.message()
    _ = try resolve(chat.id)
    let clientID = chat.submissionID(revision: draft.revision)
    let response = try request(
      "thread/queue/add",
      [
        "threadId": chat.key, "clientUserMessageId": clientID,
        "input": [["type": "text", "text": message]],
      ])
    guard let item = response["queuedSubmission"] as? [String: Any],
      item["clientUserMessageId"] as? String == clientID,
      let receipt = item["id"] as? String, !receipt.isEmpty,
      let echo = item["input"] as? [[String: Any]], echo.count == 1,
      echo[0]["type"] as? String == "text", echo[0]["text"] as? String == message
    else {
      throw ChatDeliveryError(
        L(
          "Receipt not confirmed. Check the chat before retrying.",
          "未能核实回执，请先查看原对话，避免重复提交。"))
    }
  }
}
