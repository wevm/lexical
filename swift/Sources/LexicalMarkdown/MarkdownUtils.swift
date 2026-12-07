import Lexical

// Port of packages/lexical-markdown/src/utils.ts. A "character" is a JS
// string (one UTF-16 code unit, or a surrogate pair from `characterAt`),
// and `nil` is JS `undefined`, the edge of the line.

/// The transformers of each type, in their order.
package struct TransformersByType {
  public var element: [ElementTransformer] = []
  public var multilineElement: [MultilineElementTransformer] = []
  public var textFormat: [TextFormatTransformer] = []
  public var textMatch: [TextMatchTransformer] = []
}

/// `transformersByType(transformers)`.
package func transformersByType(_ transformers: [any Transformer]) -> TransformersByType {
  var byType = TransformersByType()
  for transformer in transformers {
    switch transformer {
    case let t as ElementTransformer: byType.element.append(t)
    case let t as MultilineElementTransformer: byType.multilineElement.append(t)
    case let t as TextFormatTransformer: byType.textFormat.append(t)
    case let t as TextMatchTransformer: byType.textMatch.append(t)
    default: break
    }
  }
  return byType
}

// CommonMark counts every character in the Unicode P (punctuation) and S
// (symbol) general categories as punctuation. Its Unicode whitespace is Zs
// plus tab, line feed, form feed and carriage return. A vertical tab, which
// Office writes for a soft line break, counts too, as every common reader
// (commonmark.js, markdown-it and micromark) reads it; JavaScript's `\s`
// adds others, such as U+FEFF. Delimiter flanking depends on both. Readers
// read U+0000 as the U+FFFD that replaces it, a symbol.
// https://spec.commonmark.org/0.31.2/#unicode-punctuation-character
// https://spec.commonmark.org/0.31.2/#unicode-whitespace-character
// https://spec.commonmark.org/0.31.2/#insecure-characters
nonisolated(unsafe) private let PUNCTUATION = JSRegExp(#"[\0\p{P}\p{S}]"#, "u")
nonisolated(unsafe) private let WHITESPACE = JSRegExp(#"[\p{Zs}\t\n\x0B\f\r]"#, "u")

/// `PunctuationMode`: how emphasis markers read the punctuation beside them.
///
/// Both read a vertical tab beside a marker as whitespace, as commonmark.js,
/// markdown-it and micromark do, though cmark and cmark-gfm don't.
public enum PunctuationMode: String, Sendable, Hashable, CaseIterable {
  /// `'cjk-friendly'`: follows the CommonMark CJK-friendly amendment
  /// (https://github.com/tats-u/markdown-cjk-friendly), as
  /// `markdown-it-cjk-friendly` and `micromark-extension-cjk-friendly` do: it
  /// reads a marker as CommonMark does everywhere except beside Chinese,
  /// Japanese and Korean characters and punctuation, where it opens and
  /// closes as a writer of those languages expects. A variation selector
  /// before a marker reads as the character it follows, but after whitespace
  /// as itself, as `micromark-extension-cjk-friendly` reads it, and after a
  /// U+0000 as the U+FFFD that readers put in its place, as
  /// `markdown-it-cjk-friendly` reads it.
  case cjkFriendly = "cjk-friendly"
  /// `'strict-commonmark'`: follows CommonMark 0.31.2 and GFM: a marker
  /// between a letter and punctuation, such as the closing `**` of
  /// `**你好。**世界`, does not open or close, so CJK text needs a space or a
  /// character reference there.
  case strictCommonMark = "strict-commonmark"
}

// Flanking classes as bits. CJK readers alone set the CJK and IVS bits.
private let OTHER_CLASS = 0
private let PUNCTUATION_CLASS = 1
private let CJK_CLASS = 2
private let WHITESPACE_CLASS = 4
private let IVS_CLASS = 8

/// `IVS`: an ideographic variation selector; before a marker, one counts
/// as CJK.
private func isIdeographicVariationSelector(_ codePoint: UInt32) -> Bool {
  codePoint >= 0xE0100 && codePoint <= 0xE01EF
}

/// `VARIATION_SELECTOR`: the general-use variation selectors other than the
/// emoji one: before a marker, the character it varies is read instead.
package func isVariationSelectorUnit(_ unit: UInt16) -> Bool {
  unit >= 0xFE00 && unit <= 0xFE0E
}

/// `CJK_QUOTE`: quotation marks that U+FE01 asks to show full width, as CJK
/// punctuation.
private func isCjkQuote(_ character: String) -> Bool {
  character == "\u{2018}" || character == "\u{2019}" || character == "\u{201C}"
    || character == "\u{201D}"
}

/// How flanking sees `character`; the edge of the line is whitespace. A
/// character followed by a variation selector, from `flankingBefore`,
/// reads as the character for CJK readers and as the selector otherwise.
private func classify(_ character: String?, _ cjk: Bool) -> Int {
  guard let character else { return WHITESPACE_CLASS }
  let units = character.utf16
  if units.count > 1, let last = units.last, isVariationSelectorUnit(last) {
    let base = String(decoding: units.dropLast(), as: UTF16.self)
    let baseClass = classify(base, cjk)
    return !cjk || baseClass == WHITESPACE_CLASS
      ? OTHER_CLASS
      : last == 0xFE01 && isCjkQuote(base)
        ? CJK_CLASS | PUNCTUATION_CLASS
        : baseClass & ~IVS_CLASS
  }
  if WHITESPACE.test(character) {
    return WHITESPACE_CLASS
  }
  let base = PUNCTUATION.test(character) ? PUNCTUATION_CLASS : OTHER_CLASS
  // Nothing below U+1100 is CJK or an ideographic variation selector.
  guard cjk, let codePoint = character.unicodeScalars.first?.value, codePoint >= 0x1100 else {
    return base
  }
  return base | (isCjkCharacter(codePoint) ? CJK_CLASS : 0)
    | (isIdeographicVariationSelector(codePoint) ? IVS_CLASS : 0)
}

/// `isVariationSelector(character)`: whether `character` is a variation
/// selector that flanking reads as the character before it.
package func isVariationSelector(_ character: String?) -> Bool {
  guard let character, character.utf16.count == 1, let unit = character.utf16.first else {
    return false
  }
  return isVariationSelectorUnit(unit)
}

/// Whitespace or punctuation that is not CJK.
private func isSpaceOrPunctuationClass(_ characterClass: Int) -> Bool {
  characterClass == WHITESPACE_CLASS
    || (characterClass & (PUNCTUATION_CLASS | CJK_CLASS)) == PUNCTUATION_CLASS
}

private func isFlankedByClass(_ primary: Int, _ secondary: Int, _ isLeft: Bool) -> Bool {
  !isSpaceOrPunctuationClass(primary)
    || (primary != WHITESPACE_CLASS
      && (isSpaceOrPunctuationClass(secondary)
        || (secondary & (isLeft ? CJK_CLASS | IVS_CLASS : CJK_CLASS)) != 0))
}

/// Whether a delimiter run can open and close emphasis.
package struct EmphasisSides: Equatable {
  public var canOpen: Bool
  public var canClose: Bool
}

private func getSides(_ marker: String, _ beforeClass: Int, _ afterClass: Int) -> EmphasisSides {
  let isLeft = isFlankedByClass(afterClass, beforeClass, true)
  let isRight = isFlankedByClass(beforeClass, afterClass, false)
  return marker == "_"
    ? EmphasisSides(
      canOpen: isLeft && (!isRight || (beforeClass & PUNCTUATION_CLASS) > 0),
      canClose: isRight && (!isLeft || (afterClass & PUNCTUATION_CLASS) > 0))
    : EmphasisSides(canOpen: isLeft, canClose: isRight)
}

/// The punctuation modes of the import and the export in progress on this
/// task or thread (JS's module-level `isCjkFriendlyImport` and
/// `exportReaders`).
private enum PunctuationContext {
  @TaskLocal static var isCjkFriendlyImport = true
  @TaskLocal static var isCjkFriendlyExport = false
}

/// `withImportPunctuation(mode, fn)`: runs `fn` with import reading
/// emphasis markers in `mode`, or as the import it runs within does (by
/// default `.cjkFriendly`) when `mode` is `nil`.
package func withImportPunctuation<T>(
  _ mode: PunctuationMode?, _ fn: () throws -> T
) rethrows
  -> T
{
  guard let mode else { return try fn() }
  return try PunctuationContext.$isCjkFriendlyImport.withValue(mode == .cjkFriendly) {
    try fn()
  }
}

/// `getEmphasisSides(marker, before, after)`: whether a delimiter run of
/// `marker` between `before` and `after` can open and close emphasis, as
/// import reads it; `_` opens or closes inside a word only beside
/// punctuation. `nil` is the edge of the line.
/// https://spec.commonmark.org/0.31.2/#can-open-emphasis
package func getEmphasisSides(
  _ marker: String, _ before: String?, _ after: String?
)
  -> EmphasisSides
{
  let cjk = PunctuationContext.isCjkFriendlyImport
  return getSides(marker, classify(before, cjk), classify(after, cjk))
}

/// `isPunctuationOrSpace(character)`.
package func isPunctuationOrSpace(_ character: String?) -> Bool {
  classify(character, false) != OTHER_CLASS
}

// Readers built on micromark, such as `@lexical/mdast`, count JavaScript's
// whitespace, U+FEFF among it, as whitespace, and without the CJK-friendly
// extension read a character outside the Basic Multilingual Plane one UTF-16
// unit at a time, so as a letter. micromark-extension-cjk-friendly reads a
// variation selector after a U+0000, which micromark keeps apart as a U+FFFD,
// as the selector itself, where markdown-it-cjk-friendly reads the U+FFFD.
// That whitespace, or a U+0000 and one of the selectors of
// VARIATION_SELECTOR.
private func isReadOtherwiseByMicromark(_ character: String) -> Bool {
  let units = character.utf16
  guard let first = units.first else { return false }
  if units.count == 1 {
    return first == 0x2028 || first == 0x2029 || first == 0xFEFF
  }
  return units.count == 2 && first == 0
    && isVariationSelectorUnit(units[units.index(after: units.startIndex)])
}

private func asMicromarkReads(_ character: String?) -> String? {
  guard let character, isReadOtherwiseByMicromark(character) else { return character }
  // The selector after the U+0000.
  return character.utf16.first == 0
    ? String(decoding: character.utf16.dropFirst(), as: UTF16.self) : " "
}

/// A reader that export writes for (JS's `Reader` functions).
private enum Reader {
  case cjkFriendly, micromarkCjkFriendly, strict, micromarkStrict

  func read(_ character: String?) -> Int {
    switch self {
    case .cjkFriendly: return classify(character, true)
    case .micromarkCjkFriendly: return classify(asMicromarkReads(character), true)
    case .strict: return classify(character, false)
    case .micromarkStrict:
      if let character, character.utf16.count > 1 { return classify("a", false) }
      return classify(asMicromarkReads(character), false)
    }
  }
}

// CJK-friendly readers read whatever strict readers read the same way, but
// for corner cases, so an export for strict readers is checked with both.
// `.cjkFriendly` reads as markdown-it-cjk-friendly does but for a selector
// after whitespace, which it reads as the selector itself, as
// micromark-extension-cjk-friendly does, where markdown-it-cjk-friendly reads
// a tab, a line ending, a vertical tab or a form feed before it as that
// whitespace, and a U+3000 before it as a CJK character. Both let a run after
// the selector open, where export writes a reference for the other readers
// anyway. The first also stops a run that the selector ends from closing,
// which no reference beside the run helps (an exception the docs of export
// list). Each list leaves out the micromark CJK-friendly reader, which reads
// as `.cjkFriendly` does but for READ_OTHERWISE_BY_MICROMARK.
private let CJK_FRIENDLY_READERS: [Reader] = [.cjkFriendly]
private let STRICT_READERS: [Reader] = [.strict, .micromarkStrict, .cjkFriendly]
// Each list with the micromark CJK-friendly reader.
private let CJK_FRIENDLY_AND_MICROMARK_READERS: [Reader] = [.cjkFriendly, .micromarkCjkFriendly]
private let STRICT_AND_MICROMARK_READERS: [Reader] = [
  .strict, .micromarkStrict, .cjkFriendly, .micromarkCjkFriendly,
]

/// The readers export writes for that can read `a` and `b` differently.
private func getReaders(_ a: String?, _ b: String? = nil) -> [Reader] {
  let isCjkFriendly = PunctuationContext.isCjkFriendlyExport
  if a.map(isReadOtherwiseByMicromark) == true || b.map(isReadOtherwiseByMicromark) == true {
    return isCjkFriendly ? CJK_FRIENDLY_AND_MICROMARK_READERS : STRICT_AND_MICROMARK_READERS
  }
  return isCjkFriendly ? CJK_FRIENDLY_READERS : STRICT_READERS
}

/// `withExportPunctuation(mode, fn)`: runs `fn` with export writing
/// emphasis markers for readers in `mode`, or as the export it runs within
/// does (by default `.strictCommonMark`) when `mode` is `nil`.
package func withExportPunctuation<T>(
  _ mode: PunctuationMode?, _ fn: () throws -> T
) rethrows
  -> T
{
  guard let mode else { return try fn() }
  return try PunctuationContext.$isCjkFriendlyExport.withValue(mode == .cjkFriendly) {
    try fn()
  }
}

/// `isPortablyFlankedBy(primary, secondary, isLeft)`: whether a delimiter
/// run with `primary` on the side it faces (after it for left-flanking,
/// before it for right-flanking) and `secondary` on the other side is
/// flanking for every reader export writes for.
/// https://spec.commonmark.org/0.31.2/#left-flanking-delimiter-run
package func isPortablyFlankedBy(
  _ primary: String?, _ secondary: String?, _ isLeft: Bool
)
  -> Bool
{
  getReaders(primary, secondary).allSatisfy {
    isFlankedByClass($0.read(primary), $0.read(secondary), isLeft)
  }
}

/// `getPortableEmphasisSides`: `getEmphasisSides`, for every reader export
/// writes for.
package func getPortableEmphasisSides(
  _ marker: String, _ before: String?, _ after: String?
)
  -> EmphasisSides
{
  var canOpen = true
  var canClose = true
  for reader in getReaders(before, after) {
    let sides = getSides(marker, reader.read(before), reader.read(after))
    canOpen = canOpen && sides.canOpen
    canClose = canClose && sides.canClose
  }
  return EmphasisSides(canOpen: canOpen, canClose: canClose)
}

/// `isLetterForSomeReader(character)`: whether some reader export writes
/// for reads `character` as a letter.
package func isLetterForSomeReader(_ character: String) -> Bool {
  getReaders(character).contains { !isSpaceOrPunctuationClass($0.read(character)) }
}

/// `flankingBefore(text, index, outside)`: the character (code point) that
/// ends just before `index`, as flanking reads it: with the character before
/// it when it is a variation selector, which is the last character of
/// `outside`, what lies before the text, when the selector starts it.
package func flankingBefore(_ text: String, _ index: Int, _ outside: String? = nil) -> String? {
  let character = characterBefore(text, index)
  guard let character, isVariationSelector(character) else { return character }
  let base =
    index > 1
    ? characterBefore(text, index - 1)
    : outside.flatMap { $0.isEmpty ? nil : characterBefore($0, $0.utf16.count) }
  return base.map { $0 + character } ?? character
}

/// `characterAt(text, index)`: the character (code point) that starts at
/// `index`, if any.
package func characterAt(_ text: String, _ index: Int) -> String? {
  guard index >= 0, let unit = text.utf16Unit(at: index) else { return nil }
  if UTF16.isLeadSurrogate(unit), let next = text.utf16Unit(at: index + 1),
    UTF16.isTrailSurrogate(next)
  {
    return String(decoding: [unit, next], as: UTF16.self)
  }
  return String(decoding: [unit], as: UTF16.self)
}

/// `characterBefore(text, index)`: the character (code point) that ends
/// just before `index`, if any.
package func characterBefore(_ text: String, _ index: Int) -> String? {
  if let pair = characterAt(text, index - 2), pair.utf16.count == 2 { return pair }
  return text.jsCharAt(index - 1)
}

/// `toCharacterReference(character)`: `&#<code point>;`.
package func toCharacterReference(_ character: String) -> String {
  "&#\(character.jsCodePointAt(0) ?? 0);"
}

nonisolated(unsafe) private let MARKDOWN_EMPTY_LINE_REG_EXP = JSRegExp(#"^\s{0,3}$"#)

/// `isEmptyParagraph(node)`.
package func isEmptyParagraph(_ node: LexicalNode) throws -> Bool {
  guard let node = node as? ParagraphNode else { return false }
  guard let firstChild = try node.getFirstChild() else { return true }
  return try node.getChildrenSize() == 1 && firstChild is TextNode
    && MARKDOWN_EMPTY_LINE_REG_EXP.test(firstChild.getTextContent())
}

/// A numeric reference that names U+0000, a surrogate or a number past
/// U+10FFFF reads as U+FFFD.
/// https://spec.commonmark.org/0.31.2/#decimal-numeric-character
private func decodeCharacterReference(_ digits: String?, _ hex: String?) -> String {
  let codePoint = digits.flatMap { UInt32($0) } ?? hex.flatMap { UInt32($0, radix: 16) } ?? 0
  guard codePoint != 0, let scalar = Unicode.Scalar(codePoint) else { return "\u{FFFD}" }
  return String(scalar)
}

nonisolated(unsafe) private let UNESCAPE = JSRegExp(
  #"\\([!-/:-@[-`{-~])|&#(?:(\d{1,7})|[xX]([\da-fA-F]{1,6}));"#, "g")

/// `unescapeText(value)`: decodes backslash escapes and numeric character
/// references, without decoding an escaped ampersand or revisiting a
/// decoded reference.
package func unescapeText(_ value: String) -> String {
  value.jsReplace(UNESCAPE) { match in
    match[1] ?? decodeCharacterReference(match[2], match[3])
  }
}

private let BACKSLASH = UInt16(UInt8(ascii: "\\"))

/// `isEscaped(text, index)`: whether an odd run of backslashes precedes
/// `index`.
package func isEscaped(_ text: String, _ index: Int) -> Bool {
  var backslashes = 0
  var i = index - 1
  while i >= 0, text.utf16Unit(at: i) == BACKSLASH {
    backslashes += 1
    i -= 1
  }
  return backslashes % 2 == 1
}

/// `getDelimiterRunEdge(text, index, step)`: where the delimiter run that
/// `text` is cut in at `index` ends, walking from `index` by `step` (1 or
/// -1). Walking back, an escaped delimiter is not part of the run.
package func getDelimiterRunEdge(_ text: String, _ index: Int, _ step: Int) -> Int {
  let delimiter = text.utf16Unit(at: step == 1 ? index - 1 : index)
  let length = text.utf16.count
  var edge = index
  while step == 1
    ? edge < length && text.utf16Unit(at: edge) == delimiter
    : edge > 0 && text.utf16Unit(at: edge - 1) == delimiter && !isEscaped(text, edge - 1)
  {
    edge += step
  }
  return edge
}
