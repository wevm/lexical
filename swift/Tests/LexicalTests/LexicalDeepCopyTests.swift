import Lexical
import LexicalExtension
import LexicalTesting
import Testing

// Port of packages/lexical/src/__tests__/unit/LexicalDeepCopy.test.ts.

nonisolated(unsafe) private let colorState = createState(
  "deep-copy-color", parse: { (v: JSONValue?) -> String in v?.stringValue ?? "" })

// Reset by copyNode, so it tells the two copies apart.
nonisolated(unsafe) private let resetState = createState(
  "deep-copy-reset", parse: { (v: JSONValue?) -> String in v?.stringValue ?? "" },
  resetOnCopyNode: true)

/// A decorator, to check that slots on a non-element host are copied.
private final class SlotDecoratorNode: DecoratorNode {
  override class func config() -> NodeConfig? {
    NodeConfig(
      SlotDecoratorNode.self, type: "deep_copy_slot_decorator", extends: DecoratorNode.self)
  }
  override func decorate(_ editor: Editor) throws -> Any? { nil }
}

/// A shadow-root block used as a slot value.
private final class SlotContainerNode: ElementNode {
  override class func config() -> NodeConfig? {
    NodeConfig(
      SlotContainerNode.self, type: "deep_copy_slot_container", extends: ElementNode.self)
  }
  override func isShadowRoot() -> Bool { true }
}

/// An inline wrapper that asks to be dropped from clones, keeping its
/// children.
private final class UncopiedWrapperNode: ElementNode {
  override class func config() -> NodeConfig? {
    NodeConfig(
      UncopiedWrapperNode.self, type: "deep_copy_uncopied_wrapper", extends: ElementNode.self)
  }
  override func isInline() throws -> Bool { true }
  override func excludeFromCopy(_ destination: String? = nil) throws -> Bool {
    destination == "clone"
  }
}

private func buildEditor() throws -> Editor {
  try buildEditorFromExtensions(
    defineExtension(
      name: "[deep-copy]",
      nodes: {
        [
          .klass(SlotContainerNode.self), .klass(SlotDecoratorNode.self),
          .klass(UncopiedWrapperNode.self),
        ]
      }))
}

/// The keys of node and everything below it, slots included.
private func keys(_ node: LexicalNode) throws -> [NodeKey] {
  var result = [node.getKey()]
  for name in try getSlotNames(node) {
    let slot = try #require(try getSlot(node, name), "slot \(name) resolves")
    result += try keys(slot)
  }
  if let element = node as? ElementNode {
    for child in try element.getChildren() {
      result += try keys(child)
    }
  }
  return result
}

private func title(_ text: String) throws -> SlotContainerNode {
  try SlotContainerNode().append(createParagraphNode().append(createTextNode(text)))
}

private func expectNoSharedKeys(_ original: LexicalNode, _ copy: LexicalNode) throws {
  let originalKeys = Set(try keys(original))
  for key in try keys(copy) {
    #expect(!originalKeys.contains(key))
  }
}

private func bold(_ text: String) throws -> TextNode {
  try createTextNode(text).toggleFormat("bold")
}

@Suite struct LexicalDeepCopyTests {
  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies the node and all of its descendants with new keys"
    ))
  func copiesDescendantsWithNewKeys() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let original = try createParagraphNode().append(bold("Hello "), createTextNode("world"))
      try getRoot().clear().append(original)
      let copy = try deepCopy(original)
      try getRoot().append(copy)
      #expect(try copy.getTextContent() == "Hello world")
      let children = try copy.getChildren()
      let first = try #require(children[0] as? TextNode)
      let second = try #require(children[1] as? TextNode)
      #expect(try first.hasFormat("bold"))
      #expect(try !second.hasFormat("bold"))
      try expectNoSharedKeys(original, copy)
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > returns a detached copy that does not alias the original"
    ))
  func detachedCopy() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let original = try createParagraphNode().append(createTextNode("original"))
      try getRoot().clear().append(original)
      let copy = try deepCopy(original)
      #expect(try copy.getParent() == nil)
      try getRoot().append(copy)
      let text = try #require(try copy.getFirstChild() as? TextNode)
      try text.setTextContent("changed")
      #expect(try original.getTextContent() == "original")
      #expect(try copy.getTextContent() == "changed")
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > keeps NodeState on the node and its descendants"
    ))
  func keepsNodeState() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let text = try setState(createTextNode("text"), colorState, "blue")
      let original = try setState(createParagraphNode().append(text), colorState, "red")
      try getRoot().clear().append(original)
      let copy = try deepCopy(original)
      #expect(try getState(copy, colorState) == "red")
      let copiedText = try #require(try copy.getFirstChild() as? TextNode)
      #expect(try getState(copiedText, colorState) == "blue")
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies named slots"))
  func copiesNamedSlots() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let original = try createParagraphNode().append(createTextNode("body"))
      let titleNode = try title("Title")
      try setSlot(original, "title", titleNode)
      try getRoot().clear().append(original)
      let copy = try deepCopy(original)
      try getRoot().append(copy)
      let copiedTitle = try #require(try getSlot(copy, "title") as? SlotContainerNode)
      #expect(copiedTitle !== titleNode)
      #expect(copiedTitle.getKey() != titleNode.getKey())
      #expect(try copiedTitle.getTextContent() == "Title")
      #expect(try copy.getTextContent() == original.getTextContent())
      // The original slot is untouched.
      #expect(try getSlot(original, "title")?.getKey() == titleNode.getKey())
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > drops descendants excluded from clones and keeps their children"
    ))
  func dropsExcludedDescendants() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let original = try createParagraphNode().append(
        createTextNode("a"),
        UncopiedWrapperNode().append(
          createTextNode("b"), createTextNode("c").toggleFormat("italic")),
        createTextNode("d"))
      try getRoot().clear().append(original)
      let copy = try deepCopy(original)
      try getRoot().append(copy)
      #expect(try !copy.getChildren().contains { $0 is UncopiedWrapperNode })
      #expect(try copy.getTextContent() == "abcd")
      #expect(try original.getChildrenSize() == 3)
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > always copies the node passed in, even if it is excluded from clones"
    ))
  func copiesExcludedRoot() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let wrapper = try UncopiedWrapperNode().append(createTextNode("inside"))
      try getRoot().clear().append(createParagraphNode().append(wrapper))
      let copy = try deepCopy(wrapper)
      #expect(try copy.getTextContent() == "inside")
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies a text node and an empty element"
    ))
  func copiesTextAndEmptyElement() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let text = try bold("leaf")
      let empty = try createParagraphNode()
      try getRoot().clear().append(createParagraphNode().append(text), empty)
      let textCopy = try deepCopy(text)
      #expect(textCopy.getKey() != text.getKey())
      #expect(try textCopy.getTextContent() == "leaf")
      #expect(try textCopy.hasFormat("bold"))
      #expect(try textCopy.getParent() == nil)
      let emptyCopy = try deepCopy(empty)
      #expect(emptyCopy.getKey() != empty.getKey())
      #expect(try emptyCopy.getChildrenSize() == 0)
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies slots on a decorator host"
    ))
  func copiesDecoratorHostSlots() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let original = try SlotDecoratorNode()
      try setSlot(original, "title", title("Caption"))
      try getRoot().clear().append(original)
      let copy = try deepCopy(original)
      try getRoot().append(copy)
      let copiedTitle = try #require(try getSlot(copy, "title") as? SlotContainerNode)
      #expect(try copiedTitle.getTextContent() == "Caption")
      try expectNoSharedKeys(original, copy)
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > copies slots nested inside slots and children, all with new keys"
    ))
  func copiesNestedSlots() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let inner = try createParagraphNode().append(createTextNode("inner"))
      try setSlot(inner, "note", title("Note"))
      let titleNode = try SlotContainerNode().append(inner)
      let original = try createParagraphNode().append(createTextNode("body"))
      try setSlot(original, "title", titleNode)
      try getRoot().clear().append(original)
      let copy = try deepCopy(original)
      try getRoot().append(copy)
      let copiedTitle = try #require(try getSlot(copy, "title") as? SlotContainerNode)
      let copiedInner = try #require(try copiedTitle.getFirstChild() as? ParagraphNode)
      // Text content includes slot text, so it is the note and then the body.
      #expect(try copiedInner.getTextContent() == inner.getTextContent())
      let copiedNote = try #require(try getSlot(copiedInner, "note") as? SlotContainerNode)
      #expect(try copiedNote.getTextContent() == "Note")
      #expect(try keys(copy).count == keys(original).count)
      try expectNoSharedKeys(original, copy)
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > does not reset state the way $copyNode does"
    ))
  func doesNotResetState() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let original = try setState(
        createParagraphNode().append(setState(createTextNode("text"), resetState, "child")),
        resetState, "parent")
      try getRoot().clear().append(original)
      #expect(try getState(copyNode(original), resetState) == "")
      let copy = try deepCopy(original)
      #expect(try getState(copy, resetState) == "parent")
      let copiedText = try #require(try copy.getFirstChild() as? TextNode)
      #expect(try getState(copiedText, resetState) == "child")
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > drops the slots and state of a descendant excluded from clones"
    ))
  func dropsExcludedDescendantSlotsAndState() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let wrapper = try setState(
        UncopiedWrapperNode().append(createTextNode("kept")), colorState, "red")
      try setSlot(wrapper, "title", title("dropped"))
      let original = try createParagraphNode().append(wrapper)
      try getRoot().clear().append(original)
      let copy = try deepCopy(original)
      try getRoot().append(copy)
      let child = try #require(try copy.getChildren().first as? TextNode)
      #expect(try child.getTextContent() == "kept")
      // The wrapper's slot and state must not move onto the copied parent.
      #expect(try getSlotNames(copy).isEmpty)
      #expect(try getState(copy, colorState) == "")
      // Text content includes slot text, so a leaked slot would show here.
      #expect(try copy.getTextContent() == "kept")
      #expect(try copy.getChildrenSize() == 1)
      // The original still has its wrapper and slot.
      #expect(try getSlot(wrapper, "title") != nil)
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > leaves the original untouched when the copy is never inserted"
    ))
  func leavesOriginalUntouched() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let original = try createParagraphNode().append(createTextNode("a"), bold("b"))
      try setSlot(original, "title", title("Title"))
      try getRoot().clear().append(original)
      let keysBefore = try keys(original)
      _ = try deepCopy(original)
      #expect(try keys(original) == keysBefore)
      for child in try original.getChildren() {
        #expect(try child.getParent()?.getKey() == original.getKey())
      }
      #expect(try getRoot().getChildren().map { $0.getKey() } == [original.getKey()])
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > refuses to copy the RootNode and leaves the document unchanged"
    ))
  func refusesRoot() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      let paragraph = try createParagraphNode().append(createTextNode("x"))
      try getRoot().clear().append(paragraph)
      let error = #expect(throws: LexicalError.self) { try deepCopy(getRoot()) }
      #expect(error?.message.contains("the RootNode cannot be copied") == true)
      #expect(try getRoot().getChildren().map { $0.getKey() } == [paragraph.getKey()])
      #expect(try getRoot().getTextContent() == "x")
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalDeepCopy.test.ts::$deepCopy > throws in a read-only context"
    ))
  func throwsInReadOnly() throws {
    let editor = try buildEditor()
    try editor.update(discrete: true) {
      try getRoot().clear().append(createParagraphNode().append(createTextNode("x")))
    }
    try editor.read {
      let paragraph = try #require(try getRoot().getFirstChild())
      let error = #expect(throws: LexicalError.self) { try deepCopy(paragraph) }
      #expect(error?.message.contains("read-only") == true)
    }
  }
}
