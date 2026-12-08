import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import Testing

// Port of packages/lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts.

private struct CellSpec {
  var text: String
  var colSpan = 1
  var rowSpan = 1
  var nested: String? = nil
}

private func createCell(_ spec: CellSpec) throws -> TableCellNode {
  let cell = try createTableCellNode()
    .setColSpan(spec.colSpan)
    .setRowSpan(spec.rowSpan)
    .append(createParagraphNode().append(createTextNode(spec.text)))
  if let nested = spec.nested {
    try cell.append(
      createTableNode().append(
        createTableRowNode().append(
          createTableCellNode().append(createParagraphNode().append(createTextNode(nested))))))
  }
  return cell
}

private func buildEditor(_ rows: [[CellSpec]]) throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[nested-table-selection-text]",
      dependencies: [configExtension(TableExtension) { $0.hasNestedTables = true }],
      editorConfig: InitialEditorConfig(onError: { error, _ in throw error })))
  try editor.update(discrete: true, skipTransforms: true) {
    let table = try createTableNode()
    for specs in rows {
      let row = try createTableRowNode()
      for spec in specs { try row.append(createCell(spec)) }
      try table.append(row)
    }
    try getRoot().clear().append(table)
  }
  return editor
}

private func selectionBetween(_ first: String, _ last: String) throws -> TableSelection {
  let table = try #require(try getRoot().getFirstChild() as? TableNode)
  let cells = try table.getChildren().compactMap { $0 as? TableRowNode }.flatMap { row in
    try row.getChildren().compactMap { $0 as? TableCellNode }
  }
  func cellWithText(_ text: String) throws -> TableCellNode {
    try #require(try cells.first { try $0.getFirstChildOrThrow().getTextContent() == text })
  }
  return try createTableSelectionFrom(table, cellWithText(first), cellWithText(last))
}

private func textBetween(_ editor: Editor, _ first: String, _ last: String) throws -> String {
  try editor.read { try selectionBetween(first, last).getTextContent() }
}

private func occurrences(_ haystack: String?, _ needle: String) -> Int {
  (haystack ?? "").components(separatedBy: needle).count - 1
}

@Suite struct NestedTableSelectionTextTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has the nested text once in every clipboard format of the copy"
    ))
  func everyClipboardFormat() throws {
    let editor = try buildEditor([
      [CellSpec(text: "A", nested: "INNER"), CellSpec(text: "B")],
      [CellSpec(text: "C"), CellSpec(text: "D")],
    ])
    defer { editor.dispose() }
    try editor.read {
      let data = try getClipboardDataFromSelection(selectionBetween("A", "D"))
      #expect(data["text/plain"] == "A\n\nINNER\tB\nC\tD\n")
      #expect(occurrences(data["text/html"], "INNER") == 1)
      #expect(occurrences(data["application/x-lexical-editor"], "INNER") == 1)
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has the nested text once in a cell that spans columns"
    ))
  func cellThatSpansColumns() throws {
    let editor = try buildEditor([
      [CellSpec(text: "A", colSpan: 2, nested: "INNER")],
      [CellSpec(text: "C"), CellSpec(text: "D")],
    ])
    defer { editor.dispose() }
    #expect(try textBetween(editor, "A", "D") == "A\n\nINNER\nC\tD\n")
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has the nested text once in a cell that spans rows"
    ))
  func cellThatSpansRows() throws {
    let editor = try buildEditor([
      [CellSpec(text: "A", rowSpan: 2, nested: "INNER"), CellSpec(text: "B")],
      [CellSpec(text: "C")],
    ])
    defer { editor.dispose() }
    #expect(try textBetween(editor, "A", "C") == "A\n\nINNER\tB\nC\n")
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has the nested text once in a ragged table"
    ))
  func raggedTable() throws {
    let editor = try buildEditor([
      [CellSpec(text: "A", nested: "INNER"), CellSpec(text: "B")],
      [CellSpec(text: "C")],
    ])
    defer { editor.dispose() }
    #expect(try textBetween(editor, "A", "C") == "A\n\nINNER\nC\n")
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/NestedTableSelectionText.test.ts::the plain text of a table selection holding a nested table (#9755) > has no nested text when the selection leaves the nested cell out"
    ))
  func selectionLeavesTheNestedCellOut() throws {
    let editor = try buildEditor([
      [CellSpec(text: "A", nested: "INNER"), CellSpec(text: "B")],
      [CellSpec(text: "C"), CellSpec(text: "D")],
    ])
    defer { editor.dispose() }
    #expect(try textBetween(editor, "C", "D") == "C\tD\n")
  }
}
