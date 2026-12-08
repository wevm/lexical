import Lexical

// Port of packages/lexical-code-core/src/FlatStructureUtils.ts. Text is
// indexed by UTF-16 code unit, as in JS.

/// The last node of the run of CodeHighlightNodes and TabNodes next to
/// `anchor` in `direction`, or `anchor` itself.
private func getLastMatchingCodeNode(
  _ anchor: LexicalNode, _ direction: CaretDirection
) throws
  -> LexicalNode
{
  var matchingNode = anchor
  let first: SiblingCaret = getSiblingCaret(anchor, direction)
  var caret: SiblingCaret? = first
  while let current = caret, current.origin is CodeHighlightNode || current.origin is TabNode {
    matchingNode = current.origin
    caret = try current.getAdjacentCaret()
  }
  return matchingNode
}

/// `$getFirstCodeNodeOfLine(anchor)`.
public func getFirstCodeNodeOfLine(_ anchor: LexicalNode) throws -> LexicalNode {
  try getLastMatchingCodeNode(anchor, .previous)
}

/// `$getLastCodeNodeOfLine(anchor)`.
public func getLastCodeNodeOfLine(_ anchor: LexicalNode) throws -> LexicalNode {
  try getLastMatchingCodeNode(anchor, .next)
}

/// `$getCodeLineDirection(anchor)`: the direction of the first strong
/// character on the line, else the code block's own direction.
public func getCodeLineDirection(_ anchor: LexicalNode) throws -> ElementDirection? {
  let start = try getFirstCodeNodeOfLine(anchor)
  let end = try getLastCodeNodeOfLine(anchor)
  var node: LexicalNode? = start
  while let current = node {
    if current is CodeHighlightNode,
      let direction = getTextDirection(try current.getTextContent())
    {
      return direction
    }
    if current === end { break }
    node = try current.getNextSibling()
  }
  if let parent = try start.getParent() {
    let parentDirection = try parent.getDirection()
    if parentDirection == "ltr" || parentDirection == "rtl" { return parentDirection }
  }
  return nil
}

/// A node and an offset in it, from `$getStartOfCodeInLine`.
public struct CodeLinePoint {
  public var node: LexicalNode
  public var offset: Int
}

private let SPACE: UInt16 = 0x20

/// `$getStartOfCodeInLine(anchor, offset)`.
public func getStartOfCodeInLine(_ anchor: LexicalNode, _ offset: Int) throws -> CodeLinePoint? {
  var last: CodeLinePoint?
  var lastNonBlank: CodeLinePoint?
  var node: LexicalNode = anchor
  var nodeOffset = offset
  var nodeTextContent = Array(try anchor.getTextContent().utf16)

  while true {
    if nodeOffset == 0 {
      guard let prevSibling = try node.getPreviousSibling() else { break }
      try invariant(
        prevSibling is CodeHighlightNode || prevSibling is TabNode
          || prevSibling is LineBreakNode,
        "Expected a valid Code Node: CodeHighlightNode, TabNode, LineBreakNode")
      node = prevSibling
      if node is LineBreakNode {
        last = CodeLinePoint(node: node, offset: 1)
        break
      }
      nodeOffset = max(0, try node.getTextContentSize() - 1)
      nodeTextContent = Array(try node.getTextContent().utf16)
    } else {
      nodeOffset -= 1
    }
    let character = nodeOffset < nodeTextContent.count ? nodeTextContent[nodeOffset] : nil
    if node is CodeHighlightNode && character != SPACE {
      lastNonBlank = CodeLinePoint(node: node, offset: nodeOffset)
    }
  }
  // Anchor in the middle of code: move to the line beginning.
  if let lastNonBlank { return lastNonBlank }
  // Spaces, tabs or nothing ahead of the anchor.
  var codeCharacterAtAnchorOffset: UInt16?
  if try offset < anchor.getTextContentSize() {
    if anchor is CodeHighlightNode {
      codeCharacterAtAnchorOffset = Array(try anchor.getTextContent().utf16)[offset]
    }
  } else if let nextSibling = try anchor.getNextSibling() as? CodeHighlightNode {
    codeCharacterAtAnchorOffset = try nextSibling.getTextContent().utf16.first
  }
  if let codeCharacterAtAnchorOffset, codeCharacterAtAnchorOffset != SPACE {
    // Borderline whitespace and code: move to the line beginning.
    return last
  }
  return try findNextNonBlankInLine(anchor, offset) ?? last
}

private func findNextNonBlankInLine(
  _ anchor: LexicalNode, _ offset: Int
) throws
  -> CodeLinePoint?
{
  var node: LexicalNode = anchor
  var nodeOffset = offset
  var nodeTextContent = Array(try anchor.getTextContent().utf16)
  while true {
    if !(node is CodeHighlightNode) || nodeOffset == nodeTextContent.count {
      guard let next = try node.getNextSibling(), !(next is LineBreakNode) else { return nil }
      node = next
      if node is CodeHighlightNode {
        nodeOffset = 0
        nodeTextContent = Array(try node.getTextContent().utf16)
      }
    }
    if node is CodeHighlightNode {
      let character = nodeOffset < nodeTextContent.count ? nodeTextContent[nodeOffset] : nil
      if character != SPACE {
        return CodeLinePoint(node: node, offset: nodeOffset)
      }
      nodeOffset += 1
    }
  }
}

/// `$getEndOfCodeInLine(anchor)`.
public func getEndOfCodeInLine(_ anchor: LexicalNode) throws -> LexicalNode {
  let lastNode = try getLastCodeNodeOfLine(anchor)
  try invariant(!(lastNode is LineBreakNode), "Unexpected lineBreakNode in getEndOfCodeInLine")
  return lastNode
}

/// `$plainifyCodeContent(text)`: `text` as CodeHighlightNodes, TabNodes
/// and LineBreakNodes.
public func plainifyCodeContent(_ text: String) throws -> [LexicalNode] {
  var out: [LexicalNode] = []
  try tokenizeRawText(
    text,
    RawTextVisitor(
      linebreak: { out.append(try createLineBreakNode()) },
      tab: { out.append(try createTabNode()) },
      text: { out.append(try createCodeHighlightNode($0)) }))
  return out
}

/// `$outdentLeadingSpaces(node, tabSize, selection)`: removes up to
/// `tabSize` leading spaces from `node`, keeping the selection on the same
/// characters.
public func outdentLeadingSpaces(
  _ node: CodeHighlightNode, _ tabSize: Int, _ selection: RangeSelection
) throws -> Bool {
  if tabSize <= 0 { return false }
  let text = try node.getTextContent().utf16
  let leading = text.prefix { $0 == SPACE }.count
  if leading == 0 { return false }
  let stripCount = min(tabSize, leading)
  let lineKey = node.getKey()
  let oldAnchorOffset =
    selection.anchor.key == lineKey && selection.anchor.type == .text
    ? selection.anchor.offset : nil
  let oldFocusOffset =
    selection.focus.key == lineKey && selection.focus.type == .text
    ? selection.focus.offset : nil
  try node.spliceText(0, stripCount, "")
  if let oldAnchorOffset {
    try selection.anchor.set(lineKey, max(0, oldAnchorOffset - stripCount), .text)
  }
  if let oldFocusOffset {
    try selection.focus.set(lineKey, max(0, oldFocusOffset - stripCount), .text)
  }
  return true
}

/// `$copyNodeState(from, to)` of FlatStructureUtils.ts: gives `to` (a new
/// token) the NodeState of `from` (the old node its text came from), flat
/// states included, for the keys `to` does not hold already: what the
/// tokenizer set on the token, or its class sets when it is made, stays.
/// Text leaving a code block is copied the other way round (the
/// highlighter's own copy): there the old token's values win.
private func copyNodeStateToToken(_ from: LexicalNode, _ to: LexicalNode) throws {
  let json = try from.__state?.toJSON() ?? JSONObject()
  // The keys `to` already holds (what the tokenizer set on the token) stay
  // as they are.
  var held = Set<String>()
  if let own = try to.getLatest().__state {
    for (_, entry) in own.knownState { held.insert(entry.config.key) }
    for (key, _) in own.unknownState ?? JSONObject() { held.insert(key) }
  }
  let state = try getWritableNodeState(to)
  for (key, value) in json {
    if key == NODE_STATE_KEY, let nested = value.objectValue {
      for (nestedKey, nestedValue) in nested where !held.contains(nestedKey) {
        state.updateFromUnknown(nestedKey, nestedValue)
      }
    } else if !held.contains(key) {
      state.updateFromUnknown(key, value)
    }
  }
  // States the node knows by their StateConfig stay known on the copy (a
  // StateConfig not registered for the copy's class would otherwise be read
  // back as an unknown JSON value). As in the JSON: not a default value, and
  // the value of a key the copy's class has another StateConfig for stays
  // parsed with that one (above).
  if let fromState = from.__state {
    for (_, entry) in fromState.knownState {
      let config = entry.config
      if held.contains(config.key) || config.isEqualAny(entry.value, config.defaultAny) {
        continue
      }
      let registered = state.sharedNodeState.sharedConfigMap.get(config.key)
      if registered == nil || registered === config {
        state.updateFromKnown(config, entry.value)
      }
    }
  }
}

/// `hasNodeState(node)`: whether `node` has NodeState (such as comment ids
/// or a suggestion).
package func hasNodeState(_ node: LexicalNode) throws -> Bool {
  // What `toJSON()` would hold, read without building it: this runs on
  // every token of a block on each keystroke.
  guard let state = node.__state else { return false }
  for (_, entry) in state.knownState
  where !entry.config.isEqualAny(entry.value, entry.config.defaultAny) {
    return true
  }
  guard let unknown = state.unknownState, !unknown.keys.isEmpty else { return false }
  return unknown.keys.contains { key in
    !state.knownState.contains { $0.1.config.key == key }
  }
}

/// `nodeStateValues(node)`: the NodeState values of `node` by key, as JSON,
/// whichever way its class stores each, and the keys it stores flat.
private func nodeStateValues(
  _ node: LexicalNode
) throws -> (
  flat: Set<String>, values: [String: JSONValue]
) {
  var flat = Set<String>()
  var values: [String: JSONValue] = [:]
  for (key, value) in try node.__state?.toJSON() ?? JSONObject() {
    if key == NODE_STATE_KEY, let nested = value.objectValue {
      for (nestedKey, nestedValue) in nested { values[nestedKey] = nestedValue }
    } else {
      flat.insert(key)
      values[key] = value
    }
  }
  return (flat, values)
}

/// `$addsToCodeToken(prev, next)`: whether `next`, a new token with the same
/// text and highlight type as `prev`, adds to it without losing any of it:
/// `next` is of `prev`'s class with the same fields, or of an app's own
/// subclass where `prev` is a stock CodeHighlightNode; it has `prev`'s
/// format, style and every NodeState value `prev` has; and it has a class or
/// a NodeState value of its own besides.
private func addsToCodeToken(_ prev: CodeHighlightNode, _ next: CodeHighlightNode) throws -> Bool {
  let sameClass = type(of: next) == type(of: prev)
  if sameClass ? try !hasNodeState(next) : prev.getType() != CodeHighlightNode.getType() {
    return false
  }
  if try next.getFormat() != prev.getFormat() || next.getStyle() != prev.getStyle()
    || next.getDetail() != prev.getDetail() || next.getMode() != prev.getMode()
  {
    return false
  }
  let prevState = try nodeStateValues(prev)
  let nextState = try nodeStateValues(next)
  let adds = !sameClass || nextState.values.keys.contains { prevState.values[$0] == nil }
  if !adds {
    return false
  }
  for (key, value) in prevState.values where nextState.values[key] != value {
    return false
  }
  if sameClass {
    // The fields of the class: every key of either JSON but its type and
    // its NodeState (nested, or a key the class declares flat).
    let prevJSON = try prev.exportJSON()
    let nextJSON = try next.exportJSON()
    var keys: [String] = []
    for (key, _) in prevJSON { keys.append(key) }
    for (key, _) in nextJSON where !prevJSON.has(key) { keys.append(key) }
    for key in keys
    where key != "type" && key != NODE_STATE_KEY && !prevState.flat.contains(key)
      && !nextState.flat.contains(key) && prevJSON[key] != nextJSON[key]
    {
      return false
    }
  }
  return true
}

/// `$replaceCodeTokensAddedTo(prevNodes, nextNodes, from, to)`: for a
/// highlighter that tokenizes a code block again, once it compared the
/// block's children `prevNodes` with the new tokens `nextNodes` and keeps
/// the children before `from` and from `to` on: each kept child that its new
/// token adds to, without losing any of it, is replaced by the new token,
/// one for one (an app's tokenizer making its own CodeHighlightNode
/// subclass, or setting NodeState on its tokens). A selection point on a
/// replaced child goes to its new token at the same offset. Returns whether
/// any child was replaced.
@discardableResult
package func replaceCodeTokensAddedTo(
  _ prevNodes: [LexicalNode], _ nextNodes: [LexicalNode], _ from: Int, _ to: Int
) throws -> Bool {
  var replaced = false
  func replace(_ prev: LexicalNode, _ next: LexicalNode) throws {
    if let prev = prev as? CodeHighlightNode, let next = next as? CodeHighlightNode,
      next !== prev, try addsToCodeToken(prev, next)
    {
      try prev.replace(next)
      replaced = true
    }
  }
  for i in 0..<from {
    try replace(prevNodes[i], nextNodes[i])
  }
  if prevNodes.count - to >= 1 {
    for i in 1...(prevNodes.count - to) {
      try replace(prevNodes[prevNodes.count - i], nextNodes[nextNodes.count - i])
    }
  }
  return replaced
}

/// `$keepCodeNodeState(prevNodes, nextNodes)`: for a highlighter that
/// tokenizes a code block again, `nextNodes`, the new tokens of the text of
/// `prevNodes` (the block's children), with the NodeState of `prevNodes`
/// kept (such as comment ids or a suggestion). A token is split at the
/// boundaries of each node with NodeState, and each part is a copy of the
/// token with the NodeState of the node its text came from, for the keys the
/// token does not hold. A new tab or line break gets the NodeState of the
/// tab or line break at the same offset in `prevNodes`. Returns `nextNodes`
/// itself when no node of `prevNodes` has NodeState.
package func keepCodeNodeState(
  _ prevNodes: [LexicalNode], _ nextNodes: [LexicalNode]
) throws -> [LexicalNode] {
  // The common case, on every keystroke in code: no NodeState at all.
  if try !prevNodes.contains(where: hasNodeState) {
    return nextNodes
  }
  var spans: [(end: Int, node: LexicalNode, start: Int)] = []
  // The tabs and line breaks with NodeState, by their offset.
  var breaks: [Int: LexicalNode] = [:]
  var at = 0
  for node in prevNodes {
    let size = try node.getTextContentSize()
    if try hasNodeState(node) {
      if node is TabNode || node is LineBreakNode {
        breaks[at] = node
      } else if size > 0, node is TextNode {
        spans.append((at + size, node, at))
      }
    }
    at += size
  }
  if spans.isEmpty && breaks.isEmpty {
    return nextNodes
  }
  var out: [LexicalNode] = []
  var next = 0
  at = 0
  for node in nextNodes {
    let size = try node.getTextContentSize()
    let start = at
    let end = at + size
    at = end
    while next < spans.count && spans[next].end <= start {
      next += 1
    }
    if let prevBreak = breaks[start],
      (node is TabNode && prevBreak is TabNode)
        || (node is LineBreakNode && prevBreak is LineBreakNode)
    {
      try copyNodeStateToToken(prevBreak, node)
      out.append(node)
      continue
    }
    guard let token = node as? CodeHighlightNode, next < spans.count, spans[next].start < end
    else {
      out.append(node)
      continue
    }
    let text = Array(try token.getTextContent().utf16)
    var pos = start
    var k = next
    while pos < end {
      let span = k < spans.count && spans[k].start < end ? spans[k] : nil
      var partEnd = end
      var from: LexicalNode?
      if let span, pos < span.start {
        partEnd = span.start
      } else if let span {
        partEnd = min(end, span.end)
        from = span.node
      }
      var part: CodeHighlightNode = token
      if partEnd - pos != size {
        // A part of the token: the same class as the token, with its fields
        // and the NodeState the tokenizer gave it (not reset).
        part = try copyNode(token, skipReset: true)
        try part.setTextContent(
          String(decoding: text[(pos - start)..<(partEnd - start)], as: UTF16.self))
      }
      if let from, let span {
        try copyNodeStateToToken(from, part)
        if partEnd == span.end { k += 1 }
      }
      out.append(part)
      pos = partEnd
    }
  }
  return out
}
