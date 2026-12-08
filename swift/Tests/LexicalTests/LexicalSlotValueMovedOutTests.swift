import LexicalTesting
import Testing

@testable import Lexical

// Port of the model half of src/__tests__/unit/LexicalSlotValueMovedOut.test.ts:
// a slot value moved out of its slot in the update that removes the slot
// (or its host, or gives the slot another value) commits without an error,
// every node keeps its record in the reconciler's key map (which stands for
// its DOM), removed nodes leave it, and the moved value is neither destroyed
// nor created. `Host` is `TestElementNode`, `RebuiltHost`
// `TestUpdateDOMTrueHostNode` and `DecoratorHost` a block `TestDecoratorNode`.
// Upstream's comparison with a fresh render's HTML and the tests of mounted
// slot containers and of the root element's place in the page are dom-only.

private func text(_ text: String) throws -> ParagraphNode {
  try createParagraphNode().append(try createTextNode(text))
}

private func hostWith(_ content: String) throws -> TestElementNode {
  try createTestElementNode().append(try text(content))
}

private func nodeAt<T: LexicalNode>(_ key: NodeKey, as type: T.Type = LexicalNode.self) throws -> T
{
  try #require(getNodeByKey(key) as? T)
}

private func replaceRoot(_ nodes: LexicalNode...) throws {
  let root = try getRoot().clear()
  for node in nodes { try root.append(node) }
}

private func assertAttached(_ editor: Editor) {
  for key in stateKeys(editor) {
    #expect(hasDOM(editor, key), "\(key) has a DOM")
  }
}

struct SlotMovedOutCase: CustomTestStringConvertible, Sendable {
  enum Target: Sendable { case new, existing, rebuilt }
  enum Into: Sendable { case child, newSlot, replacedSlotValue }
  enum Leaves: Sendable { case slotRemoved, hostRemoved, slotGetsANewValue }
  let newPlaceFirst: Bool
  let target: Target
  let into: Into
  let leaves: Leaves
  var testDescription: String { "\(newPlaceFirst) \(target) \(into) \(leaves)" }

  static let all: [SlotMovedOutCase] = [true, false].flatMap { first in
    [Target.new, .existing, .rebuilt].flatMap { target in
      [Into.child, .newSlot, .replacedSlotValue].flatMap { into in
        [Leaves.slotRemoved, .hostRemoved, .slotGetsANewValue].map {
          SlotMovedOutCase(newPlaceFirst: first, target: target, into: into, leaves: $0)
        }
      }
    }
  }
}

@Suite(.serialized) struct LexicalSlotValueMovedOutTests {
  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a child, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a child, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a child, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a new slot, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a new slot, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a new slot, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a replaced slot value, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a replaced slot value, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a new element as a replaced slot value, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a child, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a child, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a child, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a new slot, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a new slot, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a new slot, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a replaced slot value, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a replaced slot value, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a existing element as a replaced slot value, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a child, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a child, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a child, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a new slot, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a new slot, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a new slot, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a replaced slot value, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a replaced slot value, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > new place first, into a rebuilt element as a replaced slot value, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a child, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a child, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a child, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a new slot, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a new slot, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a new slot, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a replaced slot value, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a replaced slot value, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a new element as a replaced slot value, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a child, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a child, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a child, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a new slot, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a new slot, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a new slot, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a replaced slot value, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a replaced slot value, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a existing element as a replaced slot value, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a child, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a child, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a child, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a new slot, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a new slot, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a new slot, slot gets a new value"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a replaced slot value, slot removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a replaced slot value, host removed"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a slot value moved out of its slot in one update > old host first, into a rebuilt element as a replaced slot value, slot gets a new value"
    ),
    arguments: SlotMovedOutCase.all)
  func movedOut(_ c: SlotMovedOutCase) throws {
    let h = try RebuiltDOMHarness(createEditor: true)
    var (a, t, value) = try h.setUp {
      let a = try hostWith("a")
      let value = try text("moved")
      try setSlot(a, "s0", value)
      let t: ElementNode =
        c.target == .rebuilt ? try createTestUpdateDOMTrueHostNode() : try createTestElementNode()
      try t.append(try text("t"))
      if c.into == .replacedSlotValue {
        try setSlot(t, "s1", try text("replaced"))
      }
      let tail = try text("tail")
      if c.target == .new {
        try replaceRoot(a, tail)
      } else if c.newPlaceFirst {
        try replaceRoot(t, a, tail)
      } else {
        try replaceRoot(a, t, tail)
      }
      return (a.getKey(), t.getKey(), value.getKey())
    }
    let changes = try h.update {
      let aNode = try nodeAt(a, as: ElementNode.self)
      let valueNode = try nodeAt(value)
      let tNode: ElementNode
      if c.target == .new {
        tNode = try hostWith("t")
        if c.newPlaceFirst {
          try aNode.insertBefore(tNode)
        } else {
          try aNode.insertAfter(tNode)
        }
        t = tNode.getKey()
      } else {
        tNode = try nodeAt(t, as: ElementNode.self)
      }
      try removeSlot(aNode, "s0")
      if c.leaves == .slotGetsANewValue {
        try setSlot(aNode, "s0", try text("new value"))
      }
      switch c.into {
      case .child: try tNode.append(valueNode)
      case .newSlot: try setSlot(tNode, "s2", valueNode)
      case .replacedSlotValue: try setSlot(tNode, "s1", valueNode)
      }
      if c.leaves == .hostRemoved {
        try aNode.remove()
      }
    }
    // Removed nodes leave the key map, also under an element built anew
    // (upstream leaves that one alone; meta/lexical#9773 fixed it).
    #expect(staleKeys(h.editor) == [])
    assertAttached(h.editor)
    try checkMap(h.editor)
    // The moved value is neither destroyed nor created again.
    #expect(changes.get(value) != "destroyed")
    #expect(changes.get(value) != "created")
    // A later update that inserts next to the new place works.
    let target = t
    try h.update { try nodeAt(target).insertBefore(try text("later")) }
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a decorator slot value moved into an element rendered before its old host keeps that element and its own DOM"
    ))
  func decoratorValueMovedIntoEarlierElement() throws {
    let h = try RebuiltDOMHarness(createEditor: true)
    let keys = try h.setUp {
      let host = try hostWith("a")
      let dest = try createTestElementNode().append(try text("destination"))
      let value = try createTestDecoratorNode().setIsInline(false)
      try setSlot(host, "s0", value)
      try replaceRoot(dest, host, try text("tail"))
      return [host.getKey(), dest.getKey(), value.getKey()]
    }
    let destDOM = domOf(h.editor, keys[1])
    let valueDOM = domOf(h.editor, keys[2])
    try h.update {
      try removeSlot(try nodeAt(keys[0]), "s0")
      try nodeAt(keys[1], as: ElementNode.self).append(try nodeAt(keys[2]))
    }
    #expect(domOf(h.editor, keys[1]) === destDOM)
    #expect(domOf(h.editor, keys[2]) === valueDOM)
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::slot values swapped in one update > between two slots of one host"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::slot values swapped in one update > between two hosts, the later host first in the update"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::slot values swapped in one update > between two hosts, the earlier host first in the update"
    ), arguments: 0..<3)
  func slotValuesSwapped(shape: Int) throws {
    let h = try RebuiltDOMHarness(createEditor: true)
    let keys = try h.setUp {
      let first = try hostWith("first")
      let second = shape == 0 ? first : try hostWith("second")
      let v = try text("v")
      let w = try text("w")
      try setSlot(first, "s0", v)
      try setSlot(second, "s1", w)
      if shape == 0 {
        try replaceRoot(first, try text("tail"))
      } else {
        try replaceRoot(first, second, try text("tail"))
      }
      return [first.getKey(), second.getKey(), v.getKey(), w.getKey()]
    }
    let vDOM = domOf(h.editor, keys[2])
    let wDOM = domOf(h.editor, keys[3])
    try h.update {
      let first = try nodeAt(keys[0])
      let second = try nodeAt(keys[1])
      if shape == 1 {
        try removeSlot(second, "s1")
        try removeSlot(first, "s0")
      } else {
        try removeSlot(first, "s0")
        try removeSlot(second, "s1")
      }
      try setSlot(first, "s0", try nodeAt(keys[3]))
      try setSlot(second, "s1", try nodeAt(keys[2]))
    }
    #expect(domOf(h.editor, keys[2]) === vDOM)
    #expect(domOf(h.editor, keys[3]) === wDOM)
    try checkMap(h.editor)
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalSlotValueMovedOut.test.ts::a new element rendered before the old host that is removed in the same update keeps its DOM"
    ))
  func newElementBeforeRemovedHost() throws {
    let h = try RebuiltDOMHarness(createEditor: true)
    let keys = try h.setUp {
      let x = try text("x")
      let host = try hostWith("a")
      let value = try text("moved")
      try setSlot(host, "s0", value)
      try replaceRoot(x, host, try text("tail"))
      return [x.getKey(), host.getKey(), value.getKey()]
    }
    let t = try h.setUp {
      let host = try nodeAt(keys[1])
      let t = try hostWith("t")
      try nodeAt(keys[0]).insertBefore(t)
      try removeSlot(host, "s0")
      try t.append(try nodeAt(keys[2]))
      try host.remove()
      return t.getKey()
    }
    #expect(hasDOM(h.editor, t))
    try checkMap(h.editor)
  }
}
