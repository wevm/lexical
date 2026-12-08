import Lexical
import LexicalExtension
import LexicalTesting
import Testing

// Port of packages/lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts.

// root -> paragraph "Before"
//      -> host paragraph with slots 'aside' ("Aside"), 'title' ("Title",
//         whose paragraph has slot 'note' ("Note")) and children paragraphs
//         "Body" and "More"
//      -> decorator with slots 'caption' ("Caption") and 'credit' ("Credit")
private final class Keys: @unchecked Sendable {
  var keys: [String: NodeKey] = [:]
}

private func buildEditor() throws -> (Editor, Keys) {
  let keys = Keys()
  let editor = try buildEditorFromExtensions(
    defineExtension(
      name: "[caret-across-slots]",
      nodes: { [.klass(TestShadowRootNode.self), .klass(TestDecoratorNode.self)] }))
  try editor.update(discrete: true) {
    func slotValue(_ name: String, _ text: String) throws -> LexicalNode {
      let value = try createTestShadowRootNode()
      let textNode = try createTextNode(text)
      let paragraph = try createParagraphNode().append(textNode)
      try value.append(paragraph)
      keys.keys[name] = value.getKey()
      keys.keys["\(name)Paragraph"] = paragraph.getKey()
      keys.keys["\(name)Text"] = textNode.getKey()
      return value
    }
    func paragraph(_ name: String, _ text: String) throws -> ParagraphNode {
      let textNode = try createTextNode(text)
      let paragraph = try createParagraphNode().append(textNode)
      keys.keys[name] = paragraph.getKey()
      keys.keys["\(name)Text"] = textNode.getKey()
      return paragraph
    }
    let host = try createParagraphNode().append(
      paragraph("body", "Body"), paragraph("more", "More"))
    let title = try slotValue("title", "Title")
    // A slot nested in a slot value: on the title's paragraph.
    let note = try slotValue("note", "Note")
    try setSlot(try #require(try getNodeByKey(keys.keys["titleParagraph"]!)), "note", note)
    try setSlot(host, "title", title)
    try setSlot(host, "aside", slotValue("aside", "Aside"))
    let decorator = try createTestDecoratorNode().setIsInline(false)
    try setSlot(decorator, "credit", slotValue("credit", "Credit"))
    try setSlot(decorator, "caption", slotValue("caption", "Caption"))
    try getRoot().clear().append(paragraph("before", "Before"), host, decorator)
    keys.keys["host"] = host.getKey()
    keys.keys["decorator"] = decorator.getKey()
  }
  return (editor, keys)
}

/// `$node(name)`, by key.
private func node(_ keys: Keys, _ name: String) throws -> LexicalNode {
  if name == "root" { return try getRoot() }
  let key = try #require(keys.keys[name])
  return try #require(try getNodeByKey(key))
}

private func text(_ keys: Keys, _ name: String, _ offset: Int) throws -> PointCaret {
  try getTextPointCaret(
    try #require(try node(keys, "\(name)Text") as? TextNode), .next, offset)
}

/// A result as a comparable description: its type, then each node's key or
/// slot name.
private func describe(_ result: CommonAncestorAcrossSlotsResult?) -> [String] {
  guard let result else { return ["null"] }
  switch result {
  case .same(let c): return ["same", c.getKey()]
  case .ancestor(let c): return ["ancestor", c.getKey()]
  case .descendant(let c): return ["descendant", c.getKey()]
  case .branch(let c, let a, let b): return ["branch", c.getKey(), a.getKey(), b.getKey()]
  case .slotAncestor(let c, let b, let bSlot):
    return ["slot-ancestor", c.getKey(), b.getKey(), bSlot]
  case .slotDescendant(let c, let a, let aSlot):
    return ["slot-descendant", c.getKey(), a.getKey(), aSlot]
  case .slotBranch(let c, let a, let aSlot, let b, let bSlot):
    return ["slot-branch", c.getKey(), a.getKey(), aSlot ?? "null", b.getKey(), bSlot ?? "null"]
  }
}

private func describe(_ result: CommonAncestorResult?) -> [String] {
  guard let result else { return ["null"] }
  switch result {
  case .same(let c): return ["same", c.getKey()]
  case .ancestor(let c): return ["ancestor", c.getKey()]
  case .descendant(let c): return ["descendant", c.getKey()]
  case .branch(let c, let a, let b): return ["branch", c.getKey(), a.getKey(), b.getKey()]
  }
}

private func across(_ keys: Keys, _ a: String, _ b: String) throws -> [String] {
  describe(try getCommonAncestorAcrossSlots(node(keys, a), node(keys, b)))
}

struct PlainShapeCase: Sendable, CustomTestStringConvertible {
  let label: String
  let a: String
  let b: String
  let type: String
  var testDescription: String { label }

  static let all = [
    PlainShapeCase(label: "the same node", a: "bodyText", b: "bodyText", type: "same"),
    PlainShapeCase(label: "two children of one parent", a: "body", b: "more", type: "branch"),
    PlainShapeCase(
      label: "an element host and its child", a: "host", b: "bodyText", type: "ancestor"),
    PlainShapeCase(
      label: "a child and its element host", a: "bodyText", b: "host", type: "descendant"),
  ]
}

@Suite struct LexicalCaretAcrossSlotsTests {
  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns the CommonAncestorResult shape for the same node"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns the CommonAncestorResult shape for two children of one parent"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns the CommonAncestorResult shape for an element host and its child"
    ),
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns the CommonAncestorResult shape for a child and its element host"
    ),
    arguments: PlainShapeCase.all)
  func plainShape(_ testCase: PlainShapeCase) throws {
    let (editor, keys) = try buildEditor()
    try editor.read {
      let a = try node(keys, testCase.a)
      let b = try node(keys, testCase.b)
      let result = describe(try getCommonAncestorAcrossSlots(a, b))
      #expect(result.first == testCase.type)
      #expect(result == describe(try getCommonAncestor(a, b)))
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns slot-ancestor with the slot name for a host and its slot content"
    ))
  func slotAncestor() throws {
    let (editor, keys) = try buildEditor()
    try editor.read {
      let result1 = try across(keys, "host", "titleText")
      #expect(
        result1 == ["slot-ancestor", keys.keys["host"]!, keys.keys["title"]!, "title"])
      let result2 = try across(keys, "decorator", "caption")
      #expect(
        result2 == ["slot-ancestor", keys.keys["decorator"]!, keys.keys["caption"]!, "caption"])
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns plain results for slot content below the common ancestor"
    ))
  func plainBelowCommonAncestor() throws {
    let (editor, keys) = try buildEditor()
    try editor.read {
      let result3 = try across(keys, "root", "captionText")
      #expect(
        result3 == ["ancestor", "root"])
      let result4 = try across(keys, "captionText", "noteText")
      #expect(
        result4 == ["branch", "root", keys.keys["decorator"]!, keys.keys["host"]!])
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > reports the slot crossed last, at the common ancestor"
    ))
  func slotCrossedLast() throws {
    let (editor, keys) = try buildEditor()
    try editor.read {
      let result5 = try across(keys, "host", "noteText")
      #expect(
        result5 == ["slot-ancestor", keys.keys["host"]!, keys.keys["title"]!, "title"])
      let result6 = try across(keys, "titleText", "noteText")
      #expect(
        result6 == [
          "slot-branch", keys.keys["titleParagraph"]!, keys.keys["titleText"]!, "null",
          keys.keys["note"]!, "note",
        ])
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns slot-descendant with the slot name for slot content and its host"
    ))
  func slotDescendant() throws {
    let (editor, keys) = try buildEditor()
    try editor.read {
      let result7 = try across(keys, "captionText", "decorator")
      #expect(
        result7 == ["slot-descendant", keys.keys["decorator"]!, keys.keys["caption"]!, "caption"])
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns slot-branch for two slots, or a slot and a child, of one host"
    ))
  func slotBranch() throws {
    let (editor, keys) = try buildEditor()
    try editor.read {
      let result8 = try across(keys, "asideText", "titleText")
      #expect(
        result8 == [
          "slot-branch", keys.keys["host"]!, keys.keys["aside"]!, "aside", keys.keys["title"]!,
          "title",
        ])
      let result9 = try across(keys, "moreText", "asideText")
      #expect(
        result9 == [
          "slot-branch", keys.keys["host"]!, keys.keys["more"]!, "null", keys.keys["aside"]!,
          "aside",
        ])
      let result10 = try across(keys, "creditText", "captionText")
      #expect(
        result10 == [
          "slot-branch", keys.keys["decorator"]!, keys.keys["credit"]!, "credit",
          keys.keys["caption"]!, "caption",
        ])
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots > returns null for nodes with no common ancestor"
    ))
  func noCommonAncestor() throws {
    let (editor, keys) = try buildEditor()
    try editor.update(discrete: true) {
      let detached = try createTextNode("detached")
      #expect(try getCommonAncestorAcrossSlots(detached, node(keys, "titleText")) == nil)
    }
  }

  // Upstream checks TypeScript's narrowing; each case here holds the nodes
  // passed in.
  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$getCommonAncestorAcrossSlots result types > keep the argument types"
    ))
  func resultTypes() throws {
    let (editor, keys) = try buildEditor()
    try editor.read {
      let host = try #require(try node(keys, "host") as? ParagraphNode)
      let text = try #require(try node(keys, "titleText") as? TextNode)
      guard
        case .slotAncestor(let commonAncestor, _, _)? = try getCommonAncestorAcrossSlots(host, text)
      else {
        Issue.record("expected slot-ancestor")
        return
      }
      #expect(commonAncestor === host)
      guard
        case .slotDescendant(let reverseAncestor, _, _)? = try getCommonAncestorAcrossSlots(
          text, host)
      else {
        Issue.record("expected slot-descendant")
        return
      }
      #expect(reverseAncestor === host)
      guard case .same(let same)? = try getCommonAncestorAcrossSlots(text, text) else {
        Issue.record("expected same")
        return
      }
      #expect(same === text)
      guard
        case .slotBranch(_, let side, _, _, _)? = try getCommonAncestorAcrossSlots(
          text, node(keys, "noteText"))
      else {
        Issue.record("expected slot-branch")
        return
      }
      #expect(side === text)
    }
  }

  @Test(
    .upstream(
      "lexical/src/__tests__/unit/LexicalCaretAcrossSlots.test.ts::$comparePointCaretNextAcrossSlots > orders points before a host, in its slots in slot order, in its children, and after it"
    ))
  func ordersPointsAcrossSlots() throws {
    let (editor, keys) = try buildEditor()
    try editor.read {
      func element(_ name: String) throws -> ElementNode {
        try #require(try node(keys, name) as? ElementNode)
      }
      let host = try element("host")
      let ordered: [(String, PointCaret)] = [
        ("before", try text(keys, "before", 2)),
        ("aside child caret", try getChildCaret(element("aside"), .next)),
        ("aside start", try text(keys, "aside", 0)),
        ("aside end", try text(keys, "aside", 5)),
        ("aside sibling caret", try getSiblingCaret(node(keys, "aside"), .next)),
        ("note", try text(keys, "note", 1)),
        ("title paragraph child caret", try getChildCaret(element("titleParagraph"), .next)),
        ("title", try text(keys, "title", 1)),
        ("host child caret", getChildCaret(host, .next)),
        ("body", try text(keys, "body", 1)),
        ("more", try text(keys, "more", 1)),
        ("host sibling caret", getSiblingCaret(host, .next)),
        ("caption child caret", try getChildCaret(element("caption"), .next)),
        ("caption", try text(keys, "caption", 1)),
        ("caption sibling caret", try getSiblingCaret(node(keys, "caption"), .next)),
        ("credit", try text(keys, "credit", 1)),
        ("decorator sibling caret", try getSiblingCaret(node(keys, "decorator"), .next)),
      ]
      for (i, (aLabel, a)) in ordered.enumerated() {
        for (j, (bLabel, b)) in ordered.enumerated() {
          let expected = i < j ? -1 : i > j ? 1 : 0
          #expect(
            [aLabel, bLabel, String(describing: try comparePointCaretNextAcrossSlots(a, b))]
              == [aLabel, bLabel, String(describing: Optional(expected))])
        }
      }
    }
  }
}
