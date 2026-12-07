import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts.
// The views draw the table selection highlight from the model (DESIGN.md),
// so where upstream reads the cells with the `tableCellSelected` class, this
// checks the cells the selection holds.

// A table whose rows have different numbers of cells, as collaborators'
// concurrent row and column inserts can leave it (remote updates skip the
// table transform). Cells are [text, colSpan, rowSpan].
private typealias Spec = [[(String, Int, Int)]]

private func cells(_ texts: [[String]]) -> Spec {
  texts.map { $0.map { ($0, 1, 1) } }
}

private func build(_ rows: Spec) throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[ragged-table-selection-row-spans]",
      dependencies: [configExtension(TableExtension) { $0.hasNestedTables = true }],
      editorConfig: InitialEditorConfig(
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: "ragged-table-selection-row-spans",
        theme: [
          "tableCellSelected": "selected",
          "tableScrollableWrapper": "table-scrollable-wrapper",
        ],
        onError: { error, _ in throw error })))
  // `afterRegistration`: the table selection observer, which handles the
  // commands below, needs the editor to have a root element.
  try editor.setRootElement(TestRootElement())
  try editor.update(discrete: true, skipTransforms: true) {
    let table = try createTableNode()
    for specs in rows {
      let row = try createTableRowNode()
      for (text, colSpan, rowSpan) in specs {
        try row.append(
          createTableCellNode().setColSpan(colSpan).setRowSpan(rowSpan)
            .append(createParagraphNode().append(createTextNode(text))))
      }
      try table.append(row)
    }
    try getRoot().clear().append(table, createParagraphNode())
  }
  return editor
}

/// `[['X', 'Y', ['SPAN', 1, 3]], ['KEEP'], ['Q', 'R']]`.
private let SOURCE: Spec = [
  [("X", 1, 1), ("Y", 1, 1), ("SPAN", 1, 3)], [("KEEP", 1, 1)], [("Q", 1, 1), ("R", 1, 1)],
]

private func table() throws -> TableNode {
  try #require(
    try getRoot().getChildren().first { $0 is TableNode } as? TableNode, "expected a table")
}

private func cell(_ name: String) throws -> TableCellNode {
  let cell = try table().getChildren().flatMap { try ($0 as! TableRowNode).getChildren() }
    .first { try $0.getTextContent() == name }
  return try #require(cell as? TableCellNode, "expected a cell \(name)")
}

private func select(_ editor: Editor, _ anchor: String, _ focus: String) throws {
  try editor.update(discrete: true) {
    try setSelection(createTableSelectionFrom(table(), cell(anchor), cell(focus)))
  }
}

private func texts() throws -> [[String]] {
  try table().getChildren().map { row in
    try (row as! TableRowNode).getChildren().map { try $0.getTextContent() }
  }
}

/// The texts of the cells the selection holds.
private func selectedCellTexts() throws -> [String] {
  try #require(try getSelection()).getNodes().compactMap { $0 as? TableCellNode }.map {
    try $0.getTextContent()
  }
}

private func paste(
  _ source: Editor, _ target: Editor, _ a: String, _ f: String, _ targetA: String,
  _ mime: String
) throws {
  try select(source, a, f)
  let copied = try source.read { try getClipboardDataFromSelection(getSelection()) }
  let data = DataTransfer()
  data.setData(mime, try #require(copied[mime]))
  try target.update(discrete: true) {
    let selection = try cell(targetA).selectStart()
    try setSelection(selection)
    try insertDataTransferForRichText(data, selection)
  }
}

@Suite struct RaggedTableSelectionRowSpansTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::an interior-hole row crossed by a selected rowspan keeps its position (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::an interior-hole row crossed by a selected rowspan keeps its position (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func anInteriorHoleRowCrossedByASelectedRowspanKeepsItsPosition(_ mime: String) throws {
    let source = try build(SOURCE)
    defer { source.dispose() }
    try select(source, "Y", "SPAN")
    try source.read { () throws -> Void in
      let selection = try #require(try getSelection())
      #expect(try selectedCellTexts() == ["Y", "SPAN", "R"])
      if mime == "application/x-lexical-editor" {
        let json = try generateJSONFromSelectedNodes(source, selection)
        let rows = try #require(json.nodes[0]["children"]?.arrayValue)
        #expect(rows.map { $0.objectValue?["children"]?.arrayValue?.count } == [2, 0, 1])
        return
      }
      let data = try getClipboardDataFromSelection(selection)
      let html = DOMParser().parseFromString(try #require(data["text/html"]), "text/html")
      #expect(
        try html.querySelectorAll("tr").map { try $0.querySelectorAll("td,th").count }
          == [2, 0, 1])
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::copy/paste does not move R into a hole beside a rowspan (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::copy/paste does not move R into a hole beside a rowspan (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func copyPasteDoesNotMoveRIntoAHoleBesideARowspan(_ mime: String) throws {
    let source = try build(SOURCE)
    defer { source.dispose() }
    let target = try build(cells([["A", "B"], ["HOLE", "D"], ["E", "F"]]))
    defer { target.dispose() }
    try paste(source, target, "Y", "SPAN", "A", mime)
    #expect(try target.read(texts) == [["Y", "SPAN"], ["HOLE"], ["R"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::an uncovered interior hole row with an unselected rowspan farther right survives (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::an uncovered interior hole row with an unselected rowspan farther right survives (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func anUncoveredInteriorHoleRowWithAnUnselectedRowspanFartherRightSurvives(
    _ mime: String
  )
    throws
  {
    let source = try build(SOURCE)
    defer { source.dispose() }
    let target = try build(cells([["A"], ["HOLE"], ["E"]]))
    defer { target.dispose() }
    try paste(source, target, "Y", "R", "A", mime)
    #expect(try target.read(texts) == [["Y"], ["HOLE"], ["R"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::ragged selected cell texts, DOM highlight, alignment and deletion agree beside a rowspan"
    ))
  func raggedSelectedCellTextsHighlightAlignmentAndDeletionAgree() throws {
    let editor = try build(SOURCE)
    defer { editor.dispose() }
    try select(editor, "Y", "R")
    try editor.read { () throws -> Void in
      #expect(try #require(try getSelection()).getTextContent() == "Y\n\nR\n")
      // Also the cells the highlight marks.
      #expect(try selectedCellTexts() == ["Y", "R"])
    }
    try editor.update(discrete: true) {
      _ = try editor.dispatchCommand(FORMAT_ELEMENT_COMMAND, "center")
    }
    try editor.read { () throws -> Void in
      #expect(try cell("Y").getFormatType() == "center")
      #expect(try cell("R").getFormatType() == "center")
      #expect(try cell("SPAN").getFormatType() == "")
      #expect(try cell("KEEP").getFormatType() == "")
    }
    try editor.update(discrete: true) {
      _ = try editor.dispatchCommand(KEY_DELETE_COMMAND, KeyboardEvent("keydown"))
    }
    #expect(try editor.read(texts) == [["X", "", "SPAN"], ["KEEP"], ["Q", ""]])
  }
}
