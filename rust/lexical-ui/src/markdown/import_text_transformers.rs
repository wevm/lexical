//! `importTextTransformers.ts`: applies the text format and text match
//! transformers to a line's text, outermost match first.

use super::import_text_format_transformer::{
    FormatScan, advance_format_scan, find_outermost_text_format_transformer, find_pair_at_edge,
    import_text_format_transformer, partly_holds_code_span, scan_text_formats,
};
use super::import_text_match_transformer::{
    TextMatches, find_outermost_text_match_transformer, import_found_text_match_transformer,
};
use super::markdown_import::TextFormatTransformersIndex;
use super::markdown_transformers::TextMatchTransformer;
use super::reg_exp::RegExpMatch;
use super::utils::{
    character_at, character_before, flanking_before, get_delimiter_run_edge, get_emphasis_sides,
    index_of, is_variation_selector, unescape_text, unit_at, units,
};
use crate::{LexicalError, NodeRef, utf16};
use std::rc::Rc;

/// `canContainTransformableMarkdown(node)`: a text node without the code
/// format.
pub(crate) fn can_contain_transformable_markdown(node: Option<&NodeRef>) -> bool {
    node.is_some_and(|n| n.is_text() && !n.has_format("code"))
}

/// `readsOtherwiseBesideEdge(text, before, outside)`.
fn reads_otherwise_beside_edge(text: &[u16], before: Option<u32>, outside: Option<u32>) -> bool {
    let edge = get_delimiter_run_edge(text, 1, 1);
    let after = if edge < text.len() {
        character_at(text, edge as isize)
    } else {
        outside
    };
    let marker = u32::from(text[0]);
    let at_edge = get_emphasis_sides(marker, None, after);
    let beside_before = get_emphasis_sides(marker, before, after);
    at_edge != beside_before
}

/// `SPEC_MARKERS`: the markers whose runs CommonMark and GFM define.
const SPEC_MARKERS: &[u16] = &[b'*' as u16, b'_' as u16, b'~' as u16];

/// `characterBeyondRun(text, index, step, outside, delimiters,
/// isBesideTextMatch)`.
fn character_beyond_run(
    text: &[u16],
    index: usize,
    step: isize,
    outside: Option<u32>,
    scan: &FormatScan,
    is_beside_text_match: bool,
) -> Option<u32> {
    let beside = if step == 1 {
        unit_at(text, index as isize - 1)
    } else {
        unit_at(text, index as isize)
    };
    let edge = if beside == Some(u32::from(b'`')) || scan.has_delimiter(beside) {
        get_delimiter_run_edge(text, index, step)
    } else {
        index
    };
    if is_beside_text_match && edge == index {
        return None;
    }
    if step == 1 {
        if edge < text.len() {
            character_at(text, edge as isize)
        } else {
            outside
        }
    } else if edge > 0 {
        flanking_before(text, edge as isize, outside)
    } else {
        outside
    }
}

/// `TextPart`: text to import, with the characters around it.
struct TextPart {
    node: Option<NodeRef>,
    before: Option<u32>,
    after: Option<u32>,
}

/// `Deferred`.
struct Deferred {
    outside: TextPart,
    inside: TextPart,
    matched: Option<NodeRef>,
}

/// `TextScan`: the formats and text matches found in a text, for what is
/// left of it.
struct TextScan {
    formats: FormatScan,
    matches: TextMatches,
}

/// `TextRest`.
struct TextRest {
    node: NodeRef,
    before: Option<u32>,
    after: Option<u32>,
    /// The node's text when the rest was made, with its UTF-16 code units,
    /// read from the text it was cut from rather than encoded again.
    text: Option<(String, Vec<u16>)>,
    /// `scan`, which holds for `text`.
    scan: Option<TextScan>,
}

/// `importTextTransformers(textNode, textFormatTransformersIndex,
/// textMatchTransformers, before, after)`: finds the outermost text format
/// or text match and applies it, goes on with the text after it, then,
/// from the last match back to the first, imports the text before and
/// inside each.
pub(crate) fn import_text_transformers(
    text_node: &NodeRef,
    index: &TextFormatTransformersIndex,
    text_match_transformers: &[Rc<TextMatchTransformer>],
    before: Option<u32>,
    after: Option<u32>,
) -> Result<(), LexicalError> {
    let mut deferred: Vec<Deferred> = Vec::new();
    let mut rest = Some(TextRest {
        after,
        before,
        node: text_node.clone(),
        scan: None,
        text: None,
    });
    while let Some(r) = rest {
        rest = import_outermost(r, index, text_match_transformers, &mut deferred)?;
    }
    for d in deferred.into_iter().rev() {
        import_text_part(&d.outside, index, text_match_transformers)?;
        import_text_part(&d.inside, index, text_match_transformers)?;
        if let Some(matched) = d.matched.as_ref()
            && !can_contain_transformable_markdown(d.inside.node.as_ref())
            && can_contain_transformable_markdown(Some(matched))
            && matched.get_parent().is_some()
        {
            // A text match that returned no node: read its escapes once.
            matched.set_text_content(&unescape_text(&matched.get_text_content()));
        }
    }
    Ok(())
}

fn import_text_part(
    part: &TextPart,
    index: &TextFormatTransformersIndex,
    text_match_transformers: &[Rc<TextMatchTransformer>],
) -> Result<(), LexicalError> {
    if let Some(node) = part.node.as_ref()
        && can_contain_transformable_markdown(Some(node))
    {
        import_text_transformers(
            node,
            index,
            text_match_transformers,
            part.before,
            part.after,
        )?;
    }
    Ok(())
}

/// The UTF-16 code units of `rest`: a copy of the end of `text`, the units
/// of `text_string`, when `rest` is how `text_string` ends, as the text
/// after a match is; else encoded. Encoding what is left of a long line
/// after each of its matches made importing it quadratic.
fn suffix_units(text: &[u16], text_string: &str, rest: &str) -> Vec<u16> {
    match text_string.strip_suffix(rest) {
        Some(before) => text[utf16::len(before)..].to_vec(),
        None => units(rest),
    }
}

/// `findContentGroup(match, startIndex, endIndex, content)`: where the
/// first group of `m` (the whole match among them) within `start_index`
/// and `end_index` that holds `content`, as it is or with its escapes and
/// references read, starts, from the ranges `m` has. Nothing tells which of
/// two groups that hold it the transformer read it from.
fn find_content_group(
    m: &RegExpMatch,
    start_index: usize,
    end_index: usize,
    content: &str,
    content_len: usize,
) -> Option<usize> {
    // The ranges of a match the importer moved are of the text it was
    // found in; `m.index` is where `start_index` is in it.
    let shift = start_index as isize - m.index as isize;
    (0..m.len()).find_map(|i| {
        let (start, end) = m.ranges.get(i).copied().flatten()?;
        let (start, end) = (start as isize + shift, end as isize + shift);
        let group = m.get(i)?;
        // Reading escapes and references only shortens a group.
        (start >= start_index as isize
            && end <= end_index as isize
            && (group == content
                || (utf16::len(group) > content_len && unescape_text(group) == content)))
            .then_some(start as usize)
    })
}

/// `$characterBeforeContent(text, foundTextMatch, node, before)`: what lies
/// before the text that a text match leaves to import, when that text
/// starts with a variation selector, which varies it: the character before
/// the first group of the match (the whole match among them) that holds the
/// text as it is or with its escapes and references read, or else before
/// the text where the match holds it as it is, or else the match's first
/// character. `before` is what lies before `text`.
fn character_before_content(
    text: &[u16],
    start_index: usize,
    end_index: usize,
    m: &RegExpMatch,
    node: Option<&NodeRef>,
    before: Option<u32>,
) -> Option<u32> {
    let content = node.map(|n| n.get_text_content()).unwrap_or_default();
    if !is_variation_selector(content.chars().next().map(u32::from)) {
        return None;
    }
    let content_units = units(&content);
    let index = find_content_group(m, start_index, end_index, &content, content_units.len())
        .or_else(|| {
            // Where no group holds the text: the text in the match after
            // its start, or else at it.
            let syntax = &text[start_index..end_index];
            match index_of(syntax, &content_units, 1) {
                Some(at) => Some(start_index + at),
                None => syntax.starts_with(&content_units).then_some(start_index),
            }
        });
    match index {
        None => character_at(text, start_index as isize),
        Some(0) => before,
        Some(index) => character_before(text, index as isize),
    }
}

/// `importOutermost(rest, ...)`: applies the outermost transformer, defers
/// the import of the text before and inside its match, and returns the
/// text after it.
fn import_outermost(
    rest_in: TextRest,
    index: &TextFormatTransformersIndex,
    text_match_transformers: &[Rc<TextMatchTransformer>],
    deferred: &mut Vec<Deferred>,
) -> Result<Option<TextRest>, LexicalError> {
    let TextRest {
        node: text_node,
        before,
        after,
        text: previous_text,
        scan: previous_scan,
    } = rest_in;
    let current = text_node.get_text_content();
    let (text_string, text, previous_scan) = match previous_text {
        Some((text_string, text)) if text_string == current => (text_string, text, previous_scan),
        _ => {
            let text = units(&current);
            (current, text, None)
        }
    };
    let mut scan = previous_scan.unwrap_or_else(|| TextScan {
        formats: scan_text_formats(&text, index, before, after),
        matches: TextMatches::default(),
    });
    let mut found_text_format =
        find_outermost_text_format_transformer(&text, &text_string, index, &scan.formats);
    let code_spans = index
        .transformer("`")
        .is_some()
        .then_some(scan.formats.code_spans.as_slice());
    let mut found_text_match = find_outermost_text_match_transformer(
        &text_node,
        text_match_transformers,
        &mut scan.matches,
        scan.formats.offset,
        code_spans,
    )?;

    if let (Some(format), Some(text_match)) = (&found_text_format, &found_text_match) {
        // Code spans bind tighter than text matches: a match goes only when
        // it wraps the whole span.
        let (start_index, end_index) = (text_match.start_index, text_match.end_index);
        if partly_holds_code_span(&scan.formats, start_index, end_index) {
            found_text_match = None;
        } else if format.is_code_span {
            if (start_index <= format.start_index && end_index >= format.end_index)
                || end_index <= format.start_index
            {
                found_text_format = None;
            } else {
                found_text_match = None;
            }
        } else if (format.start_index <= start_index && format.end_index >= end_index)
            || start_index > format.end_index
        {
            found_text_match = None;
        } else {
            found_text_format = None;
        }
    }

    // `importAround`.
    let import_around = |mut scan: TextScan,
                         deferred: &mut Vec<Deferred>,
                         node_before: Option<NodeRef>,
                         node_after: Option<NodeRef>,
                         text_after: Option<Option<String>>,
                         start_index: usize,
                         end_index: usize,
                         inside: TextPart,
                         matched: Option<NodeRef>|
     -> Option<TextRest> {
        let is_text_match = text_after.is_some();
        deferred.push(Deferred {
            inside,
            matched,
            outside: TextPart {
                after: character_beyond_run(
                    &text,
                    start_index,
                    1,
                    after,
                    &scan.formats,
                    is_text_match,
                ),
                before,
                node: node_before,
            },
        });
        let node_after = node_after.filter(|n| can_contain_transformable_markdown(Some(n)))?;
        let rest = node_after.get_text_content();
        let rest_units = suffix_units(&text, &text_string, &rest);
        if let Some(text_after) = &text_after
            && text_after.as_deref() != Some(rest.as_str())
        {
            return Some(TextRest {
                after: None,
                before: None,
                node: node_after,
                text: Some((rest, rest_units)),
                scan: None,
            });
        }
        let rest_before =
            if is_text_match && is_variation_selector(rest_units.first().map(|u| u32::from(*u))) {
                // A variation selector that starts the rest varies the end of
                // the match, such as a link's `)`.
                flanking_before(&text, end_index as isize, before)
            } else {
                character_beyond_run(&text, end_index, -1, before, &scan.formats, is_text_match)
            };
        // The scan read a run at the start of the rest beside the end of
        // the match; read beside a line's edge it can only change the pair
        // it opens.
        let offset = scan.formats.offset + end_index;
        let mut is_reusable = advance_format_scan(&mut scan.formats, offset, !is_text_match);
        if is_reusable
            && is_text_match
            && rest_before.is_none()
            && scan
                .formats
                .has_delimiter(rest_units.first().map(|u| u32::from(*u)))
            && reads_otherwise_beside_edge(
                &rest_units,
                flanking_before(&text, end_index as isize, before),
                after,
            )
        {
            is_reusable = find_pair_at_edge(&mut scan.formats, &rest_units, index);
        }
        Some(TextRest {
            after,
            before: rest_before,
            node: node_after,
            text: Some((rest, rest_units)),
            scan: is_reusable.then_some(scan),
        })
    };

    if let Some(format) = found_text_format {
        let result = import_text_format_transformer(
            &text_node,
            format.start_index,
            format.end_index,
            &format.transformer,
            &format.m,
        )?;
        let (start_index, end_index, is_code_span) =
            (format.start_index, format.end_index, format.is_code_span);
        let tag = units(format.m.str(1));
        let tag_len = tag.len();
        // The content reads a run at its edge beside the tag when it is of
        // a spec marker the tag does not cut; otherwise beside the line's
        // edge. A code span's content is not read for emphasis. A variation
        // selector that starts the content varies the tag: the tag's
        // character beside the content, its last of the opening tag, its
        // first of the closing one.
        let beside = |c: Option<u32>, is_start: bool| -> Option<u32> {
            let c = c?;
            (!is_code_span
                && ((SPEC_MARKERS.iter().any(|m| u32::from(*m) == c) && c != u32::from(tag[0]))
                    || (is_start && is_variation_selector(Some(c)))))
            .then_some(u32::from(tag[if is_start { tag_len - 1 } else { 0 }]))
        };
        let inside = TextPart {
            after: beside(
                unit_at(&text, end_index as isize - tag_len as isize - 1),
                false,
            ),
            before: beside(unit_at(&text, (start_index + tag_len) as isize), true),
            node: Some(result.transformed_node),
        };
        return Ok(import_around(
            scan,
            deferred,
            result.node_before,
            result.node_after,
            None,
            start_index,
            end_index,
            inside,
            None,
        ));
    } else if let Some(text_match) = found_text_match {
        let Some(result) = import_found_text_match_transformer(
            &text_node,
            text_match.start_index,
            text_match.end_index,
            &text_match.transformer,
            &text_match.m,
        )?
        else {
            return Ok(None);
        };
        let matched = if result.transformed_node.is_none() {
            Some(result.matched_node.clone())
        } else {
            None
        };
        return Ok(import_around(
            scan,
            deferred,
            result.node_before,
            result.node_after,
            Some(result.text_after),
            text_match.start_index,
            text_match.end_index,
            TextPart {
                after: None,
                // A variation selector that starts the content varies the
                // syntax before it, such as a link's `[`.
                before: character_before_content(
                    &text,
                    text_match.start_index,
                    text_match.end_index,
                    &text_match.m,
                    result.transformed_node.as_ref(),
                    before,
                ),
                node: result.transformed_node,
            },
            matched,
        ));
    }

    // Escapes, for a node no transformer matched.
    text_node.set_text_content(&unescape_text(&text_string));
    Ok(None)
}
