import Lexical
import LexicalExtension
import LexicalTable
import Testing

// Port of packages/lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts.

// $deleteTableRowAtSelection trims the row span of a merged cell that reaches
// past the deleted rows. When that cell is already writable in the current
// update (for example, merged earlier in the same update), setRowSpan changes
// it in place, so the span must not be read again after it is trimmed.

struct DeleteRowMergedCase: CustomTestStringConvertible, Sendable {
  let name: String
  let rows: Int
  let columns: Int
  let merge: [[Int]]
  let deleteRows: [[Int]]
  let expected: [String]
  var testDescription: String { name }
}

private let cases = [
  DeleteRowMergedCase(
    name: "deleting the top row of a 2-row merged cell", rows: 2, columns: 2,
    merge: [[0, 1], [1, 1]], deleteRows: [[0, 0], [0, 0]], expected: ["A2 | B1 B2"]),
  DeleteRowMergedCase(
    name: "deleting the top row of a 2x2 merged cell", rows: 3, columns: 3,
    merge: [[0, 1], [0, 2], [1, 1], [1, 2]], deleteRows: [[0, 0], [0, 0]],
    expected: ["A2 | B1 C1 B2 C2 cs2", "A3 | B3 | C3"]),
  DeleteRowMergedCase(
    name: "deleting two middle rows of a 4-row merged cell", rows: 4, columns: 2,
    merge: [[0, 1], [1, 1], [2, 1], [3, 1]], deleteRows: [[1, 0], [2, 0]],
    expected: ["A1 | B1 B2 B3 B4 rs2", "A4"]),
]

private func cellAt(_ table: TableNode, _ row: Int, _ column: Int) throws -> TableCellNode {
  let rowNode = try #require(
    try table.getChildAtIndex(row) as? TableRowNode, "expected a TableRowNode")
  return try #require(
    try rowNode.getChildAtIndex(column) as? TableCellNode, "expected a TableCellNode")
}

private func table() throws -> TableNode {
  try #require(try getRoot().getFirstChild() as? TableNode, "expected a TableNode")
}

private func run(_ c: DeleteRowMergedCase, sameUpdate: Bool) throws -> [String] {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "delete-row-merged-cell-host", dependencies: [TableExtension],
      editorConfig: InitialEditorConfig(theme: ["tableScrollableWrapper": ""])))
  defer { editor.dispose() }
  try editor.update(discrete: true) {
    let table = try createTableNodeWithDimensions(c.rows, c.columns, false)
    try getRoot().clear().append(table)
    for row in 0..<c.rows {
      for column in 0..<c.columns {
        let paragraph = try #require(
          try cellAt(table, row, column).getFirstChild() as? ElementNode, "expected a paragraph")
        let letter = String(UnicodeScalar(UInt8(65 + column)))
        try paragraph.append(createTextNode("\(letter)\(row + 1)"))
      }
    }
  }
  let merge = {
    let table = try table()
    _ = try mergeCells(c.merge.map { try cellAt(table, $0[0], $0[1]) })
  }
  let delete = {
    let table = try table()
    let (anchor, focus) = (c.deleteRows[0], c.deleteRows[1])
    try setSelection(
      createTableSelectionFrom(
        table, cellAt(table, anchor[0], anchor[1]), cellAt(table, focus[0], focus[1])))
    try deleteTableRowAtSelection()
  }
  if sameUpdate {
    try editor.update(discrete: true) {
      try merge()
      try delete()
    }
  } else {
    try editor.update(discrete: true, merge)
    try editor.update(discrete: true, delete)
  }
  return try editor.read {
    try table().getChildren().map { row in
      try #require(row as? TableRowNode, "expected a TableRowNode").getChildren().map { node in
        let cell = try #require(node as? TableCellNode, "expected a TableCellNode")
        // `split(/\n+/).join(' ')`: a run of newlines is one separator.
        let text = try cell.getTextContent().replacing(/\n+/, with: " ")
        let (rowSpan, colSpan) = (try cell.getRowSpan(), try cell.getColSpan())
        return text + (rowSpan > 1 ? " rs\(rowSpan)" : "") + (colSpan > 1 ? " cs\(colSpan)" : "")
      }.joined(separator: " | ")
    }
  }
}

@Suite struct DeleteRowMergedCellSameUpdateTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting the top row of a 2-row merged …, in separate updates"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting the top row of a 2x2 merged ce…, in separate updates"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting two middle rows of a 4-row mer…, in separate updates"
    ),
    arguments: cases)
  func inSeparateUpdates(_ c: DeleteRowMergedCase) throws {
    #expect(try run(c, sameUpdate: false) == c.expected)
  }

  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting the top row of a 2-row merged …, in the same update as the merge"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting the top row of a 2x2 merged ce…, in the same update as the merge"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting two middle rows of a 4-row mer…, in the same update as the merge"
    ),
    arguments: cases)
  func inTheSameUpdateAsTheMerge(_ c: DeleteRowMergedCase) throws {
    #expect(try run(c, sameUpdate: true) == c.expected)
  }
}
