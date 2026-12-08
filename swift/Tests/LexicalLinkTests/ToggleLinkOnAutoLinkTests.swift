import Lexical
import LexicalExtension
import LexicalLink
import Testing

// Port of packages/lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts.
//
// toggleLink(url) inside an AutoLinkNode sets the autolink's URL in place
// and leaves it an AutoLinkNode, whose URL AutoLinkExtension re-derives from
// its text on the next transform of its text node: the URL the user set is
// lost (https://github.com/meta/lexical/issues/9821). It now makes the
// autolink a LinkNode with the same children.

nonisolated(unsafe) private let matcher = createLinkMatcherWithRegExp(
  try! Regex(#"t\d+z"#), { "https://al.test/\($0)" })

private func buildEditor(_ matchers: [LinkMatcher] = [matcher]) throws -> Editor {
  try buildEditorFromExtensions(
    defineExtension(
      name: "toggle-link-on-autolink-host",
      dependencies: [LinkExtension, configExtension(AutoLinkExtension) { $0.matchers = matchers }]))
}

private func link() throws -> LinkNode {
  let paragraph = try #require(try getRoot().getFirstChild() as? ElementNode)
  return try #require(try paragraph.getChildren().compactMap { $0 as? LinkNode }.first)
}

private func setUp(_ editor: Editor) throws {
  try editor.update(discrete: true) {
    try getRoot().clear().append(
      createParagraphNode().append(createTextNode("see t30z now")))
  }
}

@Suite struct ToggleLinkOnAutoLinkTests {
  @Test(
    .upstream(
      "lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > keeps the URL it set after an edit of the text"
    ))
  func keepsURLAfterEdit() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try setUp(editor)
    #expect(try editor.read { try link() is AutoLinkNode })
    try editor.update(discrete: true) {
      let text = try #require(try link().getFirstChild() as? TextNode)
      try text.select(0, 4)
      try toggleLink("https://u1.test")
    }
    #expect(try editor.read { try link().getURL() } == "https://u1.test")
    #expect(try editor.read { try link() is AutoLinkNode } == false)
    #expect(try editor.read { try link().getTextContent() } == "t30z")
    // The next transform of the link's text (an edit; a load).
    try editor.update(discrete: true) {
      try link().getFirstChildOrThrow().markDirty()
    }
    #expect(try editor.read { try link().getURL() } == "https://u1.test")
    // And AutoLink does not make an autolink of its text again.
    #expect(try editor.read { try link().getChildren().allSatisfy { $0 is TextNode } })
  }

  @Test(
    .upstream(
      "lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > keeps the target and title of the autolink unless it sets them"
    ))
  func keepsTargetAndTitle() throws {
    let withAttrs = createLinkMatcherWithRegExp(
      try Regex(#"t\d+z"#), { "https://al.test/\($0)" })
    let editor = try buildEditor([
      { text in
        guard var match = withAttrs(text) else { return nil }
        match.attributes = AutoLinkAttributes(target: "_blank", title: "Match")
        return match
      }
    ])
    defer { editor.dispose() }
    try setUp(editor)
    try editor.update(discrete: true) {
      let text = try #require(try link().getFirstChild() as? TextNode)
      try text.select(0, 4)
      try toggleLink("https://u1.test")
    }
    #expect(
      try editor.read { () -> [String?] in
        let link = try link()
        return [try link.getURL(), try link.getTarget(), try link.getTitle()]
      } == ["https://u1.test", "_blank", "Match"])
    try editor.update(discrete: true) {
      let text = try #require(try link().getFirstChild() as? TextNode)
      try text.select(0, 4)
      try toggleLink(
        "https://u2.test", LinkAttributes(target: .some(nil), title: .some("Mine")))
    }
    #expect(
      try editor.read { () -> [String?] in
        let link = try link()
        return [try link.getURL(), try link.getTarget(), try link.getTitle()]
      } == ["https://u2.test", nil, "Mine"])
  }

  @Test(
    .upstream(
      "lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > with the autolink itself selected, keeps what it holds selected"
    ))
  func nodeSelectionKeepsContentSelected() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try setUp(editor)
    try editor.update(discrete: true) {
      let selection = createNodeSelection()
      selection.add(try link().getKey())
      try setSelection(selection)
      try toggleLink("https://u1.test")
    }
    let (isAutoLink, url, selected) = try editor.read {
      let link = try link()
      return (link is AutoLinkNode, try link.getURL(), try getSelection()?.getTextContent())
    }
    #expect(!isAutoLink)
    #expect(url == "https://u1.test")
    #expect(selected == "t30z")
    // The link holds the text, not the autolink (a link around it).
    #expect(try editor.read { try link().getChildren().allSatisfy { $0 is TextNode } })
  }

  @Test(
    .upstream(
      "lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > with the autolink itself selected next to the same link, keeps its text selected"
    ))
  func nodeSelectionNextToSameLink() throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try getRoot().clear().append(
        createParagraphNode().append(
          // The attributes toggleLink gives, so the links merge.
          createLinkNode("https://u1.test", LinkAttributes(rel: "noreferrer")).append(
            createTextNode("see ")),
          createTextNode("t30z now")))
    }
    try editor.update(discrete: true) {
      let paragraph = try #require(try getRoot().getFirstChild() as? ElementNode)
      let auto = try #require(try paragraph.getChildren().first { $0 is AutoLinkNode })
      let selection = createNodeSelection()
      selection.add(auto.getKey())
      try setSelection(selection)
      try toggleLink("https://u1.test")
    }
    let (links, text, selected) = try editor.read {
      let paragraph = try #require(try getRoot().getFirstChild() as? ElementNode)
      return (
        try paragraph.getChildren().filter { $0 is LinkNode }.count,
        try paragraph.getTextContent(), try getSelection()?.getTextContent()
      )
    }
    #expect(links == 1)
    #expect(text == "see t30z now")
    #expect(selected == "t30z")
  }

  @Test(
    .upstream(
      "lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > with a selection from plain text into the autolink, makes it a link and keeps the URL"
    ))
  func rangeFromPlainText() throws {
    try rangeSelectionMakesLink(0, 6, ["link<https://u1.test>(see t30z)", #"" now""#])
  }

  @Test(
    .upstream(
      "lexical-link/src/__tests__/unit/ToggleLinkOnAutoLink.test.ts::$toggleLink inside an autolink > with a selection in part of the autolink, makes it a link and keeps the URL"
    ))
  func rangeInPartOfAutoLink() throws {
    try rangeSelectionMakesLink(
      5, 7, [#""see ""#, "link<https://u1.test>(t30z)", #"" now""#])
  }

  private func rangeSelectionMakesLink(_ from: Int, _ to: Int, _ expected: [String]) throws {
    let editor = try buildEditor()
    defer { editor.dispose() }
    try setUp(editor)
    try editor.update(discrete: true) {
      let paragraph = try #require(try getRoot().getFirstChild() as? ElementNode)
      let children = try paragraph.getChildren()
      let plain = try #require(children[0] as? TextNode)
      let auto = try #require(children[1] as? AutoLinkNode)
      let autoText = try #require(try auto.getFirstChild() as? TextNode)
      let selection = createRangeSelection()
      if from < 4 {
        try selection.anchor.set(plain.getKey(), from, .text)
      } else {
        try selection.anchor.set(autoText.getKey(), from - 4, .text)
      }
      try selection.focus.set(autoText.getKey(), to - 4, .text)
      try setSelection(selection)
      try toggleLink("https://u1.test")
    }
    // The next transform of the text (an edit; a load).
    try editor.update(discrete: true) {
      for node in try getRoot().getAllTextNodes() {
        try node.markDirty()
      }
    }
    let shape = try editor.read {
      let paragraph = try #require(try getRoot().getFirstChild() as? ElementNode)
      return try paragraph.getChildren().map { n -> String in
        if let link = n as? LinkNode {
          return
            "\(link is AutoLinkNode ? "auto" : "link")<\(try link.getURL())>(\(try link.getTextContent()))"
        }
        return "\"\(try n.getTextContent())\""
      }
    }
    #expect(shape == expected)
  }
}
