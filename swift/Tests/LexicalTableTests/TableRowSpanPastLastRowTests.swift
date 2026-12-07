import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts.
//
// A cell whose row span reaches past the table's last row (#9759): the table
// commands keep spans within the table, but a remote update or imported JSON
// can leave one. The table map stops at the last row, and so must the
// rectangle a table selection covers. `onError`'s errors are the errors the
// updates throw.

/// `buildRows(rows)`: an editor whose table has these rows of
/// `(text, rowSpan, colSpan)` cells, built without transforms as a remote
/// update applies it.
private func buildRows(_ rows: [[(String, Int, Int)]]) throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[table-row-span-past-last-row]", dependencies: [TableExtension],
      editorConfig: InitialEditorConfig(onError: { error, _ in throw error })))
  try editor.setRootElement(TestRootElement())
  try editor.update(discrete: true, skipTransforms: true) {
    let table = try createTableNode()
    for cells in rows {
      let row = try createTableRowNode()
      for (text, rowSpan, colSpan) in cells {
        try row.append(
          createTableCellNode().setRowSpan(rowSpan).setColSpan(colSpan)
            .append(createParagraphNode().append(createTextNode(text))))
      }
      try table.append(row)
    }
    try getRoot().clear().append(table, createParagraphNode())
  }
  return editor
}

/// `build()`: four rows; the first cell spans two columns and five rows.
private func build() throws -> Editor {
  try buildRows([
    [("big", 5, 2), ("c", 1, 1)], [("r1", 1, 1)], [("r2", 1, 1)], [("r3", 1, 1)],
  ])
}

private func findTable() throws -> TableNode? {
  try getRoot().getChildren().first { $0 is TableNode } as? TableNode
}

private func table() throws -> TableNode {
  try #require(try findTable())
}

private func bigCell() throws -> TableCellNode {
  let row = try #require(try table().getFirstChild() as? TableRowNode)
  return try #require(try row.getFirstChild() as? TableCellNode)
}

private func lastCell() throws -> TableCellNode {
  let row = try #require(try table().getLastChild() as? TableRowNode)
  return try #require(try row.getLastChild() as? TableCellNode)
}

/// `$cellByText(text)`.
private func cellByText(_ text: String) throws -> TableCellNode {
  for row in try table().getChildren() {
    for cell in try #require(row as? TableRowNode).getChildren()
    where try cell.getTextContent() == text {
      return try #require(cell as? TableCellNode)
    }
  }
  throw LexicalError("no cell \(text)")
}

private func selectedCellTexts() throws -> [String] {
  try #require(try getSelection()).getNodes().compactMap { $0 as? TableCellNode }.map {
    try $0.getTextContent()
  }
}

enum OverlongSelection: String, CustomTestStringConvertible, Sendable {
  case bigCell = "the big cell"
  case bigCellToLastRow = "the big cell to the last row"
  var testDescription: String { rawValue }
}

/// `run(selection, op)`: selects from the big cell, runs `op` in the same
/// update, and returns the editor and the errors.
private func run(
  _ selection: OverlongSelection, _ op: @escaping (Editor) throws -> Void
) throws -> (Editor, [String]) {
  let editor = try build()
  var errors: [String] = []
  do {
    try editor.update(discrete: true) {
      let focus = try selection == .bigCell ? bigCell() : lastCell()
      try setSelection(createTableSelectionFrom(table(), bigCell(), focus))
      try op(editor)
    }
  } catch {
    errors.append("\(error)")
  }
  return (editor, errors)
}

/// An operation and whether it still throws for each selection (#9759).
struct OverlongOp: CustomTestStringConvertible, Sendable {
  let name: String
  let selection: OverlongSelection
  let op: @Sendable (Editor) throws -> Void
  let throwsStill: Bool
  var testDescription: String { "\(selection.rawValue) > \(name)" }
}

private let insertColumnAfter: @Sendable (Editor) throws -> Void = { _ in
  _ = try insertTableColumnAtSelection(true)
}
private let deleteColumn: @Sendable (Editor) throws -> Void = { _ in
  try deleteTableColumnAtSelection()
}
private let deleteRow: @Sendable (Editor) throws -> Void = { _ in
  try deleteTableRowAtSelection()
}
private let plainPaste: @Sendable (Editor) throws -> Void = { editor in
  let data = DataTransfer()
  data.setData("text/plain", "x\ty\nz\tw")
  try insertDataTransferForRichText(data, try #require(try getSelection()), editor)
}
private let insertRowAfter: @Sendable (Editor) throws -> Void = { _ in
  _ = try insertTableRowAtSelection(true)
}
private let unmerge: @Sendable (Editor) throws -> Void = { _ in try unmergeCell() }
private let merge: @Sendable (Editor) throws -> Void = { _ in
  _ = try mergeCells([bigCell(), lastCell()])
}

@Suite struct TableRowSpanPastLastRowTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > can be set"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > can be set"
    ),
    arguments: [OverlongSelection.bigCell, .bigCellToLastRow])
  func canBeSet(_ selection: OverlongSelection) throws {
    let (editor, errors) = try run(selection) { _ in }
    defer { editor.dispose() }
    #expect(errors == [])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > getNodes returns the selected cells"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > getNodes returns the selected cells"
    ),
    arguments: [OverlongSelection.bigCell, .bigCellToLastRow])
  func getNodesReturnsTheSelectedCells(_ selection: OverlongSelection) throws {
    var texts: [String] = []
    let (editor, errors) = try run(selection) { _ in texts = try selectedCellTexts() }
    defer { editor.dispose() }
    #expect(errors == [])
    #expect(texts == (selection == .bigCell ? ["big"] : ["big", "c", "r1", "r2", "r3"]))
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > Delete clears the selected cells"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > Delete clears the selected cells"
    ),
    arguments: [OverlongSelection.bigCell, .bigCellToLastRow])
  func deleteClearsTheSelectedCells(_ selection: OverlongSelection) throws {
    let (editor, errors) = try run(selection) { editor in
      _ = try editor.dispatchCommand(KEY_DELETE_COMMAND, KeyboardEvent("keydown"))
    }
    defer { editor.dispose() }
    #expect(errors == [])
    try editor.read { () throws in
      if selection == .bigCell {
        #expect(try bigCell().getTextContent() == "")
        #expect(try table().getTextContent().contains("r3"))
      } else {
        // The selection covers the whole table, so Delete removes it.
        #expect(try findTable() == nil)
      }
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > copy holds the selected cells"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > copy holds the selected cells"
    ),
    arguments: [OverlongSelection.bigCell, .bigCellToLastRow])
  func copyHoldsTheSelectedCells(_ selection: OverlongSelection) throws {
    var html = ""
    let (editor, errors) = try run(selection) { _ in
      html = try getClipboardDataFromSelection(getSelection())["text/html"] ?? ""
    }
    defer { editor.dispose() }
    #expect(errors == [])
    #expect(html.contains("big"))
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > insert column after does not throw"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > delete column does not throw"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > plain paste still throws (#9759)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > insert row after still throws (#9759)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > unmerge still throws (#9759)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > merge still throws (#9759)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > delete row still throws (#9759)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > insert column after does not throw"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > delete column does not throw"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > delete row does not throw"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > plain paste still throws (#9759)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > insert row after still throws (#9759)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > unmerge still throws (#9759)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > merge still throws (#9759)"
    ),
    arguments: [
      OverlongOp(
        name: "insert column after", selection: .bigCell, op: insertColumnAfter,
        throwsStill: false),
      OverlongOp(name: "delete column", selection: .bigCell, op: deleteColumn, throwsStill: false),
      OverlongOp(name: "plain paste", selection: .bigCell, op: plainPaste, throwsStill: true),
      OverlongOp(
        name: "insert row after", selection: .bigCell, op: insertRowAfter, throwsStill: true),
      OverlongOp(name: "unmerge", selection: .bigCell, op: unmerge, throwsStill: true),
      OverlongOp(name: "merge", selection: .bigCell, op: merge, throwsStill: true),
      OverlongOp(name: "delete row", selection: .bigCell, op: deleteRow, throwsStill: true),
      OverlongOp(
        name: "insert column after", selection: .bigCellToLastRow, op: insertColumnAfter,
        throwsStill: false),
      OverlongOp(
        name: "delete column", selection: .bigCellToLastRow, op: deleteColumn, throwsStill: false),
      OverlongOp(
        name: "delete row", selection: .bigCellToLastRow, op: deleteRow, throwsStill: false),
      OverlongOp(
        name: "plain paste", selection: .bigCellToLastRow, op: plainPaste, throwsStill: true),
      OverlongOp(
        name: "insert row after", selection: .bigCellToLastRow, op: insertRowAfter,
        throwsStill: true),
      OverlongOp(name: "unmerge", selection: .bigCellToLastRow, op: unmerge, throwsStill: true),
      OverlongOp(name: "merge", selection: .bigCellToLastRow, op: merge, throwsStill: true),
    ])
  func operation(_ c: OverlongOp) throws {
    let (editor, errors) = try run(c.selection, c.op)
    defer { editor.dispose() }
    if c.throwsStill {
      // `test.fails`: the operation still reports an error (#9759).
      #expect(errors != [])
    } else {
      #expect(errors == [])
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::the rectangle of a table selection near a row span past the last row > grows to an overlong cell between its ends and stops at the last row"
    ))
  func growsToAnOverlongCellAndStopsAtTheLastRow() throws {
    // a b / c(rowSpan 9) d / e: c covers rows 1 and 2 of three.
    let editor = try buildRows([
      [("a", 1, 1), ("b", 1, 1)], [("c", 9, 1), ("d", 1, 1)], [("e", 1, 1)],
    ])
    defer { editor.dispose() }
    try editor.read {
      let (map, anchor, focus) = try computeTableMap(table(), cellByText("a"), cellByText("d"))
      let b = try computeTableCellRectBoundary(map, anchor, focus)
      #expect([b.maxColumn, b.maxRow, b.minColumn, b.minRow] == [1, 2, 0, 0])
    }
  }

  /// Selects from `anchor` to `focus`, presses Shift+Up, and returns the
  /// selected cells' texts.
  private func shiftUp(_ editor: Editor, _ anchor: String, _ focus: String) throws -> [String] {
    try editor.update(discrete: true) {
      try setSelection(createTableSelectionFrom(table(), cellByText(anchor), cellByText(focus)))
    }
    try editor.update(discrete: true) {
      _ = try editor.dispatchCommand(
        KEY_ARROW_UP_COMMAND, KeyboardEvent("keydown", key: "ArrowUp", shiftKey: true))
    }
    return try editor.read { try selectedCellTexts() }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::the rectangle of a table selection near a row span past the last row > Shift+Up shrinks it by the rows the overlong cell covers"
    ))
  func shiftUpShrinksIt() throws {
    // a b / c d(rowSpan 5): d covers only the last row.
    let editor = try buildRows([[("a", 1, 1), ("b", 1, 1)], [("c", 1, 1), ("d", 5, 1)]])
    defer { editor.dispose() }
    #expect(try shiftUp(editor, "a", "d") == ["a", "b"])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::the rectangle of a table selection near a row span past the last row > Shift+Up from an overlong cell on the last row keeps its corner"
    ))
  func shiftUpKeepsItsCorner() throws {
    // a b c / d(colSpan 2) e / f g h(rowSpan 2): h covers only the last row.
    let editor = try buildRows([
      [("a", 1, 1), ("b", 1, 1), ("c", 1, 1)],
      [("d", 1, 2), ("e", 1, 1)],
      [("f", 1, 1), ("g", 1, 1), ("h", 2, 1)],
    ])
    defer { editor.dispose() }
    #expect(try shiftUp(editor, "h", "b") == ["a", "b", "c", "d", "e", "f", "g", "h"])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::the rectangle of a table selection near a row span past the last row > a selection of an overlong cell on the last row holds only that cell"
    ))
  func selectionOfAnOverlongCellHoldsOnlyIt() throws {
    // a / b / c(rowSpan 5)
    let editor = try buildRows([[("a", 1, 1)], [("b", 1, 1)], [("c", 5, 1)]])
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try setSelection(createTableSelectionFrom(table(), cellByText("c"), cellByText("c")))
    }
    #expect(try editor.read { try selectedCellTexts() } == ["c"])
  }
}
