import AppKit

final class CodeEditor: NSTextView {
  var language: CodeLanguage = .java {
    didSet {
      tokens = CodeEditor.makePattern(language)
      highlight()
    }
  }
  private var tokens = makePattern(.java)
  private static func makePattern(_ language: CodeLanguage) -> NSRegularExpression? {
    var keywords = "if else for while break return continue"
    var comments = #"(?s:/\*.*?(?:\*/|\z))|//[^\r\n]*"#
    let strings =
      #"(?s:\x22\x22\x22.*?(?:\x22\x22\x22|\z)|'''.*?(?:'''|\z))|\x22(?:\\.|[^\x22\\\r\n])*(?:\x22|(?=\r|\n|\z))|'(?:\\.|[^'\\\r\n])*'|\x60[^\x60\r\n]*\x60"#
    switch language {
    case .java:
      keywords +=
        " public private protected class static void int long double float boolean char byte short final new do this super extends implements interface abstract package import switch case default enum record try catch finally throw throws null true false instanceof var String"
    case .python:
      comments = "#[^\\r\\n]*"
      keywords +=
        " def class import from as in is with try except finally raise yield lambda pass None True False and or not elif async await match case assert global nonlocal"
    case .r:
      comments = "#[^\\r\\n]*"
      keywords += " function in next TRUE FALSE NA NaN NULL Inf repeat"
    case .sql:
      comments = #"(?s:/\*.*?(?:\*/|\z))|--[^\r\n]*"#
      keywords =
        "select distinct from join left right full inner outer on as where with order group having by asc desc limit offset and or not null in is case when then else end count avg sum max min insert into update set create table union all exists"
    case .javascript:
      keywords +=
        " function const var let class new true false null undefined try catch finally throw import export from default async await in of this typeof switch case"
    case .c, .cpp:
      keywords +=
        " int float double char short long signed unsigned void const static do struct union enum typedef switch case default sizeof nullptr bool true false auto using namespace class public private template new delete"
    case .swift:
      keywords +=
        " var let func class struct enum guard switch case default do try catch throws throw true false self nil in import as private public protocol static async await actor"
    case .text: return nil
    }
    let words = keywords.split(separator: " ").joined(separator: "|")
    return try? NSRegularExpression(
      pattern: comments + "|" + strings + "|\\b(?:" + words + ")\\b",
      options: language == .sql ? .caseInsensitive : [])
  }

  func highlight() {
    guard let manager = layoutManager else { return }
    let source = string as NSString
    let range = NSRange(location: 0, length: source.length)
    manager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
    guard source.length <= Draft.byteLimit else { return }
    tokens?.enumerateMatches(in: source as String, range: range) { match, _, _ in
      guard let span = match?.range else { return }
      let color: NSColor
      switch source.character(at: span.location) {
      case 47, 35, 45: color = .secondaryLabelColor
      case 34, 39, 96: color = .systemRed
      default: color = .systemPurple
      }
      manager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: span)
    }
  }

  private let pairedBrace = NSAttributedString.Key("H1CodePadClosingBrace")

  override func insertText(_ value: Any, replacementRange: NSRange) {
    let input = (value as? String) ?? (value as? NSAttributedString)?.string
    let range = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
    guard !hasMarkedText(), selectedRanges.count == 1, range.length == 0,
      range.location <= (string as NSString).length
    else {
      super.insertText(value, replacementRange: replacementRange)
      return
    }
    if input == "}", range.location < (string as NSString).length,
      (string as NSString).character(at: range.location) == 125,
      layoutManager?.temporaryAttributes(atCharacterIndex: range.location, effectiveRange: nil)[
        pairedBrace] != nil
    {
      layoutManager?.removeTemporaryAttribute(
        pairedBrace, forCharacterRange: NSRange(location: range.location, length: 1))
      setSelectedRange(NSRange(location: range.location + 1, length: 0))
      return
    }
    guard input == "{", language != .text else {
      super.insertText(value, replacementRange: replacementRange)
      return
    }
    super.insertText("{}", replacementRange: range)
    let caret = range.location + 1
    if selectedRange().location == caret + 1 {
      layoutManager?.addTemporaryAttribute(
        pairedBrace, value: true, forCharacterRange: NSRange(location: caret, length: 1))
      setSelectedRange(NSRange(location: caret, length: 0))
    }
  }

  override func insertNewline(_ sender: Any?) {
    let source = string as NSString
    let selection = selectedRange()
    let line = source.lineRange(for: NSRange(location: selection.location, length: 0))
    let before = source.substring(
      with: NSRange(location: line.location, length: selection.location - line.location))
    let leading = before.prefix { $0 == " " || $0 == "\t" }
    let trimmed = before.trimmingCharacters(in: .whitespaces)
    let addSpace =
      (language != .text && trimmed.hasSuffix("{"))
      || (language == .python && trimmed.hasSuffix(":"))
    let extra = addSpace ? "    " : ""
    let indent = "\n" + String(leading) + extra
    if trimmed.hasSuffix("{"), !extra.isEmpty, selection.length == 0,
      selection.location < source.length,
      source.character(at: selection.location) == 125
    {
      insertText(indent + "\n" + String(leading), replacementRange: selection)
      setSelectedRange(
        NSRange(location: selection.location + (indent as NSString).length, length: 0))
    } else {
      insertText(indent, replacementRange: selection)
    }
  }

  override func insertTab(_ sender: Any?) {
    guard !hasMarkedText(), selectedRanges.count == 1 else {
      super.insertTab(sender)
      return
    }
    let source = string as NSString
    let selection = selectedRange()
    if selection.length == 0 {
      let start = source.lineRange(for: selection).location
      let spaces = 4 - (selection.location - start) % 4
      insertText(String(repeating: " ", count: spaces), replacementRange: selection)
      return
    }
    let range = source.lineRange(for: selection)
    let original = source.substring(with: range)
    let body = original.hasSuffix("\n") ? String(original.dropLast()) : original
    let shifted = body.components(separatedBy: "\n").map { "    " + $0 }.joined(separator: "\n")
    let replacement = shifted + (original.hasSuffix("\n") ? "\n" : "")
    insertText(replacement, replacementRange: range)
    setSelectedRange(NSRange(location: range.location, length: (replacement as NSString).length))
  }

  override func insertBacktab(_ sender: Any?) {
    guard !hasMarkedText(), selectedRanges.count == 1 else {
      super.insertBacktab(sender)
      return
    }
    let source = string as NSString
    let selection = selectedRange()
    let range = source.lineRange(for: selection)
    let original = source.substring(with: range)
    let shifted = original.components(separatedBy: "\n").map { line -> String in
      let n = line.hasPrefix("\t") ? 1 : line.prefix(4).prefix { $0 == " " }.count
      return String(line.dropFirst(n))
    }.joined(separator: "\n")
    guard shifted != original else { return }
    let n = (shifted as NSString).length
    insertText(shifted, replacementRange: range)
    if selection.length == 0 {
      setSelectedRange(
        NSRange(location: max(range.location, selection.location - (range.length - n)), length: 0))
    } else {
      setSelectedRange(NSRange(location: range.location, length: n))
    }
  }
}
