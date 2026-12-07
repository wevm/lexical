//! Ports of
//! `packages/lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts`.

#![cfg(feature = "extension")]

use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::json::Value;
use crate::lexical_utils::is_shadow_root_node;
use crate::rich_text::{create_quote_node, is_quote_node, rich_text_extension};
use crate::updates::parse_serialized_node;
use crate::upstream_tests::support::update;
use crate::{
    LexicalExtension, NodeRef, Point, PointType, RangeSelection, Which, create_paragraph_node,
    create_range_selection, create_text_node, define_extension, get_root, get_selection,
    set_selection,
};

fn build_editor() -> LexicalEditorWithDispose {
    build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![rich_text_extension().into()],
        ..LexicalExtension::<(), (), ()>::new("quote-shadow-root-host", ())
    })
    .into()])
    .unwrap()
}

fn paragraph_of(text: &str) -> NodeRef {
    let paragraph = create_paragraph_node();
    paragraph.append(&[create_text_node(text)]).unwrap();
    paragraph
}

/// `QuoteNode.importJSON(json)`.
fn import_json(node: &NodeRef) -> NodeRef {
    parse_serialized_node(&Value::Object(node.export_json(false))).unwrap()
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > isShadowRoot() defaults to false and serializes nothing
#[test]
fn is_shadow_root_defaults_to_false_and_serializes_nothing() {
    let editor = build_editor();
    update(&editor, || {
        let quote_node = create_quote_node(false);
        assert!(!is_shadow_root_node(&quote_node));
        assert!(quote_node.export_json(false).get("shadowRoot").is_none());
        Ok(())
    });
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > opt-in with $createQuoteNode and setIsShadowRoot
#[test]
fn opt_in_with_create_quote_node_and_set_is_shadow_root() {
    let editor = build_editor();
    update(&editor, || {
        let quote_node = create_quote_node(true);
        assert!(is_shadow_root_node(&quote_node));
        assert_eq!(
            quote_node.export_json(false).get("shadowRoot"),
            Some(&Value::Bool(true))
        );
        quote_node.set_quote_is_shadow_root(false)?;
        assert!(!is_shadow_root_node(&quote_node));
        assert!(quote_node.export_json(false).get("shadowRoot").is_none());
        quote_node.set_quote_is_shadow_root(true)?;
        assert!(is_shadow_root_node(&quote_node));
        Ok(())
    });
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > shadow root round-trips through JSON
#[test]
fn shadow_root_round_trips_through_json() {
    let editor = build_editor();
    update(&editor, || {
        let imported = import_json(&create_quote_node(true));
        assert!(is_shadow_root_node(&imported));
        let imported_default = import_json(&create_quote_node(false));
        assert!(!is_shadow_root_node(&imported_default));
        Ok(())
    });
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > collapseAtStart() lifts blocks out of a shadow root quote
#[test]
fn collapse_at_start_lifts_blocks_out_of_a_shadow_root_quote() {
    let editor = build_editor();
    update(&editor, || {
        let root = get_root();
        let quote_node = create_quote_node(true);
        quote_node.append(&[paragraph_of("a"), paragraph_of("b")])?;
        root.clear()?;
        root.append(std::slice::from_ref(&quote_node))?;
        quote_node.collapse_at_start(&crate::create_node_selection())?;
        let children = root.get_children();
        assert_eq!(children.len(), 2);
        assert!(children.iter().all(|n| n.get_type() == "paragraph"));
        let texts: Vec<String> = children.iter().map(NodeRef::get_text_content).collect();
        assert_eq!(texts, ["a", "b"]);
        Ok(())
    });
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > getTopLevelElement() stops at a shadow root quote
#[test]
fn get_top_level_element_stops_at_a_shadow_root_quote() {
    let editor = build_editor();
    update(&editor, || {
        let root = get_root();
        let quote_node = create_quote_node(true);
        let paragraph = paragraph_of("a");
        quote_node.append(std::slice::from_ref(&paragraph))?;
        root.clear()?;
        root.append(std::slice::from_ref(&quote_node))?;
        assert!(paragraph.get_top_level_element_or_throw()? == paragraph);
        quote_node.set_quote_is_shadow_root(false)?;
        assert!(paragraph.get_top_level_element_or_throw()? == quote_node);
        Ok(())
    });
    editor.dispose();
}

/// The root's last child, which must be a quote.
fn last_quote() -> NodeRef {
    let quote = get_root().get_last_child().expect("a child");
    assert!(is_quote_node(&quote), "Expected a QuoteNode");
    quote
}

/// The selection, which must be a range selection.
fn range() -> RangeSelection {
    get_selection()
        .and_then(|s| s.range())
        .expect("Expected a RangeSelection")
}

/// `quote.setIsShadowRoot(true)` on the root's last child, in an update of
/// its own.
fn make_last_quote_a_shadow_root(editor: &LexicalEditorWithDispose) {
    update(editor, || last_quote().set_quote_is_shadow_root(true));
}

/// `[point.type, point.getNode().getTextContent(), point.offset]`.
fn text_point(point: &Point) -> (PointType, String, usize) {
    (
        point.point_type,
        point.get_node().unwrap().get_text_content(),
        point.offset,
    )
}

/// A pasted <blockquote>text</blockquote> is a quote of inline content; an
/// app that makes every quote a shadow root leaves the wrapping to the
/// transform, with the caret where the paste left it, after the quote's text.
fn the_caret_stays_in_text_the_transform_wraps(offset: usize) {
    let editor = build_editor();
    update(&editor, move || {
        let text = create_text_node("Quoted bare text");
        let quote = create_quote_node(false);
        quote.append(std::slice::from_ref(&text))?;
        let root = get_root();
        root.clear()?;
        root.append(&[paragraph_of("Intro line."), quote])?;
        text.select_text(Some(offset), Some(offset))?;
        Ok(())
    });
    make_last_quote_a_shadow_root(&editor);
    editor
        .read(|| {
            let paragraph = last_quote().get_first_child_or_throw().unwrap();
            assert_eq!(paragraph.get_type(), "paragraph");
            assert_eq!(paragraph.get_text_content(), "Quoted bare text");
            let selection = range();
            assert!(selection.is_collapsed());
            assert_eq!(
                text_point(&selection.anchor),
                (PointType::Text, "Quoted bare text".to_owned(), offset)
            );
        })
        .unwrap();
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > the caret stays at the end of text the transform wraps in a paragraph
#[test]
fn the_caret_stays_at_the_end_of_text_the_transform_wraps_in_a_paragraph() {
    the_caret_stays_in_text_the_transform_wraps(16);
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > the caret stays inside text the transform wraps in a paragraph
#[test]
fn the_caret_stays_inside_text_the_transform_wraps_in_a_paragraph() {
    the_caret_stays_in_text_the_transform_wraps(6);
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > a range from the first child of a run to a later child stays on the text
#[test]
fn a_range_from_the_first_child_of_a_run_to_a_later_child_stays_on_the_text() {
    let editor = build_editor();
    update(&editor, || {
        let first = create_text_node("aaa");
        let second = create_text_node("bbb");
        second.toggle_format("bold");
        let quote = create_quote_node(false);
        quote.append(&[first.clone(), second.clone()])?;
        let root = get_root();
        root.clear()?;
        root.append(&[quote])?;
        let selection = first.select_text(Some(1), Some(1))?;
        selection.point_set(Which::Focus, second.get_key(), 2, PointType::Text)
    });
    make_last_quote_a_shadow_root(&editor);
    editor
        .read(|| {
            let selection = range();
            assert_eq!(
                text_point(&selection.anchor),
                (PointType::Text, "aaa".to_owned(), 1)
            );
            assert_eq!(
                text_point(&selection.focus),
                (PointType::Text, "bbb".to_owned(), 2)
            );
        })
        .unwrap();
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > the caret stays in the first child of a run that follows a block
#[test]
fn the_caret_stays_in_the_first_child_of_a_run_that_follows_a_block() {
    let editor = build_editor();
    update(&editor, || {
        let text = create_text_node("ddd");
        let quote = create_quote_node(false);
        quote.set_quote_is_shadow_root(true)?;
        quote.append(&[paragraph_of("ppp"), text.clone()])?;
        let root = get_root();
        root.clear()?;
        root.append(&[quote])?;
        text.select_text(Some(2), Some(2))?;
        Ok(())
    });
    editor
        .read(|| {
            let children: Vec<(&str, String)> = last_quote()
                .get_children()
                .iter()
                .map(|child| (child.get_type(), child.get_text_content()))
                .collect();
            assert_eq!(
                children,
                [
                    ("paragraph", "ppp".to_owned()),
                    ("paragraph", "ddd".to_owned())
                ]
            );
            assert_eq!(
                text_point(&range().anchor),
                (PointType::Text, "ddd".to_owned(), 2)
            );
        })
        .unwrap();
    editor.dispose();
}

/// An element point on the quote counts its children, which the transform
/// regroups: it stays in the same gap, now inside the new paragraph.
fn an_element_point_on_the_quote_stays_in_place(offset: usize) {
    let editor = build_editor();
    update(&editor, move || {
        let second = create_text_node("bbb");
        second.toggle_format("bold");
        let third = create_text_node("ccc");
        third.toggle_format("italic");
        let quote = create_quote_node(false);
        quote.append(&[create_text_node("aaa"), second, third])?;
        let root = get_root();
        root.clear()?;
        root.append(std::slice::from_ref(&quote))?;
        let selection = create_range_selection();
        selection.point_set(Which::Anchor, quote.get_key(), offset, PointType::Element)?;
        selection.point_set(Which::Focus, quote.get_key(), offset, PointType::Element)?;
        set_selection(Some(selection));
        Ok(())
    });
    make_last_quote_a_shadow_root(&editor);
    editor
        .read(|| {
            let paragraph = last_quote().get_first_child_or_throw().unwrap();
            assert_eq!(paragraph.get_type(), "paragraph");
            let selection = range();
            for point in [&selection.anchor, &selection.focus] {
                assert_eq!(
                    (point.point_type, point.key.as_str(), point.offset),
                    (PointType::Element, paragraph.get_key(), offset)
                );
            }
        })
        .unwrap();
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > an element point on the quote between two children of the run stays in place
#[test]
fn an_element_point_on_the_quote_between_two_children_of_the_run_stays_in_place() {
    an_element_point_on_the_quote_stays_in_place(1);
}

// upstream: lexical-rich-text/src/__tests__/unit/QuoteNodeShadowRoot.test.ts::QuoteNode shadow root opt-in > an element point on the quote after the last child of the run stays in place
#[test]
fn an_element_point_on_the_quote_after_the_last_child_of_the_run_stays_in_place() {
    an_element_point_on_the_quote_stays_in_place(3);
}
