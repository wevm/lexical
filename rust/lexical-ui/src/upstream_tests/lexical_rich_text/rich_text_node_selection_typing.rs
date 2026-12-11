//! Ports of
//! `packages/lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts`.
//! JS mocks `IS_APPLE` for the module; Rust runs the test under
//! [`with_is_apple`](crate::with_is_apple). JS dispatches each command in a
//! discrete update; here `dispatch_command` runs its listeners in an update
//! of their own, which a read flushes.

#![cfg(feature = "extension")]

use super::support::{build_with_decorators, select_nodes};
use crate::extension::LexicalEditorWithDispose;
use crate::rich_text::{HeadingTagType, create_heading_node, is_heading_node};
use crate::upstream_tests::support::{create_test_decorator_node_inline, update};
use crate::{
    BEFORE_INPUT_COMMAND, COMMAND_PRIORITY_LOW, InputEvent, KEY_DOWN_COMMAND, KEY_SPACE_COMMAND,
    KeyboardEvent, NodeRef, create_paragraph_node, create_text_node, get_root, get_selection,
    with_is_apple,
};
use std::cell::Cell;
use std::rc::Rc;

/// `createEditor(followedBy, $block)`: a paragraph of `before`, then a
/// node-selected block decorator, then, unless `followed_by` is `None`, a
/// block of `$block` holding `followed_by` (nothing when it is empty).
fn create_editor_with(
    followed_by: Option<&'static str>,
    block: fn() -> NodeRef,
) -> LexicalEditorWithDispose {
    build_with_decorators(move || {
        let decorator = create_test_decorator_node_inline(false);
        let paragraph = create_paragraph_node();
        paragraph.append(&[create_text_node("before")])?;
        get_root().append(&[paragraph, decorator.clone()])?;
        if let Some(followed_by) = followed_by {
            let block = block();
            if !followed_by.is_empty() {
                block.append(&[create_text_node(followed_by)])?;
            }
            get_root().append(&[block])?;
        }
        select_nodes(&[decorator]);
        Ok(())
    })
}

fn create_editor(followed_by: Option<&'static str>) -> LexicalEditorWithDispose {
    create_editor_with(followed_by, create_paragraph_node)
}

fn create_h1() -> NodeRef {
    create_heading_node(HeadingTagType::H1)
}

/// `new KeyboardEvent('keydown', {cancelable: true, ...init})`.
fn key_down(editor: &LexicalEditorWithDispose, event: KeyboardEvent) -> Rc<KeyboardEvent> {
    let event = Rc::new(event);
    editor
        .dispatch_command(&KEY_DOWN_COMMAND, event.clone())
        .unwrap();
    event
}

/// `type(editor, data)`: a cancelable `beforeinput` of `insertText`.
fn type_(editor: &LexicalEditorWithDispose, data: &str) {
    let event = Rc::new(InputEvent {
        data: Some(data.to_owned()),
        ..InputEvent::new("insertText")
    });
    editor
        .dispatch_command(&BEFORE_INPUT_COMMAND, event)
        .unwrap();
}

/// `texts(editor)`: each block's text, a heading's behind its tag.
fn texts(editor: &LexicalEditorWithDispose) -> Vec<String> {
    editor
        .read(|| {
            get_root()
                .get_children()
                .iter()
                .map(|node| {
                    if node.get_type() == "paragraph" {
                        node.get_text_content()
                    } else if is_heading_node(node) {
                        format!(
                            "<{}>{}",
                            node.get_heading_tag().unwrap().as_str(),
                            node.get_text_content()
                        )
                    } else {
                        "<decorator>".to_owned()
                    }
                })
                .collect()
        })
        .unwrap()
}

fn inserts_an_option_typed_key_on_apple_platforms(key: &str) {
    with_is_apple(true, || {
        let editor = create_editor(Some("after"));
        let event = KeyboardEvent {
            alt_key: true,
            key: key.to_owned(),
            shift_key: key == "Å",
            ..KeyboardEvent::default()
        };
        assert!(!event.get_modifier_state("AltGraph"));
        let event = key_down(&editor, event);

        assert_eq!(texts(&editor), ["before", "<decorator>", key, "after"]);
        assert!(event.default_prevented());
        editor.dispose();
    });
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts an Option-typed å on Apple platforms
#[test]
fn inserts_an_option_typed_a_ring_on_apple_platforms() {
    inserts_an_option_typed_key_on_apple_platforms("å");
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts an Option-typed © on Apple platforms
#[test]
fn inserts_an_option_typed_copyright_on_apple_platforms() {
    inserts_an_option_typed_key_on_apple_platforms("©");
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts an Option-typed ą on Apple platforms
#[test]
fn inserts_an_option_typed_a_ogonek_on_apple_platforms() {
    inserts_an_option_typed_key_on_apple_platforms("ą");
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts an Option-typed Å on Apple platforms
#[test]
fn inserts_an_option_typed_capital_a_ring_on_apple_platforms() {
    inserts_an_option_typed_key_on_apple_platforms("Å");
}

fn leaves_option_with_a_modifier_to_its_apple_shortcut(ctrl_key: bool, meta_key: bool) {
    with_is_apple(true, || {
        let editor = create_editor(Some("after"));
        let event = key_down(
            &editor,
            KeyboardEvent {
                alt_key: true,
                ctrl_key,
                meta_key,
                key: "å".to_owned(),
                ..KeyboardEvent::default()
            },
        );

        assert_eq!(texts(&editor), ["before", "<decorator>", "after"]);
        assert!(!event.default_prevented());
        editor.dispose();
    });
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves Option with ctrlKey to its Apple shortcut
#[test]
fn leaves_option_with_ctrl_key_to_its_apple_shortcut() {
    leaves_option_with_a_modifier_to_its_apple_shortcut(true, false);
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves Option with metaKey to its Apple shortcut
#[test]
fn leaves_option_with_meta_key_to_its_apple_shortcut() {
    leaves_option_with_a_modifier_to_its_apple_shortcut(false, true);
}

fn inserts_alt_graph_text(ctrl_key: bool) {
    with_is_apple(false, || {
        let editor = create_editor(Some("after"));
        let event = KeyboardEvent {
            alt_key: true,
            ctrl_key,
            key: "@".to_owned(),
            modifier_alt_graph: true,
            ..KeyboardEvent::default()
        };
        assert!(event.get_modifier_state("AltGraph"));
        let event = key_down(&editor, event);

        assert_eq!(texts(&editor), ["before", "<decorator>", "@", "after"]);
        assert!(event.default_prevented());
        editor.dispose();
    });
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts AltGraph text with ctrlKey=false
#[test]
fn inserts_alt_graph_text_without_ctrl_key() {
    inserts_alt_graph_text(false);
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > inserts AltGraph text with ctrlKey=true
#[test]
fn inserts_alt_graph_text_with_ctrl_key() {
    inserts_alt_graph_text(true);
}

fn leaves_a_printable_key_with_a_modifier_to_its_shortcut(event: KeyboardEvent) {
    with_is_apple(false, || {
        let editor = create_editor(Some("after"));
        let event = key_down(
            &editor,
            KeyboardEvent {
                key: "q".to_owned(),
                ..event
            },
        );

        assert_eq!(texts(&editor), ["before", "<decorator>", "after"]);
        assert!(!event.default_prevented());
        editor.dispose();
    });
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves a printable key with altKey to its modifier shortcut
#[test]
fn leaves_a_printable_key_with_alt_key_to_its_modifier_shortcut() {
    leaves_a_printable_key_with_a_modifier_to_its_shortcut(KeyboardEvent {
        alt_key: true,
        ..KeyboardEvent::default()
    });
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves a printable key with ctrlKey to its modifier shortcut
#[test]
fn leaves_a_printable_key_with_ctrl_key_to_its_modifier_shortcut() {
    leaves_a_printable_key_with_a_modifier_to_its_shortcut(KeyboardEvent {
        ctrl_key: true,
        ..KeyboardEvent::default()
    });
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves a printable key with metaKey to its modifier shortcut
#[test]
fn leaves_a_printable_key_with_meta_key_to_its_modifier_shortcut() {
    leaves_a_printable_key_with_a_modifier_to_its_shortcut(KeyboardEvent {
        meta_key: true,
        ..KeyboardEvent::default()
    });
}

fn dispatches_space_before_default_insertion(handled: bool) {
    with_is_apple(false, || {
        let editor = create_editor(Some("after"));
        let calls = Rc::new(Cell::new(0));
        let counted = calls.clone();
        let _unregister = editor.register_command(
            &KEY_SPACE_COMMAND,
            move |event, _| {
                counted.set(counted.get() + 1);
                if handled {
                    event.prevent_default();
                }
                Ok(handled)
            },
            COMMAND_PRIORITY_LOW,
        );
        let event = key_down(
            &editor,
            KeyboardEvent {
                key: " ".to_owned(),
                ..KeyboardEvent::default()
            },
        );

        assert_eq!(calls.get(), 1);
        if handled {
            assert_eq!(texts(&editor), ["before", "<decorator>", "after"]);
        } else {
            assert_eq!(texts(&editor), ["before", "<decorator>", " ", "after"]);
        }
        assert!(event.default_prevented());
        editor.dispose();
    });
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > dispatches Space before default insertion handled=true
#[test]
fn dispatches_space_before_default_insertion_handled() {
    dispatches_space_before_default_insertion(true);
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > dispatches Space before default insertion handled=false
#[test]
fn dispatches_space_before_default_insertion_not_handled() {
    dispatches_space_before_default_insertion(false);
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into a new paragraph after it, before the block that follows
#[test]
fn types_into_a_new_paragraph_after_it_before_the_block_that_follows() {
    let editor = create_editor(Some("after"));

    type_(&editor, "q");

    assert_eq!(texts(&editor), ["before", "<decorator>", "q", "after"]);
    editor
        .read(|| {
            let selection = get_selection()
                .and_then(|s| s.range())
                .expect("a range selection");
            assert!(selection.is_collapsed());
            assert!(
                selection
                    .anchor
                    .get_node()
                    .unwrap()
                    .get_top_level_element_or_throw()
                    .unwrap()
                    == get_root().get_child_at_index(2).unwrap()
            );
            assert_eq!(selection.anchor.offset, 1);
        })
        .unwrap();
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into the empty paragraph already after it
#[test]
fn types_into_the_empty_paragraph_already_after_it() {
    let editor = create_editor(Some(""));

    type_(&editor, "q");

    assert_eq!(texts(&editor), ["before", "<decorator>", "q"]);
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into the empty heading already after it
#[test]
fn types_into_the_empty_heading_already_after_it() {
    let editor = create_editor_with(Some(""), create_h1);

    type_(&editor, "q");

    assert_eq!(texts(&editor), ["before", "<decorator>", "<h1>q"]);
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into a new paragraph before a heading with text after it
#[test]
fn types_into_a_new_paragraph_before_a_heading_with_text_after_it() {
    let editor = create_editor_with(Some("Title"), create_h1);

    type_(&editor, "q");

    assert_eq!(texts(&editor), ["before", "<decorator>", "q", "<h1>Title"]);
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > types into a new paragraph when nothing follows
#[test]
fn types_into_a_new_paragraph_when_nothing_follows() {
    let editor = create_editor(None);

    type_(&editor, "q");

    assert_eq!(texts(&editor), ["before", "<decorator>", "q"]);
    editor
        .read(|| {
            let selection = get_selection()
                .and_then(|s| s.range())
                .expect("a range selection");
            assert!(
                selection
                    .anchor
                    .get_node()
                    .unwrap()
                    .get_top_level_element_or_throw()
                    .unwrap()
                    == get_root().get_last_child_or_throw().unwrap()
            );
        })
        .unwrap();
    editor.dispose();
}

// upstream: lexical-rich-text/src/__tests__/unit/RichTextNodeSelectionTyping.test.ts::typing while a block decorator is node-selected > leaves a range selection where it was
#[test]
fn leaves_a_range_selection_where_it_was() {
    let editor = create_editor(Some("after"));
    update(&editor, || {
        get_root().get_first_child_or_throw()?.select_end()?;
        Ok(())
    });

    type_(&editor, "q");

    // JS's default handler leaves typing at a range selection that matches
    // the DOM to the browser, which jsdom doesn't edit, so the text stays
    // `before` there; a browser ends at `beforeq`. Input is controlled here,
    // so the core's handler inserts it at the caret, where the rich text
    // handler left it (PARITY.md, `$handleBeforeInput` in controlled mode).
    assert_eq!(texts(&editor), ["beforeq", "<decorator>", "after"]);
    editor
        .read(|| {
            let selection = get_selection()
                .and_then(|s| s.range())
                .expect("a range selection");
            assert!(
                selection
                    .anchor
                    .get_node()
                    .unwrap()
                    .get_top_level_element_or_throw()
                    .unwrap()
                    == get_root().get_first_child_or_throw().unwrap()
            );
        })
        .unwrap();
    editor.dispose();
}
