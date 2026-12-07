import Lexical
import LexicalCodeCore
import LexicalExtension
import LexicalMarkdown
import LexicalTesting
import Testing

// Port of packages/lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts.

/// `importCode(markdown)`: the code block's children as `[type, text]`, and
/// its text content.
private func importCode(_ markdown: String) throws -> (children: [[String]], text: String) {
  let editor = try buildEditorFromExtensions(MarkdownTestExtension)
  try editor.update(discrete: true) { try convertFromMarkdownString(markdown, TRANSFORMERS) }
  return try editor.read {
    let code = try #require(try getRoot().getFirstChildOrThrow() as? CodeNode)
    return (
      try code.getChildren().map { [$0.getType(), try $0.getTextContent()] },
      try code.getTextContent()
    )
  }
}

private func roundTrip(_ markdown: String) throws -> String {
  let editor = try buildEditorFromExtensions(MarkdownTestExtension)
  try editor.update(discrete: true) { try convertFromMarkdownString(markdown, TRANSFORMERS) }
  return try editor.read { try convertToMarkdownString(TRANSFORMERS) }
}

@Suite struct CodeBlockLineBreaksTests {
  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > imports a line feed as a LineBreakNode, not as text"
    ))
  func importsLineFeedAsLineBreakNode() throws {
    let result = try importCode("```js\nconst a = 1;\n\nconst b = 2;\n```")
    #expect(
      result.children == [
        ["text", "const a = 1;"], ["linebreak", "\n"], ["linebreak", "\n"],
        ["text", "const b = 2;"],
      ])
    #expect(result.text == "const a = 1;\n\nconst b = 2;")
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > imports a tab as a TabNode"
    ))
  func importsTabAsTabNode() throws {
    let result = try importCode("```\nif (a) {\n\treturn;\n}\n```")
    #expect(
      result.children == [
        ["text", "if (a) {"], ["linebreak", "\n"], ["tab", "\t"], ["text", "return;"],
        ["linebreak", "\n"], ["text", "}"],
      ])
    #expect(result.text == "if (a) {\n\treturn;\n}")
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > imports an unclosed fence the same way"
    ))
  func importsUnclosedFence() throws {
    #expect(
      try importCode("```js\na\nb").children == [
        ["text", "a"], ["linebreak", "\n"], ["text", "b"],
      ])
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > keeps a single line as one TextNode"
    ))
  func keepsSingleLineAsOneTextNode() throws {
    #expect(try importCode("```js\ncode\n```").children == [["text", "code"]])
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > gives an empty block no children"
    ))
  func givesEmptyBlockNoChildren() throws {
    let result = try importCode("```js\n```")
    #expect(result.children.isEmpty)
    #expect(result.text == "")
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > exports the same Markdown as before"
    ))
  func exportsSameMarkdown() throws {
    for markdown in [
      "```js\nconst a = 1;\n\nconst b = 2;\n```",
      "```\nif (a) {\n\treturn;\n}\n```",
      "```js\n\ncode\n```",
    ] {
      #expect(try roundTrip(markdown) == markdown)
    }
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > imports a CRLF line ending as a LineBreakNode, dropping its \"\\r\"; the last line keeps its own, as before"
    ))
  func importsCRLFAsLineBreakNode() throws {
    // @lexical/markdown splits its input on a line feed only: each line but
    // the block's last joins the next with its carriage return, as one CRLF.
    #expect(
      try importCode("```js\r\na\r\nb\r\n```").children == [
        ["text", "a"], ["linebreak", "\n"], ["text", "b\r"],
      ])
  }
}
