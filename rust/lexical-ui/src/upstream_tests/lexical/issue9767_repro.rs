//! Ports of `packages/lexical/src/__tests__/unit/Issue9767Repro.test.ts`: a
//! programmatic shrink of a text node (`spliceText` without
//! `moveSelection`, `setTextContent`) must not commit a range selection
//! point past the end of the node (`$clampTextPoints`).

#![cfg(all(feature = "extension", feature = "rich-text"))]

use super::super::support::range_selection;
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::{
    LexicalError, LexicalExtension, NodeRef, PointType, UpdateOptions, Which,
    create_paragraph_node, create_text_node, define_extension, get_root,
};
use std::cell::RefCell;
use std::rc::Rc;

fn update(
    editor: &LexicalEditorWithDispose,
    f: impl FnOnce() -> Result<(), LexicalError> + 'static,
) {
    editor
        .update(
            f,
            UpdateOptions {
                discrete: true,
                ..UpdateOptions::default()
            },
        )
        .unwrap();
}

/// `setup()`: a bold "ab" and "cde", the anchor in "ab" at 1 and the focus
/// at the end of "cde".
fn setup() -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![crate::rich_text::rich_text_extension().into()],
        ..LexicalExtension::<(), (), ()>::new("[selection-past-end]", ())
    })
    .into()])
    .unwrap();
    update(&editor, || {
        let a = create_text_node("ab");
        a.toggle_format("bold");
        let t = create_text_node("cde");
        let root = get_root();
        root.clear()?;
        let paragraph = create_paragraph_node();
        paragraph.append(&[a.clone(), t.clone()])?;
        root.append(&[paragraph])?;
        let s = t.select(Some(3), Some(3))?;
        s.point_set(Which::Anchor, a.get_key(), 1, PointType::Text)?;
        Ok(())
    });
    editor
}

/// `$first()`.
fn first() -> NodeRef {
    get_root().get_first_descendant().filter(NodeRef::is_text).expect("no text")
}

/// `$text()`.
fn text() -> NodeRef {
    get_root().get_last_descendant().filter(NodeRef::is_text).expect("no text")
}

#[derive(Clone, Copy)]
enum Shrink {
    SetTextContent,
    SpliceText,
    SpliceTextMoveSelection,
}

fn shrink(kind: Shrink) -> Result<(), LexicalError> {
    match kind {
        Shrink::SetTextContent => text().set_text_content("a"),
        Shrink::SpliceText => {
            text().splice_text(1, 2, "", false)?;
        }
        Shrink::SpliceTextMoveSelection => {
            text().splice_text(1, 2, "", true)?;
        }
    }
    Ok(())
}

/// `the committed selection stays inside the node`.
fn stays_inside(kind: Shrink) {
    let editor = setup();
    update(&editor, move || shrink(kind));
    editor
        .get_editor_state()
        .read(|| {
            let s = range_selection().range().unwrap();
            let first_key = first().get_key().to_owned();
            let t = text();
            if matches!(kind, Shrink::SpliceTextMoveSelection) {
                assert_eq!(s.anchor.key, t.get_key());
            } else {
                assert_eq!(s.anchor.key, first_key);
            }
            assert_eq!(s.anchor.offset, 1);
            assert_eq!(s.focus.key, t.get_key());
            assert_eq!(s.focus.offset, t.get_text_content_size());
        });
}

/// `a later splitText on the node does not throw`.
fn split_does_not_throw(editor: &LexicalEditorWithDispose) {
    let error = Rc::new(RefCell::new(None));
    let e = error.clone();
    update(editor, move || {
        if let Err(err) = first().split_text(&[1]) {
            *e.borrow_mut() = Some(err);
        }
        Ok(())
    });
    assert!(error.borrow().is_none(), "{:?}", error.borrow());
}

fn later_split(kind: Shrink) {
    let editor = setup();
    update(&editor, move || shrink(kind));
    split_does_not_throw(&editor);
}

// upstream: lexical/src/__tests__/unit/Issue9767Repro.test.ts::setTextContent > the committed selection stays inside the node
#[test]
fn set_text_content_stays_inside() {
    stays_inside(Shrink::SetTextContent);
}

// upstream: lexical/src/__tests__/unit/Issue9767Repro.test.ts::setTextContent > a later splitText on the node does not throw
#[test]
fn set_text_content_later_split() {
    later_split(Shrink::SetTextContent);
}

// upstream: lexical/src/__tests__/unit/Issue9767Repro.test.ts::spliceText > the committed selection stays inside the node
#[test]
fn splice_text_stays_inside() {
    stays_inside(Shrink::SpliceText);
}

// upstream: lexical/src/__tests__/unit/Issue9767Repro.test.ts::spliceText > a later splitText on the node does not throw
#[test]
fn splice_text_later_split() {
    later_split(Shrink::SpliceText);
}

// upstream: lexical/src/__tests__/unit/Issue9767Repro.test.ts::spliceText, moveSelection (control) > the committed selection stays inside the node
#[test]
fn splice_text_move_selection_stays_inside() {
    stays_inside(Shrink::SpliceTextMoveSelection);
}

// upstream: lexical/src/__tests__/unit/Issue9767Repro.test.ts::spliceText, moveSelection (control) > a later splitText on the node does not throw
#[test]
fn splice_text_move_selection_later_split() {
    later_split(Shrink::SpliceTextMoveSelection);
}

// upstream: lexical/src/__tests__/unit/Issue9767Repro.test.ts::control: an in-bounds selection and the same splitText
#[test]
fn control_in_bounds_selection() {
    let editor = setup();
    update(&editor, || {
        let s = text().select(Some(1), Some(1))?;
        s.point_set(Which::Anchor, first().get_key(), 1, PointType::Text)?;
        Ok(())
    });
    update(&editor, || {
        text().splice_text(1, 2, "", false)?;
        Ok(())
    });
    split_does_not_throw(&editor);
}
