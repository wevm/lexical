import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalRichText
import LexicalTable
import Testing

// Port of packages/lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts.

private let FORMATS: [TextFormatType] = ["bold", "italic", "underline", "strikethrough"]

/// Pastes `cells` as one table row of text/html into an empty editor,
/// through the default rich-text clipboard handler, and lists each text node
/// with the formats it ends up with.
private func pasteRow(_ cells: String) throws -> [String] {
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "paste-cell-style-format",
      dependencies: [
        RichTextExtension,
        configExtension(TableExtension) { $0.hasHorizontalScroll = false },
      ],
      editorConfig: InitialEditorConfig(
        onError: { error, _ in throw error },
        initialEditorState: .update { _ in try getRoot().append(createParagraphNode()) })))
  defer { editor.dispose() }
  let data = DataTransfer()
  data.setData("text/html", "<table><tr>\(cells)</tr></table>")
  try editor.update(discrete: true) {
    try insertDataTransferForRichText(data, getRoot().selectEnd())
  }
  return try editor.read {
    try getRoot().getAllTextNodes().map { node in
      let formats = try FORMATS.filter { try node.hasFormat($0) }
      return "\(try node.getTextContent()):\(formats.joined(separator: ","))"
    }
  }
}

struct PastedCell: CustomTestStringConvertible, Sendable {
  let cells: String
  let expected: [String]
  var testDescription: String { cells }
}

@Suite struct PasteCellStyleFormatTests {
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style=\"font-weight: bold\">Total</td> keeps its format"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td><b>Total</b></td> keeps its format"
    ),
    arguments: [
      PastedCell(cells: #"<td style="font-weight: bold">Total</td>"#, expected: ["Total:bold"]),
      PastedCell(cells: "<td><b>Total</b></td>", expected: ["Total:bold"]),
    ])
  func keepsItsFormat(_ c: PastedCell) throws {
    #expect(try pasteRow(c.cells) == c.expected)
  }

  // A cell made bold, italic, underlined or struck through by its own style
  // adds that format to its text. Text that has the format already, from
  // markup inside the cell, keeps it rather than having it toggled off.
  @Test(
    .upstream(
      "lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style=\"font-weight: bold\"><b>Total</b></td> keeps the format its text already has"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style=\"font-weight: bold\"><strong>Total</strong></td> keeps the format its text already has"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style=\"font-weight:bold;\"><span style=\"font-weight:bold;font-style:italic;\">ab</span><span style=\"font-weight:bold;\">cd</span></td> keeps the format its text already has"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style=\"font-style: italic\"><em>x</em></td> keeps the format its text already has"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style=\"text-decoration: underline\"><u>x</u></td> keeps the format its text already has"
    ),
    .upstream(
      "lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style=\"text-decoration: line-through\"><s>x</s></td> keeps the format its text already has"
    ),
    arguments: [
      PastedCell(
        cells: #"<td style="font-weight: bold"><b>Total</b></td>"#, expected: ["Total:bold"]),
      PastedCell(
        cells: #"<td style="font-weight: bold"><strong>Total</strong></td>"#,
        expected: ["Total:bold"]),
      // Spreadsheet-style rich text: the cell's format on the <td> and each
      // run's full format on its own <span>.
      PastedCell(
        cells:
          #"<td style="font-weight:bold;"><span style="font-weight:bold;font-style:italic;">ab</span><span style="font-weight:bold;">cd</span></td>"#,
        expected: ["ab:bold,italic", "cd:bold"]),
      PastedCell(cells: #"<td style="font-style: italic"><em>x</em></td>"#, expected: ["x:italic"]),
      PastedCell(
        cells: #"<td style="text-decoration: underline"><u>x</u></td>"#, expected: ["x:underline"]
      ),
      PastedCell(
        cells: #"<td style="text-decoration: line-through"><s>x</s></td>"#,
        expected: ["x:strikethrough"]),
    ])
  func keepsTheFormatItsTextAlreadyHas(_ c: PastedCell) throws {
    #expect(try pasteRow(c.cells) == c.expected)
  }
}
