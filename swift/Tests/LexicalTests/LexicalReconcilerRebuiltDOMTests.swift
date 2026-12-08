import LexicalExtension
import LexicalTesting
import Testing

@testable import Lexical

// Ports of the model half of src/__tests__/unit/LexicalReconcilerRebuiltDOM*.test.ts:
// when an update builds a node's DOM anew (an element whose `updateDOM`
// returns true, and every node under it), the nodes removed in the same
// update leave the reconciler's key map and report destroyed once, and the
// ones that stay keep their record (which stands for their DOM) and are
// not destroyed. Upstream's comparison with a fresh render's HTML, the
// nested editor's rendered HTML and the mounted slot containers are
// dom-only.

/// An editor on a `TestRootElement` whose mutation listeners record each
/// update's mutations.
final class RebuiltDOMHarness {
  let editor: Editor
  private(set) var log: [(NodeKey, NodeMutation)] = []

  /// `buildEditorFromExtensions({name, nodes})` on a root element, as the
  /// rebuilt-DOM tests build theirs (its initial state holds an empty
  /// paragraph), or (`createEditor`) a bare editor with an empty root, as
  /// LexicalSlotValueMovedOut.test.ts builds its.
  init(createEditor bare: Bool = false, listen: Bool = true) throws {
    let nodes: [LexicalNodeConfig] = [
      .klass(TestElementNode.self), .klass(TestUpdateDOMTrueHostNode.self),
      .klass(TestDecoratorNode.self),
    ]
    if bare {
      editor = try createEditor(
        CreateEditorArgs(namespace: "slot-moved-out", nodes: nodes, onError: { throw $0 }))
    } else {
      editor = try buildEditorFromExtensions(
        defineExtension(name: "lexical-reconciler-rebuilt-dom", nodes: { nodes }))
    }
    try editor.setRootElement(TestRootElement())
    guard listen else { return }
    let classes: [LexicalNode.Type] = [
      ParagraphNode.self, TextNode.self, LineBreakNode.self, TestElementNode.self,
      TestUpdateDOMTrueHostNode.self, TestDecoratorNode.self,
    ]
    for klass in classes {
      _ = try editor.registerMutationListener(
        klass,
        { [unowned self] mutations, _ in
          for (key, mutation) in mutations { log.append((key, mutation)) }
        }, skipInitialization: true)
    }
  }

  /// A discrete update, and the mutations it delivered.
  @discardableResult
  func update(_ fn: @escaping () throws -> Void) throws -> RebuiltDOMChanges {
    log = []
    try editor.update(discrete: true, fn)
    return RebuiltDOMChanges(log: log)
  }

  /// A discrete update that returns what `fn` returns.
  func setUp<T>(_ fn: @escaping () throws -> T) throws -> T {
    var out: T?
    try update { out = try fn() }
    return out!
  }
}

struct RebuiltDOMChanges {
  let log: [(NodeKey, NodeMutation)]

  /// `mutations.get(key)`: the last kind delivered for `key`.
  func get(_ key: NodeKey) -> NodeMutation? { log.last { $0.0 == key }?.1 }

  /// `deliveries.get(key)`.
  func deliveries(_ key: NodeKey) -> Int { log.filter { $0.0 == key }.count }

  var eachDeliveredOnce: Bool {
    Dictionary(grouping: log, by: \.0).values.allSatisfy { $0.count == 1 }
  }

  /// Whether a key was delivered with two different kinds (`'conflict'`).
  var hasConflict: Bool {
    Dictionary(grouping: log, by: \.0).values.contains { Set($0.map(\.1)).count > 1 }
  }
}

func stateKeys(_ editor: Editor) -> [NodeKey] {
  editor.getEditorState()._nodeMap.keysArray.sorted()
}

func domKeys(_ editor: Editor) -> [NodeKey] { editor._keyToDOMMap.keysArray.sorted() }

func staleKeys(_ editor: Editor) -> [NodeKey] {
  let state = Set(stateKeys(editor))
  return domKeys(editor).filter { !state.contains($0) }
}

func hasDOM(_ editor: Editor, _ key: NodeKey) -> Bool { editor._keyToDOMMap.has(key) }

func domOf(_ editor: Editor, _ key: NodeKey) -> ReconciledNode? { editor._keyToDOMMap.get(key) }

/// `checkRemoved(editor, changes, keys)`.
func checkRemoved(_ editor: Editor, _ changes: RebuiltDOMChanges, _ keys: [NodeKey]) {
  for key in keys {
    #expect(!editor.getEditorState()._nodeMap.has(key), "\(key) left the state")
    #expect(!hasDOM(editor, key), "\(key) left the DOM map")
    #expect(changes.get(key) == "destroyed", "\(key)")
    #expect(changes.deliveries(key) == 1, "\(key) delivered once")
  }
}

/// The model half of `checkDOM` / `checkMap`: the key map holds exactly the
/// state's keys, and each element's cached text is its text.
func checkMap(_ editor: Editor) throws {
  #expect(domKeys(editor) == stateKeys(editor))
  try editor.read {
    for (key, node) in editor.getEditorState()._nodeMap where key != "root" {
      guard let element = node as? ElementNode, let cached = domOf(editor, key)?.textContent
      else { continue }
      let text = try element.getTextContent()
      #expect(cached == text, "cached text of \(key)")
    }
  }
}

private func paragraph(_ text: String) throws -> ParagraphNode {
  try createParagraphNode().append(try createTextNode(text))
}

private func nodeAt<T: LexicalNode>(_ key: NodeKey, as type: T.Type = LexicalNode.self) throws -> T
{
  try #require(getNodeByKey(key) as? T)
}

private func toggle(_ key: NodeKey) throws {
  try nodeAt(key, as: TestUpdateDOMTrueHostNode.self).setToggle(1)
}

/// `[value, value's first child]`.
private func subtree(_ value: ElementNode) throws -> [NodeKey] {
  [value.getKey(), try value.getFirstChildOrThrow().getKey()]
}

private func replaceRoot(_ nodes: LexicalNode...) throws {
  let root = try getRoot().clear()
  for node in nodes { try root.append(node) }
}

@Suite(.serialized) struct LexicalReconcilerRebuiltDOMChildrenTests {
  /// `expectCleanCommit(editor, root, mutations, removed, kept)`.
  func expectCleanCommit(
    _ editor: Editor, _ changes: RebuiltDOMChanges, removed: [NodeKey], kept: [NodeKey]
  ) throws {
    #expect(staleKeys(editor) == [])
    for key in removed {
      #expect(!hasDOM(editor, key), "\(key)")
      #expect(changes.get(key) == "destroyed", "\(key)")
    }
    for key in kept {
      #expect(hasDOM(editor, key), "\(key)")
      #expect(changes.get(key) != "destroyed", "\(key)")
    }
    #expect(!changes.hasConflict)
    try checkMap(editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a child removed from an element whose updateDOM returns true"
    ))
  func childRemoved() throws {
    let h = try RebuiltDOMHarness()
    let keys = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let a = try paragraph("a")
      let b = try paragraph("b")
      let keys = [host.getKey(), a.getKey(), b.getKey(), try b.getFirstChildOrThrow().getKey()]
      try replaceRoot(try host.append(a, b))
      return keys
    }
    let changes = try h.update {
      try toggle(keys[0])
      try nodeAt(keys[2]).remove()
    }
    try expectCleanCommit(
      h.editor, changes, removed: [keys[2], keys[3]], kept: [keys[0], keys[1]])
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a grandchild removed under a kept child of an element whose updateDOM returns true"
    ))
  func grandchildRemoved() throws {
    let h = try RebuiltDOMHarness()
    let keys = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let p = try createParagraphNode().append(
        try createTextNode("a"), try createLineBreakNode(),
        try createTextNode("b").toggleFormat("bold"))
      let children = try p.getChildren()
      let keys = [host.getKey(), p.getKey()] + children.map { $0.getKey() }
      try replaceRoot(try host.append(p))
      return keys
    }
    let changes = try h.update {
      try toggle(keys[0])
      try nodeAt(keys[3]).remove()
      try nodeAt(keys[4]).remove()
    }
    try expectCleanCommit(
      h.editor, changes, removed: [keys[3], keys[4]], kept: [keys[0], keys[1], keys[2]])
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a child moved out of an element whose updateDOM returns true stays"
    ))
  func childMovedOutStays() throws {
    let h = try RebuiltDOMHarness()
    let keys = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let a = try paragraph("a")
      let b = try paragraph("b")
      let keys = [host.getKey(), a.getKey(), b.getKey(), try b.getFirstChildOrThrow().getKey()]
      try replaceRoot(try host.append(a, b), try createParagraphNode())
      return keys
    }
    let changes = try h.update {
      try toggle(keys[0])
      try getRoot().append(try nodeAt(keys[2]))
    }
    try expectCleanCommit(h.editor, changes, removed: [], kept: keys)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a decorator removed from an element whose updateDOM returns true"
    ))
  func decoratorRemoved() throws {
    let h = try RebuiltDOMHarness()
    let keys = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let decorator = try createTestDecoratorNode()
      let p = try createParagraphNode().append(try createTextNode("a"), decorator)
      let keys = [host.getKey(), p.getKey(), decorator.getKey()]
      try replaceRoot(try host.append(p))
      return keys
    }
    let changes = try h.update {
      try toggle(keys[0])
      try nodeAt(keys[2]).remove()
    }
    try expectCleanCommit(h.editor, changes, removed: [keys[2]], kept: [keys[0], keys[1]])
    #expect(h.editor.getDecorators()[keys[2]] == nil)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > a node moved out of a parent's only child into its place, with a child removed"
    ))
  func movedIntoOnlyChildPlace() throws {
    let h = try RebuiltDOMHarness()
    // inner, x, y, yText, outer, wrapper, parent
    let keys = try h.setUp {
      let inner = try createTestElementNode().append(try paragraph("x"), try paragraph("y"))
      let wrapper = try createTestElementNode().append(inner)
      let outer = try createTestElementNode().append(wrapper)
      let parent = try createTestElementNode().append(outer)
      let y = try #require(try inner.getLastChildOrThrow() as? ElementNode)
      let keys = [
        inner.getKey(), try inner.getFirstChildOrThrow().getKey(), y.getKey(),
        try y.getFirstChildOrThrow().getKey(), outer.getKey(), wrapper.getKey(), parent.getKey(),
      ]
      try replaceRoot(parent, try paragraph("tail"))
      return keys
    }
    let changes = try h.update {
      try nodeAt(keys[2]).remove()
      try nodeAt(keys[6], as: ElementNode.self).append(try nodeAt(keys[0]))
      try nodeAt(keys[4]).remove()
    }
    try expectCleanCommit(
      h.editor, changes, removed: [keys[2], keys[3], keys[4], keys[5]],
      kept: [keys[6], keys[0], keys[1]])
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > the DOM map does not grow when such updates repeat"
    ))
  func mapDoesNotGrow() throws {
    let h = try RebuiltDOMHarness()
    for _ in 0..<50 {
      let keys = try h.setUp {
        let host = try createTestUpdateDOMTrueHostNode()
        let b = try paragraph("b")
        try replaceRoot(try host.append(try paragraph("a"), b))
        return [host.getKey(), b.getKey()]
      }
      try h.update {
        try toggle(keys[0])
        try nodeAt(keys[1]).remove()
      }
    }
    #expect(staleKeys(h.editor) == [])
    // root, the host, its kept paragraph and that paragraph's text
    #expect(h.editor._keyToDOMMap.size == 4)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMChildren.test.ts::LexicalReconciler: children of a node whose DOM is built anew > the DOM map is cleaned also when no mutation listener is registered"
    ))
  func cleanedWithoutListeners() throws {
    let h = try RebuiltDOMHarness(listen: false)
    let keys = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let b = try paragraph("b")
      try replaceRoot(try host.append(try paragraph("a"), b))
      return [host.getKey(), b.getKey()]
    }
    #expect(h.editor._mutationListeners.size == 0)
    try h.update {
      try toggle(keys[0])
      try nodeAt(keys[1]).remove()
    }
    #expect(staleKeys(h.editor) == [])
    #expect(!hasDOM(h.editor, keys[1]))
  }
}

@Suite(.serialized) struct LexicalReconcilerRebuiltDOMSlotsTests {
  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a slot moved from a removed child to its rebuilt ancestor keeps its new live container"
    ))
  func slotMovedToRebuiltAncestor() throws {
    let h = try RebuiltDOMHarness()
    let keys = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let source = try createTestElementNode()
      let value = try paragraph("moved slot")
      try setSlot(source, "title", value)
      try getRoot().append(try host.append(source))
      return [host.getKey(), source.getKey(), value.getKey()]
    }
    let previousSlotDOM = domOf(h.editor, keys[2])
    let changes = try h.update {
      try toggle(keys[0])
      let source = try nodeAt(keys[1])
      try setSlot(try nodeAt(keys[0]), "title", try #require(try getSlot(source, "title")))
      try source.remove()
    }
    #expect(domOf(h.editor, keys[2]) === previousSlotDOM)
    #expect(changes.get(keys[2]) == "updated")
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a remove of a slot on a host whose updateDOM returns true destroys the previous slot subtree"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a replace of a slot on a host whose updateDOM returns true destroys the previous slot subtree"
    ), arguments: [false, true])
  func slotOnRebuiltHost(replace: Bool) throws {
    let h = try RebuiltDOMHarness()
    let (host, removed) = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let value = try paragraph("old slot")
      try host.append(try paragraph("body"))
      try setSlot(host, "title", value)
      try getRoot().append(host)
      return (host.getKey(), try subtree(value))
    }
    let changes = try h.update {
      try toggle(host)
      if replace {
        try setSlot(try nodeAt(host), "title", try paragraph("new slot"))
      } else {
        try removeSlot(try nodeAt(host), "title")
      }
    }
    checkRemoved(h.editor, changes, removed)
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a slot removed from a kept element below a rebuilt ancestor is destroyed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: slots of a node whose DOM is built anew > a slot removed from a kept decorator below a rebuilt ancestor is destroyed"
    ), arguments: [false, true])
  func slotRemovedBelowRebuiltAncestor(decorator: Bool) throws {
    let h = try RebuiltDOMHarness()
    let (host, child, removed) = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let child: LexicalNode =
        decorator
        ? try createTestDecoratorNode() : try createTestElementNode().append(try paragraph("body"))
      let value = try paragraph("old slot")
      try setSlot(child, "title", value)
      try getRoot().append(try host.append(child))
      return (host.getKey(), child.getKey(), try subtree(value))
    }
    let changes = try h.update {
      try toggle(host)
      try removeSlot(try nodeAt(child), "title")
    }
    checkRemoved(h.editor, changes, removed)
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > inverting two rebuilt ancestors cleans both old child lists without destroying either survivor"
    ))
  func invertingRebuiltAncestors() throws {
    let h = try RebuiltDOMHarness()
    let (outer, inner, removed) = try h.setUp {
      let outer = try createTestUpdateDOMTrueHostNode()
      let inner = try createTestUpdateDOMTrueHostNode()
      let outerGone = try paragraph("outer gone")
      let innerGone = try paragraph("inner gone")
      let removed = try subtree(outerGone) + subtree(innerGone)
      try inner.append(innerGone)
      try outer.append(inner, try paragraph("kept"), outerGone)
      try getRoot().append(outer)
      return (outer.getKey(), inner.getKey(), removed)
    }
    let changes = try h.update {
      try toggle(outer)
      try toggle(inner)
      try getRoot().append(try nodeAt(inner))
      try nodeAt(inner, as: ElementNode.self).append(try nodeAt(outer))
      try nodeAt(removed[0]).remove()
      try nodeAt(removed[2]).remove()
    }
    checkRemoved(h.editor, changes, removed)
    for key in [outer, inner] {
      #expect(changes.get(key) == "updated", "\(key)")
      #expect(changes.deliveries(key) == 1)
    }
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > cleanup also applies to ordinary children of a host with an unchanged slot"
    ))
  func cleanupWithUnchangedSlot() throws {
    let h = try RebuiltDOMHarness()
    let (host, child, slot, removed) = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let child = try paragraph("remove")
      let value = try paragraph("kept slot")
      try setSlot(host, "title", value)
      try getRoot().append(try host.append(try paragraph("kept"), child))
      return (host.getKey(), child.getKey(), value.getKey(), try subtree(child))
    }
    let slotDOM = domOf(h.editor, slot)
    let changes = try h.update {
      try toggle(host)
      try nodeAt(child).remove()
    }
    checkRemoved(h.editor, changes, removed)
    #expect(domOf(h.editor, slot) === slotDOM)
    #expect(changes.get(slot) != "destroyed")
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > removing a subtree below 1 levels of re-creation preserves every survivor and delivers one destruction"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > removing a subtree below 5 levels of re-creation preserves every survivor and delivers one destruction"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > removing a subtree below 30 levels of re-creation preserves every survivor and delivers one destruction"
    ), arguments: [1, 5, 30])
  func removingBelowRecreation(depth: Int) throws {
    let h = try RebuiltDOMHarness()
    let (host, removedRoot, keptText) = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      var parent: ElementNode = host
      for _ in 0..<depth {
        let next = try createTestElementNode()
        try parent.append(next)
        parent = next
      }
      let kept = try paragraph("keep")
      let gone = try createTestElementNode().append(try paragraph("gone"))
      try setSlot(gone, "alsoGone", try paragraph("slot gone"))
      let keptText = try #require(try kept.getFirstChildOrThrow() as? TextNode)
      try parent.append(kept, gone)
      try getRoot().append(host)
      try keptText.select(2, 2)
      return (host.getKey(), gone.getKey(), keptText.getKey())
    }
    let previous = stateKeys(h.editor)
    let changes = try h.update {
      try toggle(host)
      try nodeAt(removedRoot).remove()
    }
    let next = Set(stateKeys(h.editor))
    checkRemoved(h.editor, changes, previous.filter { !next.contains($0) })
    for key in previous where next.contains(key) {
      #expect(changes.get(key) != "destroyed", "\(key)")
    }
    let selected = try h.editor.read { try getSelection()?.getNodes().first?.getKey() }
    #expect(selected == keptText)
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a kept child moves before a rebuilt host while its grandchild is removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a kept child moves after a rebuilt host while its grandchild is removed"
    ), arguments: [true, false])
  func keptChildMoves(before: Bool) throws {
    let h = try RebuiltDOMHarness()
    let (host, moved, removed) = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let moved = try createTestElementNode().append(try paragraph("kept"), try paragraph("gone"))
      let removed = try subtree(try #require(try moved.getLastChildOrThrow() as? ElementNode))
      try getRoot().append(try host.append(moved), try paragraph("tail"))
      return (host.getKey(), moved.getKey(), removed)
    }
    let changes = try h.update {
      try toggle(host)
      try nodeAt(removed[0]).remove()
      if before {
        try nodeAt(host).insertBefore(try nodeAt(moved))
      } else {
        try nodeAt(host).insertAfter(try nodeAt(moved))
      }
    }
    checkRemoved(h.editor, changes, removed)
    #expect(changes.get(moved) == "updated")
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a slot value moves before its old host while both hosts are rebuilt and one grandchild leaves"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a slot value moves after its old host while both hosts are rebuilt and one grandchild leaves"
    ), arguments: [true, false])
  func slotValueMovesBetweenRebuiltHosts(before: Bool) throws {
    let h = try RebuiltDOMHarness()
    let (source, target, value, removed) = try h.setUp {
      let source = try createTestUpdateDOMTrueHostNode()
      let target = try createTestUpdateDOMTrueHostNode()
      let value = try createTestElementNode().append(try paragraph("kept"), try paragraph("gone"))
      let removed = try subtree(try #require(try value.getLastChildOrThrow() as? ElementNode))
      try setSlot(source, "title", value)
      if before {
        try getRoot().append(target, source)
      } else {
        try getRoot().append(source, target)
      }
      return (source.getKey(), target.getKey(), value.getKey(), removed)
    }
    let valueDOM = domOf(h.editor, value)
    let changes = try h.update {
      try toggle(source)
      try toggle(target)
      try nodeAt(removed[0]).remove()
      try setSlot(
        try nodeAt(target), "title", try #require(try getSlot(try nodeAt(source), "title")))
    }
    checkRemoved(h.editor, changes, removed)
    #expect(domOf(h.editor, value) === valueDOM)
    #expect(changes.get(value) == "updated")
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > an element moves into a rebuilt subtree from a parent rendered before it"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > an element moves into a rebuilt subtree from a parent rendered after it"
    ), arguments: [true, false])
  func elementMovesIntoRebuiltSubtree(before: Bool) throws {
    let h = try RebuiltDOMHarness()
    let (source, target, moved, removed) = try h.setUp {
      let source = try createTestElementNode()
      let target = try createTestUpdateDOMTrueHostNode()
      let moved = try createTestElementNode().append(try paragraph("kept"), try paragraph("gone"))
      let removed = try subtree(try #require(try moved.getLastChildOrThrow() as? ElementNode))
      try source.append(moved, try paragraph("source tail"))
      try target.append(try paragraph("target child"))
      if before {
        try getRoot().append(source, target)
      } else {
        try getRoot().append(target, source)
      }
      return (source.getKey(), target.getKey(), moved.getKey(), removed)
    }
    let movedDOM = domOf(h.editor, moved)
    let changes = try h.update {
      try toggle(target)
      try nodeAt(removed[0]).remove()
      try nodeAt(target, as: ElementNode.self).append(try nodeAt(moved))
    }
    checkRemoved(h.editor, changes, removed)
    #expect(domOf(h.editor, moved) === movedDOM)
    #expect(changes.get(moved) == "updated")
    #expect(hasDOM(h.editor, source))
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a kept decorator keeps its value and a removed decorator clears pending decorators"
    ))
  func keptDecoratorKeepsValue() throws {
    let h = try RebuiltDOMHarness()
    let keys = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let kept = try createTestDecoratorNode()
      let gone = try createTestDecoratorNode()
      try getRoot().append(try host.append(kept, gone))
      return [host.getKey(), kept.getKey(), gone.getKey()]
    }
    let value = h.editor.getDecorators()[keys[1]] as? String
    #expect(value != nil)
    let changes = try h.update {
      try toggle(keys[0])
      try nodeAt(keys[2]).remove()
    }
    checkRemoved(h.editor, changes, [keys[2]])
    #expect(h.editor.getDecorators()[keys[1]] as? String == value)
    #expect(h.editor.getDecorators()[keys[2]] == nil)
    #expect(h.editor._pendingDecorators == nil)
    #expect(changes.get(keys[1]) == "created")
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > new keys get created, unchanged rebuilt children retain the pre-existing created notification"
    ))
  func newKeysCreated() throws {
    let h = try RebuiltDOMHarness()
    let keys = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let kept = try paragraph("kept")
      try getRoot().append(try host.append(kept))
      return [host.getKey(), kept.getKey()]
    }
    var added = ""
    let changes = try h.update {
      try toggle(keys[0])
      let paragraph = try paragraph("added")
      added = paragraph.getKey()
      try nodeAt(keys[0], as: ElementNode.self).append(paragraph)
    }
    #expect(changes.get(added) == "created")
    #expect(changes.get(keys[1]) == "created")
    #expect(changes.get(keys[0]) == "updated")
    #expect(changes.eachDeliveredOnce)
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > setEditorState with shared keys and a removed child cleans the previous map"
    ))
  func setEditorStateSharedKeys() throws {
    let h = try RebuiltDOMHarness()
    let (host, removed) = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let gone = try paragraph("gone")
      try getRoot().append(try host.append(try paragraph("kept"), gone))
      return (host.getKey(), try subtree(gone))
    }
    let other = try RebuiltDOMHarness()
    try other.editor.setEditorState(h.editor.getEditorState().clone(nil))
    try other.update {
      try toggle(host)
      try nodeAt(removed[0]).remove()
    }
    try h.editor.setEditorState(other.editor.getEditorState().clone(nil))
    for key in removed {
      #expect(!hasDOM(h.editor, key), "\(key)")
    }
    try checkMap(h.editor)
    // JSON has fresh keys; the old tree is wholly destroyed, not shared.
    let json = try h.editor.getEditorState().toJSON()
    try h.editor.setEditorState(try h.editor.parseEditorState(json))
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > a transform removes children from several re-created hosts in one commit"
    ))
  func transformRemovesFromSeveralHosts() throws {
    let h = try RebuiltDOMHarness()
    let (hosts, removed) = try h.setUp {
      var hosts: [NodeKey] = []
      var removed: [NodeKey] = []
      for _ in 0..<8 {
        let host = try createTestUpdateDOMTrueHostNode()
        let gone = try paragraph("gone")
        hosts.append(host.getKey())
        removed += try subtree(gone)
        try getRoot().append(try host.append(try paragraph("kept"), gone))
      }
      return (hosts, removed)
    }
    let unregister = try h.editor.registerNodeTransform(TestUpdateDOMTrueHostNode.self) { host in
      if try host.getLatest().__toggle == 1, try host.getChildrenSize() == 2 {
        try host.getLastChildOrThrow().remove()
      }
    }
    let changes = try h.update {
      for host in hosts { try toggle(host) }
    }
    unregister()
    checkRemoved(h.editor, changes, removed)
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlots.test.ts::LexicalReconciler: what stays when a DOM is built anew > rebuilding 10,000 items makes a linear number of previous-map lookups"
    ))
  func rebuildingTenThousandItems() throws {
    // Upstream counts the previous node map's lookups; Swift can't spy on
    // the map, so this checks the result of the same commit.
    let h = try RebuiltDOMHarness()
    let (host, removed) = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      for i in 0..<10_000 {
        try host.append(try paragraph(String(i)))
      }
      let removed = try subtree(try #require(try host.getLastChildOrThrow() as? ElementNode))
      try getRoot().append(host)
      return (host.getKey(), removed)
    }
    let changes = try h.update {
      try toggle(host)
      try nodeAt(removed[0]).remove()
    }
    checkRemoved(h.editor, changes, removed)
    #expect(h.editor._keyToDOMMap.size == h.editor.getEditorState()._nodeMap.size)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMSlotSources.test.ts::removing the sole child of a rebuilt host destroys its subtree"
    ))
  func removingSoleChildOfRebuiltHost() throws {
    let h = try RebuiltDOMHarness()
    let (host, removed) = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode()
      let value = try paragraph("sole child")
      try getRoot().append(try host.append(value))
      return (host.getKey(), try subtree(value))
    }
    let changes = try h.update {
      try toggle(host)
      try nodeAt(removed[0]).remove()
    }
    for key in removed {
      #expect(!hasDOM(h.editor, key), "\(key)")
      #expect(changes.get(key) == "destroyed", "\(key)")
    }
    #expect(changes.eachDeliveredOnce)
    try checkMap(h.editor)
  }
}

@Suite(.serialized) struct LexicalReconcilerRebuiltDOMDecoratorsTests {
  /// `checkCommit(editor, root, previousKeys, changes)`.
  func checkCommit(
    _ editor: Editor, _ previousKeys: [NodeKey], _ changes: RebuiltDOMChanges
  )
    throws
  {
    let next = stateKeys(editor)
    for key in previousKeys {
      if next.contains(key) {
        #expect(changes.get(key) != "destroyed", "surviving \(key)")
      } else {
        #expect(changes.get(key) == "destroyed", "removed \(key)")
        #expect(changes.deliveries(key) == 1)
      }
    }
    for key in next where !previousKeys.contains(key) {
      #expect(changes.get(key) == "created", "new \(key)")
    }
    #expect(changes.eachDeliveredOnce)
    try checkMap(editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::a decorator whose own updateDOM returns true cleans a remove of its slot"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::a decorator whose own updateDOM returns true cleans a replace of its slot"
    ), arguments: [false, true])
  func rebuiltDecoratorCleansSlot(replace: Bool) throws {
    let h = try RebuiltDOMHarness()
    let keys = try h.setUp {
      let host = try createTestDecoratorNode()
      let value = try paragraph("old")
      try setSlot(host, "title", value)
      try getRoot().append(host, try createParagraphNode())
      return [host.getKey(), value.getKey(), try value.getFirstChildOrThrow().getKey()]
    }
    let previousKeys = stateKeys(h.editor)
    let oldHostDOM = domOf(h.editor, keys[0])
    let changes = try h.update {
      let host = try nodeAt(keys[0], as: TestDecoratorNode.self)
      // changes span to div: updateDOM returns true
      try host.setIsInline(false)
      if replace {
        try setSlot(host, "title", try paragraph("new"))
      } else {
        try removeSlot(host, "title")
      }
    }
    #expect(domOf(h.editor, keys[0]) !== oldHostDOM)
    for key in keys[1...] {
      #expect(!hasDOM(h.editor, key), "\(key)")
      #expect(changes.get(key) == "destroyed", "\(key)")
    }
    #expect(changes.get(keys[0]) == "updated")
    #expect(h.editor.getDecorators()[keys[0]] != nil)
    #expect(h.editor._pendingDecorators == nil)
    try checkCommit(h.editor, previousKeys, changes)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::re-registering transforms dirties existing hosts and cleans their removed children"
    ))
  func reRegisteringTransforms() throws {
    // Upstream registers the transform on a subclass with the host's type,
    // as a module reload makes; this registers it on the host's class.
    let h = try RebuiltDOMHarness()
    let host = try h.setUp {
      let host = try createTestUpdateDOMTrueHostNode().append(
        try paragraph("kept"), try paragraph("first removed"))
      try getRoot().append(host)
      return host.getKey()
    }
    for pass in 0..<2 {
      let previousKeys = stateKeys(h.editor)
      let unregister = try h.editor.registerNodeTransform(TestUpdateDOMTrueHostNode.self) {
        host in
        if try host.getChildrenSize() > 1 {
          try host.getLastChildOrThrow().remove()
        }
      }
      // Flush the pending update scheduled by transform registration.
      let changes = try h.update {}
      unregister()
      try checkCommit(h.editor, previousKeys, changes)
      if pass == 0 {
        try h.update {
          try nodeAt(host, as: ElementNode.self).append(try paragraph("second removed"))
        }
      }
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 1"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 2"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 3"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 4"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 5"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 6"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 7"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 8"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 9"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 10"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 11"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 12"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 13"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 14"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 15"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 16"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 17"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 18"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 19"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 20"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 21"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 22"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 23"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 24"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 25"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 26"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 27"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 28"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 29"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 30"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 31"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 32"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 33"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 34"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 35"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 36"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 37"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 38"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 39"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 40"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 41"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 42"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 43"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 44"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 45"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 46"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 47"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 48"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 49"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 50"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 51"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 52"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 53"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 54"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 55"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 56"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 57"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 58"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 59"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 60"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 61"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 62"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 63"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 64"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 65"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 66"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 67"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 68"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 69"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 70"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 71"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 72"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 73"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 74"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 75"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 76"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 77"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 78"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 79"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalReconcilerRebuiltDOMDecorators.test.ts::shared-key forest reshuffle, seed 80"
    ),
    arguments: 1...80)
  func forestReshuffle(seed: Int) throws {
    // Two different forests with shared keys: removed ancestors with
    // surviving descendants, ancestor inversions, moves in both render
    // orders, several rebuilds, and nodes moved while their old ancestor
    // renders.
    var state = UInt32(seed)
    func random(_ n: Int) -> Int {
      state = state &* 1_664_525 &+ 1_013_904_223
      return Int(state % UInt32(n))
    }
    let h = try RebuiltDOMHarness()
    let keys = try h.setUp {
      var nodes: [ElementNode] = []
      for i in 0..<24 {
        let node: ElementNode =
          random(3) == 0 ? try createTestUpdateDOMTrueHostNode() : try createTestElementNode()
        try node.append(try paragraph("item \(i)"))
        let parent = random(i + 1)
        try (parent == i ? getRoot() : nodes[parent]).append(node)
        nodes.append(node)
      }
      return nodes.map { $0.getKey() }
    }
    let previousKeys = stateKeys(h.editor)
    let changes = try h.update {
      var nodes = try keys.filter { _ in random(5) != 0 }.map {
        try nodeAt($0, as: ElementNode.self)
      }
      // Release all old parent links before building the new acyclic tree.
      for node in nodes { try node.clear() }
      try getRoot().clear()
      for i in stride(from: nodes.count - 1, to: 0, by: -1) {
        nodes.swapAt(i, random(i + 1))
      }
      for (i, node) in nodes.enumerated() {
        try node.append(try paragraph("next \(i)"))
        let parent = random(i + 1)
        try (parent == i ? getRoot() : nodes[parent]).append(node)
      }
    }
    try checkCommit(h.editor, previousKeys, changes)
  }
}
