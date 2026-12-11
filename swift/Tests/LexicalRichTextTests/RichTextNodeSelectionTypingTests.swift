import Lexical
import LexicalExtension
import LexicalRichText
import LexicalTesting
import Testing

// Port of packages/lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts.
// JS mocks `IS_APPLE` for the module; these run under `withIsApple`. The
// views turn a key press into `KEY_DOWN_COMMAND` and typing into
// `BEFORE_INPUT_COMMAND` (TextKitInput), so the tests dispatch those.

/// `createEditor(followedBy, $block)`: a paragraph of `before`, then a
/// node-selected block decorator, then, unless `followedBy` is `nil`, a
/// block of `block` holding `followedBy` (nothing when it is empty).
private func createEditor(
  _ followedBy: String?, _ block: @escaping () throws -> ElementNode = { try createParagraphNode() }
) throws -> Editor {
  try buildEditorFromExtensions(
    defineExtension(
      name: "test", dependencies: [RichTextExtension], nodes: { [.klass(TestDecoratorNode.self)] },
      editorConfig: InitialEditorConfig(
        initialEditorState: .update { _ in
          let decorator = try createTestDecoratorNode().setIsInline(false)
          try getRoot().append(createParagraphNode().append(createTextNode("before")), decorator)
          if let followedBy {
            let block = try block()
            if !followedBy.isEmpty {
              try block.append(createTextNode(followedBy))
            }
            try getRoot().append(block)
          }
          let selection = createNodeSelection()
          selection.add(decorator.getKey())
          try setSelection(selection)
        })))
}

private func createH1() throws -> ElementNode { try createHeadingNode("h1") }

@discardableResult
private func keyDown(_ editor: Editor, _ event: KeyboardEvent) throws -> KeyboardEvent {
  try editor.update(discrete: true) {
    _ = try editor.dispatchCommand(KEY_DOWN_COMMAND, event)
  }
  return event
}

/// `type(editor, data)`: a cancelable `beforeinput` of `insertText`.
private func type(_ editor: Editor, _ data: String) throws {
  let event = InputEvent(inputType: "insertText", data: data)
  try editor.update(discrete: true) {
    _ = try editor.dispatchCommand(BEFORE_INPUT_COMMAND, event)
  }
}

/// `texts(editor)`: each block's text, a heading's behind its tag.
private func texts(_ editor: Editor) throws -> [String] {
  try editor.read { () throws in
    try getRoot().getChildren().map { node in
      if node is ParagraphNode {
        return try node.getTextContent()
      }
      if let heading = node as? HeadingNode {
        return "<\(try heading.getTag())>\(try heading.getTextContent())"
      }
      return "<decorator>"
    }
  }
}

private func insertsOptionTypedKey(_ key: String) throws {
  try withIsApple(true) {
    let editor = try createEditor("after")
    defer { editor.dispose() }
    let event = KeyboardEvent("keydown", key: key, altKey: true, shiftKey: key == "Å")
    #expect(event.getModifierState("AltGraph") == false)
    try keyDown(editor, event)

    #expect(try texts(editor) == ["before", "<decorator>", key, "after"])
    #expect(event.defaultPrevented)
  }
}

private func leavesOptionToItsAppleShortcut(ctrlKey: Bool, metaKey: Bool) throws {
  try withIsApple(true) {
    let editor = try createEditor("after")
    defer { editor.dispose() }
    let event = try keyDown(
      editor,
      KeyboardEvent("keydown", key: "å", altKey: true, ctrlKey: ctrlKey, metaKey: metaKey))

    #expect(try texts(editor) == ["before", "<decorator>", "after"])
    #expect(!event.defaultPrevented)
  }
}

private func insertsAltGraphText(ctrlKey: Bool) throws {
  try withIsApple(false) {
    let editor = try createEditor("after")
    defer { editor.dispose() }
    let event = KeyboardEvent(
      "keydown", key: "@", altKey: true, ctrlKey: ctrlKey, modifierAltGraph: true)
    #expect(event.getModifierState("AltGraph"))
    try keyDown(editor, event)

    #expect(try texts(editor) == ["before", "<decorator>", "@", "after"])
    #expect(event.defaultPrevented)
  }
}

private func leavesKeyToItsShortcut(_ event: KeyboardEvent) throws {
  try withIsApple(false) {
    let editor = try createEditor("after")
    defer { editor.dispose() }
    try keyDown(editor, event)

    #expect(try texts(editor) == ["before", "<decorator>", "after"])
    #expect(!event.defaultPrevented)
  }
}

private func dispatchesSpaceBeforeDefaultInsertion(handled: Bool) throws {
  try withIsApple(false) {
    let editor = try createEditor("after")
    defer { editor.dispose() }
    var calls = 0
    let unregister = editor.registerCommand(
      KEY_SPACE_COMMAND,
      { event, _ in
        calls += 1
        if handled {
          event.preventDefault()
        }
        return handled
      }, COMMAND_PRIORITY_LOW)
    defer { unregister() }
    let event = try keyDown(editor, KeyboardEvent("keydown", key: " "))

    #expect(calls == 1)
    #expect(
      try texts(editor)
        == (handled
          ? ["before", "<decorator>", "after"] : ["before", "<decorator>", " ", "after"]))
    #expect(event.defaultPrevented)
  }
}

@Suite struct RichTextNodeSelectionTypingTests {
  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts an Option-typed å on Apple platforms"
    ))
  func insertsOptionTypedARing() throws {
    try insertsOptionTypedKey("å")
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts an Option-typed © on Apple platforms"
    ))
  func insertsOptionTypedCopyright() throws {
    try insertsOptionTypedKey("©")
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts an Option-typed ą on Apple platforms"
    ))
  func insertsOptionTypedAOgonek() throws {
    try insertsOptionTypedKey("ą")
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts an Option-typed Å on Apple platforms"
    ))
  func insertsOptionTypedCapitalARing() throws {
    try insertsOptionTypedKey("Å")
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves Option with ctrlKey to its Apple shortcut"
    ))
  func leavesOptionWithCtrlKey() throws {
    try leavesOptionToItsAppleShortcut(ctrlKey: true, metaKey: false)
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves Option with metaKey to its Apple shortcut"
    ))
  func leavesOptionWithMetaKey() throws {
    try leavesOptionToItsAppleShortcut(ctrlKey: false, metaKey: true)
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts AltGraph text with ctrlKey=false"
    ))
  func insertsAltGraphTextWithoutCtrlKey() throws {
    try insertsAltGraphText(ctrlKey: false)
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts AltGraph text with ctrlKey=true"
    ))
  func insertsAltGraphTextWithCtrlKey() throws {
    try insertsAltGraphText(ctrlKey: true)
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves a printable key with altKey to its modifier shortcut"
    ))
  func leavesKeyWithAltKey() throws {
    try leavesKeyToItsShortcut(KeyboardEvent("keydown", key: "q", altKey: true))
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves a printable key with ctrlKey to its modifier shortcut"
    ))
  func leavesKeyWithCtrlKey() throws {
    try leavesKeyToItsShortcut(KeyboardEvent("keydown", key: "q", ctrlKey: true))
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves a printable key with metaKey to its modifier shortcut"
    ))
  func leavesKeyWithMetaKey() throws {
    try leavesKeyToItsShortcut(KeyboardEvent("keydown", key: "q", metaKey: true))
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > dispatches Space before default insertion handled=true"
    ))
  func dispatchesSpaceHandled() throws {
    try dispatchesSpaceBeforeDefaultInsertion(handled: true)
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > dispatches Space before default insertion handled=false"
    ))
  func dispatchesSpaceNotHandled() throws {
    try dispatchesSpaceBeforeDefaultInsertion(handled: false)
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into a new paragraph after it, before the block that follows"
    ))
  func typesIntoANewParagraphBeforeTheBlockThatFollows() throws {
    let editor = try createEditor("after")
    defer { editor.dispose() }

    try type(editor, "q")

    #expect(try texts(editor) == ["before", "<decorator>", "q", "after"])
    try editor.read { () throws in
      let selection = try #require(try getSelection() as? RangeSelection)
      #expect(selection.isCollapsed())
      #expect(
        try selection.anchor.getNode().getTopLevelElementOrThrow()
          .is(getRoot().getChildAtIndex(2)))
      #expect(selection.anchor.offset == 1)
    }
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into the empty paragraph already after it"
    ))
  func typesIntoTheEmptyParagraphAfterIt() throws {
    let editor = try createEditor("")
    defer { editor.dispose() }

    try type(editor, "q")

    #expect(try texts(editor) == ["before", "<decorator>", "q"])
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into the empty heading already after it"
    ))
  func typesIntoTheEmptyHeadingAfterIt() throws {
    let editor = try createEditor("", createH1)
    defer { editor.dispose() }

    try type(editor, "q")

    #expect(try texts(editor) == ["before", "<decorator>", "<h1>q"])
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into a new paragraph before a heading with text after it"
    ))
  func typesIntoANewParagraphBeforeAHeading() throws {
    let editor = try createEditor("Title", createH1)
    defer { editor.dispose() }

    try type(editor, "q")

    #expect(try texts(editor) == ["before", "<decorator>", "q", "<h1>Title"])
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into a new paragraph when nothing follows"
    ))
  func typesIntoANewParagraphWhenNothingFollows() throws {
    let editor = try createEditor(nil)
    defer { editor.dispose() }

    try type(editor, "q")

    #expect(try texts(editor) == ["before", "<decorator>", "q"])
    try editor.read { () throws in
      let selection = try #require(try getSelection() as? RangeSelection)
      #expect(
        try selection.anchor.getNode().getTopLevelElementOrThrow()
          .is(getRoot().getLastChildOrThrow()))
    }
  }

  @Test(
    .upstream(
      "lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves a range selection where it was"
    ))
  func leavesARangeSelectionWhereItWas() throws {
    let editor = try createEditor("after")
    defer { editor.dispose() }
    try editor.update(discrete: true) {
      _ = try getRoot().getFirstChildOrThrow().selectEnd()
    }

    try type(editor, "q")

    // JS leaves typing at a range selection that matches the DOM to the
    // browser, which jsdom doesn't edit, so the text stays `before` there;
    // a browser ends at `beforeq`. Input is model-first here, so the core's
    // handler inserts it at the caret, where the rich text handler left it
    // (parity/deviations.json, native/insert-text-controlled).
    #expect(try texts(editor) == ["beforeq", "<decorator>", "after"])
    try editor.read { () throws in
      let selection = try #require(try getSelection() as? RangeSelection)
      #expect(
        try selection.anchor.getNode().getTopLevelElementOrThrow()
          .is(getRoot().getFirstChildOrThrow()))
    }
  }
}
