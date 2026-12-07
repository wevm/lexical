import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/RaggedTableSelectionTrailingRows.test.ts.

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
      name: "[ragged-table-selection-trailing-rows]",
      dependencies: [configExtension(TableExtension) { $0.hasNestedTables = true }],
      editorConfig: InitialEditorConfig(
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: "ragged-table-selection-trailing-rows",
        theme: ["tableScrollableWrapper": "table-scrollable-wrapper"],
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

private func paste(
  _ source: Editor, _ target: Editor, _ a: String, _ f: String, _ targetA: String,
  _ targetF: String? = nil, _ mime: String = "application/x-lexical-editor"
) throws {
  try select(source, a, f)
  let copied = try source.read { try getClipboardDataFromSelection(try getSelection()) }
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

@Suite struct RaggedTableSelectionTrailingRowsTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionTrailingRows.test.ts::a trailing hole beside a selected rowspan retains the pasted span (application/x-lexical-editor)"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionTrailingRows.test.ts::a trailing hole beside a selected rowspan retains the pasted span (text/html)"
    ),
    arguments: ["application/x-lexical-editor", "text/html"])
  func aTrailingHoleBesideASelectedRowspanRetainsThePastedSpan(_ mime: String) throws {
    let source = try build([[("OUT", 1, 1), ("A", 1, 2), ("B", 1, 1)], [("OUT2", 1, 1)]])
    defer { source.dispose() }
    let target = try build(cells([["X", "Y"], ["OLD", "KEEP"]]))
    defer { target.dispose() }
    try paste(source, target, "A", "B", "X", nil, mime)
    #expect(try target.read(texts) == [["A", "B"], ["KEEP"]])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/RaggedTableSelectionTrailingRows.test.ts::plain-text copy and paste keeps B in its source row"
    ))
  func plainTextCopyAndPasteKeepsBInItsSourceRow() throws {
    let source = try build(cells([["OUT0", "A"], ["OUT1"], ["OUT2", "B"]]))
    defer { source.dispose() }
    let target = try build(cells([["X"], ["KEEP"], ["Y"]]))
    defer { target.dispose() }
    try paste(source, target, "A", "B", "X", "Y", "text/plain")
    #expect(try target.read(texts)[2] == ["B"])
  }
}
