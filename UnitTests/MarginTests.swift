import PDFKit
import XCTest

@testable import Margin

final class MarginTests: XCTestCase {
  @MainActor func testUniqueShortcutsAndTools() {
    let tools = MarkTool.allCases
    XCTAssertEqual(tools.filter { $0 != .eraser }.count, 11)
    XCTAssertEqual(Set(tools.map(\.key)).count, tools.count)
    XCTAssertEqual(MarkTool.callout.subtype, "FreeText")
  }

  @MainActor func testFiltersIncludeRepliesAndLinkedPages() {
    let a = PDFAnnotation(
      bounds: CGRect(x: 10, y: 10, width: 20, height: 20), forType: .text, withProperties: nil)
    let reply = Reply(body: "Review figure two", author: "Reader")
    let row = CommentEntry(
      id: "a", mark: a, page: 1, type: "Sticky Note", rgb: 0xffdd00, author: "Anonymous",
      modified: nil, quote: "", text: "Look here", replies: [reply], editable: true, pages: [1, 3])
    var filter = ReviewFilter(
      tool: "Sticky Note", rgb: 0xffdd00, page: 3, author: "Reader", query: "figure")
    XCTAssertTrue(row.matches(filter))
    filter.page = 2
    XCTAssertFalse(row.matches(filter))
  }

  @MainActor func testSavedThread() throws {
    let pdf = PDFDocument()
    let page = PDFPage()
    pdf.insert(page, at: 0)
    let original = try XCTUnwrap(pdf.dataRepresentation())
    let session = ReaderSession(pdf)
    defer { session.stop() }
    let sketch = Sketch(
      code: "n", style: MarkTool.note.initial, frame: CGRect(x: 20, y: 50, width: 22, height: 22))
    let piece = sketch.piece(page, text: "Question")
    session.commit([], [piece], "Add")
    session.respond(piece.mark, body: "Answer")
    let data = try session.checkedData(original: original)
    let reopened = try ReaderStorage.decode(data)
    let first = try XCTUnwrap(reopened.page(at: 0)?.annotations.first { $0.contents == "Question" })
    XCTAssertEqual(Reply.all(first).map(\.body), ["Answer"])
  }
}
