#if canImport(UIKit)
  import Lexical
  import LexicalA11y
  import LexicalTextKit
  import UIKit

  /// A block separator and a LineBreakNode's character.
  private let lineBreaks = CharacterSet(charactersIn: "\n\u{2028}")

  // The UIKit editor view: a TextKit 2 `UITextView` that never edits its own
  // storage (Q11, Q12, Q28, Q40). Hardware key presses go to
  // `KEY_DOWN_COMMAND` first; what a handler leaves to the platform reaches
  // `UITextView` as usual, which moves the selection itself (as Safari does)
  // and sends editing through `UIKeyInput` and `UITextInput`, which become
  // the `beforeinput` Safari would send. Any edit that still reaches the
  // text is refused in the delegate's `shouldChangeTextIn` and sent as a
  // replacement instead.

  /// A `UITextView` (TextKit 2) driven by a Lexical editor, which it is the
  /// root element of. It is its own delegate.
  @MainActor
  public final class LexicalUITextView: UITextView, UITextViewDelegate {
    public let controller: TextKitInputController
    public var editor: Editor { controller.editor }
    /// The pasteboard copy, cut and paste use.
    public var pasteboard: UIPasteboard = .general
    /// Menu elements the edit menu shows for a selection, before the
    /// system's (see `LexicalUITextView+EditMenu.swift`).
    public var editMenuElements: ((_ range: NSRange) -> [UIMenuElement])?
    /// Called as UIKit presents the edit menu, as
    /// `UITextViewDelegate.textView(_:willPresentEditMenuWith:)` would be
    /// (the view is its own delegate), so an app can move its own floating
    /// views out of the menu's way.
    public var willPresentEditMenu: ((_ animator: any UIEditMenuInteractionAnimating) -> Void)?
    /// Called as UIKit dismisses the edit menu, as
    /// `UITextViewDelegate.textView(_:willDismissEditMenuWith:)` would be.
    public var willDismissEditMenu: ((_ animator: any UIEditMenuInteractionAnimating) -> Void)?

    private var isRendering = false
    private var removeListeners: [() -> Void] = []
    private var canUndo = false
    private var canRedo = false
    /// Set while a drag that started here is dropped back here.
    private var isDropFromSelf = false
    /// Set when the focus is asked for before the view is in a window: the
    /// view is the root from `init`, while a contenteditable is the root
    /// once it is in the document. It takes the focus when it lands in one.
    private var focusesInWindow = false
    let decorators = DecoratorAttachments()
    /// The editor's live region, while this view hosts it
    /// (`AriaLiveRegionExtension`); its announcements are spoken.
    public internal(set) var liveRegion: LiveRegion?
    private let history = HistoryUndoManager()
    public override var undoManager: UndoManager? { history }
    private let blockBarsView = BlockBarsView()
    /// How many `selectionAlwaysOnDisplay()` marks are in effect: while
    /// one is, the selection stays highlighted when the view resigns.
    private var selectionMarks = 0
    /// The text and paragraph look of the last block.
    private var lastBlockAttributes: [NSAttributedString.Key: Any]?
    /// Whether the selection is text, which shows the caret, the highlight
    /// and the handles. A node selection shows only its decorators'
    /// outlines, as on the web, where it has no DOM range.
    private var showsTextSelection = true {
      didSet { showSelectionDisplay() }
    }
    /// Shown while the editor is empty (`canShowPlaceholder`), over its
    /// first line in the theme's `placeholder` style, and spoken as the
    /// view's value then, as an empty text field's placeholder is: upstream
    /// `ContentEditable`'s `placeholder` and `aria-placeholder`.
    public var placeholder: String? {
      didSet {
        setNeedsLayout()
      }
    }
    /// The look of the rendered text and the placeholder, the controller's
    /// `theme` (`TextKitTheme.default` until set). A different theme draws
    /// the document again; an equal one leaves it as it is.
    ///
    /// The theme's sizes are its points at the default text size, scaled
    /// with Dynamic Type for the view's `preferredContentSizeCategory`. To
    /// keep them fixed, pin the category:
    /// `traitOverrides.preferredContentSizeCategory = .large`, or
    /// `.dynamicTypeSize(.large)` on a SwiftUI `LexicalEditor`.
    public var theme: TextKitTheme {
      get { controller.theme }
      set {
        guard newValue != controller.theme else { return }
        controller.theme = newValue
        controller.report { try controller.renderAll(replacing: textStorage.length) }
      }
    }
    /// When set, the view's intrinsic height is its content's
    /// (`contentHeight`) kept within the range, so it grows with its text
    /// up to the upper bound, as a chat composer does, and scrolls past it.
    /// `nil` (the default) leaves the intrinsic size to `UITextView`.
    public var heightRange: ClosedRange<CGFloat>? {
      didSet {
        updateHeightScrolling()
        invalidateIntrinsicContentSize()
      }
    }

    /// Whether the keyboard's delete key reaches an empty document. The
    /// software keyboard calls `deleteBackward()` only while `hasText` is
    /// `true`, so by default a Backspace in an empty editor dispatches
    /// nothing, where a browser still sends its `beforeinput`; set this to
    /// delete something outside the editor, such as a chip before a chat
    /// composer. `hasText` is then always `true`, which also keeps the
    /// return key enabled under `enablesReturnKeyAutomatically`.
    public var allowsDeleteWhenEmpty = false

    /// A `heightRange` view neither clips nor scrolls while its content
    /// fits the range, so UIKit's selection handles above its first line
    /// and below its last stay whole, and its pan gesture doesn't take
    /// drags from the views around it.
    private func updateHeightScrolling() {
      let scrolls = heightRange.map { contentHeight > $0.upperBound } ?? true
      panGestureRecognizer.isEnabled = scrolls
      clipsToBounds = scrolls
    }

    /// The height of the laid-out text with the container inset above and
    /// below it.
    public var contentHeight: CGFloat {
      let insets = textContainerInset.top + textContainerInset.bottom
      guard let layoutManager = textLayoutManager else { return insets }
      layoutManager.ensureLayout(for: layoutManager.documentRange)
      return ceil(layoutManager.usageBoundsForTextContainer.height + insets)
    }

    /// `contentHeight` were the view `width` wide, measured without
    /// changing the view, as SwiftUI's `sizeThatFits` must: the view's own
    /// layout when its text is laid out at that width, or else a copy of
    /// its text laid out at it. The same as `LexicalNSTextView`'s, which
    /// is public because `NSView` has no sizing call for a width; an app
    /// asks this view `sizeThatFits(_:)`, which `UITextView` answers with
    /// the same layout.
    package func contentHeight(atWidth width: CGFloat) -> CGFloat {
      let insets = textContainerInset
      let textWidth = width - insets.left - insets.right
      guard textWidth > 0, textWidth != textContainer.size.width else { return contentHeight }
      return ceil(
        textContainer.usageHeight(of: textStorage, atWidth: textWidth) + insets.top + insets.bottom)
    }

    public override var intrinsicContentSize: CGSize {
      guard let heightRange else { return super.intrinsicContentSize }
      return CGSize(
        width: UIView.noIntrinsicMetric,
        height: min(max(contentHeight, heightRange.lowerBound), heightRange.upperBound))
    }

    private var lastLaidOutWidth: CGFloat = 0
    /// Whether `showMarkedText()` underlined a marked range.
    private var showsMarkedText = false
    /// The keyboard's inline prediction, which the text view shows itself:
    /// it is no input until the keyboard accepts it by typing it.
    private var inlinePredictionRange: NSRange?
    /// Set while the keyboard's own input is applied: it knows what it
    /// typed, so the commit doesn't tell it the text changed.
    private var isApplyingKeyboardInput = false
    /// Set while replaying native edits that `UITextView` already applied to
    /// `textStorage`, so `apply(_:)` skips redundant character replacements.
    private var syncingNativeEdit = false
    /// The input type of the native edit in progress (e.g.
    /// `"deleteContentBackward"` during `super.deleteBackward()`), so
    /// `replayForeignEdits()` dispatches the same command JS does.
    private var nativeInputType: String?

    /// Whether the editor's state can show the placeholder, as of the last
    /// commit.
    public private(set) var canShowPlaceholder = false
    private var showsPlaceholder: Bool { canShowPlaceholder && placeholder?.isEmpty == false }
    private let placeholderLabel = UILabel()
    /// The layout manager's delegate, kept here because it is held weakly.
    private let layoutDelegate = CenteredLineLayoutDelegate()
    /// A control over each check list item's box, which toggles the item:
    /// a tap on a control does not reach the text view's own taps, so the
    /// caret stays where it was, as checkList.ts leaves it.
    private var checkboxes: [NodeKey: CheckboxControl] = [:]
    /// Character edits the text view made to its own text, bypassing
    /// UITextInput (the Korean keyboard merges jamo into a syllable that
    /// way), oldest first: the range each replaced and its text.
    private var foreignEdits: [(range: NSRange, text: String)] = []
    /// Set while a shifted hardware key the text view handles is pressed.
    private var isExtendingSelection = false
    /// Set while hardware key presses no handler took reach the text view,
    /// which have had their `keydown` already.
    private var isPassingPresses = false

    /// For the text view of a table cell, the view of the editor's root,
    /// which hosts the table; `nil` for that one (DESIGN.md, The table
    /// view).
    private(set) weak var rootView: LexicalUITextView?
    /// The grid this cell view is in.
    weak var tableGrid: TableGridView?
    /// Set while the view moves the focus to another of the editor's views,
    /// which keeps it inside the editor.
    private var isMovingFocusWithinEditor = false

    public init(editor: Editor, frame: CGRect = .zero) {
      controller = TextKitInputController(editor: editor)
      super.init(frame: frame, textContainer: nil)
      setUp()
    }

    /// The text view of table cell `cell` in `root`'s editor: it renders
    /// the cell's subtree and sends its input to the same editor, whose root
    /// element stays `root`. It does not scroll: the grid and the root do.
    init(cell: NodeKey, root: LexicalUITextView) {
      controller = TextKitInputController(editor: root.editor, cell: cell, root: root.controller)
      rootView = root
      super.init(frame: .zero, textContainer: nil)
      controller.theme = root.theme
      // A cell's padding is the grid's, around the cell view.
      isScrollEnabled = false
      contentInsetAdjustmentBehavior = .never
      textContainerInset = .zero
      textContainer.lineFragmentPadding = 0
      backgroundColor = .clear
      setUp()
    }

    private func setUp() {
      let editor = editor
      delegate = self
      textLayoutManager?.delegate = layoutDelegate
      allowsEditingTextAttributes = false
      textDragDelegate = self
      for interaction in interactions where interaction is UIDropInteraction {
        removeInteraction(interaction)
      }
      addInteraction(UIDropInteraction(delegate: self))
      blockBarsView.isUserInteractionEnabled = false
      blockBarsView.backgroundColor = .clear
      insertSubview(blockBarsView, at: 0)
      placeholderLabel.isUserInteractionEnabled = false
      placeholderLabel.isAccessibilityElement = false
      placeholderLabel.lineBreakMode = .byTruncatingTail
      placeholderLabel.isHidden = true
      addSubview(placeholderLabel)
      MicrotaskPump.install()
      let storageObserver = NotificationCenter.default.addObserver(
        forName: NSTextStorage.didProcessEditingNotification, object: textStorage, queue: nil
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.recordForeignEdit() }
      }
      // Editable while the editor is, as `ContentEditable` renders
      // `contentEditable={isEditable}`.
      isEditable = editor.isEditable()
      removeListeners = [
        editor.registerEditableListener { [weak self] editable in
          MainActor.assumeIsolated { self?.isEditable = editable }
        },
        { NotificationCenter.default.removeObserver(storageObserver) },
        editor.registerCommand(
          CAN_UNDO_COMMAND,
          { [weak self] canUndo, _ in
            MainActor.assumeIsolated { self?.canUndo = canUndo }
            return false
          }, COMMAND_PRIORITY_CRITICAL),
        editor.registerCommand(
          CAN_REDO_COMMAND,
          { [weak self] canRedo, _ in
            MainActor.assumeIsolated { self?.canRedo = canRedo }
            return false
          }, COMMAND_PRIORITY_CRITICAL),
      ]
      history.canUndoEdit = { [weak self] in
        MainActor.assumeIsolated { self?.canUndo ?? false }
      }
      history.canRedoEdit = { [weak self] in
        MainActor.assumeIsolated { self?.canRedo ?? false }
      }
      history.onUndo = { [weak self] in MainActor.assumeIsolated { self?.undo() } }
      history.onRedo = { [weak self] in MainActor.assumeIsolated { self?.redo() } }
      decorators.onClick = { [weak self] key in
        self?.perform { try self?.controller.click(MouseEvent("click", targetKey: key)) }
      }
      decorators.dragItems = { [weak self] key, view in
        self?.dragItems(forDecorator: key, view: view) ?? []
      }
      decorators.onDragEnd = { [weak self] operation in
        guard let self else { return }
        let isMoveToOtherEditor = operation == .move && !isDropFromSelf
        isDropFromSelf = false
        perform { try controller.dragEnd(isMoveToOtherEditor: isMoveToOtherEditor) }
      }
      // A triple (or later) tap is a click with the tap count as `detail`,
      // after the text view has applied the paragraph selection it makes,
      // as AppKit's `mouseDown(with:)` reports one after tracking.
      let tapCount = TapCountRecognizer()
      tapCount.onTap = { [weak self] count, location in
        DispatchQueue.main.async { self?.click(count: count, at: location) }
      }
      addGestureRecognizer(tapCount)
      decorators.tableHost = rootView ?? self
      decorators.onTableHeightChange = { [weak self] key in self?.invalidateTableLine(key) }
      // Attaching commits what is pending; the view starts from the full
      // render below, so it renders nothing before then. A cell's view
      // leaves the root element to the root's.
      if rootView == nil { controller.report { try editor.setRootElement(self) } }
      controller.onHighlightsChange = { [weak self] in
        MainActor.assumeIsolated { self?.showHighlights() }
      }
      controller.onRender = { [weak self] update in
        MainActor.assumeIsolated { self?.apply(update) }
      }
      controller.report { try controller.renderAll(replacing: textStorage.length) }
      // Dynamic Type: the theme's fonts scale with the content size
      // category, so a change renders the document again.
      registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
        (self: Self, _: UITraitCollection) in
        self.controller.report { try self.controller.renderAll(replacing: self.textStorage.length) }
      }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    isolated deinit {
      removeListeners.forEach { $0() }
    }

    private func perform(keyboard: Bool = false, _ body: () throws -> Void) {
      let wasApplyingKeyboardInput = isApplyingKeyboardInput
      isApplyingKeyboardInput = wasApplyingKeyboardInput || keyboard
      defer { isApplyingKeyboardInput = wasApplyingKeyboardInput }
      do {
        try replayForeignEdits()
        try body()
        // Text the text view added while the model's edit was applied (an
        // accepted prediction's suffix, a second time) is no edit of its
        // own to replay: the model's text is shown again. An edit it made
        // outside rendering replays before the next input.
        if !isRendering, foreignEdits.isEmpty, inlinePredictionRange == nil,
          controller.markedRange == nil, !editor.isComposing(),
          textStorage.length > controller.document.length
        {
          try controller.renderAll(replacing: textStorage.length)
        }
      } catch {
        try? editor._onError(error)
      }
    }

    private func recordForeignEdit() {
      guard !isRendering, textStorage.editedMask.contains(.editedCharacters) else { return }
      // The replay renders the model's text again, without the prediction.
      inlinePredictionRange = nil
      let edited = textStorage.editedRange
      foreignEdits.append(
        (
          NSRange(location: edited.location, length: edited.length - textStorage.changeInLength),
          (textStorage.string as NSString).substring(with: edited)
        ))
    }

    private static func minimalDiff(from old: NSString, to new: NSString) -> (Int, Int, String) {
      let oldLen = old.length
      let newLen = new.length
      var prefix = 0
      let minLen = min(oldLen, newLen)
      while prefix < minLen && old.character(at: prefix) == new.character(at: prefix) {
        prefix += 1
      }
      var suffix = 0
      while suffix < (minLen - prefix)
        && old.character(at: oldLen - 1 - suffix) == new.character(at: newLen - 1 - suffix)
      {
        suffix += 1
      }
      let delLen = oldLen - prefix - suffix
      let insLen = newLen - prefix - suffix
      let insStr = insLen > 0 ? new.substring(with: NSRange(location: prefix, length: insLen)) : ""
      return (prefix, delLen, insStr)
    }

    private func canLetUIKitEdit(range: NSRange, replacement: String) -> Bool {
      guard isFirstResponder, editor.isEditable(), showsTextSelection, tableGrid == nil,
        controller.markedRange == nil, !editor.isComposing()
      else { return false }
      if replacement.contains("\n") || replacement.contains("\u{2028}") { return false }
      let current = textStorage.string as NSString
      guard range.location >= 0, range.location + range.length <= current.length else {
        return false
      }
      if range.length > 0 {
        let slice = current.substring(with: range)
        if slice.contains("\n") || slice.contains("\u{2028}") || slice.contains("\u{FFFC}") {
          return false
        }
      }
      if replacement.isEmpty {
        guard range.length > 0 else { return false }
        let sel = selectedRange
        if sel.length > 0 { return range == sel }
        return range.upperBound == sel.location
      }
      return true
    }

    /// Brings the model up to the edits `UITextView` already applied natively,
    /// using the minimal UTF-16 diff scoped to the edited range when possible.
    private func replayForeignEdits() throws {
      guard !foreignEdits.isEmpty else { return }
      let edits = foreignEdits
      foreignEdits = []
      let doc = controller.document.string as NSString
      let current = textStorage.string as NSString
      let (loc, delLen, insStr): (Int, Int, String)
      // One edit leaves the text around it as the model has it, so only the
      // model's text it replaced is compared. That text is found from the
      // change in length, not the edit's own old range, which also counts
      // an inline prediction the edit typed over.
      let replaced = edits.first.map {
        NSRange(
          location: $0.range.location,
          length: $0.text.utf16.count - (current.length - doc.length))
      }
      if edits.count == 1, let only = edits.first, let replaced, replaced.length >= 0,
        replaced.upperBound <= doc.length
      {
        let (subLoc, subDel, subIns) = Self.minimalDiff(
          from: doc.substring(with: replaced) as NSString, to: only.text as NSString)
        loc = replaced.location + subLoc
        delLen = subDel
        insStr = subIns
      } else {
        (loc, delLen, insStr) = Self.minimalDiff(from: doc, to: current)
      }
      guard delLen > 0 || !insStr.isEmpty else { return }
      let wasSyncing = syncingNativeEdit
      syncingNativeEdit = true
      defer { syncingNativeEdit = wasSyncing }
      let target = TextKitRange(location: loc, length: delLen)
      if insStr.isEmpty {
        let inputType = nativeInputType ?? "deleteContent"
        if inputType == "deleteContentBackward", delLen == 1,
          let currentSel = try? controller.selectedRange(),
          currentSel.length == 0, currentSel.location == loc + 1
        {
          try controller.beforeInput("deleteContentBackward")
        } else {
          try controller.beforeInput(inputType, targetRange: target)
        }
      } else {
        try controller.insertText(insStr, replacementRange: target)
      }
      // If a command handler prevented default without committing an edit,
      // restore the text view to the model's text.
      let afterDoc = controller.document.string as NSString
      let afterStorage = textStorage.string as NSString
      let insLen = insStr.utf16.count
      let sliceMatches =
        afterStorage.length == afterDoc.length
        && loc + insLen <= afterDoc.length
        && afterDoc.substring(with: NSRange(location: loc, length: insLen))
          == afterStorage.substring(with: NSRange(location: loc, length: insLen))
      if !sliceMatches {
        try controller.renderAll(replacing: textStorage.length)
      }
    }

    // MARK: Rendering

    private static let nativeStyleKeys: [NSAttributedString.Key] = [
      .font, .foregroundColor, .backgroundColor, .strikethroughStyle, .baselineOffset, .tracking,
    ]

    /// Maps each sequential `TextKitStyledEdit` to its start offset in the
    /// final rendered document.
    private static func finalEditLocations(_ edits: [TextKitStyledEdit]) -> [Int] {
      var locations = [Int](repeating: 0, count: edits.count)
      for i in edits.indices {
        let loc = edits[i].edit.location
        let delta = edits[i].edit.string.utf16.count - edits[i].edit.length
        locations[i] = loc
        if delta != 0 {
          for j in 0..<i where locations[j] >= loc {
            locations[j] = max(loc, locations[j] + delta)
          }
        }
      }
      return locations
    }

    private static func attributesEqual(_ a: Any?, _ b: Any?) -> Bool {
      switch (a, b) {
      case (nil, nil): return true
      case (let lhs as NSObject, let rhs as NSObject): return lhs.isEqual(rhs)
      default: return false
      }
    }

    private func storageMatchesEdits(_ edits: [TextKitStyledEdit], at locations: [Int]) -> Bool {
      let storage = textStorage.string as NSString
      for (index, edit) in edits.enumerated() {
        let expected = edit.edit.string as NSString
        let range = NSRange(location: locations[index], length: expected.length)
        guard range.upperBound <= storage.length else { return false }
        if storage.substring(with: range) != edit.edit.string { return false }
      }
      return true
    }

    private func storageMatches(_ styled: NSAttributedString, at start: Int) -> Bool {
      var matches = true
      styled.enumerateAttributes(
        in: NSRange(location: 0, length: styled.length)
      ) { expected, sub, stop in
        let dst = NSRange(location: start + sub.location, length: sub.length)
        guard dst.upperBound <= textStorage.length else {
          matches = false
          stop.pointee = true
          return
        }
        textStorage.enumerateAttributes(in: dst) { actual, _, innerStop in
          for key in Self.nativeStyleKeys {
            if !Self.attributesEqual(actual[key], expected[key]) {
              matches = false
              innerStop.pointee = true
              stop.pointee = true
              return
            }
          }
          if let underline = expected[.underlineStyle],
            !Self.attributesEqual(actual[.underlineStyle], underline)
          {
            matches = false
            innerStop.pointee = true
            stop.pointee = true
          }
        }
      }
      return matches
    }

    private func applyEditAttributes(
      _ edits: [TextKitStyledEdit], at locations: [Int],
      base: [NSAttributedString.Key: Any], contentSize: UIContentSizeCategory
    ) {
      for (index, edit) in edits.enumerated() {
        let styled = edit.attributedString(base: base, contentSize: contentSize)
        let start = locations[index]
        styled.enumerateAttributes(in: NSRange(location: 0, length: styled.length)) {
          attrs, sub, _ in
          let dst = NSRange(location: start + sub.location, length: sub.length)
          guard dst.upperBound <= textStorage.length else { return }
          for key in Self.nativeStyleKeys where attrs[key] == nil {
            textStorage.removeAttribute(key, range: dst)
          }
          textStorage.addAttributes(attrs, range: dst)
        }
      }
    }

    private func updateLastBlockAttributes(
      _ paragraphs: [TextKitStyledParagraph], contentSize: UIContentSizeCategory
    ) {
      let length = textStorage.length
      let text = textStorage.string as NSString
      for paragraph in paragraphs {
        let range = NSIntersectionRange(
          NSRange(location: paragraph.range.location, length: paragraph.range.length),
          NSRange(location: 0, length: length))
        guard paragraph.range.end == length,
          range.length == 0 || text.character(at: length - 1) != 0x0A
        else { continue }
        let style = paragraph.attributes.uiParagraphStyle(
          font: paragraph.text.uiFont(contentSize), scale: contentSize.themeScale)
        var attributes = paragraph.text.uiAttributes(contentSize)
        attributes[.paragraphStyle] = style
        lastBlockAttributes = attributes
      }
    }

    private func paragraphsMatch(
      _ paragraphs: [TextKitStyledParagraph], contentSize: UIContentSizeCategory
    ) -> Bool {
      let length = textStorage.length
      for paragraph in paragraphs {
        let range = NSIntersectionRange(
          NSRange(location: paragraph.range.location, length: paragraph.range.length),
          NSRange(location: 0, length: length))
        guard range.length > 0 else { continue }
        let style = paragraph.attributes.uiParagraphStyle(
          font: paragraph.text.uiFont(contentSize), scale: contentSize.themeScale)
        var effective = NSRange()
        let existing =
          textStorage.attribute(
            .paragraphStyle, at: range.location, longestEffectiveRange: &effective, in: range)
          as? NSParagraphStyle
        if effective != range || !(existing?.isEqual(style) ?? false) {
          return false
        }
      }
      return true
    }

    private func applyTrailingStyles(
      _ update: TextKitUpdate, contentSize: UIContentSizeCategory
    ) {
      let length = textStorage.length
      // Text whose block changed what it inherits: the theme's keys are
      // replaced, so a look the block no longer gives goes away.
      for run in update.restyled {
        let range = NSIntersectionRange(
          NSRange(location: run.range.location, length: run.range.length),
          NSRange(location: 0, length: length))
        for key: NSAttributedString.Key in [
          .font, .foregroundColor, .backgroundColor, .underlineStyle, .strikethroughStyle,
          .baselineOffset, .tracking,
        ] {
          textStorage.removeAttribute(key, range: range)
        }
        textStorage.addAttributes(run.attributes.uiAttributes(contentSize), range: range)
      }
      for paragraph in update.paragraphs {
        let range = NSIntersectionRange(
          NSRange(location: paragraph.range.location, length: paragraph.range.length),
          NSRange(location: 0, length: length))
        let style = paragraph.attributes.uiParagraphStyle(
          font: paragraph.text.uiFont(contentSize), scale: contentSize.themeScale)
        textStorage.addAttribute(.paragraphStyle, value: style, range: range)
        // The last block, unless it ends before an empty one.
        if paragraph.range.end == length,
          range.length == 0 || (textStorage.string as NSString).character(at: length - 1) != 0x0A
        {
          var attributes = paragraph.text.uiAttributes(contentSize)
          attributes[.paragraphStyle] = style
          lastBlockAttributes = attributes
        }
        // The separator after the text, and each line break in it, take
        // the block's own look, so an empty block's line, and an empty
        // line after a break, have its height and caret, as the web's
        // `<br>` takes its block's font.
        let text = textStorage.string as NSString
        var start = range.location
        while start < range.upperBound {
          let found = text.rangeOfCharacter(
            from: lineBreaks, range: NSRange(location: start, length: range.upperBound - start))
          guard found.location != NSNotFound else { break }
          if text.character(at: found.location) == 0x2028 || found.upperBound == range.upperBound {
            textStorage.addAttributes(paragraph.text.uiAttributes(contentSize), range: found)
          }
          start = found.upperBound
        }
      }
      for var decorator in update.decorators where decorator.location < length {
        decorator.rule = decorator.rule?.scaled(by: contentSize.themeScale)
        if let attachment = decorators.attachment(for: decorator, editor: editor) {
          textStorage.addAttribute(
            .attachment, value: attachment,
            range: NSRange(location: decorator.location, length: 1))
        }
      }
    }

    /// Applies a commit's edits and styles to the text storage, and the
    /// model's selection to the view.
    private func apply(_ update: TextKitUpdate) {
      clearInlinePrediction()
      // A commit that did not come from input finds the text edited on its
      // own: those edits are lost, and the model's text is shown again.
      if !foreignEdits.isEmpty, !update.isFull {
        foreignEdits = []
        controller.report { try controller.renderAll(replacing: textStorage.length) }
        return
      }
      foreignEdits = []
      isRendering = true
      defer { isRendering = false }
      let locations = syncingNativeEdit ? Self.finalEditLocations(update.edits) : []
      let nativeMatched =
        syncingNativeEdit && textStorage.length == controller.document.length
        && storageMatchesEdits(update.edits, at: locations)
      // The keyboard is told about text it didn't type (an app clearing the
      // composer after sending, undo, paste, or a model transform that
      // changed what the keyboard natively inserted) and about the model
      // ending the composition, so it starts afresh.
      let tellsKeyboard =
        update.endsComposition
        || (!update.edits.isEmpty && !isApplyingKeyboardInput)
        || (!update.edits.isEmpty && syncingNativeEdit && !nativeMatched)
      if tellsKeyboard {
        inputDelegate?.selectionWillChange(self)
        inputDelegate?.textWillChange(self)
      }
      // A selection-only update, such as a caret move or a handle drag,
      // leaves the storage alone.
      if !update.edits.isEmpty || !update.restyled.isEmpty || !update.paragraphs.isEmpty
        || !update.decorators.isEmpty
      {
        let contentSize = traitCollection.preferredContentSizeCategory
        let base = update.base.uiAttributes(contentSize)
        if nativeMatched {
          updateLastBlockAttributes(update.paragraphs, contentSize: contentSize)
          var needsStyles = !update.restyled.isEmpty || !update.decorators.isEmpty
          if !needsStyles {
            for (index, edit) in update.edits.enumerated() {
              let styled = edit.attributedString(base: base, contentSize: contentSize)
              if !storageMatches(styled, at: locations[index]) {
                needsStyles = true
                break
              }
            }
          }
          if !needsStyles && !paragraphsMatch(update.paragraphs, contentSize: contentSize) {
            needsStyles = true
          }
          if needsStyles {
            textStorage.beginEditing()
            applyEditAttributes(
              update.edits, at: locations, base: base, contentSize: contentSize)
            applyTrailingStyles(update, contentSize: contentSize)
            textStorage.endEditing()
          }
        } else {
          textStorage.beginEditing()
          if syncingNativeEdit {
            let (loc, delLen, insStr) = Self.minimalDiff(
              from: textStorage.string as NSString, to: controller.document.string as NSString)
            if delLen > 0 || !insStr.isEmpty {
              textStorage.replaceCharacters(
                in: NSRange(location: loc, length: delLen),
                with: NSAttributedString(string: insStr, attributes: base))
            }
            applyEditAttributes(
              update.edits, at: locations, base: base, contentSize: contentSize)
          } else {
            for edit in update.edits {
              textStorage.replaceCharacters(
                in: NSRange(location: edit.edit.location, length: edit.edit.length),
                with: edit.attributedString(base: base, contentSize: contentSize))
            }
          }
          applyTrailingStyles(update, contentSize: contentSize)
          textStorage.endEditing()
        }
      }
      if update.isFull || !update.decorators.isEmpty {
        decorators.retain(Set(editor.getDecorators().keys), document: controller.document)
      }
      decorators.select(update.selectedNodes)
      decorators.updateTables(update)
      canShowPlaceholder = update.canShowPlaceholder
      setNeedsLayout()
      showMarkedText()
      showHighlights()
      if update.selectionIsElsewhere, selectedRange.length > 0 {
        // The selection is in another of the editor's views, or a table
        // selection: this one shows none of its own.
        selectedRange = NSRange(location: selectedRange.location, length: 0)
      }
      if let range = update.selectedRange {
        let selected = NSRange(location: range.location, length: range.length)
        if selectedRange != selected { selectedRange = selected }
        // The focus follows the selection into the view that shows it, as
        // the DOM focus follows it into a table cell.
        if controller.root.editorHasFocus, !isFirstResponder, window != nil {
          moveFocusWithinEditor(to: self)
        }
        // `updateDOMSelection`'s `scrollIntoViewIfNeeded`: a collapsed
        // caret in the focused editor is kept in view, as when typing at the
        // end of a scrolled composer.
        if selected.length == 0, isFirstResponder,
          !update.tags.contains(SKIP_SCROLL_INTO_VIEW_TAG)
        {
          scrollCaretToVisible(selected)
        }
      }
      if tellsKeyboard {
        inputDelegate?.textDidChange(self)
        inputDelegate?.selectionDidChange(self)
      }
      showsTextSelection = update.selectedNodes.isEmpty && !update.selectionIsElsewhere
      showLastBlockAtCaret()
      if update.tags.contains(FOCUS_TAG), rootView == nil, !hasFocus {
        focus()
      }
      setNeedsLayout()
      if heightRange != nil {
        updateHeightScrolling()
        invalidateIntrinsicContentSize()
      }
      tableGrid?.cellDidRender(self)
    }

    /// Keeps the caret at `range` in view. A cell's view does not scroll:
    /// the grid scrolls sideways to it, and the root's view down to it.
    private func scrollCaretToVisible(_ range: NSRange) {
      guard let rootView, let grid = tableGrid else {
        scrollRangeToVisible(range)
        return
      }
      guard let position = position(from: beginningOfDocument, offset: range.location) else {
        return
      }
      let caret = caretRect(for: position).insetBy(dx: -4, dy: -4)
      guard !caret.isNull, !caret.isInfinite else { return }
      grid.scrollToVisible(caret, in: self)
      rootView.layoutIfNeeded()
      rootView.scrollRectToVisible(rootView.convert(caret, from: self), animated: false)
    }

    /// Lays a table's line out again for its grid's new height. TextKit 2
    /// keeps an attachment's bounds with its layout fragment, which
    /// `invalidateLayout(for:)` reuses; an attribute edit of the table's
    /// character makes a new fragment, which asks for them again.
    private func invalidateTableLine(_ key: NodeKey) {
      guard let span = controller.document.span(key), span.location < textStorage.length else {
        return
      }
      isRendering = true
      defer { isRendering = false }
      textStorage.beginEditing()
      textStorage.edited(
        .editedAttributes, range: NSRange(location: span.location, length: 1), changeInLength: 0)
      textStorage.endEditing()
      setNeedsLayout()
      if heightRange != nil { invalidateIntrinsicContentSize() }
    }

    /// The editor's view that renders the node at `key`: this one, or the
    /// view of the table cell it is in.
    func editorView(showing key: NodeKey) -> LexicalUITextView? {
      if controller.document.span(key) != nil { return self }
      for table in decorators.tables.values {
        for view in table.grid.cellViews.values where view.controller.document.span(key) != nil {
          return view
        }
      }
      return nil
    }

    /// The editor's views of table cells.
    private var cellViews: some Sequence<LexicalUITextView> {
      decorators.tables.values.lazy.flatMap { $0.grid.cellViews.values }
    }

    /// An empty last block's line is TextKit's extra line fragment, which
    /// no character carries: it, and the caret on it, take their look from
    /// the typing attributes, which are the last block's while the caret is
    /// there. Otherwise an empty document's line has the default font's
    /// height rather than the root's `line-height`, until something is
    /// typed.
    private func showLastBlockAtCaret() {
      guard let lastBlockAttributes,
        selectedRange == NSRange(location: textStorage.length, length: 0)
      else { return }
      let text = textStorage.string as NSString
      guard text.length == 0 || [0x0A, 0x2028].contains(text.character(at: text.length - 1)),
        !NSDictionary(dictionary: typingAttributes).isEqual(to: lastBlockAttributes)
      else { return }
      typingAttributes = lastBlockAttributes
      // TextKit keeps a line it already measured until it is laid out
      // again.
      if let layoutManager = textLayoutManager {
        layoutManager.enumerateTextLayoutFragments(
          from: layoutManager.documentRange.endLocation, options: [.reverse]
        ) { fragment in
          layoutManager.invalidateLayout(for: fragment.rangeInElement)
          return false
        }
      }
    }

    private func textRange(_ range: NSRange) -> NSTextRange? {
      guard let contentManager = textLayoutManager?.textContentManager,
        let start = contentManager.location(
          contentManager.documentRange.location, offsetBy: range.location),
        let end = contentManager.location(start, offsetBy: range.length)
      else { return nil }
      return NSTextRange(location: start, end: end)
    }

    /// Underlines the marked text, as rendering attributes so the storage
    /// keeps the model's.
    private func showMarkedText() {
      // Nothing is underlined, and nothing should be.
      guard controller.markedRange != nil || showsMarkedText else { return }
      showsMarkedText = controller.markedRange != nil
      guard let layoutManager = textLayoutManager else { return }
      layoutManager.removeRenderingAttribute(.underlineStyle, for: layoutManager.documentRange)
      if let marked = controller.markedRange,
        let range = textRange(NSRange(location: marked.location, length: marked.length))
      {
        layoutManager.addRenderingAttribute(
          .underlineStyle, value: NSUnderlineStyle.single.rawValue, for: range)
      }
    }

    /// Draws the controller's highlights again: `BlockBarsView` paints
    /// them behind the text, so the storage keeps the model's attributes.
    private func showHighlights() {
      setNeedsLayout()
    }

    /// The rects of the controller's highlights in content coordinates,
    /// with their colors. Each covers its line's text box, as the
    /// selection does: on the web a highlight is an inline background,
    /// over the font's content area rather than the whole line box.
    private func highlightRects(_ layoutManager: NSTextLayoutManager) -> [(CGRect, UIColor)] {
      var rects: [(CGRect, UIColor)] = []
      for (range, highlight) in controller.highlightedRanges() {
        guard let color = highlight.backgroundColor?.uiColor,
          let textRange = textRange(NSRange(location: range.location, length: range.length))
        else { continue }
        layoutManager.enumerateTextSegments(in: textRange, type: .highlight, options: []) {
          _, segment, _, _ in
          guard let frame = layoutManager.selectionSegment(trimming: segment) else { return true }
          rects.append(
            (frame.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top), color))
          return true
        }
      }
      return rects
    }

    /// The selection's rects, as `highlightRects` gives them, while a
    /// `selectionAlwaysOnDisplay()` mark is in effect and the view is not
    /// the first responder, which hides `UITextView`'s own highlight. A
    /// caret is not marked, as JS's mark of a collapsed range has no width.
    private func selectionMarkRects(_ layoutManager: NSTextLayoutManager) -> [(CGRect, UIColor)] {
      guard selectionMarks > 0, !isFirstResponder, showsTextSelection, selectedRange.length > 0,
        let textRange = textRange(selectedRange)
      else { return [] }
      let color = tintColor.withAlphaComponent(0.25)
      var rects: [(CGRect, UIColor)] = []
      layoutManager.enumerateTextSegments(in: textRange, type: .highlight, options: []) {
        _, segment, _, _ in
        guard let frame = layoutManager.selectionSegment(trimming: segment) else { return true }
        rects.append(
          (frame.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top), color))
        return true
      }
      return rects
    }

    /// Puts a `CheckboxControl` over each check box in `markers`, and
    /// removes those of items that no longer have one.
    private func layoutCheckboxes(_ markers: [(NodeKey, CGRect, TextKitListMarkerLayout)]) {
      var keep: Set<NodeKey> = []
      for (key, line, layout) in markers {
        guard case .checkbox = layout.marker else { continue }
        let font = layout.text.uiFont(traitCollection.preferredContentSizeCategory)
        let (start, side) = layout.checkboxOffset(fontSize: font.pointSize)
        let box = CGRect(
          x: layout.isRightToLeft ? line.maxX - start - side : line.minX + start,
          y: line.minY, width: side, height: line.height)
        let target = max(44, side)
        let control = checkboxes[key] ?? CheckboxControl()
        if checkboxes[key] == nil {
          control.onToggle = { [weak self] key in
            self?.perform { try self?.controller.toggleChecked(key) }
          }
          checkboxes[key] = control
          addSubview(control)
        }
        control.key = key
        control.frame = box.insetBy(dx: (side - target) / 2, dy: min(0, (line.height - target) / 2))
        keep.insert(key)
      }
      for (key, control) in checkboxes where !keep.contains(key) {
        control.removeFromSuperview()
        checkboxes[key] = nil
      }
    }

    /// Lays out the quote bars and list markers behind the text.
    public override func layoutSubviews() {
      super.layoutSubviews()
      // Text wraps differently at another width.
      if heightRange != nil, bounds.width != lastLaidOutWidth {
        lastLaidOutWidth = bounds.width
        updateHeightScrolling()
        invalidateIntrinsicContentSize()
      }
      // The bars are in content coordinates, so the view starts at the
      // content's origin even while the content is pulled past its top.
      blockBarsView.frame = CGRect(
        x: 0, y: 0, width: max(contentSize.width, bounds.maxX),
        height: max(contentSize.height, bounds.maxY))
      guard let layoutManager = textLayoutManager else { return }
      let document = controller.document
      let padding = textContainer.lineFragmentPadding
      // Dynamic Type scales the theme's lengths as it does its fonts.
      let scale = traitCollection.preferredContentSizeCategory.themeScale
      var markers: [(NodeKey, CGRect, TextKitListMarkerLayout)] = []
      for (key, layout) in controller.listMarkers.mapValues({ $0.scaled(by: scale) }) {
        guard let span = document.span(key),
          let range = textRange(
            NSRange(
              location: span.location,
              length: min(max(span.length, 1), document.length - span.location)))
        else { continue }
        var line: CGRect?
        layoutManager.enumerateTextSegments(in: range, type: .standard, options: []) {
          _, segment, _, _ in
          if let first = line, segment.minY >= first.maxY { return false }
          line = line.map { $0.union(segment) } ?? segment
          return true
        }
        guard let line else { continue }
        // Around the line's text as drawn: the marker is on the text's
        // baseline, which a tall inline decorator puts low in its line.
        let midY = layoutManager.firstLineTextMidY(at: range.location) ?? line.midY
        markers.append(
          (
            key,
            CGRect(
              x: textContainerInset.left + padding,
              y: textContainerInset.top + midY - line.height / 2,
              width: textContainer.size.width - 2 * padding, height: line.height),
            layout
          ))
      }
      blockBarsView.contentSizeCategory = traitCollection.preferredContentSizeCategory
      blockBarsView.markers = markers.map { ($0.1, $0.2) }
      layoutCheckboxes(markers)
      var bars: [(CGRect, UIColor)] = []
      for (key, blockBars) in controller.blockBars {
        guard let span = document.span(key), let frame = blockLinesFrame(layoutManager, span)
        else { continue }
        for bar in blockBars.map({ $0.scaled(by: scale) }) {
          bars.append(
            (
              CGRect(
                x: textContainerInset.left + textContainer.lineFragmentPadding + bar.offset,
                y: textContainerInset.top + frame.minY, width: bar.width, height: frame.height),
              bar.color.uiColor
            ))
        }
      }
      blockBarsView.bars = bars
      blockBarsView.boxes = controller.blockBoxes.compactMap { key, layout in
        guard let span = document.span(key), let frame = blockLinesFrame(layoutManager, span)
        else { return nil }
        return blockBox(
          layout.scaled(by: scale), span: span, layoutManager,
          lines: CGRect(
            x: textContainerInset.left + padding, y: textContainerInset.top + frame.minY,
            width: textContainer.size.width - 2 * padding, height: frame.height))
      }
      blockBarsView.highlights = highlightRects(layoutManager) + selectionMarkRects(layoutManager)
      sendSubviewToBack(blockBarsView)
      layoutPlaceholder(layoutManager)
    }

    /// Puts the placeholder on the first line, centered in it as the
    /// line's own text is, and as wide as the lines (upstream's is a line
    /// of the root's text over the first).
    private func layoutPlaceholder(_ layoutManager: NSTextLayoutManager) {
      var line: CGRect?
      if showsPlaceholder, let range = textRange(NSRange(location: 0, length: 0)) {
        layoutManager.enumerateTextSegments(in: range, type: .standard, options: []) {
          _, segment, _, _ in
          line = segment
          return false
        }
      }
      guard let line else {
        placeholderLabel.isHidden = true
        return
      }
      let attributes = controller.theme.placeholderAttributes
      let font = attributes.uiFont(traitCollection.preferredContentSizeCategory)
      let height = font.ascender - font.descender
      // An empty document's line is TextKit's extra line fragment, which
      // has the font's own height here; text typed there gets the root's
      // `line-height`, which the placeholder is centered in as on the web.
      let lineHeight = max(
        line.height, (controller.theme["root"]?.lineHeightMultiple ?? 0) * font.pointSize)
      let padding = textContainer.lineFragmentPadding
      var label: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: attributes.foregroundColor.uiColor,
      ]
      if attributes.tracking != 0 {
        let scale = traitCollection.preferredContentSizeCategory.themeScale
        label[.tracking] = attributes.tracking * scale
      }
      placeholderLabel.attributedText = NSAttributedString(
        string: placeholder ?? "", attributes: label)
      placeholderLabel.frame = CGRect(
        x: textContainerInset.left + padding,
        y: textContainerInset.top + line.minY + (lineHeight - height) / 2,
        width: textContainer.size.width - 2 * padding, height: ceil(height))
      placeholderLabel.isHidden = false
    }

    public override var accessibilityValue: String? {
      get { showsPlaceholder ? placeholder : super.accessibilityValue }
      set { super.accessibilityValue = newValue }
    }

    /// The lines of the block at `span`, in container coordinates. The
    /// line a block ends on holds none of its characters when the block is
    /// empty or ends with a line break: it is the next block's separator's
    /// line, or TextKit's extra line fragment at the end of the text. It is
    /// the block's line all the same, as a trailing `<br>` gives the web's
    /// block an empty line box, so the line at the block's end joins it.
    func blockLinesFrame(
      _ layoutManager: NSTextLayoutManager, _ span: TextKitSpan
    )
      -> CGRect?
    {
      let text = textStorage.string as NSString
      let end = min(span.end, text.length)
      func frame(_ range: NSRange) -> CGRect? {
        guard let range = textRange(range) else { return nil }
        var frame: CGRect?
        layoutManager.enumerateTextSegments(in: range, type: .standard, options: []) {
          _, segment, _, _ in
          frame = frame.map { $0.union(segment) } ?? segment
          return true
        }
        return frame
      }
      let lines = frame(NSRange(location: span.location, length: end - span.location))
      guard end == span.location || text.character(at: end - 1) == 0x2028,
        let last = frame(NSRange(location: end, length: 0))
      else { return lines }
      return lines.map { $0.union(last) } ?? last
    }

    /// `layout`'s box behind the block's lines, `lines` (starting where line
    /// fragments do), with its corners and border, and its gutter with a number on the first line of each
    /// of the block's lines (the text after each line break).
    private func blockBox(
      _ layout: TextKitBlockBoxLayout, span: TextKitSpan, _ layoutManager: NSTextLayoutManager,
      lines: CGRect
    ) -> BlockBarsView.Box {
      let box = layout.box
      let isRTL = layout.isRightToLeft
      let frame = CGRect(
        x: isRTL ? lines.minX : lines.minX + box.offset, y: lines.minY - box.paddingTop,
        width: lines.width - box.offset, height: lines.height + box.paddingTop + box.paddingBottom)
      var drawing = BlockBarsView.Box(frame: frame, color: box.color.uiColor)
      drawing.outline = box.border.map {
        ($0, ($0.color ?? layout.text.foregroundColor).uiColor)
      }
      guard let gutter = box.gutter else { return drawing }
      let gutterFrame = CGRect(
        x: isRTL ? frame.maxX - gutter.width : frame.minX, y: frame.minY, width: gutter.width,
        height: frame.height)
      drawing.gutter = (gutterFrame, gutter.backgroundColor.uiColor)
      drawing.border = (
        CGRect(
          x: isRTL ? gutterFrame.minX - gutter.borderWidth : gutterFrame.maxX, y: frame.minY,
          width: gutter.borderWidth, height: frame.height),
        gutter.borderColor.uiColor
      )
      let font = layout.text.uiFont(traitCollection.preferredContentSizeCategory)
      let attributes: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: gutter.foregroundColor.uiColor,
      ]
      let text = textStorage.string as NSString
      var start = span.location
      var number = 1
      while start <= span.end {
        let end = text.range(
          of: "\u{2028}", range: NSRange(location: start, length: span.end - start)
        ).location
        var line: CGRect?
        if let range = textRange(
          NSRange(location: start, length: min(1, max(0, text.length - start))))
        {
          layoutManager.enumerateTextSegments(in: range, type: .standard, options: []) {
            _, segment, _, _ in
            line = segment
            return false
          }
        }
        if let line {
          let string = NSAttributedString(string: "\(number)", attributes: attributes)
          let width = string.size().width
          let y = textContainerInset.top + line.midY - (font.ascender - font.descender) / 2
          let x =
            isRTL ? gutterFrame.minX + gutter.padding : gutterFrame.maxX - gutter.padding - width
          drawing.numbers.append((string, CGPoint(x: x, y: y)))
        }
        guard end != NSNotFound else { break }
        start = end + 1
        number += 1
      }
      return drawing
    }

    // MARK: Keys

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
      var unhandled: Set<UIPress> = []
      for press in presses {
        guard let key = press.key, controller.markedRange == nil else {
          unhandled.insert(press)
          continue
        }
        var handled = false
        perform {
          handled = try controller.keyDown(KeyboardEvent(key, timeStamp: press.timestamp * 1000))
        }
        if !handled { unhandled.insert(press) }
      }
      if !unhandled.isEmpty {
        // A shifted key the text view handles (a shift-arrow) extends the
        // selection from the model's anchor.
        isExtendingSelection = unhandled.contains { $0.key?.modifierFlags.contains(.shift) == true }
        isPassingPresses = true
        defer {
          isExtendingSelection = false
          isPassingPresses = false
        }
        super.pressesBegan(unhandled, with: event)
      }
    }

    // MARK: Text input

    private func beforeInput(_ inputType: String, data: String? = nil) {
      perform { try controller.beforeInput(inputType, data: data) }
    }

    private func nsRange(_ range: UITextRange) -> NSRange {
      let location = offset(from: beginningOfDocument, to: range.start)
      return NSRange(location: location, length: offset(from: range.start, to: range.end))
    }

    private func textKitRange(_ range: UITextRange) -> TextKitRange {
      let range = nsRange(range)
      return TextKitRange(location: range.location, length: range.length)
    }

    public override func insertText(_ text: String) {
      // The software keyboard's Return has no key press. Safari sends a
      // `keydown` of Enter for it, which a menu open in the editor takes.
      if text == "\n", !isPassingPresses, controller.markedRange == nil {
        clearInlinePrediction()
        var handled = false
        perform(keyboard: true) {
          handled = try controller.keyDown(KeyboardEvent(key: "Enter", code: "Enter"))
        }
        if handled { return }
      }
      if canLetUIKitEdit(range: selectedRange, replacement: text) {
        super.insertText(text)
        perform(keyboard: true) {}
        return
      }
      clearInlinePrediction()
      perform(keyboard: true) { try controller.insertText(text) }
    }

    public override func deleteBackward() {
      clearInlinePrediction()
      let sel = selectedRange
      let target: NSRange? =
        sel.length > 0
        ? sel
        : (sel.location > 0 ? NSRange(location: sel.location - 1, length: 1) : nil)
      if let target, canLetUIKitEdit(range: target, replacement: "") {
        let previous = nativeInputType
        nativeInputType = "deleteContentBackward"
        defer { nativeInputType = previous }
        super.deleteBackward()
        perform(keyboard: true) {}
        return
      }
      perform(keyboard: true) { try controller.beforeInput("deleteContentBackward") }
    }

    public override var hasText: Bool { allowsDeleteWhenEmpty || controller.document.length > 0 }

    public override func replace(_ range: UITextRange, withText text: String) {
      clearInlinePrediction()
      perform(keyboard: true) {
        try controller.insertText(text, replacementRange: textKitRange(range))
      }
    }

    public override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
      clearInlinePrediction()
      perform(keyboard: true) {
        try controller.setMarkedText(
          markedText ?? "",
          selectedRange: TextKitRange(
            location: selectedRange.location, length: selectedRange.length))
      }
    }

    /// The keyboard's inline prediction is marked text in the secondary
    /// color with the caret before it. The text view shows it, and the
    /// model doesn't see it: the keyboard types the words it accepts, and
    /// anything else takes it away.
    public override func setAttributedMarkedText(
      _ markedText: NSAttributedString?, selectedRange: NSRange
    ) {
      if let markedText, markedText.length > 0, selectedRange == NSRange(location: 0, length: 0),
        controller.markedRange == nil, !editor.isComposing(),
        markedText.attribute(.foregroundColor, at: 0, effectiveRange: nil) != nil
      {
        clearInlinePrediction()
        let location = self.selectedRange.location
        isRendering = true
        defer { isRendering = false }
        super.setAttributedMarkedText(markedText, selectedRange: selectedRange)
        inlinePredictionRange = NSRange(location: location, length: markedText.length)
        return
      }
      if inlinePredictionRange != nil, markedText?.length ?? 0 == 0 {
        clearInlinePrediction()
        return
      }
      setMarkedText(markedText?.string, selectedRange: selectedRange)
    }

    /// Takes the inline prediction away, leaving the model's text.
    private func clearInlinePrediction() {
      guard let prediction = inlinePredictionRange else { return }
      inlinePredictionRange = nil
      let wasRendering = isRendering
      isRendering = true
      defer { isRendering = wasRendering }
      super.setAttributedMarkedText(
        NSAttributedString(string: ""), selectedRange: NSRange(location: 0, length: 0))
      if textStorage.length > controller.document.length {
        textStorage.replaceCharacters(
          in: NSIntersectionRange(prediction, NSRange(location: 0, length: textStorage.length)),
          with: "")
      }
    }

    public override func unmarkText() {
      if inlinePredictionRange != nil {
        clearInlinePrediction()
        return
      }
      perform(keyboard: true) { try controller.unmarkText() }
    }

    public override var markedTextRange: UITextRange? {
      if inlinePredictionRange != nil { return super.markedTextRange }
      guard let marked = controller.markedRange,
        let start = position(from: beginningOfDocument, offset: marked.location),
        let end = position(from: start, offset: marked.length)
      else { return nil }
      return textRange(from: start, to: end)
    }

    /// The backstop for edits that reach the text another way (dictation,
    /// Writing Tools, menu actions): they become a replacement of that
    /// range, and the text is left alone. The keyboard asks first for what
    /// it types over the selection or the marked text, and then calls
    /// `insertText(_:)` or `setMarkedText(_:selectedRange:)`, so that
    /// change, and any while it composes, is let through to them: refusing
    /// it would cut the IME's composition short.
    public func textView(
      _ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String
    ) -> Bool {
      if isRendering { return true }
      // While composing, or showing an inline prediction, the keyboard asks
      // with the caret and the key it typed, not the marked text.
      if controller.markedRange != nil || inlinePredictionRange != nil
        || canLetUIKitEdit(range: range, replacement: text)
      {
        return true
      }
      perform {
        let target = TextKitRange(location: range.location, length: range.length)
        if text.isEmpty {
          // The keyboard's delete key with nothing before the caret asks to
          // delete the empty range there, which is Backspace, as Safari
          // reports `deleteContentBackward` with a collapsed target range;
          // as `deleteContent` it would delete forward.
          try controller.beforeInput(
            range.length == 0 && range == selectedRange ? "deleteContentBackward" : "deleteContent",
            targetRange: target)
        } else {
          try controller.insertText(text, replacementRange: target)
        }
      }
      return false
    }

    /// No menu for a decorator's attachment: the decorator's view takes its
    /// own presses, as a web decorator's component does. UIKit's menu for an
    /// attachment would offer to copy or save an image it doesn't have,
    /// over a blank preview, and would take the long press that drags a
    /// selected decorator. Links keep UIKit's menu.
    public func textView(
      _ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu
    ) -> UITextItem.MenuConfiguration? {
      if case .textAttachment(let attachment) = textItem.content,
        attachment is LexicalDecoratorAttachment
      {
        return nil
      }
      return UITextItem.MenuConfiguration(menu: defaultMenu)
    }

    public override func toggleBoldface(_ sender: Any?) { beforeInput("formatBold") }
    public override func toggleItalics(_ sender: Any?) { beforeInput("formatItalic") }
    public override func toggleUnderline(_ sender: Any?) { beforeInput("formatUnderline") }

    /// `historyUndo`: undoes through the editor's history.
    public func undo() { beforeInput("historyUndo") }
    /// `historyRedo`: redoes through the editor's history.
    public func redo() { beforeInput("historyRedo") }
    public var editorCanUndo: Bool { canUndo }
    public var editorCanRedo: Bool { canRedo }

    public override func selectAll(_ sender: Any?) {
      perform {
        _ = try editor.update(discrete: true) { [editor] in
          try editor.dispatchCommand(SELECT_ALL_COMMAND, KeyboardEvent(key: "a", metaKey: true))
        }
      }
    }

    // MARK: Selection

    /// The caret is as tall as the font before it, on its line's centered
    /// text, as a browser draws it: `UITextView` makes it as tall as the
    /// line, from where TextKit put the text.
    public override func caretRect(for position: UITextPosition) -> CGRect {
      let caret = super.caretRect(for: position)
      let offset = self.offset(from: beginningOfDocument, to: position)
      // The end of the text has no layout fragment of its own: the caret
      // there is on the last character's (or on the extra line TextKit
      // adds to it after a final newline).
      let length = textStorage.length
      guard let layoutManager = textLayoutManager,
        let location = textRange(
          NSRange(location: offset == length && length > 0 ? length - 1 : offset, length: 0))?
          .location,
        let fragment = layoutManager.textLayoutFragment(for: location)
      else { return caret }
      let frame = fragment.layoutFragmentFrame
      let top = textContainerInset.top + frame.minY
      // The line the caret is on, which `UITextView` put it beside.
      guard
        let line = fragment.textLineFragments.first(where: { line in
          let bounds = line.typographicBounds
          return top + bounds.minY <= caret.midY && caret.midY < top + bounds.maxY
        }) ?? fragment.textLineFragments.last
      else { return caret }
      // The text before the caret, or at the start of a line the text after.
      let string = textStorage.string as NSString
      let index = offset > 0 && string.character(at: offset - 1) != 0x0A ? offset - 1 : offset
      let font =
        index < string.length
        ? textStorage.attribute(.font, at: index, effectiveRange: nil) as? UIFont
        : typingAttributes[.font] as? UIFont
      let ascent = font?.ascender ?? line.fontExtents?.ascent ?? 0
      let descent = font.map { -$0.descender } ?? line.fontExtents?.descent ?? 0
      guard ascent + descent > 0 else { return caret }
      let textOffset =
        line.fontExtents == nil
        ? line.textOffset(ascent: ascent, descent: descent) : line.textOffset
      let baseline = top + line.typographicBounds.minY + line.glyphOrigin.y - textOffset
      return CGRect(
        x: caret.minX, y: baseline - ascent, width: caret.width, height: ascent + descent)
    }

    /// The selection covers only each line's text, as a browser
    /// highlights it: `UITextView`'s rects are whole line boxes, from the
    /// container's edge on each line the selection runs through.
    public override func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
      let rects = super.selectionRects(for: range)
      guard let layoutManager = textLayoutManager else { return rects }
      let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top)
      return rects.compactMap { rect in
        let segment = rect.rect.offsetBy(dx: -origin.x, dy: -origin.y)
        // A selected horizontal rule is outlined, without handles: a node
        // selection has no DOM range for Safari to put them on.
        if layoutManager.isHorizontalRule(at: CGPoint(x: segment.minX, y: segment.midY)) {
          return nil
        }
        let trimmed =
          layoutManager.selectionSegment(trimming: segment)
          // The start and the end keep a rect, for their handles.
          ?? ((rect.containsStart || rect.containsEnd)
            ? CGRect(x: segment.minX, y: segment.minY, width: 0, height: segment.height) : nil)
        guard let trimmed else { return nil }
        return TrimmedSelectionRect(rect, trimmed.offsetBy(dx: origin.x, dy: origin.y))
      }
    }

    /// The text view edited its own text: the edits replay as input.
    public func textViewDidChange(_ textView: UITextView) {
      if isRendering { return }
      perform(keyboard: true) {}
    }

    private func click(count: Int, at point: CGPoint) {
      let targetKey =
        point.y > textContainerInset.top
          + (textLayoutManager?.usageBoundsForTextContainer.maxY ?? 0)
        ? "root"
        : closestPosition(to: point).map {
          controller.nodeKey(at: offset(from: beginningOfDocument, to: $0))
        } ?? "root"
      perform {
        try controller.click(
          MouseEvent(
            "click", clientX: point.x, clientY: point.y, detail: count, targetKey: targetKey))
      }
    }

    public func textViewDidChangeSelection(_ textView: UITextView) {
      showLastBlockAtCaret()
      // A drag of this cell's handle has left it for another cell.
      guard !isRendering, tableGrid?.dragSource !== self else { return }
      if let prediction = inlinePredictionRange,
        selectedRange != NSRange(location: prediction.location, length: 0)
      {
        clearInlinePrediction()
      }
      if !foreignEdits.isEmpty {
        perform(keyboard: true) {}
      }
      let range = selectedRange
      if let current = try? controller.selectedRange(),
        current == TextKitRange(location: range.location, length: range.length)
      {
        return
      }
      perform {
        try controller.setSelectedRange(
          location: range.location, length: range.length, keepsAnchor: isExtendingSelection)
      }
    }

    // MARK: Focus

    /// Turns UIKit's caret, highlight and handles off for a node
    /// selection, and back on (while focused) for text.
    private func showSelectionDisplay() {
      guard
        let display = interactions.lazy.compactMap({ $0 as? UITextSelectionDisplayInteraction })
          .first
      else { return }
      if !showsTextSelection {
        if display.isActivated { display.isActivated = false }
      } else if isFirstResponder, !display.isActivated {
        display.isActivated = true
        // On iOS 26 the display sometimes never runs the update it
        // schedules for itself when it is turned back on, and leaves the
        // handles hidden until something asks again: ask once more after
        // this turn.
        Task { @MainActor [weak display] in display?.setNeedsSelectionUpdate() }
      }
    }

    public override func didMoveToWindow() {
      super.didMoveToWindow()
      if window != nil, focusesInWindow {
        focusesInWindow = false
        focus()
      }
    }

    public override func becomeFirstResponder() -> Bool {
      guard super.becomeFirstResponder() else { return false }
      showSelectionDisplay()
      if selectionMarks > 0 { setNeedsLayout() }
      let root = controller.root
      let isWithinEditor = root.editorHasFocus
      root.editorHasFocus = true
      perform {
        // A view that takes the focus without the selection takes it. A
        // tap in another of the editor's views (a table cell) makes it first
        // responder without a selection change when the caret it places is
        // where the view's own was.
        let selection = try editor.read(.latest) { try getSelection() }
        let range = try controller.selectedRange()
        let isElsewhere = selection is RangeSelection && isWithinEditor && range == nil
        if selection == nil || isElsewhere {
          let range = selectedRange
          try controller.setSelectedRange(location: range.location, length: range.length)
        }
        // From one of the editor's views to another, the focus stays in the
        // editor, as it does between a page's table cells.
        if !isWithinEditor { try controller.focusChanged(true) }
      }
      return true
    }

    public override func resignFirstResponder() -> Bool {
      clearInlinePrediction()
      guard super.resignFirstResponder() else { return false }
      if selectionMarks > 0 { setNeedsLayout() }
      let root = rootView ?? self
      perform {
        if controller.markedRange != nil { try controller.unmarkText() }
      }
      if root.isMovingFocusWithinEditor { return true }
      // A tap in another of the editor's views makes that one the first
      // responder only after this one resigns, so with tables the editor
      // loses the focus once none of its views has it a turn later.
      let blur = { [weak self] in
        guard let self, controller.root.editorHasFocus, !root.hasFocus else { return }
        controller.root.editorHasFocus = false
        perform { try controller.focusChanged(false) }
      }
      if root.decorators.tables.isEmpty {
        blur()
      } else {
        DispatchQueue.main.async { MainActor.assumeIsolated { blur() } }
      }
      return true
    }

    /// A cell's view takes the touches in its cell's padding too, as a
    /// click there puts the caret in the cell on the web, and so UIKit's
    /// handle under its last line, which hangs below the view, reaches
    /// its knob. An unclipped `heightRange` view takes them as far above
    /// and below it as the knobs reach while it shows a range.
    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
      if super.point(inside: point, with: event) { return true }
      if heightRange != nil, !clipsToBounds, isFirstResponder, selectedRange.length > 0,
        bounds.insetBy(dx: 0, dy: -Self.selectionKnobReach).contains(point)
      {
        return true
      }
      return tableGrid?.cellFrame(of: self)?.contains(point) ?? false
    }

    /// How far UIKit's selection handle knobs, with their touch area, reach
    /// past the line they are on.
    private static let selectionKnobReach: CGFloat = 28

    /// Selects from `anchorLocation` of `anchorView`'s text, another of the
    /// editor's views, to `location` of this one's.
    func select(from anchorLocation: Int, of anchorView: LexicalUITextView, to location: Int) {
      perform {
        try controller.select(from: anchorLocation, of: anchorView.controller, to: location)
      }
    }

    /// The location in the text nearest `point`.
    func location(at point: CGPoint) -> Int {
      closestPosition(to: point).map { offset(from: beginningOfDocument, to: $0) } ?? 0
    }

    /// Makes `view`, another of the editor's views, the first responder
    /// without the editor losing the focus.
    func moveFocusWithinEditor(to view: LexicalUITextView) {
      let root = rootView ?? self
      root.isMovingFocusWithinEditor = true
      defer { root.isMovingFocusWithinEditor = false }
      _ = view.becomeFirstResponder()
    }

    // MARK: Clipboard

    public override func copy(_ sender: Any?) {
      perform {
        if let data = try controller.copy() { pasteboard.write(data) }
      }
    }

    public override func cut(_ sender: Any?) {
      perform {
        if let data = try controller.cut() { pasteboard.write(data) }
      }
    }

    public override func paste(_ sender: Any?) {
      perform { try controller.paste(pasteboard.lexicalDataTransfer()) }
    }

    public override func pasteAndMatchStyle(_ sender: Any?) {
      perform { try controller.paste(pasteboard.lexicalDataTransfer(plainTextOnly: true)) }
    }

    public override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
      switch action {
      case #selector(paste(_:)), #selector(pasteAndMatchStyle(_:)): pasteboard.numberOfItems > 0
      // A table selection's cells, which `copy` and `cut` take from the
      // model, while this view's own range is empty.
      case #selector(copy(_:)) where tableGrid?.hasTableSelection == true,
        #selector(cut(_:)) where tableGrid?.hasTableSelection == true:
        action == #selector(copy(_:)) || editor.isEditable()
      default: super.canPerformAction(action, withSender: sender)
      }
    }
  }

  extension LexicalUITextView: @MainActor LexicalRootElement {
    public var isConnected: Bool { window != nil }

    /// Whether this view or one of its table cells' views has the focus.
    public var hasFocus: Bool { isFirstResponder || cellViews.contains { $0.isFirstResponder } }

    public func focus() {
      guard window != nil else {
        focusesInWindow = true
        return
      }
      _ = becomeFirstResponder()
    }

    public func blur() {
      focusesInWindow = false
      if isFirstResponder { _ = resignFirstResponder() }
    }

    /// The caret at `(x, y)` of the view, hit-tested by TextKit.
    public func caretFromPoint(_ x: Double, _ y: Double) throws -> PointCaret? {
      guard let position = closestPosition(to: CGPoint(x: x, y: y)) else { return nil }
      return try controller.caret(at: offset(from: beginningOfDocument, to: position))
    }

    /// Opens `url` with the system's handler for it (a browser for a web
    /// link) through the view's window scene, after the update that asked:
    /// an app has no tab of its own to open it in, so every `target` opens
    /// the same way. Nothing opens while the view is not in a window.
    public func open(_ url: String, _ target: String, _ features: String?) {
      guard let url = URL(string: url) else { return }
      DispatchQueue.main.async { [weak self] in
        self?.window?.windowScene?.open(url, options: nil, completionHandler: nil)
      }
    }

    /// Keeps the selection highlighted while the view is not the first
    /// responder, in the tint color, until the returned function runs.
    public func selectionAlwaysOnDisplay() -> () -> Void {
      selectionMarks += 1
      setNeedsLayout()
      var isMarked = true
      return { [weak self] in
        guard isMarked, let self else { return }
        isMarked = false
        selectionMarks -= 1
        setNeedsLayout()
      }
    }
  }

  // MARK: Drag and drop

  extension LexicalUITextView: UITextDragDelegate, UIDropInteractionDelegate {
    public func textDraggableView(
      _ textDraggableView: any UIView & UITextDraggable,
      itemsForDrag dragRequest: any UITextDragRequest
    ) -> [UIDragItem] {
      let point = dragRequest.dragSession.location(in: self)
      guard let data = controller.report({ try controller.dragStart(x: point.x, y: point.y) }),
        let data
      else { return [] }
      let item = UIDragItem(itemProvider: data.itemProvider())
      item.localObject = self
      return [item]
    }

    /// The drag of the selected decorator `key`'s view (`view`): what
    /// `DRAGSTART_COMMAND`'s handlers put in the drag, as JS drags a
    /// `draggable` element; none leaves the decorator where it is.
    fileprivate func dragItems(forDecorator key: NodeKey, view: UIView) -> [UIDragItem] {
      guard editor.isEditable() else { return [] }
      let frame = convert(view.bounds, from: view)
      guard
        let data = controller.report({ try controller.dragStart(x: frame.midX, y: frame.midY) }),
        let data
      else { return [] }
      let item = UIDragItem(itemProvider: data.itemProvider())
      item.localObject = self
      return [item]
    }

    public func textDraggableView(
      _ textDraggableView: any UIView & UITextDraggable,
      dragSessionDidEnd session: any UIDragSession,
      with operation: UIDropOperation
    ) {
      let isMoveToOtherEditor = operation == .move && !isDropFromSelf
      isDropFromSelf = false
      perform { try controller.dragEnd(isMoveToOtherEditor: isMoveToOtherEditor) }
    }

    public func dropInteraction(
      _ interaction: UIDropInteraction, canHandle session: any UIDropSession
    ) -> Bool {
      // Text, or any file (`DataTransfer.load`).
      session.hasItemsConforming(
        toTypeIdentifiers: TextKitPasteboard.types.map(\.type) + ["public.data"])
    }

    public func dropInteraction(
      _ interaction: UIDropInteraction, sessionDidUpdate session: any UIDropSession
    ) -> UIDropProposal {
      let isFromSelf = session.localDragSession?.items.contains {
        $0.localObject as? LexicalUITextView === self
      }
      return UIDropProposal(operation: isFromSelf == true ? .move : .copy)
    }

    public func dropInteraction(
      _ interaction: UIDropInteraction, performDrop session: any UIDropSession
    ) {
      let point = session.location(in: self)
      isDropFromSelf =
        session.localDragSession?.items.contains { $0.localObject as? LexicalUITextView === self }
        ?? false
      DataTransfer.load(session.items.map(\.itemProvider)) { [weak self] data in
        self?.perform { _ = try self?.controller.drop(data, x: point.x, y: point.y) }
      }
    }
  }

  /// The tap target over a check list item's box (`BlockBarsView` draws
  /// the box): at least 44 points square, as the HIG asks of a control.
  final class CheckboxControl: UIControl {
    var key: NodeKey = ""
    var onToggle: ((NodeKey) -> Void)?

    override init(frame: CGRect) {
      super.init(frame: frame)
      addTarget(self, action: #selector(toggle), for: .touchUpInside)
      isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func toggle() { onToggle?(key) }
  }

  /// A selection rect of `UITextView`'s with another frame.
  private final class TrimmedSelectionRect: UITextSelectionRect {
    private let base: UITextSelectionRect
    private let frame: CGRect

    init(_ base: UITextSelectionRect, _ frame: CGRect) {
      self.base = base
      self.frame = frame
    }

    override var rect: CGRect { frame }
    override var writingDirection: NSWritingDirection { base.writingDirection }
    override var containsStart: Bool { base.containsStart }
    override var containsEnd: Bool { base.containsEnd }
    override var isVertical: Bool { base.isVertical }
  }

  /// Draws quote bars and list markers behind the text.
  final class BlockBarsView: UIView {
    /// A block's box, with its gutter, the gutter's border and numbers,
    /// and the box's own border and corners in the border's color.
    struct Box {
      var frame: CGRect
      var color: UIColor
      var gutter: (CGRect, UIColor)?
      var border: (CGRect, UIColor)?
      var numbers: [(NSAttributedString, CGPoint)] = []
      var outline: (TextKitBorder, UIColor)?
    }

    var boxes: [Box] = [] {
      didSet { setNeedsDisplay() }
    }
    var bars: [(CGRect, UIColor)] = [] {
      didSet { setNeedsDisplay() }
    }
    /// Each list item's first line, with its marker.
    var markers: [(CGRect, TextKitListMarkerLayout)] = [] {
      didSet { setNeedsDisplay() }
    }
    /// The highlights' rects, over the boxes and bars.
    var highlights: [(CGRect, UIColor)] = [] {
      didSet { setNeedsDisplay() }
    }
    var contentSizeCategory = UIContentSizeCategory.large

    override func draw(_ rect: CGRect) {
      let context = UIGraphicsGetCurrentContext()
      for box in boxes where box.frame.intersects(rect) {
        // A box without a border is a plain rectangle, as before borders.
        let outline = box.outline.map { UIBezierPath(roundedRect: box.frame, border: $0.0) }
        box.color.setFill()
        if let outline { outline.fill() } else { UIRectFill(box.frame) }
        if box.gutter != nil {
          // The gutter is inside the box's rounded corners.
          context?.saveGState()
          outline?.addClip()
          for (frame, color) in [box.gutter, box.border].compactMap({ $0 }) {
            color.setFill()
            UIRectFill(frame)
          }
          context?.restoreGState()
        }
        if let border = box.outline { strokeBorder(border.0, of: box.frame, color: border.1) }
        for (string, point) in box.numbers { string.draw(at: point) }
      }
      for (frame, color) in bars where frame.intersects(rect) {
        color.setFill()
        UIRectFill(frame)
      }
      for (line, layout) in markers where line.intersects(rect) {
        draw(layout, line: line)
      }
      for (frame, color) in highlights where frame.intersects(rect) {
        color.setFill()
        UIRectFillUsingBlendMode(frame, .normal)
      }
    }

    /// Where text in `font` sits in its first line `line`, centered on the
    /// text as `CenteredLineLayoutFragment` draws it.
    private func glyphBox(_ font: UIFont, _ line: CGRect) -> CGRect {
      let height = font.ascender - font.descender
      return CGRect(x: line.minX, y: line.midY - height / 2, width: line.width, height: height)
    }

    /// `layout`'s marker on the item's first line, `line`: a text marker
    /// in the item's font ending `TextKitListMarker.gap` before the text,
    /// or the playground theme's check box.
    private func draw(_ layout: TextKitListMarkerLayout, line: CGRect) {
      let isRTL = layout.isRightToLeft
      // The marker's font and place scale with Dynamic Type as the text and
      // the paragraph's indent do (`layout` is scaled).
      let font = layout.text.uiFont(contentSizeCategory)
      switch layout.marker {
      case .text(let marker):
        let string = NSAttributedString(
          string: marker,
          attributes: [.font: font, .foregroundColor: layout.text.foregroundColor.uiColor])
        let width = string.size().width
        let end = layout.headIndent - TextKitListMarker.gap * contentSizeCategory.themeScale
        let x = isRTL ? line.maxX - end : line.minX + end - width
        string.draw(at: CGPoint(x: x, y: glyphBox(font, line).minY))
      case .checkbox(let checked):
        let (start, side) = layout.checkboxOffset(fontSize: font.pointSize)
        let box = CGRect(
          x: isRTL ? line.maxX - start - side : line.minX + start,
          y: glyphBox(font, line).midY - side / 2, width: side, height: side)
        let style = layout.checkbox ?? TextKitCheckbox()
        if let fill = style.backgroundColor {
          fill.uiColor.setFill()
          UIBezierPath(roundedRect: box, border: style.border ?? TextKitBorder()).fill()
        }
        if let border = style.border {
          strokeBorder(
            border, of: box, color: (border.color ?? layout.text.foregroundColor).uiColor)
        }
        if checked {
          let mark = UIBezierPath()
          mark.move(to: CGPoint(x: box.minX + 0.27 * box.width, y: box.minY + 0.52 * box.height))
          mark.addLine(to: CGPoint(x: box.minX + 0.43 * box.width, y: box.minY + 0.68 * box.height))
          mark.addLine(to: CGPoint(x: box.minX + 0.74 * box.width, y: box.minY + 0.32 * box.height))
          mark.lineWidth = max(1.5, 0.12 * box.width)
          mark.lineCapStyle = .round
          mark.lineJoinStyle = .round
          style.checkmarkColor.uiColor.setStroke()
          mark.stroke()
        }
      }
    }

    /// Strokes `border` inside the edge of `frame`, around its rounded
    /// corners.
    private func strokeBorder(_ border: TextKitBorder, of frame: CGRect, color: UIColor) {
      guard border.width > 0 else { return }
      let inset = border.width / 2
      let path = UIBezierPath(
        roundedRect: frame.insetBy(dx: inset, dy: inset),
        border: TextKitBorder(cornerRadius: border.cornerRadius - inset))
      path.lineWidth = border.width
      color.setStroke()
      path.stroke()
    }
  }

  extension NSTextContainer {
    /// The height of `text` laid out in a container like this one but
    /// `width` wide, in a text system of its own, leaving this one as it
    /// is.
    fileprivate func usageHeight(of text: NSAttributedString, atWidth width: CGFloat) -> CGFloat {
      let container = NSTextContainer(
        size: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
      container.lineFragmentPadding = lineFragmentPadding
      container.exclusionPaths = exclusionPaths
      container.lineBreakMode = lineBreakMode
      container.maximumNumberOfLines = maximumNumberOfLines
      let layoutManager = NSTextLayoutManager()
      layoutManager.textContainer = container
      let contentStorage = NSTextContentStorage()
      contentStorage.addTextLayoutManager(layoutManager)
      contentStorage.attributedString = text
      layoutManager.ensureLayout(for: layoutManager.documentRange)
      return layoutManager.usageBoundsForTextContainer.height
    }
  }
#endif
