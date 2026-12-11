#if os(macOS)
  import AppKit
  import Lexical
  import LexicalA11y
  import LexicalTextKit

  /// A block separator and a LineBreakNode's character.
  private let lineBreaks = CharacterSet(charactersIn: "\n\u{2028}")

  // The AppKit editor view: a TextKit 2 `NSTextView` that never edits its
  // own storage (Q11, Q12, Q28, Q40). Key presses go to `KEY_DOWN_COMMAND`
  // first; what a handler leaves to the platform reaches `NSTextView` as
  // usual, which moves the selection itself (as a browser does) and sends
  // editing as `NSTextInputClient` calls and NSResponder selectors, which
  // become the `beforeinput` the browser would send. Any edit that still
  // reaches the storage is refused in `shouldChangeText(in:replacementString:)`
  // and sent as a replacement instead.

  /// An `NSTextView` (TextKit 2) driven by a Lexical editor, which it is the
  /// root element of.
  @MainActor
  public final class LexicalNSTextView: NSTextView {
    public let controller: TextKitInputController
    public var editor: Editor { controller.editor }
    /// The pasteboard copy, cut and paste use.
    public var pasteboard: NSPasteboard = .general

    private var isRendering = false
    /// The last key equivalent sent to the editor, which AppKit may send
    /// again as a `keyDown` when nothing else handled it.
    private var keyEquivalentEvent: NSEvent?
    private var canUndo = false
    private var canRedo = false
    private var removeListeners: [() -> Void] = []
    /// Set while a drag that started here is dropped back here.
    private var isDropFromSelf = false
    /// Set when the focus is asked for before the view is in a window: the
    /// view is the root from `init`, while a contenteditable is the root
    /// once it is in the document. It takes the focus when it lands in one.
    private var focusesInWindow = false
    let decorators = DecoratorAttachments()
    /// Set while a shifted key the text view handles is pressed.
    private var isExtendingSelection = false
    /// Set while a drag that began in this cell is over another cell.
    private var isDraggingAcrossCells = false
    /// The cell view and location a drag last extended the selection to.
    private var dragTarget: (view: ObjectIdentifier, location: Int)?
    /// Set while the mouse tracks a triple (or later) click.
    private var isSelectingParagraphs = false
    /// The inline element (a link) under the pointer, underlined as CSS
    /// `:hover` would: view state that never reaches the editor.
    private var hoveredKey: NodeKey?
    /// The runs the hover underlined, which take it off again.
    private var hoverUnderlines: [NSRange] = []
    /// The editor's live region, while this view hosts it
    /// (`AriaLiveRegionExtension`); its announcements are spoken.
    public internal(set) var liveRegion: LiveRegion?

    /// Shown while the editor is empty (`canShowPlaceholder`), over its
    /// first line in the theme's `placeholder` style, and given to
    /// accessibility as the placeholder value: upstream `ContentEditable`'s
    /// `placeholder` and `aria-placeholder`.
    public var placeholder: String? {
      didSet { needsDisplay = true }
    }
    /// The look of the rendered text and the placeholder, the controller's
    /// `theme` (`TextKitTheme.default` until set). A different theme draws
    /// the document again; an equal one leaves it as it is.
    public var theme: TextKitTheme {
      get { controller.theme }
      set {
        guard newValue != controller.theme else { return }
        controller.theme = newValue
        controller.report { try controller.renderAll(replacing: textStorage?.length ?? 0) }
      }
    }
    /// Whether the editor's state can show the placeholder, as of the last
    /// commit.
    public private(set) var canShowPlaceholder = false
    private var showsPlaceholder: Bool { canShowPlaceholder && placeholder?.isEmpty == false }

    /// When set, the view's intrinsic height is its content's
    /// (`contentHeight`) kept within the range, so it grows with its text
    /// up to the upper bound, as a chat composer does. The enclosing scroll
    /// view scrolls past that, given the clamped height. `nil` (the
    /// default) leaves the intrinsic size to `NSTextView`.
    public var heightRange: ClosedRange<CGFloat>? {
      didSet {
        lastClampedHeight = nil
        invalidateIntrinsicContentSize()
        enclosingScrollView?.invalidateIntrinsicContentSize()
      }
    }

    /// The height of the laid-out text with the container inset above and
    /// below it.
    public var contentHeight: CGFloat {
      guard let layoutManager = textLayoutManager else { return 2 * textContainerInset.height }
      layoutManager.ensureLayout(for: layoutManager.documentRange)
      return ceil(layoutManager.usageBoundsForTextContainer.height + 2 * textContainerInset.height)
    }

    /// The `contentHeight` the view would have if it were `width` wide,
    /// measured without changing the view, for a `sizeThatFits` that must
    /// not resize what it measures.
    ///
    /// `width` is the text view's own width, its container inset included.
    /// In a scroll view that is the width the scroll view gives its
    /// document (`contentSize.width`), not the scroll view's frame, which
    /// also holds the scroller and the border. The text wraps as the view
    /// would wrap it at that width: within the container's line fragment
    /// padding, around its exclusion paths, and with its line break mode
    /// and line limit. The result includes the inset above and below the
    /// text, is rounded up to a whole point, and is not clamped by
    /// `heightRange`. A width that leaves no room for text once the insets
    /// are taken out, or one that is not finite, gives `contentHeight` at
    /// the view's current width.
    ///
    /// Lexical on the web has no such method: the browser lays out the
    /// contenteditable, and an app that needs its height asks the DOM
    /// (`scrollHeight`, a `ResizeObserver`). Here the view answers its
    /// platform's own sizing question instead. UIKit asks a view
    /// `sizeThatFits(_:)`, which `UITextView` already answers this way;
    /// `NSView` has no call that sizes a view for a width, so on AppKit it
    /// is this method.
    public func contentHeight(atWidth width: CGFloat) -> CGFloat {
      let inset = textContainerInset
      let textWidth = width - 2 * inset.width
      guard textWidth > 0, textWidth.isFinite, let textContainer, let textStorage,
        textWidth != textContainer.size.width
      else { return contentHeight }
      return ceil(textContainer.usageHeight(of: textStorage, atWidth: textWidth) + 2 * inset.height)
    }

    public override var intrinsicContentSize: NSSize {
      guard let heightRange else { return super.intrinsicContentSize }
      return NSSize(
        width: NSView.noIntrinsicMetric,
        height: min(max(contentHeight, heightRange.lowerBound), heightRange.upperBound))
    }

    /// Tells the layout (and SwiftUI, through the enclosing scroll view)
    /// that the content's height may have changed.
    private func invalidateContentHeight() {
      guard heightRange != nil else { return }
      invalidateIntrinsicContentSize()
      enclosingScrollView?.invalidateIntrinsicContentSize()
    }

    private struct ParagraphLook: Equatable {
      var attributes: TextKitParagraphAttributes
      var text: TextKitTextAttributes
    }

    private var lastLaidOutWidth: CGFloat = 0
    private var lastClampedHeight: CGFloat?
    private var appliedMarkedRange: TextKitRange?
    private var cachedParagraphLooks: [NodeKey: ParagraphLook] = [:]
    private var lastSelectedNodes: Set<NodeKey> = []

    /// The text and paragraph look of the last block.
    private var lastBlockAttributes: [NSAttributedString.Key: Any]?

    /// Kept here because the layout manager refers to it weakly.
    private let contentStorage: NSTextContentStorage
    /// The layout manager's delegate, kept for the same reason.
    private let layoutDelegate = CenteredLineLayoutDelegate()
    /// The caret view, while its frame changes are observed.
    private var observedInsertionIndicator: NSTextInsertionIndicator?
    /// Set while the selection is in another of the editor's views, or is
    /// a table selection: this view shows no caret.
    private var hidesCaret = false
    private var isFittingInsertionIndicator = false

    /// For the text view of a table cell, the view of the editor's root,
    /// which hosts the table; `nil` for that one (DESIGN.md, The table
    /// view).
    private(set) weak var rootView: LexicalNSTextView?
    /// The grid this cell view is in.
    weak var tableGrid: TableGridView?
    /// Set while the view moves the focus to another of the editor's views,
    /// which keeps it inside the editor.
    private var isMovingFocusWithinEditor = false

    public init(editor: Editor, frame: NSRect = .zero) {
      controller = TextKitInputController(editor: editor)
      (contentStorage, layoutManagerBox) = Self.makeTextStack(width: frame.width)
      super.init(frame: frame, textContainer: layoutManagerBox.textContainer)
      setUp()
    }

    /// The text view of table cell `cell` in `root`'s editor: it renders
    /// the cell's subtree and sends its input to the same editor, whose root
    /// element stays `root`.
    init(cell: NodeKey, root: LexicalNSTextView) {
      controller = TextKitInputController(editor: root.editor, cell: cell, root: root.controller)
      rootView = root
      (contentStorage, layoutManagerBox) = Self.makeTextStack(width: 0)
      super.init(frame: .zero, textContainer: layoutManagerBox.textContainer)
      controller.theme = root.theme
      setUp()
    }

    /// The layout manager, kept to set its delegate after `super.init`.
    private let layoutManagerBox: NSTextLayoutManager

    /// `init(frame:textContainer: nil)` leaves the view without a text
    /// system, so the TextKit 2 stack is built here.
    private static func makeTextStack(
      width: CGFloat
    ) -> (
      NSTextContentStorage, NSTextLayoutManager
    ) {
      let contentStorage = NSTextContentStorage()
      let layoutManager = TextBoxLayoutManager()
      contentStorage.addTextLayoutManager(layoutManager)
      let container = NSTextContainer(
        size: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))
      container.widthTracksTextView = true
      layoutManager.textContainer = container
      return (contentStorage, layoutManager)
    }

    private func setUp() {
      let editor = editor
      layoutManagerBox.delegate = layoutDelegate
      isRichText = true
      importsGraphics = false
      allowsUndo = false
      usesFontPanel = false
      // A cell's padding is the grid's, around the cell view.
      textContainerInset = rootView == nil ? NSSize(width: 8, height: 8) : .zero
      if rootView != nil {
        drawsBackground = false
        textContainer?.lineFragmentPadding = 0
      }
      MicrotaskPump.install()
      // Editable while the editor is, as `ContentEditable` renders
      // `contentEditable={isEditable}`.
      isEditable = editor.isEditable()
      removeListeners = [
        editor.registerEditableListener { [weak self] editable in
          MainActor.assumeIsolated { self?.isEditable = editable }
        },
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
      decorators.onClick = { [weak self] key in
        self?.perform { try self?.controller.click(MouseEvent("click", targetKey: key)) }
      }
      decorators.onDrag = { [weak self] key, event, view in
        self?.dragDecorator(key, with: event, view: view)
      }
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
      controller.report { try controller.renderAll(replacing: textStorage?.length ?? 0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    isolated deinit {
      removeListeners.forEach { $0() }
      NotificationCenter.default.removeObserver(self)
    }

    // MARK: Rendering

    /// Applies a commit's edits and styles to the text storage, and the
    /// model's selection to the view.
    private func apply(_ update: TextKitUpdate) {
      isRendering = true
      defer { isRendering = false }
      guard let textStorage else { return }
      let hasStorageChanges =
        !update.edits.isEmpty || !update.restyled.isEmpty || !update.paragraphs.isEmpty
        || !update.decorators.isEmpty
      if hasStorageChanges {
        showHoverUnderline(false)
        if update.isFull { cachedParagraphLooks = [:] }
        var editedRanges: [NSRange] = []
        if !update.isFull && !update.edits.isEmpty {
          editedRanges.reserveCapacity(update.edits.count)
          var shift = 0
          for styled in update.edits.reversed() {
            let edit = styled.edit
            let inserted = edit.string.utf16.count
            if inserted > 0 {
              editedRanges.append(NSRange(location: edit.location + shift, length: inserted))
            }
            shift += inserted - edit.length
          }
        }
        textStorage.beginEditing()
        let base = update.base.nsAttributes
        for edit in update.edits {
          textStorage.replaceCharacters(
            in: NSRange(location: edit.edit.location, length: edit.edit.length),
            with: edit.attributedString(base: base))
        }
        let length = textStorage.length
        for run in update.restyled {
          let range = NSIntersectionRange(
            NSRange(location: run.range.location, length: run.range.length),
            NSRange(location: 0, length: length))
          for key: NSAttributedString.Key in [
            .font, .foregroundColor, .backgroundColor, .underlineStyle, .strikethroughStyle,
            .baselineOffset, .tracking, .lexicalHoverUnderline,
          ] {
            textStorage.removeAttribute(key, range: range)
          }
          textStorage.addAttributes(run.attributes.nsAttributes, range: range)
        }
        let text = textStorage.string as NSString
        for paragraph in update.paragraphs {
          let range = NSIntersectionRange(
            NSRange(location: paragraph.range.location, length: paragraph.range.length),
            NSRange(location: 0, length: length))
          let look = ParagraphLook(attributes: paragraph.attributes, text: paragraph.text)
          let sameLook =
            !update.isFull && update.restyled.isEmpty && cachedParagraphLooks[paragraph.key] == look
          cachedParagraphLooks[paragraph.key] = look
          let style = paragraph.attributes.nsParagraphStyle(font: paragraph.text.nsFont)
          let targetRanges: [NSRange] =
            sameLook
            ? editedRanges.compactMap {
              let overlap = NSIntersectionRange($0, range)
              return overlap.length > 0 ? overlap : nil
            }
            : [range]
          for sub in targetRanges {
            textStorage.addAttribute(.paragraphStyle, value: style, range: sub)
            var start = sub.location
            while start < sub.upperBound {
              let found = text.rangeOfCharacter(
                from: lineBreaks, range: NSRange(location: start, length: sub.upperBound - start))
              guard found.location != NSNotFound else { break }
              if text.character(at: found.location) == 0x2028
                || found.upperBound == range.upperBound
              {
                textStorage.addAttributes(paragraph.text.nsAttributes, range: found)
              }
              start = found.upperBound
            }
          }
          if paragraph.range.end == length,
            range.length == 0 || text.character(at: length - 1) != 0x0A
          {
            var attributes = paragraph.text.nsAttributes
            attributes[.paragraphStyle] = style
            lastBlockAttributes = attributes
          }
        }
        for decorator in update.decorators where decorator.location < length {
          if let attachment = decorators.attachment(for: decorator, editor: editor) {
            textStorage.addAttribute(
              .attachment, value: attachment,
              range: NSRange(location: decorator.location, length: 1))
          }
        }
        textStorage.endEditing()
        if !update.isFull && cachedParagraphLooks.count > 16 {
          for key in cachedParagraphLooks.keys where controller.document.span(key) == nil {
            cachedParagraphLooks[key] = nil
          }
        }
        showHoverUnderline(true)
      }
      if update.isFull || !update.decorators.isEmpty {
        decorators.retain(Set(editor.getDecorators().keys), document: controller.document)
      }
      let selectedNodesChanged = lastSelectedNodes != update.selectedNodes
      lastSelectedNodes = update.selectedNodes
      decorators.select(update.selectedNodes)
      decorators.updateTables(update)
      let placeholderChanged = canShowPlaceholder != update.canShowPlaceholder
      canShowPlaceholder = update.canShowPlaceholder
      // The model ended the composition: so does the input method.
      if update.endsComposition { inputContext?.discardMarkedText() }
      showMarkedText(storageChanged: hasStorageChanges)
      hidesCaret = update.selectionIsElsewhere
      fitInsertionIndicator()
      if update.selectionIsElsewhere, selectedRange().length > 0 {
        // The selection is in another of the editor's views, or a table
        // selection: this one shows none of its own.
        setSelectedRange(NSRange(location: selectedRange().location, length: 0))
      }
      if let range = update.selectedRange {
        let selected = NSRange(location: range.location, length: range.length)
        if selectedRange() != selected { setSelectedRange(selected) }
        // The focus follows the selection into the view that shows it, as
        // the DOM focus follows it into a table cell.
        if controller.root.editorHasFocus, window?.firstResponder !== self, window != nil {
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
      showLastBlockAtCaret()
      if update.tags.contains(FOCUS_TAG), rootView == nil, !hasFocus {
        focus()
      }
      if hasStorageChanges || update.isFull || selectedNodesChanged || placeholderChanged
        || !controller.highlights.isEmpty
      {
        needsDisplay = true
      }
      if let heightRange, hasStorageChanges || update.isFull {
        if bounds.width == 0 {
          lastClampedHeight = nil
          invalidateContentHeight()
        } else {
          let clamped = min(max(contentHeight, heightRange.lowerBound), heightRange.upperBound)
          if clamped != lastClampedHeight {
            lastClampedHeight = clamped
            invalidateContentHeight()
          }
        }
      }
      tableGrid?.cellDidRender(self)
    }

    /// Keeps the caret at `range` in view. A cell's view is in its grid's
    /// clip view, the closest one `scrollRangeToVisible` scrolls: the grid
    /// scrolls sideways to the caret, and the root's view down to it.
    private func scrollCaretToVisible(_ range: NSRange) {
      guard let rootView, let grid = tableGrid else {
        scrollRangeToVisible(range)
        return
      }
      guard let caret = rect(for: range)?.insetBy(dx: -4, dy: -4) else { return }
      grid.scrollToVisible(caret, in: self)
      rootView.scrollToVisible(rootView.convert(caret, from: self))
    }

    /// Lays a table's line out again for its grid's new height. TextKit 2
    /// keeps an attachment's bounds with its layout fragment, which
    /// `invalidateLayout(for:)` reuses; an attribute edit of the table's
    /// character makes a new fragment, which asks for them again.
    private func invalidateTableLine(_ key: NodeKey) {
      guard let span = controller.document.span(key), let textStorage,
        span.location < textStorage.length
      else { return }
      isRendering = true
      defer { isRendering = false }
      let range = NSRange(location: span.location, length: 1)
      textStorage.beginEditing()
      textStorage.edited(.editedAttributes, range: range, changeInLength: 0)
      textStorage.endEditing()
      needsDisplay = true
      invalidateContentHeight()
    }

    /// The editor's view that renders the node at `key`: this one, or the
    /// view of the table cell it is in.
    func editorView(showing key: NodeKey) -> LexicalNSTextView? {
      if controller.document.span(key) != nil { return self }
      for table in decorators.tables.values {
        for view in table.grid.cellViews.values where view.controller.document.span(key) != nil {
          return view
        }
      }
      return nil
    }

    /// An empty last block's line is TextKit's extra line fragment, which
    /// no character carries: it, and the caret on it, take their look from
    /// the typing attributes. With the caret there, they are the last
    /// block's, so the caret moves when only the block's look changes (a
    /// list item that becomes a paragraph), and not once something is typed.
    private func showLastBlockAtCaret() {
      guard let lastBlockAttributes, let textStorage,
        selectedRange() == NSRange(location: textStorage.length, length: 0)
      else { return }
      let changed = !NSDictionary(dictionary: typingAttributes).isEqual(to: lastBlockAttributes)
      typingAttributes = lastBlockAttributes
      // TextKit takes a new look for that line from the typing attributes
      // but keeps a line it already measured where it was, without the
      // block's paragraph spacing (an empty paragraph that becomes a code
      // block stays against the line above), until the fragment is laid
      // out again.
      let text = textStorage.string as NSString
      guard changed,
        text.length == 0 || [0x0A, 0x2028].contains(text.character(at: text.length - 1)),
        let layoutManager = textLayoutManager
      else { return }
      layoutManager.enumerateTextLayoutFragments(
        from: layoutManager.documentRange.endLocation, options: [.reverse]
      ) { fragment in
        layoutManager.invalidateLayout(for: fragment.rangeInElement)
        return false
      }
    }

    /// Underlines the marked text, as rendering attributes so the storage
    /// keeps the model's.
    private func showMarkedText(storageChanged: Bool = false) {
      let marked = controller.markedRange
      if marked == nil && appliedMarkedRange == nil { return }
      if !storageChanged && marked == appliedMarkedRange { return }
      guard let layoutManager = textLayoutManager else { return }
      if appliedMarkedRange != nil {
        layoutManager.removeRenderingAttribute(.underlineStyle, for: layoutManager.documentRange)
      }
      if let marked,
        let range = textRange(NSRange(location: marked.location, length: marked.length))
      {
        layoutManager.addRenderingAttribute(
          .underlineStyle, value: NSUnderlineStyle.single.rawValue, for: range)
      }
      appliedMarkedRange = marked
    }

    /// Draws the controller's highlights again: `drawBackground` paints
    /// them behind the text, so the storage keeps the model's attributes.
    private func showHighlights() {
      needsDisplay = true
    }

    /// The controller's highlights, behind the text, each range's rects
    /// filled with its color. Each covers its line's text box, as the
    /// selection does: on the web a highlight is an inline background,
    /// over the font's content area rather than the whole line box.
    private func drawHighlights(_ layoutManager: NSTextLayoutManager, in rect: NSRect) {
      let origin = textContainerOrigin
      for (range, highlight) in controller.highlightedRanges() {
        guard let color = highlight.backgroundColor,
          let textRange = textRange(NSRange(location: range.location, length: range.length))
        else { continue }
        color.nsColor.setFill()
        layoutManager.enumerateTextSegments(in: textRange, type: .highlight, options: []) {
          _, segment, _, _ in
          guard
            let frame = layoutManager.selectionSegment(trimming: segment)?
              .offsetBy(dx: origin.x, dy: origin.y)
          else { return true }
          if frame.intersects(rect) { frame.fill(using: .sourceOver) }
          return true
        }
      }
    }

    /// Quote bars and list markers, behind the text.
    public override func drawBackground(in rect: NSRect) {
      super.drawBackground(in: rect)
      guard let layoutManager = textLayoutManager else { return }
      let origin = textContainerOrigin
      let padding = textContainer?.lineFragmentPadding ?? 0
      let document = controller.document
      let lineWidth = (textContainer?.size.width ?? bounds.width) - 2 * padding
      for (key, layout) in controller.blockBoxes {
        guard let span = document.span(key), let frame = blockLinesFrame(layoutManager, span)
        else { continue }
        drawBlockBox(
          layout, span: span, layoutManager,
          lines: NSRect(
            x: origin.x + padding, y: origin.y + frame.minY, width: lineWidth,
            height: frame.height))
      }
      for (key, layout) in controller.listMarkers {
        guard let span = document.span(key),
          let line = firstLineFrame(
            layoutManager,
            NSRange(
              location: span.location,
              length: min(max(span.length, 1), document.length - span.location)))
        else { continue }
        // The line in view coordinates, starting where line fragments do,
        // around its text as drawn: the marker is on the text's baseline,
        // which a tall inline decorator puts low in its line.
        let midY =
          textRange(NSRange(location: span.location, length: 0)).flatMap {
            layoutManager.firstLineTextMidY(at: $0.location)
          } ?? line.midY
        drawListMarker(
          layout,
          line: NSRect(
            x: origin.x + padding, y: origin.y + midY - line.height / 2, width: lineWidth,
            height: line.height))
      }
      for (key, bars) in controller.blockBars {
        guard let span = document.span(key), let frame = blockLinesFrame(layoutManager, span)
        else { continue }
        for bar in bars {
          bar.color.nsColor.setFill()
          NSRect(
            x: origin.x + padding + bar.offset, y: origin.y + frame.minY, width: bar.width,
            height: frame.height
          ).fill()
        }
      }
      drawHighlights(layoutManager, in: rect)
      if let frame = placeholderFrame, let placeholder {
        placeholderString(placeholder).draw(
          with: frame, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
      }
    }

    /// Where the placeholder's text is drawn, while it shows: on the first
    /// line, centered in it as the line's own text is, and as wide as the
    /// lines (upstream's is a line of the root's text over the first).
    private var placeholderFrame: NSRect? {
      guard showsPlaceholder, let layoutManager = textLayoutManager,
        let line = firstLineFrame(layoutManager, NSRange(location: 0, length: 0))
      else { return nil }
      let font = controller.theme.placeholderAttributes.nsFont
      let height = font.ascender - font.descender
      let padding = textContainer?.lineFragmentPadding ?? 0
      return NSRect(
        x: textContainerOrigin.x + padding, y: textContainerOrigin.y + line.midY - height / 2,
        width: (textContainer?.size.width ?? bounds.width) - 2 * padding, height: ceil(height))
    }

    /// The placeholder in the theme's look, on one line cut short with an
    /// ellipsis, as `white-space: nowrap; text-overflow: ellipsis` does.
    private func placeholderString(_ placeholder: String) -> NSAttributedString {
      var attributes = controller.theme.placeholderAttributes.nsAttributes
      let style = NSMutableParagraphStyle()
      style.lineBreakMode = .byTruncatingTail
      attributes[.paragraphStyle] = style
      return NSAttributedString(string: placeholder, attributes: attributes)
    }

    /// The text's children and the tables' grids, which `NSTextView` does
    /// not expose, so VoiceOver reaches each cell's text view through its
    /// table (DESIGN.md, The table view).
    public override func accessibilityChildren() -> [Any]? {
      let grids = decorators.tables.values.map(\.grid).filter { $0.window != nil }
      guard !grids.isEmpty else { return super.accessibilityChildren() }
      return (super.accessibilityChildren() ?? []) + grids
    }

    public override func accessibilityPlaceholderValue() -> String? {
      showsPlaceholder ? placeholder : nil
    }

    /// Fills `layout`'s box behind the block's lines, `lines` (in view
    /// coordinates, starting where line fragments do), with its corners
    /// rounded and its border, and draws its gutter with a number on the
    /// first line of each of the block's lines (the text after each line
    /// break).
    private func drawBlockBox(
      _ layout: TextKitBlockBoxLayout, span: TextKitSpan, _ layoutManager: NSTextLayoutManager,
      lines: NSRect
    ) {
      let box = layout.box
      let isRTL = layout.isRightToLeft
      let frame = NSRect(
        x: isRTL ? lines.minX : lines.minX + box.offset, y: lines.minY - box.paddingTop,
        width: lines.width - box.offset, height: lines.height + box.paddingTop + box.paddingBottom)
      // A box without a border is a plain rectangle, as before borders.
      let outline = box.border.map { NSBezierPath(roundedRect: frame, border: $0) }
      box.color.nsColor.setFill()
      if let outline { outline.fill() } else { frame.fill() }
      let gutterFrame = box.gutter.map { gutter in
        NSRect(
          x: isRTL ? frame.maxX - gutter.width : frame.minX, y: frame.minY, width: gutter.width,
          height: frame.height)
      }
      if let gutter = box.gutter, let gutterFrame {
        // The gutter is inside the box's rounded corners.
        NSGraphicsContext.saveGraphicsState()
        outline?.addClip()
        gutter.backgroundColor.nsColor.setFill()
        gutterFrame.fill()
        gutter.borderColor.nsColor.setFill()
        NSRect(
          x: isRTL ? gutterFrame.minX - gutter.borderWidth : gutterFrame.maxX, y: frame.minY,
          width: gutter.borderWidth, height: frame.height
        ).fill()
        NSGraphicsContext.restoreGraphicsState()
      }
      if let border = box.border {
        strokeBorder(border, of: frame, color: border.color ?? layout.text.foregroundColor)
      }
      guard let gutter = box.gutter, let gutterFrame else { return }
      let font = layout.text.nsFont
      let attributes: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: gutter.foregroundColor.nsColor,
      ]
      let text = textStorage?.string as NSString? ?? ""
      var start = span.location
      var number = 1
      while start <= span.end {
        let end = text.range(
          of: "\u{2028}", range: NSRange(location: start, length: span.end - start)
        ).location
        if let line = firstLineFrame(
          layoutManager,
          NSRange(location: start, length: min(1, max(0, text.length - start))))
        {
          let string = NSAttributedString(string: "\(number)", attributes: attributes)
          let width = string.size().width
          let y = textContainerOrigin.y + line.midY - (font.ascender - font.descender) / 2
          let x =
            isRTL ? gutterFrame.minX + gutter.padding : gutterFrame.maxX - gutter.padding - width
          string.draw(at: NSPoint(x: x, y: y))
        }
        guard end != NSNotFound else { break }
        start = end + 1
        number += 1
      }
    }

    /// The first line of `range`, in container coordinates.
    private func firstLineFrame(_ layoutManager: NSTextLayoutManager, _ range: NSRange) -> NSRect? {
      guard let textRange = textRange(range) else { return nil }
      var frame: NSRect?
      layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) {
        _, segment, _, _ in
        if let first = frame, segment.minY >= first.maxY { return false }
        frame = frame.map { $0.union(segment) } ?? segment
        return true
      }
      return frame
    }

    /// Where the item's text sits in its first line `line`, centered on
    /// the text as `CenteredLineLayoutFragment` draws it.
    private func glyphBox(_ layout: TextKitListMarkerLayout, _ line: NSRect) -> NSRect {
      let font = layout.text.nsFont
      let height = font.ascender - font.descender
      return NSRect(x: line.minX, y: line.midY - height / 2, width: line.width, height: height)
    }

    // MARK: Caret

    public override func layout() {
      super.layout()
      fitInsertionIndicator()
      // Text wraps differently at another width.
      if bounds.width != lastLaidOutWidth {
        lastLaidOutWidth = bounds.width
        invalidateContentHeight()
      }
    }

    /// Makes the caret as tall as the font at it, on its line's centered
    /// text, as a browser draws it: `NSTextView` makes it as tall as the
    /// line, from where TextKit put the text. The caret view's frame is
    /// fitted again whenever `NSTextView` moves it.
    private func fitInsertionIndicator() {
      guard !isFittingInsertionIndicator,
        let indicator = subviews.lazy.compactMap({ $0 as? NSTextInsertionIndicator }).first
      else { return }
      indicator.displayMode = hidesCaret ? .hidden : .automatic
      if indicator !== observedInsertionIndicator {
        if let observed = observedInsertionIndicator {
          NotificationCenter.default.removeObserver(
            self, name: NSView.frameDidChangeNotification, object: observed)
        }
        observedInsertionIndicator = indicator
        indicator.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
          self, selector: #selector(insertionIndicatorMoved(_:)),
          name: NSView.frameDidChangeNotification, object: indicator)
      }
      // The end of the text has no layout fragment of its own: the caret
      // there is on the last character's (or on the extra line TextKit
      // adds to it after a final newline).
      let length = (string as NSString).length
      let offset = selectedRange().location
      guard let layoutManager = textLayoutManager,
        let location = textRange(
          NSRange(location: offset == length && length > 0 ? length - 1 : offset, length: 0))?
          .location,
        let fragment = layoutManager.textLayoutFragment(for: location)
      else { return }
      let origin = textContainerOrigin
      let frame = fragment.layoutFragmentFrame
      let caret = indicator.frame
      // The line the caret is on, which `NSTextView` put it beside.
      guard
        let line = fragment.textLineFragments.first(where: { line in
          let bounds = line.typographicBounds.offsetBy(
            dx: frame.minX + origin.x, dy: frame.minY + origin.y)
          return bounds.minY <= caret.midY && caret.midY < bounds.maxY
        }) ?? fragment.textLineFragments.last
      else { return }
      let font = typingAttributes[.font] as? NSFont
      let ascent = font?.ascender ?? line.fontExtents?.ascent ?? 0
      let descent = font.map { -$0.descender } ?? line.fontExtents?.descent ?? 0
      let textOffset =
        line.fontExtents == nil
        ? line.textOffset(ascent: ascent, descent: descent) : line.textOffset
      let baseline =
        origin.y + frame.minY + line.typographicBounds.minY + line.glyphOrigin.y - textOffset
      let fitted = NSRect(
        x: caret.minX, y: baseline - ascent, width: caret.width, height: ascent + descent)
      guard ascent + descent > 0, fitted != caret else { return }
      isFittingInsertionIndicator = true
      indicator.frame = fitted
      isFittingInsertionIndicator = false
    }

    /// `NSTextView` shows its caret again each time it updates it.
    public override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
      super.updateInsertionPointStateAndRestartTimer(restartFlag)
      if hidesCaret { fitInsertionIndicator() }
    }

    @objc private func insertionIndicatorMoved(_ notification: Notification) {
      fitInsertionIndicator()
    }

    /// Draws `layout`'s marker on the item's first line, `line`: a text
    /// marker in the item's font ending `TextKitListMarker.gap` before the
    /// text, or the playground theme's check box.
    private func drawListMarker(_ layout: TextKitListMarkerLayout, line: NSRect) {
      let isRTL = layout.isRightToLeft
      switch layout.marker {
      case .text(let marker):
        var attributes = layout.text.nsAttributes
        attributes[.strikethroughStyle] = nil
        attributes[.underlineStyle] = nil
        attributes[.backgroundColor] = nil
        let string = NSAttributedString(string: marker, attributes: attributes)
        let width = string.size().width
        let end = layout.headIndent - TextKitListMarker.gap
        let x = isRTL ? line.maxX - end : line.minX + end - width
        string.draw(at: NSPoint(x: x, y: glyphBox(layout, line).minY))
      case .checkbox(let checked):
        let (start, side) = layout.checkboxOffset(fontSize: layout.text.fontSize)
        let box = NSRect(
          x: isRTL ? line.maxX - start - side : line.minX + start,
          y: glyphBox(layout, line).midY - side / 2, width: side, height: side)
        let style = layout.checkbox ?? TextKitCheckbox()
        if let fill = style.backgroundColor {
          fill.nsColor.setFill()
          NSBezierPath(roundedRect: box, border: style.border ?? TextKitBorder()).fill()
        }
        if let border = style.border {
          strokeBorder(border, of: box, color: border.color ?? layout.text.foregroundColor)
        }
        if checked {
          let mark = NSBezierPath()
          mark.move(to: NSPoint(x: box.minX + 0.27 * side, y: box.minY + 0.52 * side))
          mark.line(to: NSPoint(x: box.minX + 0.43 * side, y: box.minY + 0.68 * side))
          mark.line(to: NSPoint(x: box.minX + 0.74 * side, y: box.minY + 0.32 * side))
          mark.lineWidth = max(1.5, 0.12 * side)
          mark.lineCapStyle = .round
          mark.lineJoinStyle = .round
          style.checkmarkColor.nsColor.setStroke()
          mark.stroke()
        }
      }
    }

    /// Strokes `border` inside the edge of `frame`, around its rounded
    /// corners.
    private func strokeBorder(_ border: TextKitBorder, of frame: NSRect, color: TextKitColor) {
      guard border.width > 0 else { return }
      let inset = border.width / 2
      let path = NSBezierPath(
        roundedRect: frame.insetBy(dx: inset, dy: inset),
        border: TextKitBorder(cornerRadius: border.cornerRadius - inset))
      path.lineWidth = border.width
      color.nsColor.setStroke()
      path.stroke()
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
      -> NSRect?
    {
      let text = textStorage?.string as NSString? ?? ""
      let end = min(span.end, text.length)
      let lines = segmentsFrame(
        layoutManager, NSRange(location: span.location, length: end - span.location))
      guard end == span.location || text.character(at: end - 1) == 0x2028,
        let last = segmentsFrame(layoutManager, NSRange(location: end, length: 0))
      else { return lines }
      return lines.map { $0.union(last) } ?? last
    }

    /// The union of the line fragments of `range`, in container
    /// coordinates.
    private func segmentsFrame(_ layoutManager: NSTextLayoutManager, _ range: NSRange) -> NSRect? {
      guard let textRange = textRange(range) else { return nil }
      var frame: NSRect?
      layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) {
        _, segment, _, _ in
        frame = frame.map { $0.union(segment) } ?? segment
        return true
      }
      return frame
    }

    private func textRange(_ range: NSRange) -> NSTextRange? {
      let documentRange = contentStorage.documentRange
      guard
        let start = contentStorage.location(documentRange.location, offsetBy: range.location),
        let end = contentStorage.location(start, offsetBy: range.length)
      else { return nil }
      return NSTextRange(location: start, end: end)
    }

    private func perform(_ body: () throws -> Void) {
      do { try body() } catch {
        try? editor._onError(error)
      }
    }

    // MARK: Keys

    public override func keyDown(with event: NSEvent) {
      // A shifted key the text view handles (a shift-arrow) extends the
      // selection from the model's anchor.
      isExtendingSelection = event.modifierFlags.contains(.shift)
      defer { isExtendingSelection = false }
      if event === keyEquivalentEvent {
        keyEquivalentEvent = nil
        super.keyDown(with: event)
        return
      }
      if !hasMarkedText(), let keyboardEvent = KeyboardEvent(event) {
        var handled = false
        perform { handled = try controller.keyDown(keyboardEvent) }
        if handled { return }
      }
      // A key the input method commits its marked text with and then
      // passes on (Tab, Return or an arrow in Korean) reaches the editor
      // after the commit, in `doCommand(by:)`, as a browser's keydown
      // follows `compositionend`.
      composingKeyEvent = hasMarkedText() ? KeyboardEvent(event) : nil
      defer { composingKeyEvent = nil }
      super.keyDown(with: event)
    }

    /// The key down that came while the input method had marked text.
    private var composingKeyEvent: KeyboardEvent?

    public override func doCommand(by selector: Selector) {
      if let event = composingKeyEvent, !hasMarkedText() {
        composingKeyEvent = nil
        var handled = false
        perform { handled = try controller.keyDown(event) }
        if handled { return }
      }
      super.doCommand(by: selector)
    }

    /// Command and Control shortcuts reach the editor's `KEY_DOWN_COMMAND`
    /// before the menus, as a web page gets them before the browser's.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
      guard window?.firstResponder === self, !hasMarkedText(),
        event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control),
        let keyboardEvent = KeyboardEvent(event)
      else { return super.performKeyEquivalent(with: event) }
      var handled = false
      perform { handled = try controller.keyDown(keyboardEvent) }
      if handled { return true }
      keyEquivalentEvent = event
      return super.performKeyEquivalent(with: event)
    }

    // MARK: Text input

    private func beforeInput(_ inputType: String, data: String? = nil) {
      perform { try controller.beforeInput(inputType, data: data) }
    }

    private static func string(_ value: Any) -> String {
      (value as? NSAttributedString)?.string ?? (value as? String) ?? ""
    }

    private static func range(_ range: NSRange) -> TextKitRange? {
      range.location == NSNotFound
        ? nil : TextKitRange(location: range.location, length: range.length)
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
      let text = Self.string(string)
      perform {
        try controller.insertText(text, replacementRange: Self.range(replacementRange))
      }
    }

    public override func setMarkedText(
      _ string: Any, selectedRange: NSRange, replacementRange: NSRange
    ) {
      perform {
        try controller.setMarkedText(
          Self.string(string),
          selectedRange: TextKitRange(
            location: selectedRange.location, length: selectedRange.length),
          replacementRange: Self.range(replacementRange))
      }
    }

    public override func unmarkText() {
      perform { try controller.unmarkText() }
      inputContext?.discardMarkedText()
    }

    public override func hasMarkedText() -> Bool { controller.markedRange != nil }

    public override func markedRange() -> NSRange {
      guard let marked = controller.markedRange else {
        return NSRange(location: NSNotFound, length: 0)
      }
      return NSRange(location: marked.location, length: marked.length)
    }

    /// The backstop for edits that reach the storage another way
    /// (autocorrection, Writing Tools, services, menu actions): they become
    /// a replacement of that range, and the storage is left alone.
    public override func shouldChangeText(
      in affectedCharRange: NSRange, replacementString: String?
    ) -> Bool {
      if isRendering { return true }
      if let replacementString {
        perform {
          if replacementString.isEmpty {
            try controller.beforeInput(
              "deleteContent", targetRange: Self.range(affectedCharRange))
          } else {
            try controller.insertText(
              replacementString, replacementRange: Self.range(affectedCharRange))
          }
        }
      }
      return false
    }

    public override func deleteBackward(_ sender: Any?) { beforeInput("deleteContentBackward") }
    public override func deleteBackwardByDecomposingPreviousCharacter(_ sender: Any?) {
      beforeInput("deleteContentBackward")
    }
    public override func deleteForward(_ sender: Any?) { beforeInput("deleteContentForward") }
    public override func deleteWordBackward(_ sender: Any?) { beforeInput("deleteWordBackward") }
    public override func deleteWordForward(_ sender: Any?) { beforeInput("deleteWordForward") }
    public override func deleteToBeginningOfLine(_ sender: Any?) {
      beforeInput("deleteSoftLineBackward")
    }
    public override func deleteToEndOfLine(_ sender: Any?) { beforeInput("deleteSoftLineForward") }
    public override func deleteToBeginningOfParagraph(_ sender: Any?) {
      beforeInput("deleteHardLineBackward")
    }
    public override func deleteToEndOfParagraph(_ sender: Any?) {
      beforeInput("deleteHardLineForward")
    }
    public override func insertNewline(_ sender: Any?) { beforeInput("insertParagraph") }
    public override func insertParagraphSeparator(_ sender: Any?) { beforeInput("insertParagraph") }
    public override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
      beforeInput("insertParagraph")
    }
    public override func insertLineBreak(_ sender: Any?) { beforeInput("insertLineBreak") }
    public override func insertTabIgnoringFieldEditor(_ sender: Any?) {
      beforeInput("insertText", data: "\t")
    }

    /// Tab that no `KEY_TAB_COMMAND` handler took moves the focus, as it
    /// does out of a `contenteditable`.
    public override func insertTab(_ sender: Any?) { window?.selectNextKeyView(self) }
    public override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(self) }

    /// Escape reached the editor as `KEY_ESCAPE_COMMAND` with its key press.
    public override func cancelOperation(_ sender: Any?) {}

    public override func selectAll(_ sender: Any?) {
      perform {
        _ = try editor.update(discrete: true) { [editor] in
          try editor.dispatchCommand(SELECT_ALL_COMMAND, KeyboardEvent(key: "a", metaKey: true))
        }
      }
    }

    @objc public func undo(_ sender: Any?) { beforeInput("historyUndo") }
    @objc public func redo(_ sender: Any?) { beforeInput("historyRedo") }

    public override func validateUserInterfaceItem(
      _ item: any NSValidatedUserInterfaceItem
    )
      -> Bool
    {
      switch item.action {
      case #selector(undo(_:)): canUndo
      case #selector(redo(_:)): canRedo
      default: super.validateUserInterfaceItem(item)
      }
    }

    // MARK: Selection

    public override func setSelectedRanges(
      _ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool
    ) {
      var ranges = ranges
      // A triple click's paragraph selection stops before the paragraph's
      // newline, as `UITextView`'s does. `NSTextView` draws it while it
      // tracks the mouse, so one that took the newline would cover the
      // line's whole width until the click is reported and
      // `NormalizeTripleClickSelectionExtension` trims it.
      if isSelectingParagraphs, let last = ranges.last?.rangeValue, last.length > 1,
        (string as NSString).character(at: last.upperBound - 1) == 0x0A
      {
        ranges[ranges.count - 1] = NSValue(
          range: NSRange(location: last.location, length: last.length - 1))
      }
      super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
      if stillSelecting { takeTypingAttributes() }
      showLastBlockAtCaret()
      // Each step of a click or a drag reaches the model as it happens, as
      // a browser fires `selectionchange` from the press on, not only once
      // `NSTextView` stops tracking the mouse.
      guard !isRendering, let range = ranges.first?.rangeValue else { return }
      // Over another cell, the drag's selection is the table selection,
      // up to the release.
      if isDraggingAcrossCells { return }
      if let current = try? controller.selectedRange(),
        current == TextKitRange(location: range.location, length: range.length)
      {
        return
      }
      // Only a shift-arrow (or another shifted key) extends from the model's
      // anchor; a click, a drag or a program selects forward.
      perform {
        try controller.setSelectedRange(
          location: range.location, length: range.length, keepsAnchor: isExtendingSelection)
      }
    }

    /// While `NSTextView` tracks a drag that began in this cell: over
    /// another cell of the grid, the selection runs to it (a table
    /// selection), as `TableObserver` does on `pointermove`, and this cell
    /// shows none of its own; back in this cell, it is this cell's range.
    /// `NSTextView` reports the drag only when its own range changes, so a
    /// timer in the tracking loop follows the pointer.
    private func trackDragAcrossCells(during tracking: () -> Void) {
      guard tableGrid != nil else { return tracking() }
      let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.followDragAcrossCells() }
      }
      RunLoop.current.add(timer, forMode: .eventTracking)
      tracking()
      timer.invalidate()
      isDraggingAcrossCells = false
      dragTarget = nil
    }

    private func followDragAcrossCells() {
      guard let grid = tableGrid, let window, NSEvent.pressedMouseButtons & 1 == 1 else { return }
      let point = window.mouseLocationOutsideOfEventStream
      let other = grid.cellView(atWindowPoint: point)
      if let other, other !== self {
        let location = other.characterIndexForInsertion(at: other.convert(point, from: nil))
        if let dragTarget, dragTarget == (ObjectIdentifier(other), location) { return }
        dragTarget = (ObjectIdentifier(other), location)
        isDraggingAcrossCells = true
        other.perform { try other.controller.extendSelection(to: location) }
      } else if other === self, isDraggingAcrossCells {
        isDraggingAcrossCells = false
        dragTarget = nil
        let location = characterIndexForInsertion(at: convert(point, from: nil))
        perform { try controller.extendSelection(to: location) }
      }
    }

    /// The typing attributes `NSTextView` gives a selection once the mouse
    /// is released, which it leaves as they were while it tracks it: those
    /// of the character before the caret, or after it at a line's start,
    /// and of a range's first character. The caret is fitted to their font.
    private func takeTypingAttributes() {
      guard let textStorage, textStorage.length > 0 else { return }
      let text = textStorage.string as NSString
      let range = selectedRange()
      var index = range.location
      if range.length == 0, index > 0,
        index == text.length || ![0x0A, 0x2028].contains(text.character(at: index - 1))
      {
        index -= 1
      }
      guard index < text.length else { return }
      var attributes = textStorage.attributes(at: index, effectiveRange: nil)
      attributes[.attachment] = nil
      typingAttributes = attributes
      fitInsertionIndicator()
    }

    public override func mouseDown(with event: NSEvent) {
      let point = convert(event.locationInWindow, from: nil)
      // A click in a check list item's box toggles it and leaves the
      // selection alone, as checkList.ts's pointer handlers do.
      let padding = textContainer?.lineFragmentPadding ?? 0
      if event.clickCount == 1,
        let item = controller.checkboxItem(
          at: point.x - textContainerOrigin.x - padding,
          location: characterIndexForInsertion(at: point),
          lineWidth: (textContainer?.size.width ?? bounds.width) - 2 * padding)
      {
        perform { try controller.toggleChecked(item) }
        return
      }
      // A shift-click in another cell than the selection's anchor extends
      // the selection to it, which makes it a table selection.
      if rootView != nil, event.modifierFlags.contains(.shift), event.clickCount == 1,
        let anchor = try? editor.read(.latest, { try getSelection()?.getStartEndPoints()?.0.key }),
        controller.document.span(anchor) == nil
      {
        perform { try controller.extendSelection(to: characterIndexForInsertion(at: point)) }
        return
      }
      isSelectingParagraphs = event.clickCount >= 3
      trackDragAcrossCells { super.mouseDown(with: event) }
      isSelectingParagraphs = false
      let mouseEvent = MouseEvent(
        "click", clientX: point.x, clientY: point.y, detail: event.clickCount,
        altKey: event.modifierFlags.contains(.option),
        ctrlKey: event.modifierFlags.contains(.control),
        metaKey: event.modifierFlags.contains(.command),
        shiftKey: event.modifierFlags.contains(.shift), targetKey: targetKey(at: point))
      perform { try controller.click(mouseEvent) }
    }

    // MARK: Hover

    public override func updateTrackingAreas() {
      super.updateTrackingAreas()
      if !trackingAreas.contains(where: { $0.owner === self && $0.userInfo?["hover"] != nil }) {
        addTrackingArea(
          NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: ["hover": true]))
      }
    }

    public override func mouseMoved(with event: NSEvent) {
      super.mouseMoved(with: event)
      hover(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseExited(with event: NSEvent) {
      super.mouseExited(with: event)
      hover(at: nil)
    }

    /// Underlines the inline element whose text is under `point` when its
    /// theme style has `hoverUnderline`, and takes the underline off the one
    /// the pointer left.
    private func hover(at point: NSPoint?) {
      let key = point.flatMap(hoverTarget)
      guard key != hoveredKey else { return }
      showHoverUnderline(false)
      hoveredKey = key
      showHoverUnderline(true)
    }

    /// Underlines the hovered element's text that isn't underlined already,
    /// or takes off the underline it added. The storage's attributes are
    /// the view's, so this sends no update. (TextKit 2's `NSTextView` draws
    /// no rendering attributes, so they can't hold it.)
    private func showHoverUnderline(_ shows: Bool) {
      guard let textStorage else { return }
      if !shows {
        for range in hoverUnderlines where range.upperBound <= textStorage.length {
          textStorage.removeAttribute(.underlineStyle, range: range)
        }
        hoverUnderlines = []
        return
      }
      guard let key = hoveredKey, let span = controller.document.span(key) else { return }
      let range = NSIntersectionRange(
        NSRange(location: span.location, length: span.length),
        NSRange(location: 0, length: textStorage.length))
      textStorage.enumerateAttribute(.underlineStyle, in: range) { value, run, _ in
        guard value == nil else { return }
        hoverUnderlines.append(run)
      }
      for run in hoverUnderlines {
        textStorage.addAttribute(
          .underlineStyle, value: NSUnderlineStyle.single.rawValue, range: run)
      }
    }

    /// The inline element around the character under `point`, if that
    /// character is hover-underlined.
    private func hoverTarget(_ point: NSPoint) -> NodeKey? {
      guard let textStorage, let layoutManager = textLayoutManager else { return nil }
      let insertion = characterIndexForInsertion(at: point)
      let origin = textContainerOrigin
      // The character the pointer is on: the one after the insertion point
      // or the one before it, whichever's glyphs it is over.
      guard
        let index = [insertion, insertion - 1].first(where: { index in
          guard index >= 0, index < textStorage.length,
            textStorage.attribute(.lexicalHoverUnderline, at: index, effectiveRange: nil) != nil,
            let frame = segmentsFrame(layoutManager, NSRange(location: index, length: 1))
          else { return false }
          return frame.offsetBy(dx: origin.x, dy: origin.y).contains(point)
        })
      else { return nil }
      // The widest inline element around it that is underlined throughout:
      // the link, not a mark inside it or a block outside it.
      var underlined = NSRange()
      _ = textStorage.attribute(
        .lexicalHoverUnderline, at: index, longestEffectiveRange: &underlined,
        in: NSRange(location: 0, length: textStorage.length))
      let key = controller.nodeKey(at: index)
      let document = controller.document
      return try? editor.read(.latest) { () throws -> NodeKey? in
        // The key is the text node's, or the link's when the two have the
        // same span.
        var target: NodeKey?
        var node = try getNodeByKey(key)
        while let current = node {
          if let element = current as? ElementNode {
            guard try element.isInline(), let span = document.span(element.getKey()),
              NSRange(location: span.location, length: span.length).isWithin(underlined)
            else { break }
            target = element.getKey()
          }
          node = try current.getParent()
        }
        return target
      }
    }

    /// The node under `point`, `"root"` past the last block.
    func targetKey(at point: NSPoint) -> NodeKey {
      if let layoutManager = textLayoutManager,
        point.y > textContainerOrigin.y + layoutManager.usageBoundsForTextContainer.maxY
      {
        return "root"
      }
      return controller.nodeKey(at: characterIndexForInsertion(at: point))
    }

    // MARK: Focus

    public override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil, focusesInWindow {
        focusesInWindow = false
        focus()
      }
    }

    public override func becomeFirstResponder() -> Bool {
      guard super.becomeFirstResponder() else { return false }
      let root = controller.root
      let isWithinEditor = root.editorHasFocus
      root.editorHasFocus = true
      perform {
        if try editor.read(.latest, { try getSelection() }) == nil {
          let range = selectedRange()
          try controller.setSelectedRange(location: range.location, length: range.length)
        }
        // From one of the editor's views to another, the focus stays in the
        // editor, as it does between a page's table cells.
        if !isWithinEditor { try controller.focusChanged(true) }
      }
      return true
    }

    public override func resignFirstResponder() -> Bool {
      guard super.resignFirstResponder() else { return false }
      let stays = isFocusStayingInEditor()
      perform {
        if hasMarkedText() { try controller.unmarkText() }
        if !stays {
          controller.root.editorHasFocus = false
          try controller.focusChanged(false)
        }
      }
      return true
    }

    /// Whether the view giving up the focus hands it to another of the
    /// editor's views: one the editor moves it to, or one the click being
    /// handled lands in.
    private func isFocusStayingInEditor() -> Bool {
      if (rootView ?? self).isMovingFocusWithinEditor { return true }
      guard let event = NSApp.currentEvent,
        [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
        event.window === window,
        let hit = window?.contentView?.hitTest(
          window!.contentView!.convert(event.locationInWindow, from: nil))
      else { return false }
      var view: NSView? = hit
      while let current = view {
        if let textView = current as? LexicalNSTextView {
          return textView !== self && textView.controller.root === controller.root
        }
        view = current.superview
      }
      return false
    }

    /// Makes `view`, another of the editor's views, the first responder
    /// without the editor losing the focus.
    func moveFocusWithinEditor(to view: LexicalNSTextView) {
      let root = rootView ?? self
      root.isMovingFocusWithinEditor = true
      defer { root.isMovingFocusWithinEditor = false }
      window?.makeFirstResponder(view)
    }

    /// Whether this view itself is the first responder.
    var isFirstResponder: Bool { window?.firstResponder === self }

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

    public override func pasteAsPlainText(_ sender: Any?) {
      perform { try controller.paste(pasteboard.lexicalDataTransfer(plainTextOnly: true)) }
    }

    public override func pasteAsRichText(_ sender: Any?) { paste(sender) }

    // MARK: Context menu

    /// Menu items the context menu (a right or Control click) shows before
    /// `NSTextView`'s own, for the click `event`, as a page adds its own
    /// menu to the browser's.
    public var contextMenuItems: ((_ event: NSEvent) -> [NSMenuItem])?

    public override func menu(for event: NSEvent) -> NSMenu? {
      let menu = super.menu(for: event) ?? NSMenu()
      guard let items = contextMenuItems?(event), !items.isEmpty else { return menu }
      if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
      for item in items.reversed() { menu.insertItem(item, at: 0) }
      return menu
    }

    // MARK: Drag and drop

    /// The Lexical types first, then what `NSTextView` reads: AppKit
    /// enables Paste and Match Style only for the types in `super`'s list.
    public override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
      let types =
        TextKitPasteboard.types.map { NSPasteboard.PasteboardType($0.type) } + [
          .rtf, .rtfd, .fileURL, .png, .tiff,
        ]
      return types + super.readablePasteboardTypes.filter { !types.contains($0) }
    }

    /// What `NSTextView` takes, and the Lexical types, so that a drag that
    /// carries only a Lexical payload (a dragged block's) reaches the view.
    public override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
      let lexical = TextKitPasteboard.types.map { NSPasteboard.PasteboardType($0.type) }
      let types = super.acceptableDragTypes
      return types + lexical.filter { !types.contains($0) }
    }

    public override func dragSelection(
      with event: NSEvent, offset mouseOffset: NSSize, slideBack: Bool
    ) -> Bool {
      let point = convert(event.locationInWindow, from: nil)
      guard let data = controller.report({ try controller.dragStart(x: point.x, y: point.y) }),
        let data
      else { return false }
      let item = NSDraggingItem(pasteboardWriter: data.pasteboardItem())
      let range = selectedRange()
      let frame =
        textLayoutManager.flatMap { segmentsFrame($0, range) }?.offsetBy(
          dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        ?? NSRect(origin: point, size: .zero)
      item.setDraggingFrame(frame, contents: nil)
      beginDraggingSession(with: [item], event: event, source: self)
      return true
    }

    /// A drag of the selected decorator `key`'s view (`view`): what
    /// `DRAGSTART_COMMAND`'s handlers put in the drag (an image's drag
    /// data, in the playground) is dragged from where the view is, as JS
    /// drags a `draggable` element. No handler writing any data leaves the
    /// decorator where it is.
    private func dragDecorator(_ key: NodeKey, with event: NSEvent, view: NSView) {
      guard editor.isEditable() else { return }
      let frame = convert(view.bounds, from: view)
      guard
        let data = controller.report({ try controller.dragStart(x: frame.midX, y: frame.midY) }),
        let data
      else { return }
      let item = NSDraggingItem(pasteboardWriter: data.pasteboardItem())
      // No image of it, as the playground drags an image with a
      // transparent one: the drop caret shows where it goes.
      item.setDraggingFrame(frame, contents: nil)
      beginDraggingSession(with: [item], event: event, source: self)
    }

    public override func draggingSession(
      _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
      context == .withinApplication ? [.copy, .move] : .copy
    }

    public override func draggingSession(
      _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
    ) {
      let isMoveToOtherEditor = operation.contains(.move) && !isDropFromSelf
      isDropFromSelf = false
      perform { try controller.dragEnd(isMoveToOtherEditor: isMoveToOtherEditor) }
    }

    public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
      let operation = super.draggingUpdated(sender)
      let point = convert(sender.draggingLocation, from: nil)
      // Dragged files are read only on the drop, not on every move.
      let data = sender.draggingPasteboard.lexicalDataTransfer(
        plainTextOnly: false, readingFiles: false)
      var accepted = false
      perform { accepted = try controller.dragOver(data, x: point.x, y: point.y) }
      // A Lexical drag payload from this view (a selected image's, or a
      // dragged block's) is taken as a move, as a contenteditable takes a
      // drop by default; `DROP_COMMAND`'s handlers place it.
      if isLexicalDragFromSelf(sender) { return .move }
      if !operation.isEmpty { return operation }
      return accepted || takesFiles(data) ? .copy : []
    }

    /// Whether a drag of `data` brings files into an editable editor,
    /// which a contenteditable takes by default (`DROP_COMMAND`'s handlers
    /// read them) and `NSTextView` refuses.
    private func takesFiles(_ data: DataTransfer) -> Bool {
      editor.isEditable() && data.types.contains("Files")
    }

    /// Whether `sender` drags a decorator's or a block's payload from this
    /// view, which `NSTextView` itself would refuse.
    private func isLexicalDragFromSelf(_ sender: any NSDraggingInfo) -> Bool {
      let types: Set<NSPasteboard.PasteboardType> = [
        .init("dev.lexical.drag"), .init("dev.lexical.drag-block"),
      ]
      return (sender.draggingSource as AnyObject?) === self
        && !types.isDisjoint(with: sender.draggingPasteboard.types ?? [])
    }

    public override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
      isLexicalDragFromSelf(sender)
        || takesFiles(
          sender.draggingPasteboard.lexicalDataTransfer(plainTextOnly: false, readingFiles: false))
        || super.prepareForDragOperation(sender)
    }

    public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
      let point = convert(sender.draggingLocation, from: nil)
      let data = sender.draggingPasteboard.lexicalDataTransfer()
      isDropFromSelf = (sender.draggingSource as AnyObject?) === self
      var handled = false
      perform { handled = try controller.drop(data, x: point.x, y: point.y) }
      cleanUpAfterDragOperation()
      return handled
    }
  }

  extension LexicalNSTextView: @MainActor LexicalRootElement {
    public var isConnected: Bool { window != nil }

    /// Whether this view or one of its table cells' views has the focus.
    public var hasFocus: Bool {
      guard let responder = window?.firstResponder as? LexicalNSTextView else { return false }
      return responder === self || responder.controller.root === controller
    }

    public func focus() {
      guard let window else {
        focusesInWindow = true
        return
      }
      window.makeFirstResponder(self)
    }

    public func blur() {
      focusesInWindow = false
      if hasFocus { window?.makeFirstResponder(nil) }
    }

    /// The caret at `(x, y)` of the view, hit-tested by TextKit.
    public func caretFromPoint(_ x: Double, _ y: Double) throws -> PointCaret? {
      try controller.caret(at: characterIndexForInsertion(at: NSPoint(x: x, y: y)))
    }

    /// Opens `url` with the system's handler for it (a browser for a web
    /// link), after the update that asked: an app has no tab of its own to
    /// open it in, so every `target` opens the same way.
    public func open(_ url: String, _ target: String, _ features: String?) {
      guard let url = URL(string: url) else { return }
      DispatchQueue.main.async { NSWorkspace.shared.open(url) }
    }

    // `selectionAlwaysOnDisplay()` keeps its default, which does nothing:
    // an `NSTextView` that is not the first responder already draws its
    // selection, in the unemphasized selection color.
  }

  extension NSRange {
    fileprivate func isWithin(_ other: NSRange) -> Bool {
      location >= other.location && upperBound <= other.upperBound
    }
  }

  extension NSTextContainer {
    /// The height of `text` laid out in a container like this one but
    /// `width` wide, in a text system of its own, leaving this one as it
    /// is.
    fileprivate func usageHeight(of text: NSAttributedString, atWidth width: CGFloat) -> CGFloat {
      let container = NSTextContainer(
        size: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))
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
