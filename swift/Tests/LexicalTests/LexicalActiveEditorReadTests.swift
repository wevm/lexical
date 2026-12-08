import Lexical
import LexicalTesting
import Testing

// Port of the active-editor tests (meta/lexical#9941) of
// src/__tests__/unit/LexicalSerializationContext.test.ts and
// src/__tests__/unit/LexicalCustomTextContent.test.ts.

/// A text node whose JSON's `text` is the key of the active editor.
private final class EditorReadingTextNode: TextNode {
  override class func config() -> NodeConfig? {
    NodeConfig(EditorReadingTextNode.self, type: "editor-reading-text", extends: TextNode.self)
  }
  override func exportJSON(_ compact: Bool = false) throws -> JSONObject {
    var json = try super.exportJSON(compact)
    json["text"] = .string(try getEditor().getKey())
    return json
  }
}

/// A paragraph whose text content starts with the key of the active editor.
private final class EditorReadingParagraphNode: ParagraphNode {
  override class func config() -> NodeConfig? {
    NodeConfig(
      EditorReadingParagraphNode.self, type: "editor-reading-paragraph",
      extends: ParagraphNode.self)
  }
  override func getTextContent() throws -> String {
    "\(try getEditor().getKey()):\(try super.getTextContent())"
  }
}

private func editorReading() throws -> Editor {
  let editor = try createEditor(
    CreateEditorArgs(
      namespace: "", nodes: [.klass(EditorReadingTextNode.self)], onError: { throw $0 }))
  try editor.update(discrete: true) {
    try getRoot().clear().append(
      try createParagraphNode().append(try create(EditorReadingTextNode.self)))
  }
  return editor
}

/// The first child of the first paragraph of a state's JSON.
private func firstText(_ state: JSONObject) -> JSONObject? {
  func children(_ node: JSONObject?) -> [JSONObject] {
    node?["children"]?.arrayValue?.compactMap(\.objectValue) ?? []
  }
  return children(children(state["root"]?.objectValue).first).first
}

@Suite struct LexicalActiveEditorReadTests {
  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSerializationContext.test.ts::export with the editor active > exports with the editor active"
    ))
  func exportsWithTheEditorActive() throws {
    let editor = try editorReading()
    let state = try #require(try editor.toJSON()["editorState"]?.objectValue)
    #expect(firstText(state)?["text"] == .string(editor.getKey()))
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSerializationContext.test.ts::export with the editor active > EditorState.toJSON exports with the editor of the read it is in"
    ))
  func stateExportsWithTheEditorOfTheRead() throws {
    let editor = try editorReading()
    let editorState = editor.getEditorState()
    let json = try editorState.read(editor: editor) { try editorState.toJSON() }
    #expect(firstText(json)?["text"] == .string(editor.getKey()))
    // Also a state other than the one read, such as a listener's
    // prevEditorState read inside editor.read().
    try editor.update(discrete: true) { try getRoot().clear() }
    let inRead = try editor.read { try editorState.toJSON() }
    #expect(inRead == (try editorState.toJSON(editor: editor)))
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSerializationContext.test.ts::EditorState.toJSON options > exports with the given editor, in the form `compact` states"
    ))
  func toJSONOptions() throws {
    let editor = try editorReading()
    let editorState = editor.getEditorState()
    let legacy = try editorState.toJSON(false, editor: editor)
    #expect(legacy == (try editorState.read(editor: editor) { try editorState.toJSON() }))
    #expect(firstText(legacy)?["text"] == .string(editor.getKey()))
    let compact = try editorState.toJSON(true, editor: editor)
    #expect(compact == (try editorState.read(editor: editor) { try editorState.toJSON(true) }))
    #expect(compact != legacy)
    // Without `editor`, the editor of the read it is called in.
    #expect(try editor.read(editorState) { try editorState.toJSON(true) } == compact)
    #expect(try editor.read(editorState) { try editorState.toJSON(false, editor: nil) } == legacy)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCustomTextContent.test.ts::custom getTextContent > has the active editor when text content listeners are triggered"
    ))
  func textContentListenerHasTheActiveEditor() throws {
    let editor = try createEditor(
      CreateEditorArgs(
        namespace: "", nodes: [.klass(EditorReadingParagraphNode.self)], onError: { throw $0 }))
    var seen: [String] = []
    editor.registerTextContentListener { seen.append($0) }
    try editor.update(discrete: true) {
      try getRoot().clear().append(
        try create(EditorReadingParagraphNode.self).append(try createTextNode("a")))
    }
    #expect(seen == ["\(editor.getKey()):a"])
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCustomTextContent.test.ts::editor.read(editorState, fn) > reads the given state with the editor active, without flushing"
    ))
  func readsTheGivenStateWithoutFlushing() throws {
    let editor = try createEditor(CreateEditorArgs(namespace: "", onError: { throw $0 }))
    func setText(_ text: String) -> () throws -> Void {
      {
        try getRoot().clear().append(try createParagraphNode().append(try createTextNode(text)))
      }
    }
    try editor.update(discrete: true, setText("a"))
    let before = editor.getEditorState()
    try editor.update(discrete: true, setText("b"))
    try editor.update(setText("c"))
    func read(_ state: EditorState) throws -> String {
      try editor.read(state) {
        #expect(try getEditor() === editor)
        return try getRoot().getTextContent()
      }
    }
    #expect(try read(before) == "a")
    #expect(try read(editor.getEditorState()) == "b")
    #expect(try editor.read { try getRoot().getTextContent() } == "c")
  }
}
