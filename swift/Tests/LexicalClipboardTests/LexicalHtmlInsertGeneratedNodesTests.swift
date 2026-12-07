import Lexical
import LexicalClipboard
import LexicalExtension
import LexicalHTML
import LexicalTesting
import Testing

// The tests of packages/lexical-html/src/__tests__/unit/LexicalHtml.test.ts
// that insert with @lexical/clipboard's $insertGeneratedNodes; the rest of
// that file is ported in LexicalHTMLTests, which does not depend on
// LexicalClipboard.

@Suite struct LexicalHtmlInsertGeneratedNodesTests {
  @Test(
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM: CSS class style inlining > HTML with <style> tags inlines styles by class"
    ))
  func inlinesStylesByClass() throws {
    let editor = try buildEditorFromExtensions([])
    defer { editor.dispose() }
    // Upstream builds this document with JSDOM, as jsdom's DOMParser has no
    // style sheets (jsdom#3179); the Swift DOMParser reads <style> itself.
    let dom = DOMParser().parseFromString(
      #"<html><head><style>.highlight { font-weight: bold; }</style></head><body><p><span class="highlight">Hello</span></p></body></html>"#
    )
    try editor.update(discrete: true) { () throws in
      let root = try getRoot()
      let nodes = try generateNodesFromDOM(editor, dom)
      try insertGeneratedNodes(editor, nodes, root.select(0))
      #expect(try root.getTextContent() == "Hello")
      let highlightSpan = try #require(
        dom.documentElement?.descendantElements().first { $0.classList.contains("highlight") },
        "span.highlight is in the dom")
      #expect(highlightSpan.style.getPropertyValue("font-weight") == "bold")
      let textNodes = try root.getAllTextNodes()
      try #require(textNodes.count == 1)
      #expect(try textNodes[0].hasFormat("bold"))
    }
  }

  @Test(
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM: CSS class style inlining > HTML without <style> tags works as before"
    ))
  func withoutStyleTags() throws {
    let editor = try createEditor(CreateEditorArgs(onError: { throw $0 }, headless: true))
    try editor.update(discrete: true) { () throws in
      let root = try getRoot()
      let dom = DOMParser().parseFromString("<p>Hello world</p>")
      let nodes = try generateNodesFromDOM(editor, dom)
      try insertGeneratedNodes(editor, nodes, root.select(0))
      let texts = try root.getAllTextNodes().map {
        "\(try $0.getTextContent()):\(try $0.hasFormat("bold"))"
      }
      #expect(texts == ["Hello world:false"])
    }
  }

  /// The editor upstream's tests make with `createHeadlessEditor()`, after
  /// importing `html` with `$generateNodesFromDOM` and `$insertGeneratedNodes`.
  private func importedEditor(_ html: String) throws -> Editor {
    let editor = try createEditor(CreateEditorArgs(onError: { throw $0 }, headless: true))
    let dom = DOMParser().parseFromString(html)
    try editor.update(discrete: true) { () throws in
      let nodes = try generateNodesFromDOM(editor, dom)
      try insertGeneratedNodes(editor, nodes, getRoot().select(0))
    }
    return editor
  }

  @Test(
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps the spaces around an inline <bdi>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps the spaces around an inline <bdo>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps the spaces around an inline <big>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps the spaces around an inline <data>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps the spaces around an inline <dfn>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps the spaces around an inline <font>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps the spaces around an inline <nobr>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps the spaces around an inline <small>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps the spaces around an inline <strike>"
    ),
    arguments: ["bdi", "bdo", "big", "data", "dfn", "font", "nobr", "small", "strike"])
  func keepsSpacesAroundInlineTag(tag: String) throws {
    let editor = try importedEditor("<p>is <\(tag)>old</\(tag)> now</p>")
    #expect(try editor.read { try getRoot().getTextContent() } == "is old now")
  }

  @Test(
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM breaks the line at an empty block between two inline <font>s, as between two <span>s"
    ))
  func emptyBlockBetweenInlineFonts() throws {
    func lines(_ html: String) throws -> String {
      try importedEditor(html).read { try getRoot().getTextContent() }
    }
    #expect(try lines("<div><span>a</span><div></div><span>b</span></div>") == "a\nb")
    #expect(try lines("<div><font>a</font><div></div><font>b</font></div>") == "a\nb")
  }

  // Word for the web writes each run as a styled <span> around another
  // <span> holding the text.
  @Test(
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps font-weight: bold from a <span> around another <span>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps font-style: italic from a <span> around another <span>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps text-decoration: underline from a <span> around another <span>"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM keeps text-decoration: line-through from a <span> around another <span>"
    ),
    arguments: [
      ("font-weight: bold", "bold"),
      ("font-style: italic", "italic"),
      ("text-decoration: underline", "underline"),
      ("text-decoration: line-through", "strikethrough"),
    ])
  func keepsFormatOfSpanAroundSpan(style: String, format: TextFormatType) throws {
    let editor = try importedEditor(
      #"<p>a <span style="\#(style)"><span class="run">b</span></span> c</p>"#)
    let texts = try editor.read {
      try getRoot().getAllTextNodes().map {
        "\(try $0.getTextContent()):\(try $0.hasFormat(format))"
      }
    }
    #expect(texts == ["a :false", "b:true", " c:false"])
  }

  @Test(
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM combines the formats of nested <span>s"
    ))
  func combinesFormatsOfNestedSpans() throws {
    let editor = try importedEditor(
      #"<p><span style="font-style: italic"><span style="font-weight: bold">b</span></span></p>"#
    )
    let formats = try editor.read { () throws -> [Bool] in
      let text = try #require(try getRoot().getAllTextNodes().first)
      return [try text.hasFormat("italic"), try text.hasFormat("bold")]
    }
    #expect(formats == [true, true])
  }

  // An inner element only adds formats, as it does across different tags,
  // and the formats of one span do not reach the span next to it.
  @Test(
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM with nested <span>s: an inner font-weight: normal keeps the outer bold"
    ),
    .upstream(
      "lexical-html/src/__tests__/unit/LexicalHtml.test.ts::HTML > $generateNodesFromDOM with nested <span>s: the next span does not take the bold"
    ),
    arguments: [
      (
        #"<span style="font-weight: bold"><span style="font-weight: normal">x</span></span>"#,
        ["x:true"]
      ),
      (
        #"<span style="font-weight: bold"><span>a</span></span><span><span>b</span></span>"#,
        ["a:true", "b:false"]
      ),
    ])
  func nestedSpans(html: String, expected: [String]) throws {
    let editor = try importedEditor("<p>\(html)</p>")
    let texts = try editor.read {
      try getRoot().getAllTextNodes().map {
        "\(try $0.getTextContent()):\(try $0.hasFormat("bold"))"
      }
    }
    #expect(texts == expected)
  }
}
