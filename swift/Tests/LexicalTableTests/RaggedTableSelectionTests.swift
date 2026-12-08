import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts.

// A table whose rows have different lengths, as a merge of concurrent row and
// column inserts by collaborators can leave it (remote updates skip the table
// transform, and the transform leaves rows it did not change alone). Cells
// are named `r<row>c<index>`, each with its row span.
private typealias Spec = [[(String, Int)]]

private func buildEditor(_ rows: Spec) throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[ragged-table-selection]", dependencies: [TableExtension],
      editorConfig: InitialEditorConfig(onError: { error, _ in throw error })))
  // `afterRegistration`: the table selection observer, which handles
  // FORMAT_ELEMENT_COMMAND, needs the editor to have a root element.
  try editor.setRootElement(TestRootElement())
  // As a remote update applies it: without the table transform.
  try editor.update(discrete: true, skipTransforms: true) {
    let table = try createTableNode()
    for cells in rows {
      let row = try createTableRowNode()
      for (text, rowSpan) in cells {
        try row.append(
          createTableCellNode().setRowSpan(rowSpan)
            .append(createParagraphNode().append(createTextNode(text))))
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

private func cellNamed(_ name: String) throws -> LexicalNode {
  let text = try #require(try table().getAllTextNodes().first { try $0.getTextContent() == name })
  return try text.getParentOrThrow().getParentOrThrow()
}

private func names(_ rows: Spec) -> [String] {
  rows.flatMap { $0.map(\.0) }
}

/// The texts of the cells a table selection from `anchor` to `focus` holds.
private func selectedCells(_ editor: Editor, _ anchor: String, _ focus: String) throws -> [String] {
  var cells: [String] = []
  try editor.update(discrete: true) {
    let selection = createTableSelection()
    selection.set(
      try table().getKey(), try cellNamed(anchor).getKey(), try cellNamed(focus).getKey())
    try setSelection(selection)
    let tableSelection = try #require(try getSelection())
    cells = try tableSelection.getNodes().compactMap { $0 as? TableCellNode }.map {
      try $0.getTextContent()
    }
    // Copying it reads the same nodes.
    let copied = try getClipboardDataFromSelection(tableSelection)
    #expect(!copied.isEmpty)
  }
  return cells
}

struct RaggedShape: CustomTestStringConvertible, @unchecked Sendable {
  let label: String
  fileprivate let rows: Spec
  var testDescription: String { label }
}

private let SHAPES = [
  RaggedShape(
    label: "a short middle row",
    rows: [
      [("r0c0", 1), ("r0c1", 1), ("r0c2", 1), ("r0c3", 1)],
      [("r1c0", 1), ("r1c1", 1)],
      [("r2c0", 1), ("r2c1", 1), ("r2c2", 1), ("r2c3", 1)],
    ]),
  RaggedShape(
    label: "a short first row",
    rows: [
      [("r0c0", 1), ("r0c1", 1)],
      [("r1c0", 1), ("r1c1", 1), ("r1c2", 1), ("r1c3", 1)],
      [("r2c0", 1), ("r2c1", 1), ("r2c2", 1)],
    ]),
  RaggedShape(
    label: "a short last row under a row span",
    rows: [[("r0c0", 1), ("r0c1", 2), ("r0c2", 1)], [("r1c0", 1), ("r1c1", 1)], [("r2c0", 1)]]),
]

@Suite struct RaggedTableSelectionTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > holds the cells it holds once the table is padded: a short middle row"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > holds the cells it holds once the table is padded: a short first row"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > holds the cells it holds once the table is padded: a short last row under a row span"
    ),
    arguments: SHAPES)
  func holdsTheCellsItHoldsOnceTheTableIsPadded(_ shape: RaggedShape) throws {
    let ragged = try buildEditor(shape.rows)
    let padded = try buildEditor(shape.rows)
    try padded.update(discrete: true) { try padTableRows(table()) }
    for anchor in names(shape.rows) {
      for focus in names(shape.rows) {
        let expected = try selectedCells(padded, anchor, focus).filter { $0 != "" }
        #expect(try selectedCells(ragged, anchor, focus) == expected, "\(anchor) to \(focus)")
      }
    }
    ragged.dispose()
    padded.dispose()
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > aligns every cell it holds: a short middle row"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > aligns every cell it holds: a short first row"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > aligns every cell it holds: a short last row under a row span"
    ),
    arguments: SHAPES)
  func alignsEveryCellItHolds(_ shape: RaggedShape) throws {
    for anchor in names(shape.rows) {
      for focus in names(shape.rows) {
        let editor = try buildEditor(shape.rows)
        let cells = try selectedCells(editor, anchor, focus)
        try editor.update(discrete: true) {
          _ = try editor.dispatchCommand(FORMAT_ELEMENT_COMMAND, "center")
        }
        let centered = try editor.read {
          try table().getAllTextNodes().filter { node in
            let paragraph = try node.getParentOrThrow()
            let cell = try paragraph.getParentOrThrow()
            // The cell and the paragraph in it are both aligned.
            return try cell.getFormatType() == "center" && paragraph.getFormatType() == "center"
          }.map { try $0.getTextContent() }
        }
        if try editor.read({ try table().getFormatType() }) == "center" {
          // A selection spanning the table's first row and every row
          // formats the table itself.
          #expect(centered == [], "\(anchor) to \(focus)")
        } else {
          #expect(centered.sorted() == cells.sorted(), "\(anchor) to \(focus)")
        }
        editor.dispose()
      }
    }
  }
}
