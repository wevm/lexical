import Lexical
import LexicalExtension
import LexicalMarkdown
import LexicalTesting
import Testing

// Port of packages/lexical-markdown/src/__tests__/unit/MarkdownEmptyParagraph.test.ts.

private func exportBlocks(_ blocks: @escaping () throws -> [LexicalNode]) throws -> String {
  let editor = try buildEditorFromExtensions(MarkdownTestExtension)
  try editor.update(discrete: true) { try getRoot().clear().append(contentsOf: blocks()) }
  return try editor.read { try convertToMarkdownString() }
}

private func importBlockCount(_ markdown: String) throws -> Int {
  let editor = try buildEditorFromExtensions(MarkdownTestExtension)
  try editor.update(discrete: true) { try convertFromMarkdownString(markdown) }
  return try editor.read { try getRoot().getChildrenSize() }
}

private func paragraph(_ texts: String...) throws -> ParagraphNode {
  try createParagraphNode().append(contentsOf: texts.map { try createTextNode($0) })
}

@Suite struct MarkdownEmptyParagraphTests {
  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownEmptyParagraph.test.ts::Markdown export of empty paragraphs > writes an empty paragraph between paragraphs as their blank line"
    ))
  func writesEmptyParagraphAsBlankLine() throws {
    #expect(
      try exportBlocks { [try paragraph("a"), try paragraph(), try paragraph("b")] }
        == exportBlocks { [try paragraph("a"), try paragraph("b")] })
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownEmptyParagraph.test.ts::Markdown export of empty paragraphs > keeps a paragraph of whitespace and formatted text apart"
    ))
  func keepsWhitespaceAndFormattedParagraphApart() throws {
    let markdown = try exportBlocks {
      [
        try paragraph("a"),
        try createParagraphNode().append(
          createTextNode(" "), try createTextNode("x").setFormat(IS_BOLD)),
        try paragraph("b"),
      ]
    }
    #expect(try importBlockCount(markdown) == 3)
  }
}
