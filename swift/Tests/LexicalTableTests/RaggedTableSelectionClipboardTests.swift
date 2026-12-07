import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts.

/// A cell of a spec: its text, or `[text, colSpan, rowSpan]`.
private struct CellSpec: ExpressibleByStringLiteral, Sendable {
  var text: String
  var colSpan = 1
  var rowSpan = 1
  init(_ text: String, _ colSpan: Int, _ rowSpan: Int) {
    (self.text, self.colSpan, self.rowSpan) = (text, colSpan, rowSpan)
  }
  init(stringLiteral text: String) { self.text = text }
}

/// `build(rows)`: an editor whose table has exactly the given rows, as
/// collaborators' concurrent row and column inserts can leave it (remote
/// updates skip the table transform).
private func build(_ rows: [[CellSpec]]) throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[ragged-table-selection-clipboard]",
      dependencies: [configExtension(TableExtension) { $0.hasNestedTables = true }],
      editorConfig: InitialEditorConfig(
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: "ragged-table-selection-clipboard",
        theme: ["tableScrollableWrapper": "table-scrollable-wrapper"])))
  // The table selection observer, which handles the commands below, needs
  // the editor to have a root element.
  try editor.setRootElement(TestRootElement())
  try editor.update(discrete: true, skipTransforms: true) {
    let table = try createTableNode()
    for specs in rows {
      let row = try createTableRowNode()
      for spec in specs {
        try row.append(
          createTableCellNode(colSpan: spec.colSpan).setRowSpan(spec.rowSpan)
            .append(createParagraphNode().append(createTextNode(spec.text))))
      }
      try table.append(row)
    }
    try getRoot().clear().append(table, createParagraphNode())
  }
  return editor
}

private func table() throws -> TableNode {
  try #require(try getRoot().getChildren().first { $0 is TableNode } as? TableNode)
}

private func cell(_ name: String) throws -> TableCellNode {
  let cells = try table().getChildren().flatMap { try #require($0 as? ElementNode).getChildren() }
  return try #require(
    try cells.first { try $0.getTextContent() == name } as? TableCellNode, "expected a cell \(name)"
  )
}

private func select(_ editor: Editor, _ anchor: String, _ focus: String) throws {
  try editor.update(discrete: true) {
    try setSelection(createTableSelectionFrom(table(), cell(anchor), cell(focus)))
  }
}

private func texts() throws -> [[String]] {
  try table().getChildren().map { row in
    try #require(row as? TableRowNode).getChildren().map { try $0.getTextContent() }
  }
}

private func hasTable() throws -> Bool {
  try getRoot().getChildren().contains { $0 is TableNode }
}

private func delete(_ editor: Editor) throws {
  try editor.update(discrete: true) {
    _ = try editor.dispatchCommand(KEY_DELETE_COMMAND, KeyboardEvent("keydown"))
  }
}

/// `paste(source, target, a, f, targetA, targetF, mime)`.
private func paste(
  _ source: Editor, _ target: Editor, _ a: String, _ f: String, _ targetA: String,
  _ targetF: String? = nil, _ mime: String = "application/x-lexical-editor"
) throws {
  try select(source, a, f)
  let copied = try source.read {
    try getClipboardDataFromSelection(try #require(try getSelection()))
  }
  let data = DataTransfer()
  data.setData(mime, try #require(copied[mime]))
  try target.update(discrete: true) {
    let selection: any BaseSelection =
      if let targetF {
        try createTableSelectionFrom(table(), cell(targetA), cell(targetF))
      } else {
        try cell(targetA).selectStart()
      }
    try setSelection(selection)
    try insertDataTransferForRichText(data, selection)
  }
}

/// A one-cell table holding `INNER`.
private func innerTable() throws -> TableNode {
  try createTableNode().append(
    createTableRowNode().append(
      createTableCellNode().append(createParagraphNode().append(createTextNode("INNER")))))
}

/// A full selection of a table, and the table.
struct FullSelection: CustomTestStringConvertible, Sendable {
  let label: String
  fileprivate let rows: [[CellSpec]]
  let anchor: String
  let focus: String
  var testDescription: String { label }
}

@Suite struct RaggedTableSelectionClipboardTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::full rectangular selection removes the table, including header cells"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::full colspan selection removes the table, including header cells"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::full rowspan at the right edge selection removes the table, including header cells"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::full one merged cell selection removes the table, including header cells"
    ),
    arguments: [
      FullSelection(
        label: "rectangular", rows: [["A", "B"], ["C", "D"]], anchor: "A", focus: "D"),
      FullSelection(
        label: "colspan", rows: [[CellSpec("A", 2, 1)], ["B", "C"]], anchor: "A", focus: "C"),
      FullSelection(
        label: "rowspan at the right edge", rows: [["A", CellSpec("B", 1, 2)], ["C"]],
        anchor: "A", focus: "B"),
      FullSelection(
        label: "one merged cell", rows: [[CellSpec("A", 2, 2)], []], anchor: "A", focus: "A"),
    ])
  func fullSelectionRemovesTheTable(_ c: FullSelection) throws {
    let editor = try build(c.rows)
    defer { editor.dispose() }
    try editor.update(discrete: true, skipTransforms: true) {
      for row in try table().getChildren() {
        for cell in try #require(row as? TableRowNode).getChildren() {
          if let cell = cell as? TableCellNode {
            try cell.setHeaderStyles(TableCellHeaderStates.BOTH)
          }
        }
      }
    }
    try select(editor, c.anchor, c.focus)
    try delete(editor)
    #expect(try editor.read(hasTable) == false)
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::a partial outer selection containing a whole inner table does not remove the outer table"
    ))
  func aPartialOuterSelectionContainingAWholeInnerTable() throws {
    let editor = try build([["A", "B"], ["C", "D"]])
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try cell("A").append(innerTable())
      let firstRow = try #require(try table().getFirstChildOrThrow() as? TableRowNode)
      let first = try #require(try firstRow.getFirstChildOrThrow() as? TableCellNode)
      try setSelection(createTableSelectionFrom(table(), first, cell("B")))
    }
    try delete(editor)
    #expect(try editor.read(texts) == [["", ""], ["C", "D"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::copy/paste keeps an entirely uncovered middle row at its original position (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::copy/paste keeps an entirely uncovered middle row at its original position (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func copyPasteKeepsAnUncoveredMiddleRow(_ mime: String) throws {
    let source = try build([["A", "B", "C"], ["D"], ["E", "F", "G"]])
    let target = try build([["T0"], ["KEEP"], ["T2"]])
    defer {
      source.dispose()
      target.dispose()
    }
    try paste(source, target, "B", "F", "T0", nil, mime)
    #expect(try target.read(texts) == [["B"], ["KEEP"], ["F"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::pasting a ragged merged template next to holes preserves hole texts and resets a reversed selection"
    ))
  func pastingARaggedMergedTemplateNextToHoles() throws {
    let source = try build([[CellSpec("M", 2, 1)], ["X"], ["Y", "Z"]])
    let target = try build([
      ["A", "B", "OUT0"], ["C", "KEEP", "OUT1"], ["D", "E", "OUT2"],
    ])
    defer {
      source.dispose()
      target.dispose()
    }
    try paste(source, target, "M", "Z", "E", "A")
    #expect(
      try target.read(texts) == [["M", "OUT0"], ["X", "KEEP", "OUT1"], ["Y", "Z", "OUT2"]])
    #expect(
      try target.read {
        try #require(try getSelection()).getNodes().allSatisfy { try $0.isAttached() }
      })
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::wider later rows grow the destination in both dimensions without duplicating text"
    ))
  func widerLaterRowsGrowTheDestination() throws {
    let source = try build([["X"], ["Y", "Z", "W"], ["Q", "R", "S"]])
    let target = try build([["KEEP0", "KEEP1"], ["KEEP2", "START"]])
    defer {
      source.dispose()
      target.dispose()
    }
    try paste(source, target, "X", "S", "START")
    #expect(
      try target.read(texts) == [
        ["KEEP0", "KEEP1", "", ""],
        ["KEEP2", "X", "", ""],
        ["", "Y", "Z", "W"],
        ["", "Q", "R", "S"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::a table selection smaller than a ragged merged template clips it and keeps every outside cell"
    ))
  func aSmallerTableSelectionClipsTheTemplate() throws {
    let source = try build([[CellSpec("M", 3, 1)], ["X"], ["Y", "Z", "W"]])
    let target = try build([
      ["A", "B", "OUT0"], ["C", "KEEP", "OUT1"], ["OUT2", "OUT3", "OUT4"],
    ])
    defer {
      source.dispose()
      target.dispose()
    }
    try paste(source, target, "M", "W", "A", "KEEP")
    #expect(
      try target.read(texts) == [
        ["M", "OUT0"], ["X", "KEEP", "OUT1"], ["OUT2", "OUT3", "OUT4"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::an interior widest row pulled into the selection by a merge is fully pasted"
    ))
  func anInteriorWidestRowIsFullyPasted() throws {
    let source = try build([["X", "Y"], ["Z", CellSpec("M", 2, 1)], ["Q", "R"]])
    let target = try build([["A", "B", "KEEP0"], ["C", "D", "E"], ["F", "G", "KEEP2"]])
    defer {
      source.dispose()
      target.dispose()
    }
    try paste(source, target, "X", "R", "A")
    #expect(try target.read(texts) == [["X", "Y", "KEEP0"], ["Z", "M"], ["Q", "R", "KEEP2"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::rect boundary expands through a finite chain of overlapping merges and stops before unrelated cells"
    ))
  func rectBoundaryExpandsThroughAChainOfMerges() throws {
    let editor = try build([
      ["A"],
      ["B", "C", CellSpec("M", 2, 1), "OUT"],
      ["D", "E", "F", CellSpec("N", 2, 1)],
      ["G", "H", "I", "J", "K", "OUT2"],
    ])
    defer { editor.dispose() }
    try editor.read {
      let map = try computeTableMapSkipCellCheck(table(), nil, nil).tableMap
      let boundary = try computeTableCellRectBoundary(
        map, try #require(map[1][1]), try #require(map[3][2]))
      #expect(
        [boundary.maxColumn, boundary.maxRow, boundary.minColumn, boundary.minRow] == [4, 3, 1, 1])
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::a destination merge covered only by source holes keeps its cells and spans"
    ))
  func aDestinationMergeCoveredOnlyByHoles() throws {
    let source = try build([["X", "Y", "Z"], ["Q"], ["R"]])
    let target = try build([["A", "B", "C"], ["D", CellSpec("KEEP", 2, 2)], ["E"]])
    defer {
      source.dispose()
      target.dispose()
    }
    try paste(source, target, "Z", "R", "A", "KEEP")
    #expect(
      try target.read { [try cell("KEEP").getColSpan(), try cell("KEEP").getRowSpan()] } == [2, 2])
    #expect(try target.read(texts) == [["X", "Y", "Z"], ["Q", "KEEP"], ["R"]])
  }

  // The old first/last-node test incorrectly removed this rectangular grid:
  // A and C are its first and last physical cells, but B spans the other column.
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::selecting first and last physical cells leaves an unselected rowspan cell intact"
    ))
  func selectingFirstAndLastPhysicalCells() throws {
    let editor = try build([["A", CellSpec("B", 1, 2)], ["C"]])
    defer { editor.dispose() }
    try select(editor, "A", "C")
    try delete(editor)
    #expect(try editor.read(texts) == [["", "B"], [""]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::a full outer selection still removes the table when its last cell contains a nested table"
    ))
  func aFullOuterSelectionWithANestedLastCell() throws {
    let editor = try build([["A", "B"], ["C", "D"]])
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let last = try cell("D")
      try last.append(innerTable())
      try setSelection(createTableSelectionFrom(table(), cell("A"), last))
    }
    try delete(editor)
    #expect(try editor.read(hasTable) == false)
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::copying a table with a row covered by row spans pastes it in place (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionClipboard.test.ts::copying a table with a row covered by row spans pastes it in place (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func copyingARowCoveredByRowSpans(_ mime: String) throws {
    let source = try build([[CellSpec("A", 1, 2), CellSpec("B", 1, 2)], [], ["E", "F"]])
    let target = try build([["T0", "T1"], ["T2", "T3"], ["T4", "T5"]])
    defer {
      source.dispose()
      target.dispose()
    }
    try paste(source, target, "A", "F", "T0", nil, mime)
    #expect(try target.read(texts) == [["A", "B"], [], ["E", "F"]])
  }
}
