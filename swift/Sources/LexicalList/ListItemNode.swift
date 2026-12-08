import Lexical

// Port of packages/lexical-list/src/LexicalListItemNode.ts.

/// `$pointsAround(parent, items)`: for the selection's element points in
/// `parent`, which holds the consecutive `items`, what puts each of them
/// back once the items are moved into a list inserted in their place.
private func pointsAround(
  _ parent: ElementNode, _ items: [LexicalNode]
) throws
  -> ((ListNode) throws -> Void)?
{
  guard let selection = try getSelection() as? RangeSelection else { return nil }
  let parentKey = parent.getKey()
  let first = try items[0].getIndexWithinParent()
  let saved = [selection.anchor, selection.focus]
    .filter { $0.type == .element && $0.key == parentKey }
    .map { (offset: $0.offset, point: $0) }
  if saved.isEmpty {
    return nil
  }
  return { _ in
    for (offset, point) in saved {
      if offset <= first {
        try point.set(parentKey, offset, .element)
      } else if offset < first + items.count {
        let item = items[offset - first - 1] as! ElementNode
        try point.set(item.getKey(), item.getChildrenSize(), .element)
      } else {
        try point.set(parentKey, offset - items.count + 1, .element)
      }
    }
  }
}

/// Marks a task item of a bullet or number list, and whether it is checked.
/// GFM decides per item whether it is a task (`- [x] done` next to
/// `- plain`), and a task list can be ordered. A ListItemNode's `checked`
/// only means something in a check list, where every item is a task, so a
/// task item of any other list keeps its checkbox here instead. See
/// `getTaskListItemChecked` and `setTaskListItemChecked`.
nonisolated(unsafe) private let taskListItemState = createState(
  "listTaskItem",
  parse: { v -> String in
    let value = v?.stringValue
    return value == "checked" || value == "unchecked" ? value! : ""
  })

/// The deepest list nesting `setIndent` will walk to, which bounds the work
/// an untrusted `indent` could otherwise make.
private let MAX_LIST_ITEM_INDENT: Double = 128

/// `ListItemNode`: an `<li>`.
open class ListItemNode: ElementNode, NodeStructureLiftHook {
  public var __value: Int = 1
  public var __checked: Bool?

  open override class func config() throws -> NodeConfig? {
    try NodeConfig(
      ListItemNode.self, type: "listitem", extends: ElementNode.self,
      json: [
        // getChecked computes from the parent list's type; setChecked is a
        // bare field write.
        SchemaField(
          "checked", optional(booleanValue()), of: ListItemNode.self,
          get: { try $0.getChecked().map(JSONValue.bool) },
          set: { $0.__checked = $1?.boolValue }),
        // Bounds the inherited field: applying it nests or unwraps one whole
        // list per level. Derived: getIndent() computes it from the nesting.
        SchemaField(
          "indent",
          numberValue(0, integer: true, min: 0, max: MAX_LIST_ITEM_INDENT, clamp: true),
          of: ListItemNode.self, get: { try .int($0.getIndent()) },
          set: { try $0.setIndent(clampedInt($1?.numberValue ?? 0)) }, derived: true),
        // Derived: the list renumbers its items.
        SchemaField("value", numberValue(1), field: \ListItemNode.__value, derived: true),
      ],
      transform: { node in try listItemTransform(node as! ListItemNode) },
      children: .list([.inline, .klass(ListNode.self)]))
  }

  open override class func importDOM() -> DOMConversionMap? {
    ["li": { _ in DOMConversion(priority: 0, convertListItemElement) }]
  }

  /// `new ListItemNode(value, checked, key)`.
  public convenience init(_ value: Int = 1, checked: Bool? = nil, key: NodeKey? = nil) throws {
    try self.init(key: key)
    __value = value
    __checked = checked
  }

  /// `checked` is an accessor property, which the schema does not carry
  /// across a clone.
  open override func afterCloneFrom(_ prevNode: LexicalNode) throws {
    try super.afterCloneFrom(prevNode)
    let prev = prevNode as! ListItemNode
    __value = prev.__value
    __checked = prev.__checked
  }

  // View

  open override func createDOM(_ config: EditorConfig, _ editor: Editor? = nil) throws -> DOMElement
  {
    let element = getDocument().createElement("li")
    try updateListItemDOM(nil, element, config)
    return element
  }

  open func updateListItemDOM(
    _ prevNode: ListItemNode?, _ dom: DOMElement, _ config: EditorConfig
  ) throws {
    try updateListItemChecked(dom, self, prevNode)
    try updateListItemValueDOM(dom, self)
    try setListItemThemeClassNames(dom, config.theme, self)
    let prevStyle = prevNode?.__style ?? ""
    let nextStyle = __style
    if prevStyle != nextStyle {
      setDOMStyleFromCSS(dom.style, nextStyle, prevStyle)
    }
    applyMarkerStyles(dom, self, prevNode)
  }

  open override func updateDOM(
    _ prevNode: LexicalNode, _ dom: DOMElement, _ config: EditorConfig
  ) throws -> Bool {
    try updateListItemDOM(prevNode as? ListItemNode, dom, config)
    // JS also re-decides the next item's `value` here when this item's
    // number changed (`$updateNextListItemValueDOM`), for an item the
    // reconciler leaves alone. The port keeps no DOM between commits.
    return false
  }

  open override func exportDOM(_ editor: Editor) throws -> DOMExportOutput {
    // Exported HTML keeps every item's value, so pasted lists number as
    // before, written where `createDOM` always wrote it.
    let context = ThreadContext.current
    let wasExporting = context.exportingListItemValues
    context.exportingListItemValues = true
    defer { context.exportingListItemValues = wasExporting }
    let element = try createDOM(editor._config)
    let formatType = try getFormatType()
    if !formatType.isEmpty {
      element.style.setProperty("text-align", formatType)
    }
    if let direction = try getDirection(), !direction.isEmpty {
      element.dir = direction
    }
    if try isNestedListNode(self) {
      return DOMExportOutput(
        element: element,
        after: { containerElement in
          if let container = containerElement as? DOMElement,
            let prevSibling = container.previousElementSibling, prevSibling.nodeName == "LI"
          {
            while let child = container.firstChild {
              prevSibling.append(child)
            }
            container.remove()
          }
          return containerElement
        })
    }
    return DOMExportOutput(element: element)
  }

  // Mutation

  @discardableResult
  open override func append(contentsOf nodes: [LexicalNode]) throws -> Self {
    for node in nodes {
      if let element = node as? ElementNode, try canMergeWith(element) {
        try append(contentsOf: element.getChildren())
        try element.remove()
      } else {
        try super.append(contentsOf: [node])
      }
    }
    return self
  }

  @discardableResult
  open override func replace<N: LexicalNode>(
    _ replaceWithNode: N, includeChildren: Bool = false
  )
    throws -> N
  {
    if isListItemNode(replaceWithNode) {
      return try super.replace(replaceWithNode)
    }
    try setIndent(0)
    guard let list = try getParentOrThrow() as? ListNode else {
      return replaceWithNode
    }
    if list.__first == getKey() {
      try list.insertBefore(replaceWithNode)
    } else if list.__last == getKey() {
      try list.insertAfter(replaceWithNode)
    } else {
      // Split the list.
      let newList = try copyNode(list)
      var nextSibling = try getNextSibling()
      while let nodeToAppend = nextSibling {
        nextSibling = try nodeToAppend.getNextSibling()
        try newList.append(nodeToAppend)
      }
      try list.insertAfter(replaceWithNode)
      try replaceWithNode.insertAfter(newList)
    }
    let toReplaceKey = __key
    var prevSizeBeforeChildrenTransfer = 0
    if includeChildren {
      guard let element = replaceWithNode as? ElementNode else {
        throw LexicalError("includeChildren should only be true for ElementNodes")
      }
      prevSizeBeforeChildrenTransfer = try element.getChildrenSize()
      try element.splice(prevSizeBeforeChildrenTransfer, 0, getChildren())
      // LexicalNode.replace remaps element points on the replaced node; this
      // override skips it, and remove() below would move them to a sibling.
      if let selection = try getSelection() as? RangeSelection {
        for point in [selection.anchor, selection.focus]
        where point.key == toReplaceKey && point.type == .element {
          try point.set(
            element.getKey(), prevSizeBeforeChildrenTransfer + point.offset, .element)
        }
      }
    }
    try remove()
    if try list.getChildrenSize() == 0 {
      try list.remove()
    }
    return replaceWithNode
  }

  @discardableResult
  open override func insertAfter(
    _ node: LexicalNode, restoreSelection: Bool = true
  ) throws
    -> LexicalNode
  {
    guard let listNode = try getParentOrThrow() as? ListNode else {
      throw LexicalError("insertAfter: list node is not parent of list item node")
    }
    if isListItemNode(node) {
      return try super.insertAfter(node, restoreSelection: restoreSelection)
    }
    let siblings = try getNextSiblings()
    // Split the lists and insert the node between them.
    try listNode.insertAfter(node, restoreSelection: restoreSelection)
    if !siblings.isEmpty {
      let newListNode = try copyNode(listNode)
      // The items moving into the new list keep the numbers they were
      // rendered with, so it starts from the first of them (#7032).
      if try newListNode.getListType() == "number", let firstSibling = siblings[0] as? ListItemNode
      {
        try newListNode.setStart(getNewListStart(listNode, firstSibling))
      }
      for sibling in siblings {
        try newListNode.append(sibling)
      }
      try node.insertAfter(newListNode, restoreSelection: restoreSelection)
    }
    return node
  }

  open override func remove(preserveEmptyParent: Bool = false) throws {
    let prevSibling = try getPreviousSibling()
    let nextSibling = try getNextSibling()
    try super.remove(preserveEmptyParent: preserveEmptyParent)
    // Only join the surrounding sublists when they are the same kind of
    // list, otherwise the second one loses its listType.
    if let prevList = try nestedList(prevSibling), let nextList = try nestedList(nextSibling),
      try prevList.getListType() == nextList.getListType()
    {
      try mergeLists(prevList, nextList)
      try nextSibling!.remove()
    }
  }

  open override func resetOnCopyNodeFrom(_ original: LexicalNode) throws {
    try super.resetOnCopyNodeFrom(original)
    if try (original as? ListItemNode)?.getChecked() == true {
      try setChecked(false)
    }
    // The same for a task item of a bullet or number list: a copy of it
    // (the next item, after Enter) is an unchecked task.
    if try getState(original, taskListItemState) == "checked" {
      try setState(self, taskListItemState, "unchecked")
    }
  }

  open override func insertNewAfter(
    _ selection: RangeSelection, restoreSelection: Bool = true
  )
    throws -> LexicalNode?
  {
    let newElement = try copyNode(self)
    try insertAfter(newElement, restoreSelection: restoreSelection)
    return newElement
  }

  open override func collapseAtStart(_ selection: RangeSelection) throws -> Bool {
    if try isNestedListNode(self) {
      return false
    }
    let listNode = try getParentOrThrow()
    let listNodeParent = try listNode.getParentOrThrow()
    if isListItemNode(listNodeParent) {
      try handleOutdent(self)
      return true
    }
    let paragraph = try createParagraphNode().append(contentsOf: getChildren())
    let nextSiblings = try getNextSiblings()
    if !nextSiblings.isEmpty {
      let newList = try copyNode(listNode)
      try newList.append(contentsOf: nextSiblings)
      try listNode.insertAfter(newList)
    }
    try listNode.insertAfter(paragraph)
    try remove()
    if try listNode.getChildrenSize() == 0 {
      try listNode.remove()
    }
    try paragraph.selectStart()
    return true
  }

  open func getValue() throws -> Int {
    try getLatest().__value
  }

  @discardableResult
  open func setValue(_ value: Int) throws -> Self {
    let writable = try getWritable()
    writable.__value = value
    return writable
  }

  /// `getChecked()`: whether the item is checked, or `nil` outside a
  /// checklist.
  open func getChecked() throws -> Bool? {
    let latest = try getLatest()
    let listType = try (getParent() as? ListNode)?.getListType()
    return listType == "check" ? latest.__checked ?? false : nil
  }

  @discardableResult
  open func setChecked(_ checked: Bool?) throws -> Self {
    let writable = try getWritable()
    writable.__checked = checked
    return writable
  }

  @discardableResult
  open func toggleChecked() throws -> Self {
    let writable = try getWritable()
    return try writable.setChecked(!(writable.__checked ?? false))
  }

  open override func getIndent() throws -> Int {
    // Without a parent, the node is likely being serialized.
    guard let parent = try getParent(), try isAttached() else {
      return try getLatest().__indent
    }
    var listNodeParent: ElementNode = try parent.getParentOrThrow()
    var indentLevel = 0
    while isListItemNode(listNodeParent) {
      listNodeParent = try listNodeParent.getParentOrThrow().getParentOrThrow()
      indentLevel += 1
    }
    return indentLevel
  }

  @discardableResult
  open override func setIndent(_ indent: Int) throws -> Self {
    try invariant(indent >= 0, "Indent value must be non-negative.")
    // Not clamped here: the bound belongs on the parse path.
    var currentIndent = try getIndent()
    while currentIndent != indent {
      if currentIndent < indent {
        try handleIndent(self)
        currentIndent += 1
      } else {
        try handleOutdent(self)
        currentIndent -= 1
      }
    }
    return self
  }

  open override func canInsertAfter(_ node: LexicalNode) throws -> Bool {
    isListItemNode(node)
  }

  open override func canReplaceWith(_ replacement: LexicalNode) throws -> Bool {
    isListItemNode(replacement)
  }

  open override func canMergeWith(_ node: ElementNode) throws -> Bool {
    isListItemNode(node) || isParagraphNode(node)
  }

  /// `INTERNAL_$liftsFromStructure(child, explicit)` (internal): a nested
  /// list may only be all a list item holds; next to other content it is
  /// lifted out, but only from an item the update created or changed.
  open func INTERNAL_liftsFromStructure(_ child: LexicalNode, _ explicit: Bool) throws -> Bool {
    if try !isListNode(child) || getChildrenSize() <= 1 {
      return false
    }
    if explicit {
      return true
    }
    let editor = try getEditor()
    let key = getKey()
    return !editor.getEditorState()._nodeMap.has(key) || editor._cloneNotNeeded.has(key)
  }

  open override func extractWithChild(
    _ child: LexicalNode, _ selection: BaseSelection?, _ destination: String
  ) throws -> Bool {
    guard let selection = selection as? RangeSelection else { return false }
    let anchorNode = try selection.anchor.getNode()
    let focusNode = try selection.focus.getNode()
    return try isParentOf(anchorNode) && isParentOf(focusNode)
      && getTextContent().utf16.count == selection.getTextContent().utf16.count
  }

  open override func isParentRequired() -> Bool { true }

  open override func createParentElementNode() throws -> ElementNode {
    try createListNode("bullet")
  }

  open override func canMergeWhenEmpty() -> Bool { true }
}

/// The `$transform` of ListItemNode: clears `checked` outside a checklist,
/// adopts a task item into a check list, and wraps an item that is not in a
/// list in one.
private func listItemTransform(_ node: ListItemNode) throws {
  let parent = try node.getParent()
  if let parent = parent as? ListNode {
    // The field, not getChecked(), which is nil outside a check list: a
    // value an update without transforms left there would otherwise show
    // again once the list becomes a check list.
    if try parent.getListType() != "check", try node.getLatest().__checked != nil {
      try node.setChecked(nil)
    }
    if try parent.getListType() == "check" {
      try adoptTaskListItem(node)
    }
    return
  }
  guard let parent else { return }
  guard let newParent = try node.createParentElementNode() as? ListNode else {
    throw LexicalError("ListItemNode.createParentElementNode() must return a ListNode")
  }
  // The orphan and its neighboring orphans, in document order.
  var children: [LexicalNode] = [node]
  for previous in [true, false] {
    children.reverse()
    var sibling = try previous ? node.getPreviousSibling() : node.getNextSibling()
    while let current = sibling, isListItemNode(current) {
      children.append(current)
      sibling = try previous ? current.getPreviousSibling() : current.getNextSibling()
    }
  }
  let enforced = try INTERNAL_isNodeStructureEnforced(getEditor())
  let points = enforced ? try pointsAround(parent, children) : nil
  try node.insertBefore(newParent)
  try newParent.splice(0, 0, children)
  try points?(newParent)
  if enforced {
    // The ancestors' own transforms run on the result.
    var n: LexicalNode? = parent
    while let current = n, try !isRootOrShadowRoot(current) {
      try current.markDirty()
      n = try current.getParent()
    }
  }
  if try !isRootOrShadowRoot(parent), !enforced {
    try insertNodeToNearestRootAtCaret(
      newParent, rewindSiblingCaret(getSiblingCaret(newParent, .next)),
      SplitAtPointCaretNextOptions(shouldSplit: { _, _ in false }, removeEmptyDestination: true))
    if try parent.isEmpty(), try parent.isAttached() {
      try parent.remove()
    }
  }
}

private func applyMarkerStyles(_ dom: DOMElement, _ node: ListItemNode, _ prevNode: ListItemNode?) {
  let nextTextStyle = node.__textStyle
  let prevTextStyle = prevNode?.__textStyle ?? ""
  if prevNode != nil, prevTextStyle == nextTextStyle {
    return
  }
  let styles = getStyleObjectFromCSS(nextTextStyle)
  for (k, v) in styles {
    dom.style.setProperty("--listitem-marker-\(k)", v)
  }
  if !prevTextStyle.isEmpty {
    for (k, _) in getStyleObjectFromCSS(prevTextStyle) where styles[k] == nil {
      _ = dom.style.removeProperty("--listitem-marker-\(k)")
    }
  }
}

/// `$setListItemThemeClassNames(dom, editorThemeClasses, node)`.
private func setListItemThemeClassNames(
  _ dom: DOMElement, _ editorThemeClasses: EditorThemeClasses, _ node: ListItemNode
) throws {
  guard let listTheme = editorThemeClasses["list"]?.objectValue else { return }
  let listItemClassName = listTheme["listitem"]?.stringValue
  let nestedListItemClassName = listTheme["nested"]?.objectValue?["listitem"]?.stringValue
  // Defined for every item of a check list, and for a task item of a bullet
  // or number list.
  let checked = try getTaskListItemChecked(node)
  let isNested = try node.getChildren().contains { isListNode($0) }
  // The variable classes are removed first, so the class names stay in one
  // order however the element got here.
  var classesToRemove: [String] = []
  if let c = listTheme["listitemChecked"]?.stringValue { classesToRemove.append(c) }
  if let c = listTheme["listitemUnchecked"]?.stringValue { classesToRemove.append(c) }
  if let nestedListItemClassName {
    classesToRemove += normalizeClassNames(nestedListItemClassName)
  }
  if !classesToRemove.isEmpty {
    dom.classList.remove(contentsOf: classesToRemove)
  }
  var classesToAdd: [String] = []
  if let listItemClassName {
    classesToAdd += normalizeClassNames(listItemClassName)
  }
  if let checked {
    let key = checked ? "listitemChecked" : "listitemUnchecked"
    if let c = listTheme[key]?.stringValue { classesToAdd.append(c) }
  }
  if let nestedListItemClassName, isNested {
    classesToAdd += normalizeClassNames(nestedListItemClassName)
  }
  if !classesToAdd.isEmpty {
    dom.classList.add(contentsOf: classesToAdd)
  }
}

private func updateListItemChecked(
  _ dom: DOMElement, _ listItemNode: ListItemNode, _ prevListItemNode: ListItemNode?
) throws {
  let checked = try getTaskListItemChecked(listItemNode)
  // Every item of a check list, or a task item of a bullet or number list;
  // only leaf items are checkboxes.
  let isCheckbox = try checked != nil && !isListNode(listItemNode.getFirstChild())
  if !isCheckbox {
    dom.removeAttribute("role")
    dom.removeAttribute("tabIndex")
    dom.removeAttribute("aria-checked")
  } else {
    dom.setAttribute("role", "checkbox")
    dom.setAttribute("tabIndex", "-1")
    dom.setAttribute("aria-checked", checked == true ? "true" : "false")
  }
}

private func convertListItemElement(_ domNode: DOMNode) throws -> DOMConversionOutput? {
  guard let domNode = domNode as? DOMElement else { return nil }
  if domNode.classList.contains("task-list-item") {
    for child in domNode.children where child.tagName == "INPUT" {
      return try convertCheckboxInput(child)
    }
  }
  if domNode.classList.contains("joplin-checkbox") {
    for child in domNode.children
    where child.classList.contains("checkbox-wrapper") && !child.children.isEmpty
      && child.children[0].tagName == "INPUT"
    {
      return try convertCheckboxInput(child.children[0])
    }
  }
  let ariaCheckedAttr = domNode.getAttribute("aria-checked")
  let checked: Bool? =
    ariaCheckedAttr == "true" ? true : ariaCheckedAttr == "false" ? false : nil
  let node = try createListItemNode(checked)
  try setFormatFromDOM(node, domNode)
  return DOMConversionOutput(
    node: try setDirectionFromDOM(node, domNode),
    after: { children in try setFormatFromChildren(node, children) })
}

private func convertCheckboxInput(_ domNode: DOMElement) throws -> DOMConversionOutput {
  guard domNode.getAttribute("type") == "checkbox" else {
    return DOMConversionOutput(node: nil)
  }
  let node = try createListItemNode(domNode.hasAttribute("checked"))
  return DOMConversionOutput(
    node: node, after: { children in try setFormatFromChildren(node, children) })
}

/// Google Docs puts the alignment on the `<p>` inside the `<li>`.
private func setFormatFromChildren(
  _ listItemNode: ListItemNode, _ children: [LexicalNode]
) throws
  -> [LexicalNode]
{
  if children.count == 1, let paragraph = children[0] as? ParagraphNode,
    try listItemNode.getFormatType().isEmpty, try !paragraph.getFormatType().isEmpty
  {
    try listItemNode.setFormat(paragraph.getFormatType())
    return try paragraph.getChildren()
  }
  return children
}

/// `$createListItemNode(checked)`: a list item; `true` or `false` makes it
/// a checkbox, checked or not.
public func createListItemNode(_ checked: Bool? = nil) throws -> ListItemNode {
  try applyNodeReplacement(ListItemNode(1, checked: checked))
}

/// `$isListItemNode(node)`.
public func isListItemNode(_ node: LexicalNode?) -> Bool { node is ListItemNode }

/// `$getTaskListItemChecked(listItem)`: whether a list item is a task, and
/// whether it is checked: `nil` for a plain item. Every item of a check list
/// is a task, so there this is `getChecked()`. In a bullet or number list
/// only an item made a task with `setTaskListItemChecked` is one.
public func getTaskListItemChecked(_ listItem: ListItemNode) throws -> Bool? {
  let checked = try listItem.getChecked()
  if try checked != nil || !isListNode(listItem.getParent()) {
    return checked
  }
  let task = try getState(listItem, taskListItemState)
  return task == "" ? nil : task == "checked"
}

/// `$adoptTaskListItem(listItem)`: makes a task item of a bullet or number
/// list that is now in a check list (a paste, or a list made a check list
/// with `setListType`) one of its items, which keep their checked state
/// themselves, so the item keeps its tick there. A checked state set in the
/// check list before this runs wins, as when the `[x] ` shortcut makes the
/// list a check list and checks the item in one update.
/// `setTaskListItemChecked` clears the checked state, so one left from before
/// the item was a task does not win. Called for each item by the list's
/// transform and by the item's own.
package func adoptTaskListItem(_ listItem: ListItemNode) throws {
  let task = try getState(listItem, taskListItemState)
  if task != "" {
    if try listItem.getLatest().__checked == nil {
      try listItem.setChecked(task == "checked")
    }
    try setState(listItem, taskListItemState, "")
  }
}

/// `$setTaskListItemChecked(listItem, checked)`: makes a list item a task,
/// checked or not, or a plain item with `nil`. In a check list this is
/// `setChecked`, as every item there is a task. In a bullet or number list
/// the item gets a checkbox of its own, like `- [x] done` next to `- plain`
/// in GFM. A list command (such as `INSERT_UNORDERED_LIST_COMMAND`) makes
/// the whole list one kind again.
@discardableResult
public func setTaskListItemChecked(
  _ listItem: ListItemNode, _ checked: Bool?
) throws
  -> ListItemNode
{
  if try (listItem.getParent() as? ListNode)?.getListType() == "check" {
    return try listItem.setChecked(checked)
  }
  // The item can still hold a checked state here: from a check list it was
  // in earlier in this update, or from setChecked(), which only hides it
  // outside a check list. It must not win over the task state in
  // adoptTaskListItem.
  if try listItem.getLatest().__checked != nil {
    try listItem.setChecked(nil)
  }
  return try setState(
    listItem, taskListItemState, checked == nil ? "" : checked! ? "checked" : "unchecked")
}

/// `$updateListItemValueDOM(dom, node)`: writes `li.value` only where the
/// item's number differs from the one the browser draws from the list's own
/// count: the `<ol start>` for the first item, otherwise the previous item's
/// number plus one. Every item still shows its `__value`; bullet and check
/// items never carry a `value`. `exportDOM` writes it on every item.
private func updateListItemValueDOM(_ dom: DOMElement, _ node: ListItemNode) throws {
  if ThreadContext.current.exportingListItemValues {
    dom.setAttribute("value", String(node.__value))
    return
  }
  if let parent = try node.getParent() as? ListNode, try parent.getListType() == "number" {
    let shown =
      try (node.getPreviousSibling() as? ListItemNode).map { try $0.getValue() + 1 }
      ?? parent.getStart()
    if node.__value != shown {
      dom.setAttribute("value", String(node.__value))
      return
    }
  }
  if dom.hasAttribute("value") {
    dom.removeAttribute("value")
  }
}
