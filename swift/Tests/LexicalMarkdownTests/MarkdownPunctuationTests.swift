import Lexical
import LexicalExtension
import LexicalLink
import LexicalMarkdown
import LexicalRichText
import LexicalTesting
import Testing

// Port of packages/lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts.
// Each upstream test also reads the Markdown back with @lexical/mdast,
// which this port does not have; those assertions are left out, and every
// assertion on @lexical/markdown is kept.

private let bold = IS_BOLD
private let italic = IS_ITALIC
private let strikethrough = IS_STRIKETHROUGH

/// A text node's text and format.
private struct Run: Equatable, CustomStringConvertible {
  let text: String
  let format: Int
  init(_ text: String, _ format: Int) {
    self.text = text
    self.format = format
  }
  var description: String {
    "[\(text.unicodeScalars.map { $0.escaped(asASCII: true) }.joined()), \(format)]"
  }
}

private func runs(_ pairs: [(String, Int)]) -> [Run] { pairs.map { Run($0.0, $0.1) } }

private func currentRuns() throws -> [Run] {
  try getRoot().getAllTextNodes().map { Run(try $0.getTextContent(), try $0.getFormat()) }
}

private func createPunctuationEditor() throws -> Editor {
  try buildEditorFromExtensions(MarkdownTestExtension)
}

private func importRuns(_ markdown: String, _ punctuation: PunctuationMode? = nil) throws -> [Run] {
  let editor = try createPunctuationEditor()
  try editor.update(discrete: true) {
    try convertFromMarkdownString(
      markdown, TRANSFORMERS, nil, MarkdownImportOptions(punctuation: punctuation))
  }
  return try editor.read(.latest, currentRuns)
}

private func exportRuns(_ runs: [Run], _ punctuation: PunctuationMode? = nil) throws -> String {
  let editor = try createPunctuationEditor()
  try editor.update(discrete: true) {
    try getRoot().clear().append(
      createParagraphNode().append(
        contentsOf: runs.map { try createTextNode($0.text).setFormat($0.format) }))
  }
  return try editor.read(.latest) {
    try convertToMarkdownString(TRANSFORMERS, nil, MarkdownExportOptions(punctuation: punctuation))
  }
}

/// `match[i].replace(/\\(.)/g, '$1')`.
nonisolated(unsafe) private let ESCAPE = JSRegExp(#"\\(.)"#, "g")

/// A text match transformer whose node is a text node of `text(match)`, in
/// place of the match (or of a link of it to `url(match)`, when given).
private func replacingTransformer(
  _ importRegExp: String, _ text: @escaping (JSRegExpMatch) -> String,
  url: ((JSRegExpMatch) -> String)? = nil,
  getEndIndex: ((TextNode, JSRegExpMatch) throws -> Int?)? = nil
) -> TextMatchTransformer {
  TextMatchTransformer(
    dependencies: url == nil ? [] : [LinkNode.self], importRegExp: JSRegExp(importRegExp),
    regExp: JSRegExp(importRegExp + "$"),
    replace: { textNode, match in
      let node = try createTextNode(text(match))
      if let url {
        try textNode.replace(createLinkNode(url(match)).append(node))
      } else {
        try textNode.replace(node)
      }
      return node
    }, getEndIndex: getEndIndex)
}

@Suite struct MarkdownPunctuationTests {
  // markdown, read CJK-friendly, read strictly.
  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"**你好。**世界\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"中文**「强调」**\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"~~你好。~~세계\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"葛󠄀**(a)**\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"x **(b)**󠄀\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"a“︀**(b)**\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"**y“︁**b\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"**y“︀**b\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"𠀀︎**(y**\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"︎**y**\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"x ~~Done ✔︎~~ y\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"~~a.︀~~\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"x [*a](u)︎_b_*\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"x [*a](u)︎*_*「︎\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"*︎__a__*\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"[︎__a__](https://x.com)\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"b[︎__a__](https://x.com)\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"__「a」__世\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"a**“b”**c\""
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > imports \"x **(b)**ᄀ\""
    ),
    arguments: [
      ("**你好。**世界", [("你好。", bold), ("世界", 0)], [("**你好。**世界", 0)]),
      ("中文**「强调」**", [("中文", 0), ("「强调」", bold)], [("中文**「强调」**", 0)]),
      ("~~你好。~~세계", [("你好。", strikethrough), ("세계", 0)], [("~~你好。~~세계", 0)]),
      // An ideographic variation selector before a marker counts as CJK.
      (
        "葛\u{E0100}**(a)**", [("葛\u{E0100}", 0), ("(a)", bold)],
        [("葛\u{E0100}**(a)**", 0)]
      ),
      // After a marker, it does not.
      ("x **(b)**\u{E0100}", [("x **(b)**\u{E0100}", 0)], [("x **(b)**\u{E0100}", 0)]),
      // Before a marker, a variation selector reads as what it varies.
      ("a“\u{FE00}**(b)**", [("a“\u{FE00}", 0), ("(b)", bold)], [("a“\u{FE00}**(b)**", 0)]),
      // U+FE01 asks a quotation mark to show full width, as CJK punctuation;
      // another selector leaves it punctuation that is not CJK.
      ("**y“\u{FE01}**b", [("y“\u{FE01}", bold), ("b", 0)], [("y“\u{FE01}", bold), ("b", 0)]),
      ("**y“\u{FE00}**b", [("**y“\u{FE00}**b", 0)], [("y“\u{FE00}", bold), ("b", 0)]),
      // A selector after a character outside the Basic Multilingual Plane
      // varies all of it.
      (
        "\u{20000}\u{FE0E}**(y**", [("\u{20000}\u{FE0E}", 0), ("(y", bold)],
        [("\u{20000}\u{FE0E}**(y**", 0)]
      ),
      // A selector that starts the line varies nothing.
      ("\u{FE0E}**y**", [("\u{FE0E}", 0), ("y", bold)], [("\u{FE0E}", 0), ("y", bold)]),
      // `_` still opens and closes inside a word only beside punctuation, and
      // text that is not CJK reads as CommonMark reads it.
      // A variation selector before a closing marker reads as the character
      // it varies; strict readers read a letter, so the run closes for both.
      (
        "x ~~Done \u{2714}\u{FE0E}~~ y",
        [("x ", 0), ("Done \u{2714}\u{FE0E}", strikethrough), (" y", 0)],
        [("x ", 0), ("Done \u{2714}\u{FE0E}", strikethrough), (" y", 0)]
      ),
      ("~~a.\u{FE00}~~", [("a.\u{FE00}", strikethrough)], [("a.\u{FE00}", strikethrough)]),
      // A selector right after a link varies its `)`, also where a marker in
      // the link text pairs with one after it.
      (
        "x [*a](u)\u{FE0E}_b_*",
        [("x ", 0), ("*a", 0), ("\u{FE0E}", 0), ("b", italic), ("*", 0)],
        [("x ", 0), ("*a", 0), ("\u{FE0E}_b_*", 0)]
      ),
      (
        "x [*a](u)\u{FE0E}*_*「\u{FE0E}",
        [("x ", 0), ("*a", 0), ("\u{FE0E}", 0), ("_", italic), ("「\u{FE0E}", 0)],
        [("x ", 0), ("*a", 0), ("\u{FE0E}*_*「\u{FE0E}", 0)]
      ),
      // A selector that starts formatted or link text varies the syntax
      // before it.
      (
        "*\u{FE0E}__a__*", [("\u{FE0E}", italic), ("a", italic | bold)],
        [("\u{FE0E}__a__", italic)]
      ),
      (
        "[\u{FE0E}__a__](https://x.com)", [("\u{FE0E}", 0), ("a", bold)],
        [("\u{FE0E}__a__", 0)]
      ),
      (
        "b[\u{FE0E}__a__](https://x.com)", [("b", 0), ("\u{FE0E}", 0), ("a", bold)],
        [("b", 0), ("\u{FE0E}__a__", 0)]
      ),
      ("__「a」__世", [("__「a」__世", 0)], [("__「a」__世", 0)]),
      ("a**“b”**c", [("a**“b”**c", 0)], [("a**“b”**c", 0)]),
      // U+1100, the first Hangul jamo, is CJK.
      (
        "x **(b)**\u{1100}", [("x ", 0), ("(b)", bold), ("\u{1100}", 0)],
        [("x **(b)**\u{1100}", 0)]
      ),
    ] as [(String, [(String, Int)], [(String, Int)])])
  func imports(
    _ markdown: String, _ cjkFriendly: [(String, Int)], _ strict: [(String, Int)]
  ) throws {
    #expect(try importRuns(markdown) == runs(cjkFriendly))
    #expect(try importRuns(markdown, .cjkFriendly) == runs(cjkFriendly))
    #expect(try importRuns(markdown, .strictCommonMark) == runs(strict))
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > takes the import options in $generateNodesFromMarkdownString"
    ))
  func takesImportOptionsInGenerateNodes() throws {
    let editor = try createPunctuationEditor()
    func formats(_ punctuation: PunctuationMode) throws -> [Int] {
      var result: [Int] = []
      try editor.update(discrete: true) {
        let nodes = try generateNodesFromMarkdownString(
          "**你好。**世界", TRANSFORMERS, MarkdownImportOptions(punctuation: punctuation))
        let paragraph = try #require(nodes.first as? ParagraphNode)
        result = try paragraph.getAllTextNodes().map { try $0.getFormat() }
      }
      return result
    }
    #expect(try formats(.cjkFriendly) == [bold, 0])
    #expect(try formats(.strictCommonMark) == [0])
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > takes the export options in $convertSelectionToMarkdownString"
    ))
  func takesExportOptionsInSelectionExport() throws {
    let editor = try createPunctuationEditor()
    try editor.update(discrete: true) {
      try getRoot().clear().append(
        createParagraphNode().append(
          createTextNode("你好。").setFormat(bold), createTextNode("世界")))
      _ = try selectAll()
    }
    func exportSelection(_ punctuation: PunctuationMode) throws -> String {
      try editor.read(.latest) {
        try convertSelectionToMarkdownString(
          TRANSFORMERS, getSelection(), MarkdownExportOptions(punctuation: punctuation))
      }
    }
    #expect(try exportSelection(.cjkFriendly) == "**你好。**世界")
    #expect(try exportSelection(.strictCommonMark) == "**你好。**&#19990;界")
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > converts nested content in the mode of the outer conversion"
    ))
  func convertsNestedContentInOuterMode() throws {
    // A transformer that converts its content as one written before the
    // options object would, with the positional flag.
    let NESTED = MultilineElementTransformer(
      dependencies: [QuoteNode.self],
      export: { node, _, _ in
        guard let quote = node as? QuoteNode else { return nil }
        return ":::\n\(try convertToMarkdownString(TRANSFORMERS, quote, false))\n:::"
      },
      regExpStart: JSRegExp("^:::$"),
      regExpEnd: MultilineRegExpEnd(regExp: JSRegExp("^:::$")),
      replace: { rootNode, _, _, _, lines, _ in
        let quote = try createQuoteNode()
        try quote.append(
          contentsOf: generateNodesFromMarkdownString(
            (lines ?? []).joined(separator: "\n"), TRANSFORMERS, false))
        try rootNode.append(quote)
        return nil
      })
    let transformers: [any Transformer] = [NESTED] + TRANSFORMERS
    let editor = try createPunctuationEditor()
    func importNested(_ punctuation: PunctuationMode) throws -> [Run] {
      try editor.update(discrete: true) {
        try convertFromMarkdownString(
          ":::\n**你好。**世界\n:::", transformers, nil,
          MarkdownImportOptions(punctuation: punctuation))
      }
      return try editor.read(.latest, currentRuns)
    }
    #expect(try importNested(.cjkFriendly) == runs([("你好。", bold), ("世界", 0)]))
    #expect(try importNested(.strictCommonMark) == runs([("**你好。**世界", 0)]))
    try editor.update(discrete: true) {
      try getRoot().clear().append(
        createQuoteNode().append(
          createParagraphNode().append(
            createTextNode("你好。").setFormat(bold), createTextNode("世界"))))
    }
    func exportNested(_ punctuation: PunctuationMode) throws -> String {
      try editor.read(.latest) {
        try convertToMarkdownString(
          transformers, nil, MarkdownExportOptions(punctuation: punctuation))
      }
    }
    #expect(try exportNested(.cjkFriendly) == ":::\n**你好。**世界\n:::")
    #expect(try exportNested(.strictCommonMark) == ":::\n**你好。**&#19990;界\n:::")
  }

  // runs, export for strict readers, export for CJK-friendly readers.
  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"你好。\",1],[\"世界\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"中文\",0],[\"「强调」\",1]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"你好。\",4],[\"세계\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"a\",0],[\"“b”\",1]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"x\",0],[\"︎\",2],[\"b\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"©︎\",1],[\"2024\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"︀\",1],[\"b?계\",2]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"。\",5],[\"0︎\",1],[\"︀x\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"。\",4],[\"a︎b︎\",0],[\"“y”\",1]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"p\\u000b\",0],[\".\",1],[\"\\u000bq\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"x \",0],[\"Done ✔︎\",4],[\"next\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"a<︎\",4],[\"@x.co>\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"a<︎\",1],[\"@x.co>\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"a&︎\",4],[\"#65;\",0]]"
    ),
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports [[\"x😀\",0],[\"。y\",1],[\"z\",0]]"
    ),
    arguments: [
      ([("你好。", bold), ("世界", 0)], "**你好。**&#19990;界", "**你好。**世界"),
      ([("中文", 0), ("「强调」", bold)], "中&#25991;**「强调」**", "中文**「强调」**"),
      ([("你好。", strikethrough), ("세계", 0)], "~~你好。~~&#49464;계", "~~你好。~~세계"),
      ([("a", 0), ("“b”", bold)], "&#97;**“b”**", "&#97;**“b”**"),
      // A variation selector that starts a piece varies what the piece
      // before it ends with, here a marker.
      ([("x", 0), ("\u{FE0E}", italic), ("b", 0)], "x*\u{FE0E}*&#98;", "x*\u{FE0E}*&#98;"),
      (
        [("\u{00A9}\u{FE0E}", bold), ("2024", 0)], "**\u{00A9}\u{FE0E}**&#50;024",
        "**\u{00A9}\u{FE0E}**&#50;024"
      ),
      ([("\u{FE00}", bold), ("b?계", italic)], "**&#65024;***&#98;?계*", "**\u{FE00}***&#98;?계*"),
      // A selector after a character written as a reference varies its `;`.
      (
        [("\u{3002}", bold | strikethrough), ("0\u{FE0E}", bold), ("\u{FE00}x", 0)],
        "**~~\u{3002}~~&#48;\u{FE0E}**&#65024;x", "**~~\u{3002}~~0\u{FE0E}**\u{FE00}x"
      ),
      (
        [("\u{3002}", strikethrough), ("a\u{FE0E}b\u{FE0E}", 0), ("“y”", bold)],
        "~~\u{3002}~~&#97;\u{FE0E}b&#65038;**“y”**", "~~\u{3002}~~a\u{FE0E}b&#65038;**“y”**"
      ),
      // Every common reader takes a vertical tab as whitespace (#9747).
      (
        [("p\u{0B}", 0), (".", bold), ("\u{0B}q", 0)], "p\u{0B}**.**\u{0B}q", "p\u{0B}**.**\u{0B}q"
      ),
      // A selector before a closing `~~` goes out as a reference, which
      // micromark-extension-cjk-friendly-gfm-strikethrough reads as other
      // readers do.
      (
        [("x ", 0), ("Done \u{2714}\u{FE0E}", strikethrough), ("next", 0)],
        "x ~~Done \u{2714}&#65038;~~&#110;ext", "x ~~Done \u{2714}&#65038;~~&#110;ext"
      ),
      // A literal `<` or `&` before a selector stays: the selector continues
      // no autolink's address and no character reference, and nor does the
      // reference written for it, whose `;` no address holds before its `@`
      // and whose `&` no character reference continues with.
      (
        [("a<\u{FE0E}", strikethrough), ("@x.co>", 0)], "~~a<&#65038;~~@x.co>",
        "~~a<&#65038;~~@x.co>"
      ),
      ([("a<\u{FE0E}", bold), ("@x.co>", 0)], "**a<\u{FE0E}**@x.co>", "**a<\u{FE0E}**@x.co>"),
      ([("a&\u{FE0E}", strikethrough), ("#65;", 0)], "~~a&&#65038;~~#65;", "~~a&&#65038;~~#65;"),
      // micromark without the CJK-friendly extension reads a character
      // outside the Basic Multilingual Plane as two letters.
      ([("x\u{1F600}", 0), ("。y", bold), ("z", 0)], "x&#128512;**。y**z", "x\u{1F600}**。y**z"),
    ] as [([(String, Int)], String, String)])
  func exports(_ pieces: [(String, Int)], _ strict: String, _ cjkFriendly: String) throws {
    let expected = runs(pieces)
    #expect(try exportRuns(expected) == strict)
    #expect(try exportRuns(expected, .strictCommonMark) == strict)
    #expect(try exportRuns(expected, .cjkFriendly) == cjkFriendly)
    for punctuation in PunctuationMode.allCases {
      #expect(try importRuns(strict, punctuation) == expected)
    }
    #expect(try importRuns(cjkFriendly) == expected)
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > reads U+0000 as the U+FFFD that readers replace it with"
    ))
  func readsNulAsReplacementCharacter() throws {
    let expected = runs([("a\u{0}", bold), ("b", 0)])
    for punctuation in PunctuationMode.allCases {
      let markdown = try exportRuns(expected, punctuation)
      #expect(markdown == "**a\u{0}**&#98;")
      #expect(try importRuns(markdown, punctuation) == expected)
    }
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > writes a selector after U+0000 for both CJK-friendly readings"
    ))
  func writesSelectorAfterNulForBothReadings() throws {
    // micromark-extension-cjk-friendly reads the selector as itself,
    // markdown-it-cjk-friendly as the U+FFFD.
    let cases: [([(String, Int)], String)] = [
      ([("a\u{0}\u{FE0E}", 0), ("“x”", bold), (" b", 0)], "a\u{0}&#65038;**“x”** b"),
      ([("x\u{0}\u{FE0E}", bold), ("b", 0)], "**x\u{0}\u{FE0E}**&#98;"),
    ]
    for (pieces, expected) in cases {
      for punctuation in PunctuationMode.allCases {
        let markdown = try exportRuns(runs(pieces), punctuation)
        #expect(markdown == expected)
        #expect(try importRuns(markdown, punctuation) == runs(pieces))
      }
    }
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > writes U+0000 and a selector before CJK punctuation as typed"
    ))
  func writesNulAndSelectorBeforeCjkPunctuationAsTyped() throws {
    let expected = runs([("x\u{0}\u{FE0E}", 0), ("。y", bold)])
    let markdown = try exportRuns(expected, .cjkFriendly)
    // Both CJK-friendly readings open the run after the selector, so the
    // selector is written as typed rather than as a reference.
    #expect(markdown == "x\u{0}\u{FE0E}**。y**")
    #expect(try importRuns(markdown) == expected)
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > varies the syntax before link text read with its escapes out"
    ))
  func variesSyntaxBeforeUnescapedLinkText() throws {
    // A link whose text has its escapes taken out, which the URL holds too.
    let UNESCAPED_LINK = replacingTransformer(
      #"\[((?:\\.|[^\]\\])*)\]\(([^)]*)\)"#, { ($0[1] ?? "").jsReplace(ESCAPE, template: "$1") },
      url: { $0[2] ?? "" })
    let editor = try createPunctuationEditor()
    try editor.update(discrete: true) {
      try convertFromMarkdownString(
        "[\u{FE0E}\\_x_](u\u{FE0E}_x_)", [UNESCAPED_LINK] + TRANSFORMERS, nil,
        MarkdownImportOptions(punctuation: .cjkFriendly))
    }
    // The selector varies the `[`, not the `u` before the copy in the URL.
    #expect(try editor.read(.latest, currentRuns) == runs([("\u{FE0E}", 0), ("x", italic)]))
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > varies the character before content wherever it stands in the match"
    ))
  func variesCharacterBeforeContentWherever() throws {
    // Syntax with a letter before the content, content that starts the
    // match, and content after a selector in the syntax.
    let KEYWORD = replacingTransformer(#"\{@k ([^}]*)\}"#, { $0[1] ?? "" })
    let BANGS = replacingTransformer(#"(\ufe0e[^!]*)!!"#, { $0[1] ?? "" })
    // A link whose text has its escapes taken out, found by its opening
    // alone, which getEndIndex ends.
    let OPENED_LINK = replacingTransformer(
      #"\{\{([^|}]*)\|"#, { ($0[1] ?? "").jsReplace(ESCAPE, template: "$1") }, url: { _ in "u" },
      getEndIndex: { _, match in
        let end = match.input.jsIndexOf("}}", match.index)
        return end == -1 ? nil : end + 2
      })
    OPENED_LINK.regExp = JSRegExp(#"\{\{([^|}]*)\|[^}]*\}\}$"#)
    // A regular expression of flags that no copy with the `d` flag can be
    // made of, as in a browser without that flag. Every match here has its
    // group indices, so this is the same as any other.
    let QUESTIONS = replacingTransformer(#"(\ufe0e[^?]*)\?\?"#, { $0[1] ?? "" })
    // Content that no group holds, and the same after a copy of it.
    let PIPED = replacingTransformer(
      #"\ufe0e\*\*“x”\*\*\|\ufe0e\*\*“x”\*\*"#,
      { match in
        let text = match.text
        return text.jsSlice(text.jsIndexOf("|") + 1)
      })
    let SLICED_KEYWORD = replacingTransformer(
      #"\{@s [^}]*\}"#, { $0.text.jsSlice(4, $0.text.jsLength - 1) })
    // Content after a selector in the syntax.
    let WIKI_LINK = replacingTransformer(#"\[\[([^|\]]*)\|([^\]]*)\]\]"#, { $0[2] ?? "" })
    // The same, with group indices: the importer moves them with the match
    // it keeps for what is left of the text after an earlier match.
    let WIKI_LINK_WITH_INDICES = replacingTransformer(
      #"\(\(([^|)]*)\|([^)]*)\)\)"#, { $0[2] ?? "" })
    let editor = try createPunctuationEditor()
    func importText(_ markdown: String) throws -> [Run] {
      try editor.update(discrete: true) {
        try convertFromMarkdownString(
          markdown,
          [
            KEYWORD, BANGS, WIKI_LINK, WIKI_LINK_WITH_INDICES, SLICED_KEYWORD, PIPED, QUESTIONS,
            OPENED_LINK,
          ] + TRANSFORMERS, nil, MarkdownImportOptions(punctuation: .cjkFriendly))
      }
      return try editor.read(.latest, currentRuns)
    }
    // The selector varies the space, not the `{`, so `**` stays literal.
    #expect(try importText("{@k \u{FE0E}**“x”**}") == runs([("\u{FE0E}**“x”**", 0)]))
    // The selector varies the `中` before the match, so `**` opens.
    #expect(
      try importText("中\u{FE0E}**“x”**!! b")
        == runs([("中\u{FE0E}", 0), ("“x”", bold), (" b", 0)]))
    // The selector varies the `|`, not the `u` before the selector in the
    // target, so `**` opens.
    #expect(
      try importText("[[u\u{FE0E}y|\u{FE0E}**“x”**]]") == runs([("\u{FE0E}", 0), ("“x”", bold)]))
    // Nor the `a` before a copy of the text in the target.
    #expect(
      try importText("[[a\u{FE0E}**“x”**|\u{FE0E}**“x”**]]")
        == runs([("\u{FE0E}", 0), ("“x”", bold)]))
    #expect(try importText("{@s \u{FE0E}**“x”**}") == runs([("\u{FE0E}**“x”**", 0)]))
    // Found at the match's start, after the `中`.
    #expect(try importText("中\u{FE0E}**“x”**??") == runs([("中\u{FE0E}", 0), ("“x”", bold)]))
    // The copy after the match's start, before which is the `|`.
    #expect(
      try importText("a\u{FE0E}**“x”**|\u{FE0E}**“x”**")
        == runs([("a\u{FE0E}", 0), ("“x”", bold)]))
    // The `{`, not the `u` before a copy of the text after the `|`.
    #expect(
      try importText("{{\u{FE0E}\\_x_|u\u{FE0E}_x_}}") == runs([("\u{FE0E}", 0), ("x", italic)]))
    #expect(
      try importText("a *b* ((u\u{FE0E}y|\u{FE0E}**“x”**))")
        == runs([("a ", 0), ("b", italic), (" \u{FE0E}", 0), ("“x”", bold)]))
    // Content that starts the text of a link: the selector varies the `[`.
    #expect(
      try importText("[\u{FE0E}**“x”**!!](u)") == runs([("\u{FE0E}", 0), ("“x”", bold)]))
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > reads null and an options object with the merge flag as before"
    ))
  func readsFlagAndOptionsWithMergeFlagAsBefore() throws {
    // Swift has no `null`: the flag `false` stands for it, as JavaScript
    // reads `null` as the `shouldPreserveNewLines` flag.
    let editor = try createPunctuationEditor()
    func importText(
      _ options: MarkdownImportOptions?, _ shouldMergeAdjacentLines: Bool
    ) throws
      -> String
    {
      try editor.update(discrete: true) {
        if let options {
          try convertFromMarkdownString(
            "a\nb", TRANSFORMERS, nil, options, shouldMergeAdjacentLines)
        } else {
          try convertFromMarkdownString("a\nb", TRANSFORMERS, nil, false, shouldMergeAdjacentLines)
        }
      }
      return try editor.read(.latest) { try getRoot().getTextContent() }
    }
    #expect(try importText(nil, false) == "a\nb")
    #expect(try importText(nil, true) == "a b")
    #expect(try importText(MarkdownImportOptions(punctuation: .strictCommonMark), true) == "a b")
    #expect(
      try editor.read(.latest) { try convertToMarkdownString(TRANSFORMERS, nil, false) } == "a b")
  }

  @Test(
    .upstream(
      "lexical-markdown/src/__tests__/unit/MarkdownPunctuation.test.ts::Markdown punctuation modes > exports a long paragraph of one-character pieces"
    ))
  func exportsLongParagraphOfOneCharacterPieces() throws {
    let pieces = (0..<4000).map { Run(String($0 % 10), $0 % 2 == 1 ? bold : italic) }
    #expect(try exportRuns(pieces).hasPrefix("*0***1***2*"))
  }
}
