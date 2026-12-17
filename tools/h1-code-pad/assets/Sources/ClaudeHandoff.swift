import AppKit
import CryptoKit
import Darwin

/// A Claude Code skill invocation waits for one local handoff. There is no
/// HTTP listener, API key, transcript lookup, or background model process.
struct ClaudeHandoff {
  let root: URL
  private var base: URL { root.appendingPathComponent("Claude Code", isDirectory: true) }
  private let fm = FileManager.default
  private let sizeLimit = Draft.byteLimit
  private let clock = ContinuousClock()
  private var invalid: ChatDeliveryError {
    ChatDeliveryError(
      L("Check the local Claude Code handoff and try again.", "请核对本机 Claude Code 接收状态。"))
  }
  private var offline: ChatDeliveryError {
    ChatDeliveryError(
      L(
        "Run /h1-code-pad in the selected Claude Code chat first.",
        "请先在目标 Claude Code 对话中运行 /h1-code-pad。"))
  }

  private struct Ticket: Codable, Equatable {
    let session: UUID
    let token: UUID
    let opened: Date
  }
  private struct Transfer: Codable {
    let ticket: Ticket
    let revision: UUID
    let digest: String
    let language: CodeLanguage
  }
  struct Delivery: Codable {
    let status: String
    let receipt: UUID
    let file: String
    let language: CodeLanguage
  }
  private func folder(_ session: UUID) -> URL {
    base.appendingPathComponent(session.uuidString.lowercased(), isDirectory: true)
  }
  private func directory(_ url: URL, create: Bool = false) throws {
    if create && !fm.fileExists(atPath: url.path) {
      try fm.createDirectory(
        at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    let attrs = try fm.attributesOfItem(atPath: url.path)
    guard attrs[.type] as? FileAttributeType == .typeDirectory,
      (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
      ((attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o777) & 0o077 == 0
    else { throw invalid }
  }
  private func read(_ file: URL, limit: Int = 16384) throws -> Data {
    let a = try fm.attributesOfItem(atPath: file.path)
    guard a[.type] as? FileAttributeType == .typeRegular, let size = a[.size] as? NSNumber,
      size.intValue <= limit
    else { throw invalid }
    return try Data(contentsOf: file)
  }
  private func write(_ bytes: Data, _ file: URL) throws {
    try bytes.write(to: file, options: .atomic)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }
  private func digest(_ data: Data) -> String {
    Data(SHA256.hash(data: data)).base64EncodedString()
  }
  private func connected(_ id: UUID) throws -> Ticket {
    let dir = folder(id)
    try directory(base)
    try directory(dir)
    let fd = open(
      dir.appendingPathComponent("receiver.lock").path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else { throw offline }
    defer { close(fd) }
    // A saved ticket alone cannot keep a dead receiver visible.
    guard flock(fd, LOCK_SH | LOCK_NB) != 0, errno == EWOULDBLOCK else { throw offline }
    let ticket = try JSONDecoder().decode(
      Ticket.self, from: read(dir.appendingPathComponent("waiting.json")))
    guard ticket.session == id else { throw offline }
    return ticket
  }
  func waiting(_ id: UUID) -> Bool { (try? connected(id)) != nil }
  func list(search: String = "") -> [Chat] {
    guard (try? directory(base)) != nil, let names = try? fm.contentsOfDirectory(atPath: base.path)
    else { return [] }
    let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return names.compactMap { name -> Chat? in
      guard let id = UUID(uuidString: name), id.uuidString.lowercased() == name,
        let ticket = try? connected(id)
      else { return nil }
      let chat = Chat(claude: id, date: ticket.opened)
      return query.isEmpty || name.contains(query) || chat.title.lowercased().contains(query)
        ? chat : nil
    }.sorted { $0.date > $1.date }
  }

  // Called by Claude Code only in the conversation that requested the skill.
  func receive(_ session: UUID, timeout: Double = 480) throws -> Delivery? {
    let dir = folder(session)
    try directory(base, create: true)
    try directory(dir, create: true)
    let fd = open(
      dir.appendingPathComponent("receiver.lock").path,
      O_RDWR | O_CLOEXEC | O_CREAT | O_NOFOLLOW, mode_t(0o600))
    guard fd >= 0 else { throw invalid }
    defer { close(fd) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
      throw ChatDeliveryError(L("This chat is already waiting for code.", "这条对话已在等待代码。"))
    }
    let ticket = Ticket(session: session, token: UUID(), opened: Date())
    let waitingFile = dir.appendingPathComponent("waiting.json")
    let batch = dir.appendingPathComponent(ticket.token.uuidString)
    try write(JSONEncoder().encode(ticket), waitingFile)
    defer { try? fm.removeItem(at: waitingFile) }
    let end = clock.now.advanced(by: .milliseconds(Int64(timeout * 1000)))
    repeat {
      if fm.fileExists(atPath: batch.path) {
        try directory(batch)
        let transfer = try JSONDecoder().decode(
          Transfer.self, from: read(batch.appendingPathComponent("transfer.json")))
        guard transfer.ticket == ticket else { throw invalid }
        let file = batch.appendingPathComponent("answer.txt")
        let data = try read(file, limit: sizeLimit)
        guard let code = String(data: data, encoding: .utf8),
          !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !code.utf8.contains(0), digest(data) == transfer.digest
        else { throw invalid }
        try fm.removeItem(at: waitingFile)
        let delivery = Delivery(
          status: "received", receipt: ticket.token, file: file.path, language: transfer.language)
        try write(
          JSONEncoder().encode(transfer.revision), batch.appendingPathComponent("received.json"))
        return delivery
      }
      Thread.sleep(forTimeInterval: 0.12)
    } while clock.now < end
    return nil
  }

  func send(_ draft: Draft, to chat: Chat) throws {
    guard chat.provider == .claude else { throw invalid }
    try draft.validate()
    let bytes = Data(draft.code.utf8)
    let revision = draft.revision
    guard let ticket = try? connected(chat.id) else { throw offline }
    let dir = folder(chat.id)
    let stage = dir.appendingPathComponent(".staging-" + UUID().uuidString)
    let batch = dir.appendingPathComponent(ticket.token.uuidString)
    try directory(stage, create: true)
    defer { try? fm.removeItem(at: stage) }
    let manifest = Transfer(
      ticket: ticket, revision: revision, digest: digest(bytes), language: draft.language)
    try write(bytes, stage.appendingPathComponent("answer.txt"))
    try write(JSONEncoder().encode(manifest), stage.appendingPathComponent("transfer.json"))
    guard (try? connected(chat.id)) == ticket else { throw offline }
    // Atomic rename prevents partially written code from reaching the receiver.
    try fm.moveItem(at: stage, to: batch)
    let receipt = batch.appendingPathComponent("received.json")
    let end = clock.now.advanced(by: .seconds(6))
    repeat {
      if let data = try? read(receipt),
        (try? JSONDecoder().decode(UUID.self, from: data)) == revision
      {
        try write(Data(), batch.appendingPathComponent("confirmed"))
        return
      }
      Thread.sleep(forTimeInterval: 0.06)
    } while clock.now < end
    throw ChatDeliveryError(
      L(
        "No receipt. Check Claude Code before sending again.",
        "未收到回执。再次发送前请检查 Claude Code。"))
  }

  // Discard only the temporary text of a specific confirmed handoff.
  func finish(_ session: UUID, receipt: UUID) throws {
    let dir = folder(session)
    let batch = dir.appendingPathComponent(receipt.uuidString)
    for folder in [base, dir, batch] { try directory(folder) }
    let transfer = try JSONDecoder().decode(
      Transfer.self, from: read(batch.appendingPathComponent("transfer.json")))
    guard transfer.ticket.session == session, transfer.ticket.token == receipt,
      try JSONDecoder().decode(UUID.self, from: read(batch.appendingPathComponent("received.json")))
        == transfer.revision,
      fm.fileExists(atPath: batch.appendingPathComponent("confirmed").path)
    else { throw invalid }
    let names = ["answer.txt", "confirmed", "received.json", "transfer.json"]
    guard
      digest(try read(batch.appendingPathComponent("answer.txt"), limit: sizeLimit))
        == transfer.digest
    else {
      throw invalid
    }
    guard Set(try fm.contentsOfDirectory(atPath: batch.path)) == Set(names) else { throw invalid }
    for name in names { try fm.removeItem(at: batch.appendingPathComponent(name)) }
    try fm.removeItem(at: batch)
  }
}
