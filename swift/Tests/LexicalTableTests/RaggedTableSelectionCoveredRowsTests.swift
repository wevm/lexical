import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts.

/// A cell of a spec: its text, or `[text, colSpan, rowSpan]`.
private struct CellSpec: ExpressibleByStringLiteral {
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
      name: "[ragged-table-selection-covered-rows]",
      dependencies: [configExtension(TableExtension) { $0.hasNestedTables = true }],
      editorConfig: InitialEditorConfig(
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: "ragged-table-selection-covered-rows",
        theme: [
          "tableCellSelected": "selected",
          "tableScrollableWrapper": "table-scrollable-wrapper",
        ])))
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

/// `paste(source, target, a, f, targetA, undefined, mime)`.
private func paste(
  _ source: Editor, _ target: Editor, _ a: String, _ f: String, _ targetA: String,
  _ mime: String
) throws {
  try select(source, a, f)
  let copied = try source.read {
    try getClipboardDataFromSelection(try #require(try getSelection()))
  }
  let data = DataTransfer()
  data.setData(mime, try #require(copied[mime]))
  try target.update(discrete: true) {
    let selection = try cell(targetA).selectStart()
    try setSelection(selection)
    try insertDataTransferForRichText(data, selection)
  }
}

private func cut(_ editor: Editor, _ data: DataTransfer) throws {
  try editor.update(discrete: true) {
    _ = try editor.dispatchCommand(
      CUT_COMMAND, .clipboard(ClipboardEvent("cut", clipboardData: data)))
  }
}

// Valid source spans end at row 1, within the four physical rows.
// Column 1: B, B, hole, E. The copy must keep all four positions.
private let OMITTED_COVERED_ROW: [[CellSpec]] = [
  ["A", CellSpec("B", 1, 2)], [], ["C"], ["D", "E"],
]

private let LEXICAL = "application/x-lexical-editor"

@Suite struct RaggedTableSelectionCoveredRowsTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::copying a covered row before a hole retains all physical rows (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::copying a covered row before a hole retains all physical rows (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func copyingACoveredRowRetainsAllPhysicalRows(_ mime: String) throws {
    let source = try build(OMITTED_COVERED_ROW)
    defer { source.dispose() }
    try select(source, "B", "E")
    try source.read {
      let selection = try #require(try getSelection())
      #expect(
        try selection.getNodes().compactMap { $0 as? TableCellNode }.map {
          try $0.getTextContent()
        } == ["B", "E"])
      let value = try #require(try getClipboardDataFromSelection(selection)[mime])
      let counts: [Int]
      if mime == LEXICAL {
        let nodes = try #require(try JSONValue.parse(value).objectValue?["nodes"]?.arrayValue)
        let rows = try #require(nodes[0].objectValue?["children"]?.arrayValue)
        counts = try rows.map { try #require($0.objectValue?["children"]?.arrayValue).count }
      } else {
        let document = DOMParser().parseFromString(value, "text/html")
        counts = try document.querySelectorAll("tr").map {
          try $0.querySelectorAll("td,th").count
        }
      }
      #expect(counts == [1, 0, 0, 1])
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::paste keeps E below the hole and preserves KEEP (application/x-lexical-editor, header=false)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::paste keeps E below the hole and preserves KEEP (application/x-lexical-editor, header=true)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::paste keeps E below the hole and preserves KEEP (text/html, header=false)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::paste keeps E below the hole and preserves KEEP (text/html, header=true)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"], [false, true])
  func pasteKeepsEBelowTheHole(_ mime: String, _ header: Bool) throws {
    let source = try build(OMITTED_COVERED_ROW)
    defer { source.dispose() }
    if header {
      try source.update(discrete: true, skipTransforms: true) {
        try cell("B").setHeaderStyles(TableCellHeaderStates.BOTH)
        try cell("E").setHeaderStyles(TableCellHeaderStates.BOTH)
      }
    }
    let target = try build([["T0"], ["T1"], ["KEEP"], ["T3"]])
    defer { target.dispose() }
    try paste(source, target, "B", "E", "T0", mime)
    #expect(try target.read(texts) == [["B"], [], ["KEEP"], ["E"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::cut followed by paste does not overwrite text at the hole (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::cut followed by paste does not overwrite text at the hole (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func cutFollowedByPaste(_ mime: String) throws {
    let source = try build(OMITTED_COVERED_ROW)
    defer { source.dispose() }
    try select(source, "B", "E")
    let data = DataTransfer()
    try cut(source, data)
    #expect(try source.read(texts) == [["A", ""], [], ["C"], ["D", ""]])
    let onlyMime = DataTransfer()
    onlyMime.setData(mime, data.getData(mime))
    let target = try build([["T0"], ["T1"], ["KEEP"], ["T3"]])
    defer { target.dispose() }
    try target.update(discrete: true) {
      try insertDataTransferForRichText(onlyMime, try cell("T0").selectStart())
    }
    #expect(try target.read(texts) == [["B"], [], ["KEEP"], ["E"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::cutting the whole ragged table and pasting into a table selection keeps D (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCoveredRows.test.ts::cutting the whole ragged table and pasting into a table selection keeps D (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func cuttingTheWholeRaggedTable(_ mime: String) throws {
    let source = try build([[CellSpec("A", 1, 3), CellSpec("B", 1, 2)], [], [], ["C", "D"]])
    defer { source.dispose() }
    try select(source, "A", "D")
    let data = DataTransfer()
    try cut(source, data)
    #expect(try source.read { try getRoot().getChildren().contains { $0 is TableNode } } == false)
    let target = try build([
      ["T00", "T01"], ["T10", "T11"], ["KEEP0", "KEEP1"], ["T30", "T31"],
    ])
    defer { target.dispose() }
    let onlyMime = DataTransfer()
    onlyMime.setData(mime, data.getData(mime))
    try target.update(discrete: true) {
      let selection = try createTableSelectionFrom(table(), cell("T00"), cell("T31"))
      try setSelection(selection)
      try insertDataTransferForRichText(onlyMime, selection)
    }
    #expect(try target.read(texts) == [["A", "B"], [], ["KEEP1"], ["C", "D"]])
  }
}
