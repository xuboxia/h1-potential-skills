import Darwin
import Foundation

final class QueueConnection {
  private let process = Process()
  private let input = Pipe()
  private let output = Pipe()
  private let deadline = ProcessInfo.processInfo.systemUptime + 15
  private var pending = Data()
  private var scanned = 0
  private var buffer = [UInt8](repeating: 0, count: 65536)

  init(executable: URL) throws {
    // Only change the parent's pipe ends. A closed reader must produce
    // EPIPE rather than delivering SIGPIPE to the code panel.
    let writer = input.fileHandleForWriting.fileDescriptor
    for fd in [writer, output.fileHandleForReading.fileDescriptor] {
      let flags = fcntl(fd, F_GETFL)
      guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
        throw ChatDeliveryError(
          L("Could not set up the local Codex connection.", "无法设置 Codex 本地连接。"))
      }
    }
    guard fcntl(writer, F_SETNOSIGPIPE, 1) == 0 else {
      throw ChatDeliveryError(L("Could not open a local pipe to Codex.", "无法设置 Codex 本地发送管道。"))
    }
    process.executableURL = executable
    process.arguments = ["app-server", "--listen", "stdio://"]
    process.currentDirectoryURL = Bundle.main.bundleURL.deletingLastPathComponent()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
  }

  func close() {
    try? input.fileHandleForWriting.close()
    try? output.fileHandleForReading.close()
    // Returning a verified receipt and unlocking the page must never
    // depend on the helper finishing its own shutdown.
    guard process.isRunning else { return }
    process.terminate()
    DispatchQueue.global().asyncAfter(deadline: .now() + 1) { [process] in
      if process.isRunning { _ = kill(process.processIdentifier, SIGKILL) }
    }
  }

  private func remainingMillis() throws -> Int32 {
    let left = deadline - ProcessInfo.processInfo.systemUptime
    guard left > 0 else {
      throw ChatDeliveryError(
        L("Codex timed out. Check the chat before retrying.", "等待 Codex 回执超时，请查看对话后再重试。"))
    }
    return Int32(ceil(left * 1000))
  }

  // Drain stdout even while uploading images. Notifications can fill the
  // return pipe before the helper has read the entire request.
  private func pump(writing: Bool) throws -> Bool {
    let reader = output.fileHandleForReading.fileDescriptor
    let writer = input.fileHandleForWriting.fileDescriptor
    var fds = [
      pollfd(fd: reader, events: Int16(POLLIN), revents: 0),
      pollfd(fd: writing ? writer : -1, events: Int16(POLLOUT), revents: 0),
    ]
    let ready = poll(&fds, 2, try remainingMillis())
    if ready == 0 || (ready < 0 && errno == EINTR) { return false }
    guard ready > 0 else {
      throw ChatDeliveryError(L("Lost connection to Codex.", "Codex 本地连接中断。"))
    }
    if fds[0].revents != 0 {
      let count = Darwin.read(reader, &buffer, buffer.count)
      if count < 0 && (errno == EINTR || errno == EAGAIN) { return false }
      guard count > 0 else {
        throw ChatDeliveryError(
          L("Connection closed. Check the chat before retrying.", "连接已关闭，请先打开对话核对提交。"))
      }
      guard pending.count + count <= 96 * 1024 * 1024 else {
        throw ChatDeliveryError(L("Codex reply too large.", "Codex 回复过大。"))
      }
      pending.append(contentsOf: buffer.prefix(count))
    }
    if fds[1].revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 {
      throw ChatDeliveryError(
        L("Connection closed. Check the chat before retrying.", "连接已关闭，请先打开对话核对提交。"))
    }
    return fds[1].revents & Int16(POLLOUT) != 0
  }

  func write(_ object: [String: Any]) throws {
    var bytes = try JSONSerialization.data(withJSONObject: object)
    bytes.append(10)
    let writer = input.fileHandleForWriting.fileDescriptor
    try bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
      var offset = 0
      while offset < raw.count {
        guard try pump(writing: true) else { continue }
        let count = Darwin.write(
          writer, raw.baseAddress!.advanced(by: offset), min(65536, raw.count - offset))
        if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
        guard count > 0 else {
          throw ChatDeliveryError(
            L("Interrupted. Check your chat before retrying.", "发送中断，请先打开对话核对提交。"))
        }
        offset += count
      }
    }
  }

  func response(id: Int) throws -> [String: Any] {
    while true {
      // Large replies echo the images. Scan each byte only once.
      while let newline = pending[scanned...].firstIndex(of: 10) {
        _ = try remainingMillis()
        let line = pending[..<newline]
        pending = pending[(newline + 1)...]
        scanned = pending.startIndex
        guard let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any],
          reply["id"] as? Int == id
        else { continue }
        if reply["error"] != nil {
          throw ChatDeliveryError(
            L(
              "Codex rejected the request. Check your chat and desktop version.",
              "Codex 未接受请求，请检查对话和桌面版本。"))
        }
        guard let result = reply["result"] as? [String: Any] else {
          throw ChatDeliveryError(L("Unexpected response from Codex.", "Codex 回复格式异常。"))
        }
        return result
      }
      scanned = pending.endIndex
      _ = try pump(writing: false)
    }
  }
}
