import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalTable
import LexicalTesting
import Testing

// Port of packages/lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts.
//
// Plain text pasted into a table selection is spread over the cells as tab-
// and newline-separated values, starting at the selection's top-left cell
// (and growing the table when the text has more rows or columns). A
// selection can be made from any corner: one made right to left or upwards
// must start at the same cell as one made the other way.

/// A cell: `(text, colSpan, rowSpan)`.
private typealias Spec = [[(String, Int, Int)]]

private func cells(_ rows: [[String]]) -> Spec {
  rows.map { $0.map { ($0, 1, 1) } }
}

/// `build(rows)`: built as a remote update applies it (a ragged table stays
/// ragged).
private func build(_ rows: Spec) throws -> Editor {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[table-selection-plain-paste-start]", dependencies: [TableExtension],
      editorConfig: InitialEditorConfig(
        theme: ["tableScrollableWrapper": "table-scrollable-wrapper"],
        onError: { error, _ in throw error })))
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
  try #require(try getRoot().getChildren().first { $0 is TableNode } as? TableNode)
}

/// `$cellAt(row, column)`.
private func cellAt(_ row: Int, _ column: Int) throws -> TableCellNode {
  try #require(try computeTableMapSkipCellCheck(table(), nil, nil).tableMap[row][column]).cell
}

/// `$texts()`.
private func texts() throws -> [[String]] {
  try table().getChildren().compactMap { $0 as? TableRowNode }.map { row in
    try row.getChildren().map { try $0.getTextContent() }
  }
}

/// `pastePlain(editor, anchor, focus, text, mime)`.
private func pastePlain(
  _ editor: Editor, _ anchor: (Int, Int), _ focus: (Int, Int), _ text: String,
  _ mime: String = "text/plain"
) throws -> [[String]] {
  try editor.update(discrete: true) {
    let selection = try createTableSelectionFrom(
      table(), cellAt(anchor.0, anchor.1), cellAt(focus.0, focus.1))
    try setSelection(selection)
    let dataTransfer = DataTransfer()
    dataTransfer.setData(mime, text)
    try insertDataTransferForRichText(dataTransfer, selection, editor)
  }
  return try editor.read { try texts() }
}

private let GRID = cells([
  ["a", "b", "c", "d"],
  ["e", "f", "g", "h"],
  ["i", "j", "k", "l"],
])

private func pastedIntoGrid(
  _ anchor: (Int, Int), _ focus: (Int, Int), _ text: String, _ mime: String = "text/plain"
) throws -> [[String]] {
  let editor = try build(GRID)
  defer { editor.dispose() }
  return try pastePlain(editor, anchor, focus, text, mime)
}

/// A selection's anchor and focus, `[row, column]` each.
struct PlainPasteCorners: CustomTestStringConvertible, Sendable {
  let name: String
  let anchor: [Int]
  let focus: [Int]
  var testDescription: String { name }
}

@Suite struct TableSelectionPlainPasteStartTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a row selected left to right"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a row selected right to left"
    ),
    arguments: [
      PlainPasteCorners(name: "left to right", anchor: [0, 0], focus: [0, 2]),
      PlainPasteCorners(name: "right to left", anchor: [0, 2], focus: [0, 0]),
    ])
  func aRowSelected(_ c: PlainPasteCorners) throws {
    #expect(
      try pastedIntoGrid((c.anchor[0], c.anchor[1]), (c.focus[0], c.focus[1]), "X\tY\tZ") == [
        ["X", "Y", "Z", "d"],
        ["e", "f", "g", "h"],
        ["i", "j", "k", "l"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a column selected downwards"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a column selected upwards"
    ),
    arguments: [
      PlainPasteCorners(name: "downwards", anchor: [0, 1], focus: [2, 1]),
      PlainPasteCorners(name: "upwards", anchor: [2, 1], focus: [0, 1]),
    ])
  func aColumnSelected(_ c: PlainPasteCorners) throws {
    #expect(
      try pastedIntoGrid((c.anchor[0], c.anchor[1]), (c.focus[0], c.focus[1]), "X\nY\nZ") == [
        ["a", "X", "c", "d"],
        ["e", "Y", "g", "h"],
        ["i", "Z", "k", "l"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a block selected from the top left"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a block selected from the bottom right"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a block selected from the top right"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a block selected from the bottom left"
    ),
    arguments: [
      PlainPasteCorners(name: "from the top left", anchor: [0, 1], focus: [1, 2]),
      PlainPasteCorners(name: "from the bottom right", anchor: [1, 2], focus: [0, 1]),
      PlainPasteCorners(name: "from the top right", anchor: [0, 2], focus: [1, 1]),
      PlainPasteCorners(name: "from the bottom left", anchor: [1, 1], focus: [0, 2]),
    ])
  func aBlockSelected(_ c: PlainPasteCorners) throws {
    #expect(
      try pastedIntoGrid((c.anchor[0], c.anchor[1]), (c.focus[0], c.focus[1]), "W\tX\nY\tZ") == [
        ["a", "W", "X", "d"],
        ["e", "Y", "Z", "h"],
        ["i", "j", "k", "l"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a selection made right to left that starts on a merged cell"
    ))
  func rightToLeftFromAMergedCell() throws {
    // t2 spans two columns; the selection runs from t2 back to t0.
    let editor = try build([
      [("t0", 1, 1), ("t1", 1, 1), ("t2", 2, 1), ("t3", 1, 1)],
      [("t4", 1, 1), ("t5", 1, 1), ("t6", 1, 1), ("t7", 1, 1), ("t8", 1, 1)],
    ])
    defer { editor.dispose() }
    #expect(
      try pastePlain(editor, (0, 2), (0, 0), "X\tY\tZ") == [
        ["X", "Y", "Z", "", "t3"],
        ["t4", "t5", "t6", "t7", "t8"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a selection made upwards in a ragged table"
    ))
  func upwardsInARaggedTable() throws {
    let editor = try build(cells([["a", "b", "c"], ["d"], ["g", "h", "i", "j"]]))
    defer { editor.dispose() }
    #expect(
      try pastePlain(editor, (2, 1), (0, 0), "P\tQ\nR\tS\nT\tU") == [
        ["P", "Q", "c", ""],
        ["R", "S", "", ""],
        ["T", "U", "i", "j"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a selection whose rectangle a row span stretches upwards starts at its top-left"
    ))
  func rowSpanStretchesUpwards() throws {
    // SPAN starts in row 0 and covers (1, 2), so a selection from (1, 0) to
    // (2, 2) holds rows 0 to 2.
    let editor = try build([
      [("a", 1, 1), ("b", 1, 1), ("SPAN", 1, 2)],
      [("d", 1, 1), ("e", 1, 1)],
      [("g", 1, 1), ("h", 1, 1), ("i", 1, 1)],
    ])
    defer { editor.dispose() }
    #expect(
      try pastePlain(editor, (1, 0), (2, 2), "P\tQ\nR\tS") == [
        ["P", "Q", "SPAN"],
        ["R", "S"],
        ["g", "h", "i"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a grid larger than a selection made upwards is pasted whole"
    ))
  func largerGridPastedWhole() throws {
    // Plain text that reaches past the selection is still pasted whole from
    // its top-left, as for a selection made from its top-left.
    #expect(
      try pastedIntoGrid((1, 1), (0, 0), "A\tB\tC\nD\tE\tF\nG\tH\tI") == [
        ["A", "B", "C", "d"],
        ["D", "E", "F", "h"],
        ["G", "H", "I", "l"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > the caret lands at the start of the pasted grid after a paste from the bottom right"
    ))
  func caretLandsAtTheStart() throws {
    let editor = try build(GRID)
    defer { editor.dispose() }
    _ = try pastePlain(editor, (1, 2), (0, 1), "W\tX\nY\tZ")
    try editor.read {
      let selection = try #require(
        try getSelection() as? RangeSelection, "Expected a range selection")
      #expect(selection.isCollapsed())
      #expect(selection.anchor.offset == 0)
      let cell = try findMatchingParent(try selection.anchor.getNode()) { $0 is TableCellNode }
      #expect(try cell?.getKey() == cellAt(0, 1).getKey())
      #expect(try cellAt(0, 1).getTextContent() == "W")
    }
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a single value goes to the cell the selection was started from"
    ))
  func singleValueGoesToTheAnchorCell() throws {
    #expect(
      try pastedIntoGrid((1, 2), (0, 1), "X") == [
        ["a", "b", "c", "d"],
        ["e", "f", "X", "h"],
        ["i", "j", "k", "l"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > pasted HTML without a table is placed as plain text is"
    ))
  func htmlWithoutATable() throws {
    // A single formatted word goes to the cell the selection started from;
    // several paragraphs are laid over the selection from its top-left.
    #expect(
      try pastedIntoGrid((0, 2), (0, 0), "<p><b>X</b></p>", "text/html") == [
        ["a", "b", "X", "d"],
        ["e", "f", "g", "h"],
        ["i", "j", "k", "l"],
      ])
    #expect(
      try pastedIntoGrid((2, 1), (0, 1), "<p>X</p><p>Y</p><p>Z</p>", "text/html") == [
        ["a", "X", "c", "d"],
        ["e", "Y", "g", "h"],
        ["i", "Z", "k", "l"],
      ])
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a single selected cell still starts the grid there"
    ))
  func singleSelectedCell() throws {
    #expect(
      try pastedIntoGrid((1, 2), (1, 2), "X\tY\nZ\tW") == [
        ["a", "b", "c", "d"],
        ["e", "f", "X", "Y"],
        ["i", "j", "Z", "W"],
      ])
  }
}
