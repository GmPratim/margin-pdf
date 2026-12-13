import AppKit
import PDFKit

enum Attribution {
  static var hidden: Bool {
    UserDefaults.standard.object(forKey: "hideAuthor") as? Bool ?? true
  }
  static var newAuthor: String? {
    if hidden { return nil }
    let name =
      UserDefaults.standard.string(forKey: "reviewName")?.trimmingCharacters(
        in: .whitespacesAndNewlines) ?? ""
    return name.isEmpty ? nil : String(name.prefix(80))
  }
}

struct Reply: Identifiable, Codable, Equatable {
  var id = UUID()
  var body: String
  var author: String?
  var date = Date()
  static let key = PDFAnnotationKey(rawValue: "/MarginReplies")
  static func all(_ a: PDFAnnotation) -> [Reply] {
    guard let value = a.value(forAnnotationKey: key) as? String, value.utf8.count < 8_000_000,
      let data = Data(base64Encoded: value)
    else { return [] }
    return (try? JSONDecoder().decode([Reply].self, from: data)) ?? []
  }
  static func put(_ list: [Reply], on a: PDFAnnotation) {
    if let data = try? JSONEncoder().encode(list) {
      a.setValue(data.base64EncodedString(), forAnnotationKey: key)
    }
  }
  static func copy(_ source: PDFAnnotation, to target: PDFAnnotation) {
    target.userName = source.userName
    if target.value(forAnnotationKey: key) == nil,
      let value = source.value(forAnnotationKey: key) as? String
    {
      target.setValue(value, forAnnotationKey: key)
    }
  }
  static func isChild(_ a: PDFAnnotation) -> Bool {
    a.type == "Text" && MarkPiece.name(a).hasPrefix("MarginReply:")
      && a.value(forAnnotationKey: .init(rawValue: "/MarginThread")) != nil
  }
}

struct CommentEntry: Identifiable {
  var id: String
  var mark: PDFAnnotation
  var page: Int
  var type: String
  var rgb: Int
  var author: String
  var modified: Date?
  var quote: String
  var text: String
  var replies: [Reply]
  var editable: Bool
  var pages: Set<Int>
  static func token(_ a: PDFAnnotation) -> String {
    MarkPiece.identity(a)?.0 ?? String(describing: ObjectIdentifier(a))
  }
  func matches(_ filter: ReviewFilter) -> Bool {
    if let value = filter.tool, type != value { return false }
    if let value = filter.page, !pages.contains(value) { return false }
    if let value = filter.rgb, rgb != value { return false }
    if let value = filter.author,
      author != value && !replies.contains(where: { ($0.author ?? "Anonymous") == value })
    {
      return false
    }
    if filter.query.isEmpty { return true }
    return ([type, text, quote, author] + replies.map { $0.body }).contains {
      $0.localizedCaseInsensitiveContains(filter.query)
    }
  }
}

struct ReviewFilter: Equatable {
  var tool: String?
  var rgb: Int?
  var page: Int?
  var author: String?
  var query = ""
}

@MainActor extension ReaderSession {
  var selectedToken: String? { selected.map(CommentEntry.token) }
  func indexComments() {
    reviewTask?.cancel()
    guard showComments, !locked else {
      indexing = false
      comments = []
      return
    }
    indexing = true
    reviewTask = Task { [weak self] in
      guard let self else { return }
      var rows = [CommentEntry]()
      var indices = [String: Int]()
      for i in 0..<count {
        if Task.isCancelled { return }
        if let p = pdf.page(at: i) {
          for a in p.annotations
          where !["Link", "Popup", "Widget"].contains(a.type ?? "") && !Reply.isChild(a) {
            let id = CommentEntry.token(a)
            let k = MarkPiece.identity(a)?.1
            var quote = ""
            if pdf.allowsCopying,
              ["Highlight", "Underline", "StrikeOut", "Squiggly"].contains(a.type ?? "")
            {
              quote = String((p.selection(for: a.bounds)?.string ?? "").prefix(900))
            }
            if let j = indices[id] {
              rows[j].pages.insert(i + 1)
              if !quote.isEmpty && rows[j].quote.count < 1000 { rows[j].quote += " " + quote }
              continue
            }
            let name = a.userName ?? ""
            indices[id] = rows.count
            rows.append(
              CommentEntry(
                id: id, mark: a, page: i + 1, type: k?.rawValue ?? a.type ?? "Comment",
                rgb: MarkStyle.read(a).rgb, author: name.isEmpty ? "Anonymous" : name,
                modified: a.modificationDate,
                quote: quote, text: a.contents ?? "", replies: Reply.all(a),
                editable: k != nil && canMark, pages: [i + 1]))
          }
        }
        if i % 24 == 0 { await Task.yield() }
      }
      guard !Task.isCancelled else { return }
      comments = rows
      indexing = false
    }
  }
  func jump(_ entry: CommentEntry) {
    guard let p = entry.mark.page, let v = canvas else { return }
    selectMode()
    selected = entry.mark
    inspector = entry.editable
    v.clearSelection()
    v.window?.makeFirstResponder(v)
    DispatchQueue.main.async { [weak self, weak v] in
      guard let self, let v, entry.mark.page === p else { return }
      v.go(to: entry.mark.bounds.insetBy(dx: -24, dy: -34), on: p)
      updatePosition()
      selected = entry.mark
      v.drawing?.refresh()
    }
  }
  func changeReplies(_ a: PDFAnnotation, to replies: [Reply]) {
    guard canMark, let (_, k) = MarkPiece.identity(a), a.page != nil else { return }
    let old = group(a)
    let next = old.map { p in
      let replacement = p.duplicate(on: p.page)
      Reply.put(replies, on: replacement.mark)
      replacement.mark.modificationDate = Date()
      return replacement
    }
    commit(old, next, "Update Replies · " + k.rawValue)
  }
  func respond(_ a: PDFAnnotation, body: String) {
    let value = body.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return }
    changeReplies(a, to: Reply.all(a) + [Reply(body: value, author: Attribution.newAuthor)])
  }
}

extension MarkPiece {
  func duplicate(on target: PDFPage) -> MarkPiece {
    let copy: MarkPiece
    if let sketch = Sketch.load(mark) {
      copy = sketch.piece(target, text: mark.contents, name: Self.name(mark))
    } else {
      copy = Self.build(
        target, mark.bounds, mark.type ?? "Highlight", MarkStyle.read(mark), Self.name(mark),
        mark.contents, from: mark)
    }
    Reply.copy(mark, to: copy.mark)
    copy.mark.modificationDate = mark.modificationDate
    return copy
  }
}

// PDFKit rejects direct /IRT object assignment. Only in fresh, unencrypted
// PDFKit output, replace randomly tagged dictionary slots without shifting
// any bytes. The /NM names and parent reply data remain available to Margin.
struct ReplyLinks {
  struct Link {
    let parent: String
    let child: String
    let page: Int
    let name: String
  }
  var links = [Link]()
  var visited = Set<String>()
  var callouts = [String]()
  mutating func add(_ a: PDFAnnotation, page: PDFPage, number: Int) {
    guard let (id, tool) = MarkPiece.identity(a), visited.insert(id).inserted else { return }
    // The FreeText intent must be a PDF name. PDFKit emits custom values
    // as strings, so reserve a unique slot for this writer-owned annotation.
    if tool == .callout {
      let token = UUID().uuidString
      a.setValue(token, forAnnotationKey: .init(rawValue: "/IT"))
      callouts.append(token)
    }
    let replies = Reply.all(a)
    guard !replies.isEmpty else { return }
    let parent = UUID().uuidString
    a.setValue(parent, forAnnotationKey: .init(rawValue: "/MarginAnchor"))
    for reply in replies {
      let child = UUID().uuidString
      let name = "MarginReply:" + reply.id.uuidString
      let note = PDFAnnotation(
        bounds: CGRect(origin: a.bounds.origin, size: CGSize(width: 12, height: 12)),
        forType: .text, withProperties: nil)
      note.contents = reply.body
      note.userName = reply.author
      note.shouldDisplay = false
      note.shouldPrint = false
      note.setValue(name, forAnnotationKey: .name)
      note.setValue(id, forAnnotationKey: .init(rawValue: "/MarginThread"))
      note.setValue(child, forAnnotationKey: .init(rawValue: "/MarginTarget"))
      note.modificationDate = reply.date
      page.addAnnotation(note)
      links.append(Link(parent: parent, child: child, page: number, name: name))
    }
  }
  func connect(_ raw: Data) throws -> Data {
    if links.isEmpty && callouts.isEmpty { return raw }
    var data = raw
    for token in callouts {
      let slot = Data("(\(token))".utf8)
      let name = Data("/FreeTextCallout".utf8)
      var start = 0
      var count = 0
      while let area = data.range(of: slot, in: start..<data.count) {
        guard
          let key = data.range(
            of: Data("/IT".utf8), options: .backwards,
            in: max(0, area.lowerBound - 12)..<area.lowerBound),
          data[key.upperBound..<area.lowerBound].allSatisfy({ $0 == 32 || $0 == 10 || $0 == 13 })
        else { throw CocoaError(.fileWriteUnknown) }
        data.replaceSubrange(area, with: name + Data(repeating: 32, count: area.count - name.count))
        start = area.upperBound
        count += 1
      }
      guard count > 0 else { throw CocoaError(.fileWriteUnknown) }
    }
    for link in links {
      guard let token = data.range(of: Data("(\(link.parent))".utf8)),
        let header = data.range(
          of: Data(" 0 obj".utf8), options: .backwards, in: 0..<token.lowerBound),
        let child = data.range(of: Data("(\(link.child))".utf8)),
        let key = data.range(
          of: Data("/MarginTarget".utf8), options: .backwards,
          in: max(0, child.lowerBound - 22)..<child.lowerBound),
        data[key.upperBound..<child.lowerBound].allSatisfy({ $0 == 32 || $0 == 10 || $0 == 13 })
      else { throw CocoaError(.fileWriteUnknown) }
      var j = header.lowerBound
      while j > 0 && (48...57).contains(data[j - 1]) { j -= 1 }
      guard let n = Int(String(decoding: data[j..<header.lowerBound], as: UTF8.self)), n > 0 else {
        throw CocoaError(.fileWriteUnknown)
      }
      let area = key.lowerBound..<child.upperBound
      let ref = Data("/IRT \(n) 0 R /RT /R".utf8)
      guard ref.count <= area.count else { throw CocoaError(.fileWriteUnknown) }
      data.replaceSubrange(area, with: ref + Data(repeating: 32, count: area.count - ref.count))
    }
    return data
  }
  func verify(_ document: CGPDFDocument) throws {
    for link in links {
      var list: CGPDFArrayRef?
      guard let page = document.page(at: link.page)?.dictionary,
        CGPDFDictionaryGetArray(page, "Annots", &list), let list
      else { throw CocoaError(.fileWriteUnknown) }
      var found = false
      for i in 0..<CGPDFArrayGetCount(list) {
        var a: CGPDFDictionaryRef?
        var parent: CGPDFDictionaryRef?
        var nm: CGPDFStringRef?
        var key: CGPDFStringRef?
        guard CGPDFArrayGetDictionary(list, i, &a), let a, CGPDFDictionaryGetString(a, "NM", &nm),
          let nm,
          CGPDFStringCopyTextString(nm) as String? == link.name,
          CGPDFDictionaryGetDictionary(a, "IRT", &parent), let parent,
          CGPDFDictionaryGetString(parent, "MarginAnchor", &key), let key,
          CGPDFStringCopyTextString(key) as String? == link.parent
        else { continue }
        found = true
        break
      }
      if !found { throw CocoaError(.fileWriteUnknown) }
    }
  }
}
