//! `FlatStructureUtils.ts`: the lines of a code block, which are the runs
//! of [`CodeHighlightNode`](super::CodeHighlightNode)s and tabs between its
//! line breaks.

use super::code_highlight_node::{create_code_highlight_node, is_code_highlight_node};
use crate::LexicalError;
use crate::caret::{CaretDirection, get_sibling_caret};
use crate::constants::NODE_STATE_KEY;
use crate::error::invariant;
use crate::json::Value;
use crate::lexical_selection::{PointType, SelectionRef, Which};
use crate::lexical_utils::copy_node_with;
use crate::lexical_utils::get_text_direction;
use crate::node::NodeRef;
use crate::node_state::get_writable_node_state;
use crate::nodes::element::Direction;
use crate::nodes::line_break::{LineBreakNode, create_line_break_node};
use crate::nodes::tab::{TabNode, create_tab_node};
use crate::selection_insert_nodes::{RawTextVisitor, tokenize_raw_text};
use std::collections::{HashMap, HashSet};
use std::rc::Rc;

const SPACE: u16 = b' ' as u16;

fn is_tab_node(node: &NodeRef) -> bool {
    node.get_latest().is::<TabNode>()
}

fn is_line_break_node(node: &NodeRef) -> bool {
    node.get_latest().is::<LineBreakNode>()
}

fn units(node: &NodeRef) -> Vec<u16> {
    node.get_text_content().encode_utf16().collect()
}

/// `$getLastMatchingCodeNode(anchor, direction)`: the farthest node from
/// `anchor` in `direction` across a run of code highlight and tab nodes,
/// starting from `anchor` itself; `anchor` when it isn't one.
fn get_last_matching_code_node(anchor: &NodeRef, direction: CaretDirection) -> NodeRef {
    let mut matching_node = anchor.clone();
    let mut caret = Some(get_sibling_caret(anchor, direction));
    while let Some(c) =
        caret.filter(|c| is_code_highlight_node(c.origin()) || is_tab_node(c.origin()))
    {
        matching_node = c.origin().clone();
        caret = c.get_adjacent_caret();
    }
    matching_node
}

/// `$getFirstCodeNodeOfLine(anchor)`.
pub fn get_first_code_node_of_line(anchor: &NodeRef) -> NodeRef {
    get_last_matching_code_node(anchor, CaretDirection::Previous)
}

/// `$getLastCodeNodeOfLine(anchor)`.
pub fn get_last_code_node_of_line(anchor: &NodeRef) -> NodeRef {
    get_last_matching_code_node(anchor, CaretDirection::Next)
}

/// `$getCodeLineDirection(anchor)`: the direction of the first strongly
/// directional character of the line's code highlight nodes, else the code
/// block's own direction, else `None`.
pub fn get_code_line_direction(anchor: &NodeRef) -> Option<Direction> {
    let start = get_first_code_node_of_line(anchor);
    let end = get_last_code_node_of_line(anchor);
    let mut node = Some(start.clone());
    while let Some(n) = node {
        if is_code_highlight_node(&n)
            && let Some(direction) = get_text_direction(&n.get_text_content())
        {
            return Some(direction);
        }
        if n == end {
            break;
        }
        node = n.get_next_sibling();
    }
    start
        .get_parent()
        .filter(NodeRef::is_element)
        .and_then(|parent| parent.element_data().get_direction())
}

/// A point `$getStartOfCodeInLine` returns: `{node, offset}`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CodeLinePoint {
    pub node: NodeRef,
    pub offset: usize,
}

/// `$getStartOfCodeInLine(anchor, offset)`: where the code of the line
/// starts, past its leading spaces and tabs (the first non-blank character
/// before the anchor when there is one), the line break before the line
/// (offset 1), or `None` at the start of the block. Offsets are UTF-16 code
/// units.
pub fn get_start_of_code_in_line(
    anchor: &NodeRef,
    offset: usize,
) -> Result<Option<CodeLinePoint>, LexicalError> {
    let mut last = None;
    let mut last_non_blank = None;
    let mut node = anchor.clone();
    let mut node_offset = offset;
    let mut node_text_content = units(anchor);
    loop {
        if node_offset == 0 {
            let Some(prev_sibling) = node.get_previous_sibling() else {
                break;
            };
            invariant!(
                is_code_highlight_node(&prev_sibling)
                    || is_tab_node(&prev_sibling)
                    || is_line_break_node(&prev_sibling),
                "Expected a valid Code Node: CodeHighlightNode, TabNode, LineBreakNode"
            );
            node = prev_sibling;
            if is_line_break_node(&node) {
                last = Some(CodeLinePoint { node, offset: 1 });
                break;
            }
            node_offset = node.get_text_content_size().saturating_sub(1);
            node_text_content = units(&node);
        } else {
            node_offset -= 1;
        }
        let character = node_text_content.get(node_offset);
        if is_code_highlight_node(&node) && character != Some(&SPACE) {
            last_non_blank = Some(CodeLinePoint {
                node: node.clone(),
                offset: node_offset,
            });
        }
    }
    // lastNonBlank !== null: anchor in the middle of code; move to line beginning
    if last_non_blank.is_some() {
        return Ok(last_non_blank);
    }
    // Spaces, tabs or nothing ahead of anchor. `None` is JS's `null`, and
    // `Some(None)` the `undefined` of reading past a text's end.
    let mut code_character_at_anchor_offset: Option<Option<u16>> = None;
    if offset < anchor.get_text_content_size() {
        if is_code_highlight_node(anchor) {
            code_character_at_anchor_offset = Some(units(anchor).get(offset).copied());
        }
    } else if let Some(next_sibling) = anchor.get_next_sibling().filter(is_code_highlight_node) {
        code_character_at_anchor_offset = Some(units(&next_sibling).first().copied());
    }
    if code_character_at_anchor_offset.is_some()
        && code_character_at_anchor_offset != Some(Some(SPACE))
    {
        // Borderline whitespace and code, move to line beginning
        Ok(last)
    } else {
        Ok(find_next_non_blank_in_line(anchor, offset).or(last))
    }
}

/// `findNextNonBlankInLine(anchor, offset)`.
fn find_next_non_blank_in_line(anchor: &NodeRef, offset: usize) -> Option<CodeLinePoint> {
    let mut node = anchor.clone();
    let mut node_offset = offset;
    let mut node_text_content = units(anchor);
    let mut node_text_content_size = anchor.get_text_content_size();
    loop {
        if !is_code_highlight_node(&node) || node_offset == node_text_content_size {
            node = node.get_next_sibling()?;
            if is_line_break_node(&node) {
                return None;
            }
            if is_code_highlight_node(&node) {
                node_offset = 0;
                node_text_content = units(&node);
                node_text_content_size = node.get_text_content_size();
            }
        }
        if is_code_highlight_node(&node) {
            if node_text_content.get(node_offset) != Some(&SPACE) {
                return Some(CodeLinePoint {
                    node,
                    offset: node_offset,
                });
            }
            node_offset += 1;
        }
    }
}

/// `$getEndOfCodeInLine(anchor)`: the last node of the line.
pub fn get_end_of_code_in_line(anchor: &NodeRef) -> Result<NodeRef, LexicalError> {
    let last_node = get_last_code_node_of_line(anchor);
    invariant!(
        !is_line_break_node(&last_node),
        "Unexpected lineBreakNode in getEndOfCodeInLine"
    );
    Ok(last_node)
}

struct Plainify(Vec<NodeRef>);

impl RawTextVisitor for Plainify {
    fn linebreak(&mut self) {
        self.0.push(create_line_break_node());
    }
    fn tab(&mut self) {
        self.0.push(create_tab_node());
    }
    fn text(&mut self, text: &str) {
        self.0.push(create_code_highlight_node(text, None));
    }
}

/// `$plainifyCodeContent(text)`: `text` as code highlight nodes with no
/// highlight type, line breaks and tabs (`tokenizeRawText`).
pub fn plainify_code_content(text: &str) -> Vec<NodeRef> {
    let mut out = Plainify(Vec::new());
    tokenize_raw_text(text, &mut out);
    out.0
}

/// `$outdentLeadingSpaces(node, tabSize, selection)`: removes up to
/// `tab_size` leading spaces from the code highlight node that starts a
/// line, and moves the range selection's points in it back by as many
/// (not before 0). Returns whether it removed any. JS takes any number and
/// does nothing unless it is a positive integer; here it is a `usize`, and
/// 0 does nothing.
pub fn outdent_leading_spaces(
    node: &NodeRef,
    tab_size: usize,
    selection: &SelectionRef,
) -> Result<bool, LexicalError> {
    if tab_size == 0 {
        return Ok(false);
    }
    let text = node.get_text_content();
    let leading = text.chars().take_while(|&c| c == ' ').count();
    if leading == 0 {
        return Ok(false);
    }
    let strip_count = tab_size.min(leading);
    let line_key = node.get_key().to_owned();
    let old_offset = |which| {
        selection
            .point(which)
            .filter(|p| p.key == line_key && p.point_type == PointType::Text)
            .map(|p| p.offset)
    };
    let old_anchor_offset = old_offset(Which::Anchor);
    let old_focus_offset = old_offset(Which::Focus);
    node.splice_text(0, strip_count as i64, "", false)?;
    for (which, old) in [
        (Which::Anchor, old_anchor_offset),
        (Which::Focus, old_focus_offset),
    ] {
        if let Some(old) = old {
            selection.point_set(
                which,
                &line_key,
                old.saturating_sub(strip_count),
                PointType::Text,
            )?;
        }
    }
    Ok(true)
}

/// `$copyNodeState(from, to)` of `FlatStructureUtils.ts`: gives `to` (a new
/// token) the NodeState of `from` (the old node its text came from), flat
/// states included, for the keys `to` does not hold already: what the
/// tokenizer set on the token, or its class sets when it is made, stays.
/// Text leaving a code block is copied the other way round (the
/// highlighter's own copy): there the old token's values win.
fn copy_node_state_to_token(from: &NodeRef, to: &NodeRef) -> Result<(), LexicalError> {
    let from_state = from.get_latest().base().state.clone();
    let json = from_state
        .as_ref()
        .map(|state| state.borrow().to_json())
        .unwrap_or_default();
    // The keys `to` already holds (what the tokenizer set on the token) stay
    // as they are.
    let mut held: HashSet<String> = HashSet::new();
    if let Some(own) = &to.get_latest().base().state {
        let own = own.borrow();
        held.extend(own.known_entries().iter().map(|(c, _)| c.key().to_owned()));
        held.extend(
            own.unknown_state
                .iter()
                .flat_map(|u| u.iter())
                .map(|(k, _)| k.to_owned()),
        );
    }
    let state = get_writable_node_state(to)?;
    let mut state = state.borrow_mut();
    for (key, value) in json.iter() {
        match value.as_object() {
            Some(nested) if key == NODE_STATE_KEY => {
                for (nested_key, nested_value) in nested.iter() {
                    if !held.contains(nested_key) {
                        state.update_from_unknown(nested_key, Rc::new(nested_value.clone()));
                    }
                }
            }
            _ if !held.contains(key) => {
                state.update_from_unknown(key, Rc::new(value.clone()));
            }
            _ => {}
        }
    }
    // States the node knows by their StateConfig stay known on the copy (a
    // StateConfig not registered for the copy's class would otherwise be
    // read back as an unknown JSON value). As in the JSON: not a default
    // value, and the value of a key the copy's class has another
    // StateConfig for stays parsed with that one (above).
    if let Some(from_state) = from_state {
        let entries = from_state.borrow().known_entries();
        for (config, value) in entries {
            if held.contains(config.key()) || config.is_default_erased(&*value) {
                continue;
            }
            let registered = state
                .shared_node_state
                .shared_config_map
                .borrow()
                .get(config.key())
                .cloned();
            if registered.is_none_or(|r| r.is(&config)) {
                state.update_from_known(&config, value);
            }
        }
    }
    Ok(())
}

/// `hasNodeState(node)`: whether `node` has NodeState (such as comment ids
/// or a suggestion).
pub(crate) fn has_node_state(node: &NodeRef) -> bool {
    node.get_latest()
        .base()
        .state
        .as_ref()
        .is_some_and(|state| !state.borrow().to_json().is_empty())
}

/// `nodeStateValues(node)`: the NodeState values of `node` by key, as JSON,
/// whichever way its class stores each, and the keys it stores flat.
fn node_state_values(node: &NodeRef) -> (HashSet<String>, HashMap<String, Value>) {
    let mut flat = HashSet::new();
    let mut values = HashMap::new();
    let json = node
        .get_latest()
        .base()
        .state
        .as_ref()
        .map(|state| state.borrow().to_json())
        .unwrap_or_default();
    for (key, value) in json.iter() {
        match value.as_object() {
            Some(nested) if key == NODE_STATE_KEY => {
                for (nested_key, nested_value) in nested.iter() {
                    values.insert(nested_key.to_owned(), nested_value.clone());
                }
            }
            _ => {
                flat.insert(key.to_owned());
                values.insert(key.to_owned(), value.clone());
            }
        }
    }
    (flat, values)
}

/// `$addsToCodeToken(prev, next)`: whether `next`, a new token with the same
/// text and highlight type as `prev`, adds to it without losing any of it:
/// `next` is of `prev`'s class with the same fields, or of an app's own
/// class that extends it where `prev` is a stock `CodeHighlightNode`; it
/// has `prev`'s format, style and every NodeState value `prev` has; and it
/// has a class or a NodeState value of its own besides.
fn adds_to_code_token(prev: &NodeRef, next: &NodeRef) -> bool {
    let same_class = next.get_type() == prev.get_type();
    if if same_class {
        !has_node_state(next)
    } else {
        prev.get_type() != "code-highlight"
    } {
        return false;
    }
    let (a, b) = (prev.text_data(), next.text_data());
    if b.get_format() != a.get_format()
        || b.get_style() != a.get_style()
        || b.get_detail() != a.get_detail()
        || b.get_mode() != a.get_mode()
    {
        return false;
    }
    let (prev_flat, prev_values) = node_state_values(prev);
    let (next_flat, next_values) = node_state_values(next);
    let adds = !same_class || next_values.keys().any(|k| !prev_values.contains_key(k));
    if !adds {
        return false;
    }
    if prev_values
        .iter()
        .any(|(key, value)| next_values.get(key) != Some(value))
    {
        return false;
    }
    if same_class {
        // The fields of the class: every key of either JSON but its type
        // and its NodeState (nested, or a key the class declares flat).
        let prev_json = prev.export_json(false);
        let next_json = next.export_json(false);
        for key in prev_json.keys().chain(next_json.keys()) {
            if key != "type"
                && key != NODE_STATE_KEY
                && !prev_flat.contains(key)
                && !next_flat.contains(key)
                && prev_json.get(key) != next_json.get(key)
            {
                return false;
            }
        }
    }
    true
}

/// `$replaceCodeTokensAddedTo(prevNodes, nextNodes, from, to)`: for a
/// highlighter that tokenizes a code block again, once it compared the
/// block's children `prev_nodes` with the new tokens `next_nodes` and keeps
/// the children before `from` and from `to` on: each kept child that its
/// new token adds to, without losing any of it, is replaced by the new
/// token, one for one (an app's tokenizer making its own class of
/// `CodeHighlightNode`, or setting NodeState on its tokens). A selection
/// point on a replaced child goes to its new token at the same offset.
/// Returns whether any child was replaced.
pub(crate) fn replace_code_tokens_added_to(
    prev_nodes: &[NodeRef],
    next_nodes: &[NodeRef],
    from: usize,
    to: usize,
) -> Result<bool, LexicalError> {
    let mut replaced = false;
    let mut replace = |prev: &NodeRef, next: &NodeRef| -> Result<(), LexicalError> {
        if is_code_highlight_node(prev)
            && is_code_highlight_node(next)
            && next != prev
            && adds_to_code_token(prev, next)
        {
            prev.replace(next, false)?;
            replaced = true;
        }
        Ok(())
    };
    for i in 0..from {
        replace(&prev_nodes[i], &next_nodes[i])?;
    }
    for i in 1..=(prev_nodes.len() - to) {
        replace(
            &prev_nodes[prev_nodes.len() - i],
            &next_nodes[next_nodes.len() - i],
        )?;
    }
    Ok(replaced)
}

/// `$keepCodeNodeState(prevNodes, nextNodes)`: for a highlighter that
/// tokenizes a code block again, `next_nodes`, the new tokens of the text of
/// `prev_nodes` (the block's children), with the NodeState of `prev_nodes`
/// kept (such as comment ids or a suggestion). A token is split at the
/// boundaries of each node with NodeState, and each part is a copy of the
/// token with the NodeState of the node its text came from, for the keys
/// the token does not hold. A new tab or line break gets the NodeState of
/// the tab or line break at the same offset in `prev_nodes`. Returns
/// `next_nodes` as they are when no node of `prev_nodes` has NodeState.
pub(crate) fn keep_code_node_state(
    prev_nodes: &[NodeRef],
    next_nodes: Vec<NodeRef>,
) -> Result<Vec<NodeRef>, LexicalError> {
    // The common case, on every keystroke in code: no NodeState at all.
    if !prev_nodes.iter().any(has_node_state) {
        return Ok(next_nodes);
    }
    // (start, end, node) of each text node with NodeState.
    let mut spans: Vec<(usize, usize, NodeRef)> = Vec::new();
    // The tabs and line breaks with NodeState, by their offset.
    let mut breaks: HashMap<usize, NodeRef> = HashMap::new();
    let mut at = 0;
    for node in prev_nodes {
        let size = node.get_text_content_size();
        if has_node_state(node) {
            if is_tab_node(node) || is_line_break_node(node) {
                breaks.insert(at, node.clone());
            } else if size > 0 && node.is_text() {
                spans.push((at, at + size, node.clone()));
            }
        }
        at += size;
    }
    if spans.is_empty() && breaks.is_empty() {
        return Ok(next_nodes);
    }
    let mut out = Vec::with_capacity(next_nodes.len());
    let mut next = 0;
    at = 0;
    for node in next_nodes {
        let size = node.get_text_content_size();
        let start = at;
        let end = at + size;
        at = end;
        while next < spans.len() && spans[next].1 <= start {
            next += 1;
        }
        if let Some(prev_break) = breaks.get(&start)
            && ((is_tab_node(&node) && is_tab_node(prev_break))
                || (is_line_break_node(&node) && is_line_break_node(prev_break)))
        {
            copy_node_state_to_token(prev_break, &node)?;
            out.push(node);
            continue;
        }
        if !is_code_highlight_node(&node) || next == spans.len() || spans[next].0 >= end {
            out.push(node);
            continue;
        }
        let text = units(&node);
        let mut pos = start;
        let mut k = next;
        while pos < end {
            let span = spans.get(k).filter(|span| span.0 < end);
            let mut part_end = end;
            let mut from = None;
            if let Some(span) = span {
                if pos < span.0 {
                    part_end = span.0;
                } else {
                    part_end = end.min(span.1);
                    from = Some(span);
                }
            }
            let part = if part_end - pos != size {
                // A part of the token: the same class as the token, with its
                // fields and the NodeState the tokenizer gave it (not reset).
                let part = copy_node_with(&node, true);
                part.set_text_content(&String::from_utf16_lossy(
                    &text[pos - start..part_end - start],
                ));
                part
            } else {
                node.clone()
            };
            if let Some((_, span_end, from)) = from {
                copy_node_state_to_token(from, &part)?;
                if part_end == *span_end {
                    k += 1;
                }
            }
            out.push(part);
            pos = part_end;
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::code::{code_nodes, create_code_node};
    use crate::lexical_selection::{create_range_selection, set_selection};
    use crate::{CreateEditorArgs, UpdateOptions, create_editor, get_root, reset_random_key};

    /// What JS's `getTextDirection` returns, recorded from Node 24.
    #[test]
    fn get_text_direction_matches_js() {
        let cases = [
            ("", None),
            ("123 ", None),
            ("abc", Some(Direction::Ltr)),
            (" שלום a", Some(Direction::Rtl)),
            ("1 a שלום", Some(Direction::Ltr)),
            ("😀", Some(Direction::Ltr)),
            ("\u{FEFC}", Some(Direction::Rtl)),
            ("\u{FEFD}", Some(Direction::Ltr)),
            ("— ٣", Some(Direction::Rtl)),
        ];
        for (text, want) in cases {
            assert_eq!(get_text_direction(text), want, "{text:?}");
        }
    }

    /// A node's key, `$getStartOfCodeInLine` at each of its offsets,
    /// `$getEndOfCodeInLine` and `$getCodeLineDirection`.
    type LineCase = (
        &'static str,
        Vec<Option<(String, usize)>>,
        &'static str,
        Option<Direction>,
    );

    /// The line functions on one code block, against what JS's return
    /// (recorded from Node 24 with the same keys): a tab, `"  ab"`, `" "`,
    /// `"cd"`, a line break, `"   "`, a line break, `"x  y"` and `""`.
    #[test]
    fn line_functions_match_js() {
        reset_random_key();
        let editor = create_editor(CreateEditorArgs {
            nodes: code_nodes(),
            ..CreateEditorArgs::default()
        });
        editor
            .update(
                || {
                    let code = create_code_node(Some("js"), None);
                    let h = |text| create_code_highlight_node(text, None);
                    code.append(&[
                        create_tab_node(),
                        h("  ab"),
                        h(" "),
                        h("cd"),
                        create_line_break_node(),
                        h("   "),
                        create_line_break_node(),
                        h("x  y"),
                        h(""),
                    ])?;
                    get_root().append(std::slice::from_ref(&code))?;
                    let all = code.get_children();
                    let keys: Vec<_> = all.iter().map(|n| n.get_key().to_owned()).collect();
                    assert_eq!(keys, ["2", "3", "4", "5", "6", "7", "8", "9", "10"]);

                    let point = |p: Option<CodeLinePoint>| {
                        p.map(|p| (p.node.get_key().to_owned(), p.offset))
                    };
                    let some = |k: &str, o| Some((k.to_owned(), o));
                    // Key, then `$getStartOfCodeInLine` at each offset, `$getEndOfCodeInLine`
                    // and `$getCodeLineDirection`.
                    let want: [LineCase; 7] = [
                        (
                            "2",
                            vec![some("3", 2), some("3", 2)],
                            "5",
                            Some(Direction::Ltr),
                        ),
                        (
                            "3",
                            vec![some("3", 2), some("3", 2), None, some("3", 2), some("3", 2)],
                            "5",
                            Some(Direction::Ltr),
                        ),
                        (
                            "4",
                            vec![some("3", 2), some("3", 2)],
                            "5",
                            Some(Direction::Ltr),
                        ),
                        (
                            "5",
                            vec![some("3", 2), some("3", 2), some("3", 2)],
                            "5",
                            Some(Direction::Ltr),
                        ),
                        ("7", vec![some("6", 1); 4], "7", None),
                        (
                            "9",
                            vec![
                                some("8", 1),
                                some("9", 0),
                                some("9", 0),
                                some("9", 0),
                                some("9", 0),
                            ],
                            "10",
                            Some(Direction::Ltr),
                        ),
                        ("10", vec![some("9", 0)], "10", Some(Direction::Ltr)),
                    ];
                    for (key, starts, end, direction) in want {
                        let node = all.iter().find(|n| n.get_key() == key).expect("a key");
                        let got: Vec<_> = (0..starts.len())
                            .map(|o| get_start_of_code_in_line(node, o).map(point))
                            .collect::<Result<_, _>>()?;
                        assert_eq!(got, starts, "start of {key}");
                        assert_eq!(
                            get_end_of_code_in_line(node)?.get_key(),
                            end,
                            "end of {key}"
                        );
                        assert_eq!(
                            get_code_line_direction(node),
                            direction,
                            "direction of {key}"
                        );
                    }

                    let plain: Vec<_> = plainify_code_content("a\tb\r\nc\n\n")
                        .iter()
                        .map(|n| (n.get_type(), n.get_text_content()))
                        .collect();
                    let want: Vec<_> = [
                        ("code-highlight", "a"),
                        ("tab", "\t"),
                        ("code-highlight", "b"),
                        ("linebreak", "\n"),
                        ("code-highlight", "c"),
                        ("linebreak", "\n"),
                        ("linebreak", "\n"),
                    ]
                    .into_iter()
                    .map(|(t, s)| (t, s.to_owned()))
                    .collect();
                    assert_eq!(plain, want);

                    let spaces = &all[5];
                    let selection = create_range_selection();
                    selection.point_set(Which::Anchor, spaces.get_key(), 3, PointType::Text)?;
                    selection.point_set(Which::Focus, spaces.get_key(), 1, PointType::Text)?;
                    set_selection(Some(selection.clone()));
                    let offsets = || {
                        (
                            selection.point(Which::Anchor).unwrap().offset,
                            selection.point(Which::Focus).unwrap().offset,
                        )
                    };
                    assert!(outdent_leading_spaces(spaces, 2, &selection)?);
                    assert_eq!(
                        (spaces.get_text_content(), offsets()),
                        (" ".to_owned(), (1, 0))
                    );
                    assert!(!outdent_leading_spaces(spaces, 0, &selection)?);
                    assert!(!outdent_leading_spaces(&all[7], 4, &selection)?);
                    assert!(outdent_leading_spaces(spaces, 4, &selection)?);
                    assert_eq!(
                        (spaces.get_text_content(), offsets()),
                        (String::new(), (0, 0))
                    );
                    Ok(())
                },
                UpdateOptions {
                    discrete: true,
                    ..UpdateOptions::default()
                },
            )
            .unwrap();
    }
}
