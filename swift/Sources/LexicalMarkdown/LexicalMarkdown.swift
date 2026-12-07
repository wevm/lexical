import Lexical

// Port of packages/lexical-markdown/src/index.ts.

/// `MarkdownImportOptions`: options for Markdown import.
public struct MarkdownImportOptions: Sendable, Hashable {
  /// Preserve new lines between conversions. Defaults to `false`.
  public var shouldPreserveNewLines: Bool
  /// Merge adjacent non-empty lines into one paragraph, as CommonMark does
  /// (https://spec.commonmark.org/0.31.2/#paragraphs). Not applicable with
  /// `shouldPreserveNewLines`. Defaults to `false`.
  public var shouldMergeAdjacentLines: Bool
  /// How emphasis markers beside punctuation are read. `nil` reads them as
  /// the conversion this one runs within does, which by default is
  /// `.cjkFriendly`: it reads Markdown such as `**你好。**世界` as its CJK
  /// writer meant and everything else as CommonMark does.
  public var punctuation: PunctuationMode?

  public init(
    shouldPreserveNewLines: Bool = false, shouldMergeAdjacentLines: Bool = false,
    punctuation: PunctuationMode? = nil
  ) {
    self.shouldPreserveNewLines = shouldPreserveNewLines
    self.shouldMergeAdjacentLines = shouldMergeAdjacentLines
    self.punctuation = punctuation
  }
}

/// `MarkdownExportOptions`: options for Markdown export.
public struct MarkdownExportOptions: Sendable, Hashable {
  /// Preserve new lines between conversions. Defaults to `false`.
  public var shouldPreserveNewLines: Bool
  /// Which readers the emphasis markers are written for. `nil` writes them
  /// as the conversion this one runs within does, which by default is
  /// `.strictCommonMark`: it writes a character reference where a marker
  /// beside punctuation would otherwise not open or close
  /// (`**你好。**&#19990;界`), so that every CommonMark, GFM and CJK-friendly
  /// reader reads it the same way, but for a run of three or more markers
  /// that a pair uses only part of (`***a*b*c***`, `***x****y*`), which
  /// commonmark.js and markdown-it read differently from micromark, and a
  /// selector after a tab, a line ending, a vertical tab or a form feed that
  /// ends a run (`**。\v︎**`), which `markdown-it-cjk-friendly` reads as that
  /// whitespace, leaving those markers literal, and a vertical tab beside a
  /// marker (`p\v**.**\vq`), which cmark and cmark-gfm don't read as
  /// whitespace and no reference can stand for. `.cjkFriendly` writes such
  /// CJK text as typed (`**你好。**世界`), for readers that follow the
  /// CJK-friendly amendment, such as import here.
  public var punctuation: PunctuationMode?

  public init(shouldPreserveNewLines: Bool = false, punctuation: PunctuationMode? = nil) {
    self.shouldPreserveNewLines = shouldPreserveNewLines
    self.punctuation = punctuation
  }
}

/// `toImportOptions(options, shouldMergeAdjacentLines)`: lines are merged
/// when either asks for that.
private func toImportOptions(
  _ options: MarkdownImportOptions, _ shouldMergeAdjacentLines: Bool
) -> MarkdownImportOptions {
  var options = options
  options.shouldMergeAdjacentLines = options.shouldMergeAdjacentLines || shouldMergeAdjacentLines
  return options
}

/// `$importMarkdown(markdown, container, transformers, options)`.
private func importMarkdown(
  _ markdown: String, _ container: ElementNode, _ transformers: [any Transformer],
  _ options: MarkdownImportOptions
) throws {
  try withImportPunctuation(options.punctuation) {
    try importMarkdownNodes(
      options.shouldPreserveNewLines
        ? markdown : normalizeMarkdown(markdown, options.shouldMergeAdjacentLines),
      container, transformers, options.shouldPreserveNewLines)
  }
}

/// `$convertFromMarkdownString(markdown, transformers, node,
/// shouldPreserveNewLines, shouldMergeAdjacentLines)`: replaces the
/// children of `node` (the root by default) with `markdown`'s.
public func convertFromMarkdownString(
  _ markdown: String, _ transformers: [any Transformer] = TRANSFORMERS,
  _ node: ElementNode? = nil, _ shouldPreserveNewLines: Bool = false,
  _ shouldMergeAdjacentLines: Bool = false
) throws {
  try convertFromMarkdownString(
    markdown, transformers, node,
    MarkdownImportOptions(shouldPreserveNewLines: shouldPreserveNewLines),
    shouldMergeAdjacentLines)
}

/// `$convertFromMarkdownString(markdown, transformers, node, options,
/// shouldMergeAdjacentLines)`: replaces the children of `node` (the root by
/// default) with `markdown`'s, read with `options`. Lines are merged when
/// either `options` or `shouldMergeAdjacentLines` asks for that.
public func convertFromMarkdownString(
  _ markdown: String, _ transformers: [any Transformer] = TRANSFORMERS,
  _ node: ElementNode? = nil, _ options: MarkdownImportOptions,
  _ shouldMergeAdjacentLines: Bool = false
) throws {
  let root = try node ?? getRoot()
  try root.clear()
  try importMarkdown(
    markdown, root, transformers, toImportOptions(options, shouldMergeAdjacentLines))
  if try getSelection() != nil {
    try root.selectStart()
  }
}

/// `$generateNodesFromMarkdownString(markdown, transformers,
/// shouldPreserveNewLines, shouldMergeAdjacentLines)`: `markdown`'s nodes,
/// not attached to the document.
public func generateNodesFromMarkdownString(
  _ markdown: String, _ transformers: [any Transformer] = TRANSFORMERS,
  _ shouldPreserveNewLines: Bool = false, _ shouldMergeAdjacentLines: Bool = false
) throws -> [LexicalNode] {
  try generateNodesFromMarkdownString(
    markdown, transformers, MarkdownImportOptions(shouldPreserveNewLines: shouldPreserveNewLines),
    shouldMergeAdjacentLines)
}

/// `$generateNodesFromMarkdownString(markdown, transformers, options,
/// shouldMergeAdjacentLines)`: `markdown`'s nodes, read with `options`, not
/// attached to the document.
public func generateNodesFromMarkdownString(
  _ markdown: String, _ transformers: [any Transformer] = TRANSFORMERS,
  _ options: MarkdownImportOptions, _ shouldMergeAdjacentLines: Bool = false
) throws -> [LexicalNode] {
  let container = try ArtificialNode__DO_NOT_USE()
  try importMarkdown(
    markdown, container, transformers, toImportOptions(options, shouldMergeAdjacentLines))
  return try container.getChildren()
}

/// `$convertToMarkdownString(transformers, node, shouldPreserveNewLines)`:
/// `node` (the root by default) as markdown.
public func convertToMarkdownString(
  _ transformers: [any Transformer] = TRANSFORMERS, _ node: ElementNode? = nil,
  _ shouldPreserveNewLines: Bool = false
) throws -> String {
  try convertToMarkdownString(
    transformers, node, MarkdownExportOptions(shouldPreserveNewLines: shouldPreserveNewLines))
}

/// `$convertToMarkdownString(transformers, node, options)`: `node` (the
/// root by default) as markdown, written with `options`.
public func convertToMarkdownString(
  _ transformers: [any Transformer] = TRANSFORMERS, _ node: ElementNode? = nil,
  _ options: MarkdownExportOptions
) throws -> String {
  try withExportPunctuation(options.punctuation) {
    try createMarkdownExport(transformers, options.shouldPreserveNewLines)(node)
  }
}

/// `$convertSelectionToMarkdownString(transformers, selection,
/// shouldPreserveNewLines)`: the selected content as markdown, or `""` for
/// no selection or a collapsed range.
public func convertSelectionToMarkdownString(
  _ transformers: [any Transformer] = TRANSFORMERS, _ selection: (any BaseSelection)?,
  _ shouldPreserveNewLines: Bool = false
) throws -> String {
  try convertSelectionToMarkdownString(
    transformers, selection, MarkdownExportOptions(shouldPreserveNewLines: shouldPreserveNewLines)
  )
}

/// `$convertSelectionToMarkdownString(transformers, selection, options)`:
/// the selected content as markdown, written with `options`, or `""` for no
/// selection or a collapsed range.
public func convertSelectionToMarkdownString(
  _ transformers: [any Transformer] = TRANSFORMERS, _ selection: (any BaseSelection)?,
  _ options: MarkdownExportOptions
) throws -> String {
  guard let selection else { return "" }
  if let range = selection as? RangeSelection, range.isCollapsed() { return "" }
  return try withExportPunctuation(options.punctuation) {
    try createSelectionMarkdownExport(transformers, options.shouldPreserveNewLines)(selection)
  }
}
