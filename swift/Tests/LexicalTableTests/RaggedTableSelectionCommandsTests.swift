import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts.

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
      name: "[ragged-table-selection-commands]", dependencies: [TableExtension],
      editorConfig: InitialEditorConfig(
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: "ragged-table-selection-commands",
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

private func selectedCells() throws -> [String] {
  try #require(try getSelection()).getNodes().compactMap { $0 as? TableCellNode }.map {
    try $0.getTextContent()
  }
}

private func allTexts() throws -> [String] {
  try table().getAllTextNodes().map { try $0.getTextContent() }
}

private func hasTable() throws -> Bool {
  try getRoot().getChildren().contains { $0 is TableNode }
}

private func dispatchKey(_ editor: Editor, _ command: LexicalCommand<KeyboardEvent>) throws {
  try editor.update(discrete: true) {
    _ = try editor.dispatchCommand(command, KeyboardEvent("keydown"))
  }
}

// A to G holds every row's first two cells, but not KEEP.
private let HOLE_ROWS: [[CellSpec]] = [["A", "B"], ["C"], ["D", "E", "KEEP"], ["F", "G"]]

/// `copyAndPaste(source, target, anchor, focus)`.
private func copyAndPaste(
  _ source: Editor, _ target: Editor, _ anchor: String, _ focus: String
) throws {
  try select(source, anchor, focus)
  let copied = try source.read {
    try getClipboardDataFromSelection(try #require(try getSelection()))
  }
  let data = DataTransfer()
  data.setData(
    "application/x-lexical-editor", try #require(copied["application/x-lexical-editor"]))
  try target.update(discrete: true) {
    try insertDataTransferForRichText(data, try cell("A").selectStart())
  }
}

@Suite struct RaggedTableSelectionCommandsTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > delete clears the selected cells and keeps a cell outside the selection"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > backspace clears the selected cells and keeps a cell outside the selection"
    ),
    arguments: ["delete", "backspace"])
  func clearsTheSelectedCells(_ label: String) throws {
    let editor = try build(HOLE_ROWS)
    defer { editor.dispose() }
    try select(editor, "A", "G")
    try dispatchKey(editor, label == "delete" ? KEY_DELETE_COMMAND : KEY_BACKSPACE_COMMAND)
    #expect(try editor.read { try allTexts().filter { $0 != "" } } == ["KEEP"])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > cut copies the selected cells and keeps a cell outside the selection"
    ))
  func cutCopiesTheSelectedCells() throws {
    let editor = try build(HOLE_ROWS)
    defer { editor.dispose() }
    try select(editor, "A", "G")
    let data = DataTransfer()
    try editor.update(discrete: true) {
      _ = try editor.dispatchCommand(
        CUT_COMMAND, .clipboard(ClipboardEvent("cut", clipboardData: data)))
    }
    for mime in ["text/plain", "text/html", "application/x-lexical-editor"] {
      #expect(data.getData(mime).contains("G"), "\(mime)")
      #expect(!data.getData(mime).contains("KEEP"), "\(mime)")
    }
    #expect(try editor.read { try getRoot().getTextContent() }.contains("KEEP"))
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > delete removes the table when the selection holds every cell"
    ))
  func deleteRemovesTheTable() throws {
    let editor = try build([["A", "B"], ["C"], ["D", "E"]])
    defer { editor.dispose() }
    try select(editor, "A", "E")
    try dispatchKey(editor, KEY_DELETE_COMMAND)
    #expect(try editor.read(hasTable) == false)
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > delete removes a table with a nested table when the selection holds every cell"
    ))
  func deleteRemovesATableWithANestedTable() throws {
    let editor = try build([["A", "B"], ["C", "D"]])
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try cell("B").append(createTableNodeWithDimensions(2, 2, false))
    }
    try select(editor, "A", "D")
    try dispatchKey(editor, KEY_DELETE_COMMAND)
    #expect(try editor.read(hasTable) == false)
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > a merged cell beyond a short first row is held whole"
    ))
  func aMergedCellBeyondAShortFirstRowIsHeldWhole() throws {
    let editor = try build([["A"], ["B", "C", CellSpec("M", 2, 1)], ["D", "E", "F", "G"]])
    defer { editor.dispose() }
    try select(editor, "C", "F")
    #expect(try editor.read(selectedCells) == ["C", "M", "E", "F", "G"])
    try editor.update(discrete: true) {
      _ = try editor.dispatchCommand(FORMAT_ELEMENT_COMMAND, "center")
    }
    #expect(try editor.read { try cell("G").getFormatType() } == "center")
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > pasting a copied ragged selection leaves the cell at its missing position alone"
    ))
  func pastingACopiedRaggedSelection() throws {
    let source = try build([["X", "Y"], ["Z"], ["Q", "R"]])
    let target = try build([["A", "B"], ["C", "D"], ["E", "F"]])
    defer {
      source.dispose()
      target.dispose()
    }
    try copyAndPaste(source, target, "X", "R")
    #expect(try target.read(allTexts) == ["X", "Y", "Z", "D", "Q", "R"])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionCommands.test.ts::commands on a table selection in a ragged table > pasting a copied selection with a short first row pastes the longer rows whole"
    ))
  func pastingACopiedSelectionWithAShortFirstRow() throws {
    let source = try build([["X"], ["Y", "Z"]])
    let target = try build([["A", "B"], ["C", "D"]])
    defer {
      source.dispose()
      target.dispose()
    }
    try copyAndPaste(source, target, "X", "Z")
    #expect(try target.read(allTexts) == ["X", "B", "Y", "Z"])
  }
}
