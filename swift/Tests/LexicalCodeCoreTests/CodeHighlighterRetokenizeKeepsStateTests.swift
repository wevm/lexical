import Lexical
import LexicalCodeCore
import LexicalExtension
import LexicalRichText
import LexicalTesting
import Testing

// Port of packages/lexical-code-prism/src/__tests__/unit/
// CodePrismRetokenizeKeepsState.test.ts, against `CodeHighlighterExtension`
// with `PrismLikeTokenizer` rather than Prism.
//
// Text inside a code block can carry NodeState of its own (comment ids, a
// suggestion: collaboration stores them on the text). When the highlighter
// tokenizes the block again, the new tokens keep it: a token is split where
// the state changes, and each part has the state of the text it came from.

/// Tokenizes `javascript` as Prism does the code these tests type: an
/// identifier is one token (`let`, `const` and `var` keywords, any other
/// plain), runs of digits are numbers, `=` an operator, and `;`, `(` and `)`
/// punctuation.
private struct PrismLikeTokenizer: CodeTokenizer {
  var defaultLanguage: String? = DEFAULT_CODE_LANGUAGE

  func languageState(_ language: String) -> CodeLanguageState {
    language == DEFAULT_CODE_LANGUAGE ? .loaded : .unsupported
  }

  func tokenize(_ code: String, _ language: String) -> [CodeToken] {
    var tokens: [CodeToken] = []
    var plain = ""
    func flush() {
      if !plain.isEmpty { tokens.append(.text(plain)) }
      plain = ""
    }
    var rest = Substring(code)
    while let first = rest.first {
      if first.isLetter || first == "_" || first == "$" {
        let word = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }
        if ["let", "const", "var"].contains(word) {
          flush()
          tokens.append(.token("keyword", String(word)))
        } else {
          plain += word
        }
        rest = rest.dropFirst(word.count)
      } else if first.isNumber {
        let digits = rest.prefix { $0.isNumber }
        flush()
        tokens.append(.token("number", String(digits)))
        rest = rest.dropFirst(digits.count)
      } else if first == "=" || first == "+" {
        flush()
        tokens.append(.token("operator", String(first)))
        rest = rest.dropFirst()
      } else if first == ";" || first == "(" || first == ")" {
        flush()
        tokens.append(.token("punctuation", String(first)))
        rest = rest.dropFirst()
      } else {
        plain.append(first)
        rest = rest.dropFirst()
      }
    }
    flush()
    return tokens
  }

  /// `PrismTokenizer.$tokenize(codeNode, language)`.
  func nodes(_ codeNode: CodeNode) throws -> [LexicalNode] {
    try mapTokensToLexicalStructure(tokenize(codeNode.getTextContent(), DEFAULT_CODE_LANGUAGE))
  }
}

/// An app's tokenizer: Prism's tokens, each highlight node mapped by `map`
/// (through the public `tokenize(codeNode:)`).
private struct AppTokenizer: CodeTokenizer {
  let map: (CodeHighlightNode) throws -> LexicalNode
  let base = PrismLikeTokenizer()
  var defaultLanguage: String? { base.defaultLanguage }

  func languageState(_ language: String) -> CodeLanguageState { base.languageState(language) }
  func tokenize(_ code: String, _ language: String) -> [CodeToken] {
    base.tokenize(code, language)
  }
  func tokenize(codeNode: CodeNode, _ language: String?) throws -> [LexicalNode]? {
    try base.nodes(codeNode).map { try ($0 as? CodeHighlightNode).map(map) ?? $0 }
  }
}

private func parseString(_ value: JSONValue?) -> String { value?.stringValue ?? "" }

nonisolated(unsafe) private let noteState = createState("note", parse: parseString)
/// A set-valued state, as a suggestion's or a comment's members are.
nonisolated(unsafe) private let membersState = createState(
  "members",
  parse: { value -> [String] in value?.arrayValue?.compactMap(\.stringValue) ?? [] },
  unparse: { .array($0.map(JSONValue.string)) }, isEqual: { $0 == $1 })

private func makeEditor(
  _ tokenizer: any CodeTokenizer = PrismLikeTokenizer(), nodes: [LexicalNodeConfig] = []
) throws -> Editor {
  try buildEditorFromExtensions(
    defineExtension(
      name: "retokenize-keeps-state",
      dependencies: [
        RichTextExtension,
        configExtension(CodeHighlighterExtension) { $0.tokenizer = tokenizer },
      ],
      nodes: { nodes },
      editorConfig: InitialEditorConfig(initialEditorState: InitialEditorStateType.none)))
}

private func firstBlockChildren() throws -> [LexicalNode] {
  try (getRoot().getFirstChildOrThrow() as? ElementNode)?.getChildren() ?? []
}

/// Whether every child of the first block is a code highlight node.
private func allTokens(_ editor: Editor) throws -> Bool {
  try editor.read { try firstBlockChildren().allSatisfy { $0 is CodeHighlightNode } }
}

/// Each text node of the first block: text, then its states if any.
private func show(_ editor: Editor) throws -> [String] {
  try editor.read {
    try firstBlockChildren().map { node in
      let note = try getState(node, noteState)
      let members = try getState(node, membersState)
      return try node.getTextContent() + (note.isEmpty ? "" : "[note=\(note)]")
        + (members.isEmpty ? "" : "[members=\(members.joined(separator: ","))]")
    }
  }
}

/// A paragraph inserted right after the first block makes the highlighter
/// tokenize it again.
private func insertParagraphAfterBlock(_ editor: Editor) throws {
  try editor.update(discrete: true) {
    _ = try getRoot().getFirstChildOrThrow().insertAfter(
      createParagraphNode().append(createTextNode("x")))
  }
}

private func textNodes(_ texts: String...) throws -> [TextNode] {
  try getRoot().getAllTextNodes().filter { texts.contains(try $0.getTextContent()) }
}

@Suite struct CodeRetokenizeKeepsStateTests {
  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a code block tokenized again keeps the NodeState of its text > a text node with NodeState inside a code block, tokenized again by an insert next to the block"
    ))
  func textNodeWithStateKeepsIt() throws {
    let editor = try makeEditor()
    defer { editor.dispose() }
    // As a collaborator's change is read: with no transforms, so the text
    // node stays one node of its own inside the block.
    try editor.update(discrete: true, skipTransforms: true) {
      let word = try createTextNode("t78z")
      try setState(word, noteState, "kept")
      try setState(word, membersState, ["s1"])
      try getRoot().append(
        createCodeNode("javascript").append(
          createCodeHighlightNode("fetch( "), word, createCodeHighlightNode(" t51z")),
        createParagraphNode().append(createTextNode("after")))
    }
    try insertParagraphAfterBlock(editor)
    // Known by its StateConfig on the new token, as on the text it came from.
    #expect(
      try editor.read {
        try textNodes("t78z").map {
          $0.__state!.knownState.has(ObjectIdentifier(membersState))
        }
      } == [true])
    let nodes = try show(editor)
    #expect(nodes.joined() == "fetch( t78z[note=kept][members=s1] t51z")
    #expect(nodes.contains("t78z[note=kept][members=s1]"))
    #expect(try allTokens(editor))
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a code block tokenized again keeps the NodeState of its text > a quote merged into a code block keeps the NodeState of its text"
    ))
  func quoteMergedIntoCodeKeepsState() throws {
    let editor = try makeEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      let word = try setState(createTextNode("t50z"), membersState, ["s1"])
      try getRoot().append(
        createCodeNode("javascript").append(createCodeHighlightNode("const a = 1;")),
        createQuoteNode().append(word))
    }
    try editor.update(discrete: true) {
      let children = try getRoot().getChildren()
      if let code = children[0] as? ElementNode, let quote = children[1] as? ElementNode {
        try code.append(contentsOf: quote.getChildren())
        try quote.remove()
      }
    }
    #expect(try show(editor).joined() == "const a = 1;t50z[members=s1]")
    #expect(try allTokens(editor))
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a code block tokenized again keeps the NodeState of its text > a tab and a line break with NodeState inside a code block keep it, as the text around them does"
    ))
  func tabAndLineBreakKeepState() throws {
    let editor = try makeEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true, skipTransforms: true) {
      let nodes: [LexicalNode] = [
        try createTextNode("foo"), try createTabNode(), try createTextNode("bar"),
        try createLineBreakNode(), try createTextNode("baz"),
      ]
      for node in nodes { try setState(node, noteState, "kept") }
      try getRoot().append(
        createCodeNode("javascript").append(contentsOf: nodes),
        createParagraphNode().append(createTextNode("after")))
    }
    try insertParagraphAfterBlock(editor)
    let rows = try editor.read {
      try firstBlockChildren().map { [$0.getType(), try getState($0, noteState)] }
    }
    #expect(
      rows == [
        ["code-highlight", "kept"], ["tab", "kept"], ["code-highlight", "kept"],
        ["linebreak", "kept"], ["code-highlight", "kept"],
      ])
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a code block tokenized again keeps the NodeState of its text > without NodeState, the block is tokenized as before"
    ))
  func withoutStateTokenizedAsBefore() throws {
    let editor = try makeEditor()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try getRoot().append(
        createCodeNode("javascript").append(
          createCodeHighlightNode("fetch( "), createTextNode("t78z"),
          createCodeHighlightNode(" t51z")))
    }
    let plain = try makeEditor()
    defer { plain.dispose() }
    try plain.update(discrete: true) {
      try getRoot().append(
        createCodeNode("javascript").append(createCodeHighlightNode("fetch( t78z t51z")))
    }
    #expect(try show(editor) == show(plain))
  }
}

// The copies of NodeState (onto the new tokens, and onto text that leaves a
// code block) keep what the copy has of its own: where the old node has a
// state at its default value, the value the copy's class sets when it is
// made; and where the copy's class has a StateConfig of its own for a key,
// the value read with that one.

/// A state the replacement classes below set when they are made.
nonisolated(unsafe) private let createdState = createState("created", parse: parseString)
/// A key the replacement classes below have a StateConfig of their own for.
nonisolated(unsafe) private let ownedState = createState("owned", parse: parseString)
/// Another StateConfig for the same key, as another module could make.
nonisolated(unsafe) private let otherOwnedState = createState("owned", parse: parseString)

/// A TextNode replacement that sets a state of its own when it is made.
private final class CreatedTextNode: TextNode {
  override class func config() throws -> NodeConfig? {
    try NodeConfig(
      CreatedTextNode.self, type: "test-retokenize-created-text", extends: TextNode.self,
      stateConfigs: [RequiredNodeStateConfig(createdState), RequiredNodeStateConfig(ownedState)])
  }
}

/// A code highlight node replacement that sets a state of its own too.
private final class CreatedHighlightNode: CodeHighlightNode {
  override class func config() throws -> NodeConfig? {
    try NodeConfig(
      CreatedHighlightNode.self, type: "test-retokenize-created-highlight",
      extends: CodeHighlightNode.self,
      stateConfigs: [RequiredNodeStateConfig(createdState), RequiredNodeStateConfig(ownedState)])
  }
}

private func editorWithCreatedText() throws -> Editor {
  try makeEditor(nodes: [
    .klass(CreatedTextNode.self),
    .replacement(
      LexicalNodeReplacement(
        replace: TextNode.self,
        with: {
          try setState(
            create(CreatedTextNode.self).setTextContent($0.getTextContent()), createdState,
            "initialized")
        },
        withKlass: CreatedTextNode.self)),
  ])
}

private func editorWithCreatedHighlight() throws -> Editor {
  try makeEditor(nodes: [
    .klass(CreatedHighlightNode.self),
    .replacement(
      LexicalNodeReplacement(
        replace: CodeHighlightNode.self,
        with: {
          try setState(
            create(CreatedHighlightNode.self).setTextContent($0.getTextContent()), createdState,
            "initialized")
        },
        withKlass: CreatedHighlightNode.self)),
  ])
}

/// A code block whose text node `t78z` has the given states.
private func appendBlockWithState(_ states: [(StateConfig<String>, String)]) throws {
  let word = try createTextNode("t78z")
  for (stateConfig, value) in states { try setState(word, stateConfig, value) }
  try getRoot().append(
    createCodeNode("javascript").append(
      createCodeHighlightNode("fetch( "), word, createCodeHighlightNode(" t51z")))
}

/// A code block of one token with the given states.
private func appendTokenWithState(_ states: [(StateConfig<String>, String)]) throws {
  let token = try createCodeHighlightNode("plain")
  for (stateConfig, value) in states { try setState(token, stateConfig, value) }
  try getRoot().append(createCodeNode().append(token))
}

private func replaceBlockWithParagraph(_ editor: Editor) throws {
  try editor.update(discrete: true) {
    _ = try getRoot().getFirstChildOrThrow().replace(createParagraphNode(), includeChildren: true)
  }
}

@Suite struct CodeRetokenizeStateCopiesTests {
  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > text leaving a code block keeps the state its class sets, where the token has that state at its default"
    ))
  func leavingKeepsClassState() throws {
    let editor = try editorWithCreatedText()
    defer { editor.dispose() }
    // The note makes the token's state JSON not empty.
    try editor.update(discrete: true, skipTransforms: true) {
      try appendTokenWithState([(noteState, "kept"), (createdState, createdState.defaultValue)])
    }
    try replaceBlockWithParagraph(editor)
    let rows = try editor.read {
      try getRoot().getAllTextNodes().map {
        "\($0 is CodeHighlightNode) \(try getState($0, noteState)) \(try getState($0, createdState))"
      }
    }
    #expect(rows == ["false kept initialized"])
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > text leaving a code block is read with the StateConfig its class has for a key"
    ))
  func leavingReadsWithOwnConfig() throws {
    let editor = try editorWithCreatedText()
    defer { editor.dispose() }
    try editor.update(discrete: true, skipTransforms: true) {
      try appendTokenWithState([(otherOwnedState, "kept")])
    }
    try replaceBlockWithParagraph(editor)
    let rows = try editor.read {
      try getRoot().getAllTextNodes().map {
        "\($0 is CodeHighlightNode) \(try getState($0, ownedState))"
      }
    }
    #expect(rows == ["false kept"])
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > a new token keeps the state its class sets, where the text it comes from has that state at its default"
    ))
  func newTokenKeepsClassState() throws {
    let editor = try editorWithCreatedHighlight()
    defer { editor.dispose() }
    try editor.update(discrete: true, skipTransforms: true) {
      try appendBlockWithState([(noteState, "kept"), (createdState, createdState.defaultValue)])
    }
    try insertParagraphAfterBlock(editor)
    let rows = try editor.read {
      try textNodes("t78z").map {
        "\($0 is CodeHighlightNode) \(try getState($0, noteState)) \(try getState($0, createdState))"
      }
    }
    #expect(rows == ["true kept initialized"])
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > a new token is read with the StateConfig its class has for a key"
    ))
  func newTokenReadsWithOwnConfig() throws {
    let editor = try editorWithCreatedHighlight()
    defer { editor.dispose() }
    try editor.update(discrete: true, skipTransforms: true) {
      try appendBlockWithState([(otherOwnedState, "kept")])
    }
    try insertParagraphAfterBlock(editor)
    let rows = try editor.read {
      try textNodes("t78z").map {
        "\($0 is CodeHighlightNode) \(try getState($0, ownedState))"
      }
    }
    #expect(rows == ["true kept"])
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::the NodeState copies keep what the copy has of its own > an untouched token keeps the value an app set for a state its class sets when it is made, where a new token gets another"
    ))
  func untouchedTokenKeepsAppValue() throws {
    let editor = try editorWithCreatedHighlight()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try getRoot().append(createCodeNode("javascript").append(createTextNode("let x = 1;")))
    }
    // The app sets that state on the token for `let` to a value of its own.
    try editor.update(discrete: true) {
      if let token = try textNodes("let").first { try setState(token, createdState, "C") }
    }
    try insertParagraphAfterBlock(editor)
    let rows = try editor.read {
      try textNodes("let").map { "\($0 is CodeHighlightNode) \(try getState($0, createdState))" }
    }
    #expect(rows == ["true C"])
  }
}

// An app's own highlight class, with a field of its own and a NodeState key
// it declares flat: an untouched token of that class is kept, with its
// class, its field and its NodeState; and where a token an app's tokenizer
// makes of that class is split at the boundary of a node with NodeState,
// each part is of that class, with its field.

/// An app's highlight class, with a field and a flat NodeState key.
private final class AppHighlightNode: CodeHighlightNode {
  var __app = ""

  override class func config() throws -> NodeConfig? {
    try NodeConfig(
      AppHighlightNode.self, type: "test-retokenize-app-highlight",
      extends: CodeHighlightNode.self,
      json: [SchemaField("app", stringValue(), field: \AppHighlightNode.__app)],
      stateConfigs: [RequiredNodeStateConfig(noteState, flat: true)])
  }

  func getApp() throws -> String { try getLatest().__app }

  @discardableResult
  func setApp(_ value: String) throws -> Self {
    let writable = try getWritable()
    writable.__app = value
    return writable
  }
}

/// A copy of `token` made of the app's class, with its field set.
private func appToken(_ token: CodeHighlightNode) throws -> AppHighlightNode {
  try create(AppHighlightNode.self).setTextContent(token.getTextContent())
    .setHighlightType(token.getHighlightType()).setStyle(token.getStyle()).setApp("app")
}

private func editorWithAppHighlight(_ tokenizer: (any CodeTokenizer)? = nil) throws -> Editor {
  try makeEditor(tokenizer ?? PrismLikeTokenizer(), nodes: [.klass(AppHighlightNode.self)])
}

/// Each text node with one of `texts`: text, of the app's class, field, note.
private func showApp(_ editor: Editor, _ texts: String...) throws -> [String] {
  try editor.read {
    try getRoot().getAllTextNodes().filter { texts.contains(try $0.getTextContent()) }.map {
      let app = $0 as? AppHighlightNode
      return
        "\(try $0.getTextContent()) \(app != nil) \(try app?.getApp() ?? "") \(try getState($0, noteState))"
    }
  }
}

@Suite struct CodeRetokenizeAppClassTests {
  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::an app's own highlight class keeps its class and fields > an untouched token of an app's highlight class, with a field and a NodeState key it declares flat, keeps its class, its field and its value"
    ))
  func untouchedAppTokenKeepsClassAndField() throws {
    let editor = try editorWithAppHighlight()
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try getRoot().append(createCodeNode("javascript").append(createTextNode("let t78z = 1;")))
    }
    // The highlighter's token for `let`, made of the app's class, with its
    // field and a note.
    try editor.update(discrete: true, skipTransforms: true) {
      if let token = try textNodes("let").first as? CodeHighlightNode {
        _ = try token.replace(setState(appToken(token), noteState, "kept"))
      }
    }
    #expect(try showApp(editor, "let") == ["let true app kept"])
    try insertParagraphAfterBlock(editor)
    #expect(try showApp(editor, "let") == ["let true app kept"])
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::an app's own highlight class keeps its class and fields > a part of a token an app's tokenizer makes of its own class, split at the boundary of a node with NodeState, is of that class, with its field"
    ))
  func splitAppTokenKeepsClass() throws {
    let editor = try editorWithAppHighlight(AppTokenizer(map: appToken))
    defer { editor.dispose() }
    // `le` and `t`, with different notes, which the highlighter makes one
    // token of (`let`).
    try editor.update(discrete: true, skipTransforms: true) {
      try getRoot().append(
        createCodeNode("javascript").append(
          setState(createTextNode("le"), noteState, "a"),
          setState(createTextNode("t"), noteState, "b"), createTextNode(" t78z = 1;")))
    }
    try insertParagraphAfterBlock(editor)
    #expect(try showApp(editor, "le", "t") == ["le true app a", "t true app b"])
  }
}

// A NodeState value an app's tokenizer sets on each token, derived from the
// token, is the tokenizer's after an edit: the old text's value is copied
// only for keys the token does not hold.

nonisolated(unsafe) private let kindState = createState("kind", parse: parseString)

/// The value the tokenizers below derive from a token.
private func kindOf(_ node: CodeHighlightNode) throws -> String {
  "\(try node.getHighlightType() ?? "")|\(try node.getStyle())"
}

nonisolated(unsafe) private let kindTokenizer = AppTokenizer {
  try setState($0, kindState, kindOf($0))
}
nonisolated(unsafe) private let appKindTokenizer = AppTokenizer {
  try setState(appToken($0), kindState, kindOf($0))
}

@Suite struct CodeRetokenizeTokenizerStateTests {
  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a NodeState value an app's tokenizer sets > a NodeState value an app's tokenizer sets on each token, from the token, is the tokenizer's after an edit, not the old token's"
    ))
  func tokenizerValueWinsAfterEdit() throws {
    let editor = try editorWithAppHighlight(kindTokenizer)
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      try getRoot().append(createCodeNode("javascript").append(createTextNode("let x = 1;")))
    }
    // `let` (a keyword) becomes `lets` (a plain word).
    try editor.update(discrete: true) {
      if let token = try textNodes("let").first as? CodeHighlightNode {
        _ = try token.select(3, 3)
        try (try getSelection() as? RangeSelection)?.insertText("s")
      }
    }
    #expect(try editor.read { try getRoot().getTextContent() } == "lets x = 1;")
    let wrong = try editor.read {
      try getRoot().getAllTextNodes().filter {
        guard let token = $0 as? CodeHighlightNode else { return false }
        return try getState(token, kindState) != kindOf(token)
      }.map { try $0.getTextContent() }
    }
    #expect(wrong == [])
  }
}

// A token an app's tokenizer makes, over old tokens that have NodeState of
// their own: the highlighter writes the tokenizer's token, with the
// NodeState of the text it came from, where it adds to the old token and
// loses nothing of it; it keeps an old token that has something the new one
// does not.

/// A NodeState value named as the app class's field.
nonisolated(unsafe) private let fieldNamedState = createState("app", parse: parseString)

/// `appKindTokenizer`, with no style (an app's tokenizer that colors
/// nothing).
nonisolated(unsafe) private let appPlainTokenizer = AppTokenizer {
  try setState(appToken($0), kindState, kindOf($0)).setStyle("")
}

/// A code block of `texts`, old tokens with members `c1`, `c2`, ... (and
/// `kind` set to `kind`, where given), read as a collaborator's change is
/// (no transforms), then tokenized again.
private func retokenizeOldTokens(
  _ editor: Editor, _ texts: [String], _ kind: String? = nil
)
  throws
{
  try editor.update(discrete: true, skipTransforms: true) {
    let tokens = try texts.enumerated().map { i, text in
      let token = try setState(createCodeHighlightNode(text), membersState, ["c\(i + 1)"])
      return try kind.map { try setState(token, kindState, $0) } ?? token
    }
    try getRoot().append(createCodeNode("javascript").append(contentsOf: tokens))
  }
  try insertParagraphAfterBlock(editor)
}

/// [of the app's class, its field, whether its `kind` is the tokenizer's,
/// else its `kind`].
private func kindRow(_ node: LexicalNode) throws -> [String] {
  let app = node as? AppHighlightNode
  let kind = try getState(node, kindState)
  let isTokenizers = try (node as? CodeHighlightNode).map { try kind == kindOf($0) } ?? false
  return ["\(app != nil)", try app?.getApp() ?? "", isTokenizers ? "tokenizer" : kind]
}

/// The first block: each distinct kind of token, and each character with
/// its members.
private func tokensOf(_ editor: Editor) throws -> (chars: String, kinds: [[String]]) {
  try editor.read {
    let nodes = try firstBlockChildren()
    var chars: [String] = []
    var kinds: [[String]] = []
    for node in nodes {
      let members = try getState(node, membersState).joined(separator: ",")
      for ch in try node.getTextContent() { chars.append("\(ch):\(members)") }
      let row = try kindRow(node)
      if !kinds.contains(row) { kinds.append(row) }
    }
    return (chars.joined(separator: " "), kinds)
  }
}

/// The stock tokenizer's tokens of `let x = 1;`, each with a comment of its
/// own, made with `map` (old tokens, as a collaborator's change is read).
private func appendStockTokens(
  _ map: (Int, CodeHighlightNode) throws -> LexicalNode
) throws
  -> CodeNode
{
  let code = try createCodeNode("javascript").append(createTextNode("let x = 1;"))
  try getRoot().append(code)
  let tokens = try PrismLikeTokenizer().nodes(code)
  try code.clear()
  try code.append(
    contentsOf: tokens.enumerated().map { i, token in
      try (token as? CodeHighlightNode).map { try map(i, $0) } ?? token
    })
  return code
}

@Suite struct CodeRetokenizeOverOldTokensTests {
  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > each part of a token an app's tokenizer makes of its own class is of that class, with its field and the tokenizer's NodeState, and has the NodeState of its own text"
    ))
  func appClassPartsKeepTheirText() throws {
    let editor = try editorWithAppHighlight(appKindTokenizer)
    defer { editor.dispose() }
    try retokenizeOldTokens(editor, ["alpha ", "beta"])
    let tokens = try tokensOf(editor)
    #expect(tokens.chars == "a:c1 l:c1 p:c1 h:c1 a:c1  :c1 b:c2 e:c2 t:c2 a:c2")
    #expect(tokens.kinds == [["true", "app", "tokenizer"]])
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > a NodeState value an app's tokenizer sets is on each token, beside the NodeState of its own text"
    ))
  func tokenizerValueBesideTextState() throws {
    let editor = try editorWithAppHighlight(kindTokenizer)
    defer { editor.dispose() }
    try retokenizeOldTokens(editor, ["alpha ", "beta"])
    let tokens = try tokensOf(editor)
    #expect(tokens.chars == "a:c1 l:c1 p:c1 h:c1 a:c1  :c1 b:c2 e:c2 t:c2 a:c2")
    #expect(tokens.kinds == [["false", "", "tokenizer"]])
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > an old token with a NodeState value the new one has another value for is kept as it is"
    ))
  func oldTokenWithOtherValueKept() throws {
    let editor = try editorWithAppHighlight(appPlainTokenizer)
    defer { editor.dispose() }
    try retokenizeOldTokens(editor, ["alpha"], "set by the app")
    let tokens = try tokensOf(editor)
    #expect(tokens.chars == "a:c1 l:c1 p:c1 h:c1 a:c1")
    #expect(tokens.kinds == [["false", "", "set by the app"]])
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > among old tokens as the stock tokenizer makes them, each with a comment, the ones a new token adds to are replaced, one for one, and one with a value the app set is kept, on every pass"
    ))
  func addedToTokensReplacedOnEveryPass() throws {
    let editor = try editorWithAppHighlight(appKindTokenizer)
    defer { editor.dispose() }
    let protectedAt = 2
    try editor.update(discrete: true, skipTransforms: true) {
      _ = try appendStockTokens { i, token in
        try setState(token, membersState, ["c\(i + 1)"])
        if i == protectedAt { try setState(token, kindState, "set by the app") }
        return token
      }
    }
    func rows() throws -> [(key: NodeKey, row: [String])] {
      try editor.read {
        try firstBlockChildren().map {
          ($0.getKey(), try kindRow($0) + [try getState($0, membersState).joined(separator: ",")])
        }
      }
    }
    try insertParagraphAfterBlock(editor)
    let first = try rows()
    #expect(first.count > protectedAt + 1)
    #expect(
      first.map(\.row)
        == first.indices.map {
          $0 == protectedAt
            ? ["false", "", "set by the app", "c\($0 + 1)"]
            : ["true", "app", "tokenizer", "c\($0 + 1)"]
        })
    // Another pass replaces nothing.
    try insertParagraphAfterBlock(editor)
    let second = try rows()
    #expect(second.map(\.key) == first.map(\.key))
    #expect(second.map(\.row) == first.map(\.row))
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > an old token of the app's class with a field value of its own is kept, where the new token of that class has another, also with a NodeState value of the field's name"
    ))
  func oldAppTokenWithOwnFieldKept() throws {
    // The app's tokenizer, also setting a NodeState value named as the
    // class's field.
    let tokenizer = AppTokenizer {
      try setState(
        setState(appToken($0), kindState, kindOf($0)), fieldNamedState, "from the tokenizer")
    }
    let editor = try editorWithAppHighlight(tokenizer)
    defer { editor.dispose() }
    try editor.update(discrete: true, skipTransforms: true) {
      _ = try appendStockTokens { i, token in
        try setState(appToken(token).setApp("set by the app"), membersState, ["c\(i + 1)"])
      }
    }
    try insertParagraphAfterBlock(editor)
    let rows = try editor.read {
      try firstBlockChildren().map {
        [try ($0 as? AppHighlightNode)?.getApp() ?? "", try getState($0, fieldNamedState)]
      }
    }
    #expect(!rows.isEmpty)
    #expect(rows == rows.map { _ in ["set by the app", ""] })
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > replacing old tokens a new token adds to keeps the selection where it was: a caret, a range forward and backward, and a range from outside the block"
    ))
  func replacingKeepsTheSelection() throws {
    // [anchor token, offset, focus token, offset], token -1: the paragraph
    // after the block.
    let cases: [(Int, Int, Int, Int)] = [(1, 1, 1, 1), (0, 1, 3, 1), (3, 1, 0, 1), (-1, 2, 1, 1)]
    for (anchorAt, anchorOffset, focusAt, focusOffset) in cases {
      let editor = try editorWithAppHighlight(appKindTokenizer)
      defer { editor.dispose() }
      try editor.update(discrete: true, skipTransforms: true) {
        let code = try appendStockTokens { i, token in
          try setState(token, membersState, ["c\(i + 1)"])
        }
        try getRoot().append(createParagraphNode().append(createTextNode("after")))
        let after = try getRoot().getLastChildOrThrow()
        func at(_ i: Int) throws -> LexicalNode {
          i < 0
            ? try (after as? ElementNode)?.getFirstChildOrThrow() ?? after
            : try #require(try code.getChildAtIndex(i))
        }
        let selection = try createRangeSelection()
        try selection.anchor.set(at(anchorAt).getKey(), anchorOffset, .text)
        try selection.focus.set(at(focusAt).getKey(), focusOffset, .text)
        try setSelection(selection)
      }
      func whereIs() throws -> [[Int]]? {
        try editor.read {
          guard let selection = try getSelection() as? RangeSelection else { return nil }
          return try [selection.anchor, selection.focus].map { point in
            let node = try point.getNode()
            let block = try node.getTopLevelElementOrThrow()
            let before = try node.getPreviousSiblings().reduce(0) {
              $0 + (try $1.getTextContentSize())
            }
            return [try block.getIndexWithinParent(), before + point.offset]
          }
        }
      }
      let before = try #require(try whereIs())
      try insertParagraphAfterBlock(editor)
      // The tokens were replaced (of the app's class now), and the selection
      // is where it was: the paragraph after the block is now the third
      // block.
      #expect(try editor.read { try firstBlockChildren().allSatisfy { $0 is AppHighlightNode } })
      #expect(try whereIs() == before.map { [$0[0] == 0 ? 0 : 2, $0[1]] })
    }
  }

  @Test(
    .upstream(
      "lexical-code-prism/src/__tests__/unit/CodePrismRetokenizeKeepsState.test.ts::a token an app's tokenizer makes, over old tokens with NodeState > with a change inside the line that the highlighter replaces, the old tokens a new token adds to before and after it are replaced too, one for one"
    ))
  func tokensAroundAChangeReplacedToo() throws {
    let editor = try editorWithAppHighlight(appKindTokenizer)
    defer { editor.dispose() }
    try editor.update(discrete: true, skipTransforms: true) {
      _ = try appendStockTokens { i, token in try setState(token, membersState, ["c\(i + 1)"]) }
    }
    let tokensBefore = try editor.read { try firstBlockChildren().count }
    // `1` becomes `1+2`, three tokens: the highlighter replaces it, and the
    // tokens before and after it, which the comparison keeps, are added to.
    try editor.update(discrete: true) {
      _ = try textNodes("1").first?.setTextContent("1+2")
    }
    let rows = try editor.read {
      try firstBlockChildren().map { node -> (String, Bool, Bool, Int) in
        let isTokenizers =
          try (node as? CodeHighlightNode).map { try getState($0, kindState) == kindOf($0) }
          ?? false
        return (
          try node.getTextContent(), node is AppHighlightNode, isTokenizers,
          try getState(node, membersState).count
        )
      }
    }
    #expect(rows.map(\.0).joined() == "let x = 1+2;")
    #expect(rows.count > tokensBefore)
    #expect(rows.allSatisfy { $0.1 && $0.2 && $0.3 == 1 })
    // The first and the last tokens were kept by the comparison.
    #expect(rows.first?.0 == "let")
    #expect(rows.last?.0 == ";")
  }
}
