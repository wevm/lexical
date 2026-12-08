//! `utils.ts`, and the JS string operations the markdown port needs on
//! UTF-16 code units.
//!
//! A JS string indexed by `text[i]` is a code unit, which can be half of a
//! surrogate pair; here such a "character" is a `u32` that keeps the
//! surrogate's value, so the flanking rules see what JS sees. `characterAt`
//! gives a whole code point.

use super::is_cjk_character::is_cjk_character;
use super::markdown_transformers::{
    ElementTransformer, MultilineElementTransformer, TextFormatTransformer, TextMatchTransformer,
    Transformer,
};
use super::reg_exp::{RegExp, in_table, is_js_space};
use super::reg_exp_tables::{PUNCTUATION, SPACE_SEPARATOR, SYMBOL};
use crate::NodeRef;
use crate::nodes::line_break::LineBreakNode;
use crate::nodes::paragraph::ParagraphNode;
use crate::nodes::tab::TabNode;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;

/// A compiled JS regular expression for a pattern of upstream's, compiled
/// once per thread. Each call returns a copy with `lastIndex` 0.
pub(crate) fn re(source: &'static str, flags: &'static str) -> RegExp {
    thread_local! {
        static CACHE: RefCell<HashMap<(&'static str, &'static str), RegExp>> =
            RefCell::new(HashMap::new());
    }
    CACHE.with(|cache| {
        cache
            .borrow_mut()
            .entry((source, flags))
            .or_insert_with(|| RegExp::of(source, flags))
            .clone()
    })
}

/// The UTF-16 code units of `text`.
pub(crate) fn units(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

/// A string of UTF-16 code units (a lone surrogate as U+FFFD, under the
/// unpaired surrogate exception).
pub(crate) fn string(units: &[u16]) -> String {
    String::from_utf16_lossy(units)
}

/// `text[i]`, or `None` (`undefined`) past either end.
pub(crate) fn unit_at(text: &[u16], index: isize) -> Option<u32> {
    if index < 0 {
        return None;
    }
    text.get(index as usize).map(|u| u32::from(*u))
}

/// A character as a JS string, for the few places that write one out.
pub(crate) fn char_string(character: u32) -> String {
    char::from_u32(character).map_or_else(|| "\u{FFFD}".to_owned(), String::from)
}

/// How many code units a character takes.
pub(crate) fn char_units(character: u32) -> usize {
    if character > 0xFFFF { 2 } else { 1 }
}

/// Whether a code unit or code point is in JS's `\s`.
pub(crate) fn is_space(character: u32) -> bool {
    is_js_space(character)
}

/// `text.trimStart()`, with JS's whitespace.
pub(crate) fn trim_start(text: &str) -> &str {
    text.trim_start_matches(|c: char| is_js_space(c as u32))
}

/// `text.trimEnd()`, with JS's whitespace.
pub(crate) fn trim_end(text: &str) -> &str {
    text.trim_end_matches(|c: char| is_js_space(c as u32))
}

/// `text.trim()`, with JS's whitespace.
pub(crate) fn trim(text: &str) -> &str {
    trim_end(trim_start(text))
}

/// `/\S/.test(text)`.
pub(crate) fn has_non_space(text: &str) -> bool {
    text.chars().any(|c| !is_js_space(c as u32))
}

/// `indexBy(list, callback)`: the items by the key `callback` gives them,
/// skipping those without one (or with an empty one), in order.
pub(crate) fn index_by<T: Clone>(
    list: &[T],
    callback: impl Fn(&T) -> Option<String>,
) -> Vec<(String, Vec<T>)> {
    let mut index: Vec<(String, Vec<T>)> = Vec::new();
    for item in list {
        let Some(key) = callback(item).filter(|k| !k.is_empty()) else {
            continue;
        };
        match index.iter_mut().find(|(k, _)| *k == key) {
            Some((_, items)) => items.push(item.clone()),
            None => index.push((key, vec![item.clone()])),
        }
    }
    index
}

/// What `transformersByType` returns.
#[derive(Clone, Default)]
pub(crate) struct ByType {
    pub element: Vec<Rc<ElementTransformer>>,
    pub multiline_element: Vec<Rc<MultilineElementTransformer>>,
    pub text_format: Vec<Rc<TextFormatTransformer>>,
    pub text_match: Vec<Rc<TextMatchTransformer>>,
}

/// `transformersByType(transformers)`.
pub(crate) fn transformers_by_type(transformers: &[Transformer]) -> ByType {
    let mut by_type = ByType::default();
    for transformer in transformers {
        match transformer {
            Transformer::Element(t) => by_type.element.push(t.clone()),
            Transformer::MultilineElement(t) => by_type.multiline_element.push(t.clone()),
            Transformer::TextFormat(t) => by_type.text_format.push(t.clone()),
            Transformer::TextMatch(t) => by_type.text_match.push(t.clone()),
        }
    }
    by_type
}

// CommonMark counts every character in the Unicode P (punctuation) and S
// (symbol) general categories as punctuation, which includes all of the
// ASCII punctuation characters. Its Unicode whitespace is Zs plus tab, line
// feed, form feed and carriage return. A vertical tab, which Office writes
// for a soft line break, counts too, as every common reader (commonmark.js,
// markdown-it and micromark) reads it; JavaScript's `\s` adds others, such
// as U+FEFF. Delimiter flanking depends on both. Readers read U+0000 as the
// U+FFFD that replaces it, a symbol.

/// `PUNCTUATION`: `/[\0\p{P}\p{S}]/u`.
fn is_punctuation(character: u32) -> bool {
    character == 0 || in_table(PUNCTUATION, character) || in_table(SYMBOL, character)
}

/// `WHITESPACE`: `/[\p{Zs}\t\n\v\f\r]/u`.
fn is_whitespace(character: u32) -> bool {
    matches!(character, 0x09..=0x0D) || in_table(SPACE_SEPARATOR, character)
}

/// `PunctuationMode`: how emphasis markers read the punctuation beside
/// them.
///
/// Both read a vertical tab beside a marker as whitespace, as
/// commonmark.js, markdown-it and micromark do, though cmark and cmark-gfm
/// don't.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum PunctuationMode {
    /// `'cjk-friendly'` follows the CommonMark CJK-friendly amendment
    /// (<https://github.com/tats-u/markdown-cjk-friendly>), as
    /// `markdown-it-cjk-friendly` and `micromark-extension-cjk-friendly`
    /// do: it reads such a marker as CommonMark does everywhere except
    /// beside Chinese, Japanese and Korean characters and punctuation,
    /// where it opens and closes as a writer of those languages expects. A
    /// variation selector before a marker reads as the character it
    /// follows, but after whitespace as itself, as
    /// `micromark-extension-cjk-friendly` reads it, and after a U+0000 as
    /// the U+FFFD that readers put in its place, as
    /// `markdown-it-cjk-friendly` reads it.
    CjkFriendly,
    /// `'strict-commonmark'` follows CommonMark 0.31.2 and GFM: a marker
    /// between a letter and punctuation, such as the closing `**` of
    /// `**你好。**世界`, does not open or close, so CJK text needs a space
    /// or a character reference there.
    StrictCommonMark,
}

// A flanking character is a code point (or a lone surrogate), or, from
// `flankingBefore`, a code point and the variation selector after it, which
// JS keeps as a string of both: the selector (U+FE00 to U+FE0E, as 1 to
// 15) is kept above the code point's 21 bits.
const SELECTOR_SHIFT: u32 = 21;
const CODE_POINT_MASK: u32 = (1 << SELECTOR_SHIFT) - 1;

/// `base + selector`, as a flanking character.
fn varied(base: u32, selector: u32) -> u32 {
    base | ((selector - 0xFDFF) << SELECTOR_SHIFT)
}

/// The variation selector of a flanking character that has one.
fn selector_of(character: u32) -> Option<u32> {
    let selector = character >> SELECTOR_SHIFT;
    (selector != 0).then_some(selector + 0xFDFF)
}

/// The last code point of a flanking character (JS's
/// `characterBefore(character, character.length)`).
pub(crate) fn last_code_point(character: u32) -> u32 {
    selector_of(character).unwrap_or(character)
}

/// Whether a flanking character is more than one UTF-16 code unit in JS
/// (`character.length > 1`).
fn is_long(character: u32) -> bool {
    character > 0xFFFF
}

// Flanking classes as bits. CJK readers alone set the CJK and IVS bits.
const OTHER_CLASS: u8 = 0;
const PUNCTUATION_CLASS: u8 = 1;
const CJK_CLASS: u8 = 2;
const WHITESPACE_CLASS: u8 = 4;
const IVS_CLASS: u8 = 8;

/// `IVS`: the ideographic variation selectors; before a marker, one counts
/// as CJK.
fn is_ivs(character: u32) -> bool {
    (0xE0100..=0xE01EF).contains(&character)
}

/// `CJK_QUOTE`: the quotation marks that U+FE01 asks to show full width.
fn is_cjk_quote(character: u32) -> bool {
    matches!(character, 0x2018 | 0x2019 | 0x201C | 0x201D)
}

/// `classify(character, cjk)`: how flanking sees `character`; the edge of
/// the line is whitespace. A character followed by a variation selector,
/// from [`flanking_before`], reads as the character for CJK readers and as
/// the selector otherwise.
fn classify(character: Option<u32>, cjk: bool) -> u8 {
    let Some(character) = character else {
        return WHITESPACE_CLASS;
    };
    if let Some(selector) = selector_of(character) {
        let base = character & CODE_POINT_MASK;
        let base_class = classify(Some(base), cjk);
        return if !cjk || base_class == WHITESPACE_CLASS {
            OTHER_CLASS
        } else if selector == 0xFE01 && is_cjk_quote(base) {
            CJK_CLASS | PUNCTUATION_CLASS
        } else {
            base_class & !IVS_CLASS
        };
    }
    if is_whitespace(character) {
        return WHITESPACE_CLASS;
    }
    let base = if is_punctuation(character) {
        PUNCTUATION_CLASS
    } else {
        OTHER_CLASS
    };
    // Nothing below U+1100 is CJK or an ideographic variation selector.
    if cjk && character >= 0x1100 {
        base | if is_cjk_character(character) {
            CJK_CLASS
        } else {
            0
        } | if is_ivs(character) { IVS_CLASS } else { 0 }
    } else {
        base
    }
}

/// `isVariationSelector(character)`: whether `character` is a variation
/// selector that flanking reads as the character before it (`VARIATION_SELECTOR`,
/// U+FE00 to U+FE0E).
pub(crate) fn is_variation_selector(character: Option<u32>) -> bool {
    character.is_some_and(|c| (0xFE00..=0xFE0E).contains(&c))
}

/// `isSpaceOrPunctuationClass`: whitespace or punctuation that is not CJK.
fn is_space_or_punctuation_class(class: u8) -> bool {
    class == WHITESPACE_CLASS || (class & (PUNCTUATION_CLASS | CJK_CLASS)) == PUNCTUATION_CLASS
}

/// `isFlankedByClass(primary, secondary, isLeft)`.
fn is_flanked_by_class(primary: u8, secondary: u8, is_left: bool) -> bool {
    !is_space_or_punctuation_class(primary)
        || (primary != WHITESPACE_CLASS
            && (is_space_or_punctuation_class(secondary)
                || secondary
                    & if is_left {
                        CJK_CLASS | IVS_CLASS
                    } else {
                        CJK_CLASS
                    }
                    != 0))
}

/// What `getEmphasisSides` returns.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct EmphasisSides {
    pub can_open: bool,
    pub can_close: bool,
}

/// `getSides(marker, beforeClass, afterClass)`.
fn get_sides(marker: u32, before_class: u8, after_class: u8) -> EmphasisSides {
    let is_left = is_flanked_by_class(after_class, before_class, true);
    let is_right = is_flanked_by_class(before_class, after_class, false);
    if marker == u32::from(b'_') {
        EmphasisSides {
            can_close: is_right && (!is_left || after_class & PUNCTUATION_CLASS != 0),
            can_open: is_left && (!is_right || before_class & PUNCTUATION_CLASS != 0),
        }
    } else {
        EmphasisSides {
            can_close: is_right,
            can_open: is_left,
        }
    }
}

thread_local! {
    /// `isCjkFriendlyImport`.
    static IS_CJK_FRIENDLY_IMPORT: Cell<bool> = const { Cell::new(true) };
    /// Whether `exportReaders` is `CJK_FRIENDLY_READERS`.
    static IS_CJK_FRIENDLY_EXPORT: Cell<bool> = const { Cell::new(false) };
}

/// Runs `f` with `cell` set to `value`, restoring it after, panic or not.
fn with_flag<T>(
    cell: &'static std::thread::LocalKey<Cell<bool>>,
    value: bool,
    f: impl FnOnce() -> T,
) -> T {
    struct Restore(&'static std::thread::LocalKey<Cell<bool>>, bool);
    impl Drop for Restore {
        fn drop(&mut self) {
            self.0.set(self.1);
        }
    }
    let _restore = Restore(cell, cell.replace(value));
    f()
}

/// `withImportPunctuation(mode, fn)`: runs `f` with import reading
/// emphasis markers in `mode`, or as the import it runs within does (by
/// default [`PunctuationMode::CjkFriendly`]) when `mode` is `None`.
pub(crate) fn with_import_punctuation<T>(
    mode: Option<PunctuationMode>,
    f: impl FnOnce() -> T,
) -> T {
    match mode {
        None => f(),
        Some(mode) => with_flag(
            &IS_CJK_FRIENDLY_IMPORT,
            mode == PunctuationMode::CjkFriendly,
            f,
        ),
    }
}

/// `withExportPunctuation(mode, fn)`: runs `f` with export writing
/// emphasis markers for readers in `mode`, or as the export it runs within
/// does (by default [`PunctuationMode::StrictCommonMark`]) when `mode` is
/// `None`.
pub(crate) fn with_export_punctuation<T>(
    mode: Option<PunctuationMode>,
    f: impl FnOnce() -> T,
) -> T {
    match mode {
        None => f(),
        Some(mode) => with_flag(
            &IS_CJK_FRIENDLY_EXPORT,
            mode == PunctuationMode::CjkFriendly,
            f,
        ),
    }
}

/// `getEmphasisSides(marker, before, after)`: whether a delimiter run of
/// `marker` between `before` and `after` can open and close emphasis, as
/// import reads it; `_` opens or closes inside a word only beside
/// punctuation. `None` is the edge of the line.
pub(crate) fn get_emphasis_sides(
    marker: u32,
    before: Option<u32>,
    after: Option<u32>,
) -> EmphasisSides {
    let cjk = IS_CJK_FRIENDLY_IMPORT.get();
    get_sides(marker, classify(before, cjk), classify(after, cjk))
}

/// `isPunctuationOrSpace(character)`.
pub(crate) fn is_punctuation_or_space(character: Option<u32>) -> bool {
    classify(character, false) != OTHER_CLASS
}

// Readers built on micromark, such as `@lexical/mdast`, count JavaScript's
// whitespace, U+FEFF among it, as whitespace, and without the CJK-friendly
// extension read a character outside the Basic Multilingual Plane one
// UTF-16 unit at a time, so as a letter. micromark-extension-cjk-friendly
// reads a variation selector after a U+0000, which micromark keeps apart as
// a U+FFFD, as the selector itself, where markdown-it-cjk-friendly reads
// the U+FFFD.

/// `isReadOtherwiseByMicromark(character)`: that whitespace
/// (`READ_OTHERWISE_BY_MICROMARK`), or a U+0000 and one of the selectors of
/// `VARIATION_SELECTOR`.
fn is_read_otherwise_by_micromark(character: u32) -> bool {
    matches!(character, 0x2028 | 0x2029 | 0xFEFF)
        || (character & CODE_POINT_MASK == 0 && selector_of(character).is_some())
}

/// `asMicromarkReads(character)`.
fn as_micromark_reads(character: Option<u32>) -> Option<u32> {
    match character {
        Some(c) if is_read_otherwise_by_micromark(c) => {
            // The selector after the U+0000, or a space.
            Some(selector_of(c).unwrap_or(u32::from(b' ')))
        }
        other => other,
    }
}

/// A reader export writes for (`Reader`).
#[derive(Clone, Copy)]
enum Reader {
    /// `readCjkFriendly`.
    CjkFriendly,
    /// `readMicromarkCjkFriendly`.
    MicromarkCjkFriendly,
    /// `readStrict`.
    Strict,
    /// `readMicromarkStrict`.
    MicromarkStrict,
}

impl Reader {
    fn read(self, character: Option<u32>) -> u8 {
        match self {
            Reader::CjkFriendly => classify(character, true),
            Reader::MicromarkCjkFriendly => classify(as_micromark_reads(character), true),
            Reader::Strict => classify(character, false),
            Reader::MicromarkStrict => classify(
                match character {
                    Some(c) if is_long(c) => Some(u32::from(b'a')),
                    _ => as_micromark_reads(character),
                },
                false,
            ),
        }
    }
}

// CJK-friendly readers read whatever strict readers read the same way, but
// for corner cases, so an export for strict readers is checked with both.
// readCjkFriendly reads as markdown-it-cjk-friendly does but for a selector
// after whitespace, which it reads as the selector itself, as
// micromark-extension-cjk-friendly does. Each list leaves out the micromark
// CJK-friendly reader, which reads as readCjkFriendly does but for
// READ_OTHERWISE_BY_MICROMARK.
const CJK_FRIENDLY_READERS: &[Reader] = &[Reader::CjkFriendly];
const STRICT_READERS: &[Reader] = &[Reader::Strict, Reader::MicromarkStrict, Reader::CjkFriendly];
// Each list with the micromark CJK-friendly reader.
const CJK_FRIENDLY_AND_MICROMARK_READERS: &[Reader] =
    &[Reader::CjkFriendly, Reader::MicromarkCjkFriendly];
const STRICT_AND_MICROMARK_READERS: &[Reader] = &[
    Reader::Strict,
    Reader::MicromarkStrict,
    Reader::CjkFriendly,
    Reader::MicromarkCjkFriendly,
];

/// `getReaders(a, b)`: the readers export writes for that can read `a`
/// and `b` differently.
fn get_readers(a: Option<u32>, b: Option<u32>) -> &'static [Reader] {
    let cjk_friendly = IS_CJK_FRIENDLY_EXPORT.get();
    if a.is_some_and(is_read_otherwise_by_micromark)
        || b.is_some_and(is_read_otherwise_by_micromark)
    {
        if cjk_friendly {
            CJK_FRIENDLY_AND_MICROMARK_READERS
        } else {
            STRICT_AND_MICROMARK_READERS
        }
    } else if cjk_friendly {
        CJK_FRIENDLY_READERS
    } else {
        STRICT_READERS
    }
}

/// `isPortablyFlankedBy(primary, secondary, isLeft)`: whether a delimiter
/// run with `primary` on the side it faces (after it for left-flanking,
/// before it for right-flanking) and `secondary` on the other side is
/// flanking for every reader export writes for.
pub(crate) fn is_portably_flanked_by(
    primary: Option<u32>,
    secondary: Option<u32>,
    is_left: bool,
) -> bool {
    get_readers(primary, secondary)
        .iter()
        .all(|r| is_flanked_by_class(r.read(primary), r.read(secondary), is_left))
}

/// `getPortableEmphasisSides`: [`get_emphasis_sides`], for every reader
/// export writes for.
pub(crate) fn get_portable_emphasis_sides(
    marker: u32,
    before: Option<u32>,
    after: Option<u32>,
) -> EmphasisSides {
    let mut sides = EmphasisSides {
        can_close: true,
        can_open: true,
    };
    for reader in get_readers(before, after) {
        let s = get_sides(marker, reader.read(before), reader.read(after));
        sides.can_open &= s.can_open;
        sides.can_close &= s.can_close;
    }
    sides
}

/// `isLetterForSomeReader(character)`: whether some reader export writes
/// for reads `character` as a letter.
pub(crate) fn is_letter_for_some_reader(character: u32) -> bool {
    get_readers(Some(character), None)
        .iter()
        .any(|r| !is_space_or_punctuation_class(r.read(Some(character))))
}

/// `flankingBefore(text, index, outside)`: the character (code point) that
/// ends just before `index`, as flanking reads it: with the character
/// before it when it is a variation selector, which is the last character
/// of `outside`, what lies before the text, when the selector starts it.
pub(crate) fn flanking_before(text: &[u16], index: isize, outside: Option<u32>) -> Option<u32> {
    let character = character_before(text, index)?;
    if !is_variation_selector(Some(character)) {
        return Some(character);
    }
    let base = if index > 1 {
        character_before(text, index - 1)
    } else {
        outside.map(last_code_point)
    };
    Some(base.map_or(character, |base| varied(base, character)))
}

/// `characterAt(text, index)`: the character (code point) that starts at
/// `index`, if any; half of a pair when `index` is inside one.
pub(crate) fn character_at(text: &[u16], index: isize) -> Option<u32> {
    let unit = unit_at(text, index)?;
    if (0xD800..0xDC00).contains(&unit)
        && let Some(low) = unit_at(text, index + 1).filter(|l| (0xDC00..0xE000).contains(l))
    {
        return Some(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00));
    }
    Some(unit)
}

/// `characterBefore(text, index)`: the character (code point) that ends
/// just before `index`, if any.
pub(crate) fn character_before(text: &[u16], index: isize) -> Option<u32> {
    match character_at(text, index - 2) {
        Some(pair) if pair > 0xFFFF => Some(pair),
        _ => unit_at(text, index - 1),
    }
}

/// `toCharacterReference(character)`: `&#N;`.
pub(crate) fn to_character_reference(character: u32) -> String {
    format!("&#{character};")
}

/// `isEmptyParagraph(node)`.
pub(crate) fn is_empty_paragraph(node: &NodeRef) -> bool {
    if !node.get_latest().is::<ParagraphNode>() {
        return false;
    }
    match node.get_first_child() {
        None => true,
        Some(first) => {
            node.get_children_size() == 1
                && first.is_text()
                && re(r"^\s{0,3}$", "").test(&first.get_text_content())
        }
    }
}

/// `decodeCharacterReference(digits, hex)`: a numeric reference's
/// character, U+FFFD for U+0000, a surrogate or one past U+10FFFF.
fn decode_character_reference(digits: Option<&str>, hex: Option<&str>) -> String {
    let code_point = match (digits, hex) {
        (Some(d), _) => d.parse::<u64>().unwrap_or(u64::MAX),
        (None, Some(h)) => u64::from_str_radix(h, 16).unwrap_or(u64::MAX),
        (None, None) => 0,
    };
    if code_point == 0 || (0xD800..=0xDFFF).contains(&code_point) || code_point > 0x10FFFF {
        "\u{FFFD}".to_owned()
    } else {
        char_string(code_point as u32)
    }
}

/// `unescapeText(value)`: reads backslash escapes and numeric character
/// references.
pub(crate) fn unescape_text(value: &str) -> String {
    if !value.contains('\\') && !value.contains('&') {
        return value.to_owned();
    }
    // Do not decode an escaped ampersand or revisit a decoded reference.
    re(
        r"\\([!-/:-@[-`{-~])|&#(?:(\d{1,7})|[xX]([\da-fA-F]{1,6}));",
        "g",
    )
    .replace_with(value, |m| match m.get(1) {
        Some(escaped) => escaped.to_owned(),
        None => decode_character_reference(m.get(2), m.get(3)),
    })
}

/// `isEscaped(text, index)`: whether an odd run of backslashes comes just
/// before `index`.
pub(crate) fn is_escaped(text: &[u16], index: usize) -> bool {
    let mut backslashes = 0;
    let mut i = index;
    while i > 0 && text.get(i - 1) == Some(&u16::from(b'\\')) {
        backslashes += 1;
        i -= 1;
    }
    backslashes % 2 == 1
}

/// `getDelimiterRunEdge(text, index, step)`: where the delimiter run that
/// `text` is cut in at `index` ends, walking by `step` over the delimiter
/// beside the cut. Walking back, an escaped delimiter is not part of the
/// run.
pub(crate) fn get_delimiter_run_edge(text: &[u16], index: usize, step: isize) -> usize {
    let delimiter = if step == 1 {
        unit_at(text, index as isize - 1)
    } else {
        unit_at(text, index as isize)
    };
    let mut edge = index;
    if step == 1 {
        while edge < text.len() && Some(u32::from(text[edge])) == delimiter {
            edge += 1;
        }
    } else {
        while edge > 0
            && Some(u32::from(text[edge - 1])) == delimiter
            && !is_escaped(text, edge - 1)
        {
            edge -= 1;
        }
    }
    edge
}

/// `$isLineBreakNode(node)`.
pub(crate) fn is_line_break_node(node: &NodeRef) -> bool {
    node.get_latest().is::<LineBreakNode>()
}

/// `$isTabNode(node)`.
pub(crate) fn is_tab_node(node: &NodeRef) -> bool {
    node.get_latest().is::<TabNode>()
}

/// `$isParagraphNode(node)`.
pub(crate) fn is_paragraph_node(node: &NodeRef) -> bool {
    node.get_latest().is::<ParagraphNode>()
}

/// A text node's `getFormat()`.
pub(crate) fn text_format(node: &NodeRef) -> f64 {
    node.text_data().get_format()
}

/// `text.indexOf(search, from)`, in UTF-16 code units.
pub(crate) fn index_of(text: &[u16], search: &[u16], from: usize) -> Option<usize> {
    if search.len() > text.len() || from > text.len() - search.len() {
        return None;
    }
    (from..=text.len() - search.len()).find(|&i| &text[i..i + search.len()] == search)
}

/// `text.lastIndexOf(search)`, in UTF-16 code units.
pub(crate) fn last_index_of(text: &[u16], search: &[u16]) -> Option<usize> {
    if search.len() > text.len() {
        return None;
    }
    (0..=text.len() - search.len())
        .rev()
        .find(|&i| &text[i..i + search.len()] == search)
}
