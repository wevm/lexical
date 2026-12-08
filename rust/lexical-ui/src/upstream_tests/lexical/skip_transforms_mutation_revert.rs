//! Ports of `packages/lexical/src/__tests__/unit/SkipTransformsMutationRevert.test.ts`:
//! the updates other than the MutationObserver's revert that join a pending
//! state made with `skipTransforms` run transforms. The revert itself is
//! DOM-only (`rust/parity/skips.json`). Where JS awaits a microtask, the
//! next read commits the queued update.

use crate::commands::SELECTION_CHANGE_COMMAND;
use crate::upstream_tests::support::set_test_root_element;
use crate::{
    COMMAND_PRIORITY_EDITOR, CreateEditorArgs, Editor, LexicalError, NodeRef, UpdateOptions,
    create_editor, create_paragraph_node, create_text_node, get_root,
};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

fn discrete(skip_transforms: bool) -> UpdateOptions {
    UpdateOptions {
        discrete: true,
        skip_transforms,
        ..UpdateOptions::default()
    }
}

fn skipping() -> UpdateOptions {
    UpdateOptions {
        skip_transforms: true,
        ..UpdateOptions::default()
    }
}

/// `mount()`: a mounted editor with one paragraph, and the texts its
/// transform saw.
fn mount() -> (Editor, Rc<RefCell<Vec<String>>>) {
    let editor = create_editor(CreateEditorArgs::default());
    set_test_root_element(&editor);
    let seen = Rc::new(RefCell::new(Vec::new()));
    let s = seen.clone();
    // Kept for the editor's life, as upstream unregisters at cleanup.
    std::mem::forget(editor.register_node_transform("text", move |node| {
        s.borrow_mut().push(node.get_text_content());
        Ok(())
    }));
    editor
        .update(
            || {
                get_root().clear()?;
                let paragraph = create_paragraph_node();
                paragraph.append(&[create_text_node("start")])?;
                get_root().append(&[paragraph])
            },
            discrete(false),
        )
        .unwrap();
    seen.borrow_mut().clear();
    (editor, seen)
}

/// `$setText(text)`.
fn set_text(text: &'static str) -> impl FnOnce() -> Result<(), LexicalError> {
    move || {
        get_root()
            .get_first_descendant()
            .unwrap()
            .set_text_content(text);
        Ok(())
    }
}

fn root_text(editor: &Editor) -> String {
    editor.read(|| get_root().get_text_content()).unwrap()
}

// upstream: lexical/src/__tests__/unit/SkipTransformsMutationRevert.test.ts::other updates that join a pending state made with skipTransforms run transforms > an update queued after it in the same task
#[test]
fn an_update_queued_after_it_in_the_same_task() {
    let (editor, seen) = mount();
    editor.update(set_text("remote"), skipping()).unwrap();
    editor
        .update(
            || {
                let paragraph = create_paragraph_node();
                paragraph.append(&[create_text_node("mine")])?;
                get_root().append(&[paragraph])
            },
            UpdateOptions::default(),
        )
        .unwrap();
    assert_eq!(root_text(&editor), "remote\n\nmine");
    assert!(seen.borrow().iter().any(|t| t == "mine"));
}

// upstream: lexical/src/__tests__/unit/SkipTransformsMutationRevert.test.ts::other updates that join a pending state made with skipTransforms run transforms > registerNodeTransform's pass over the existing nodes
#[test]
fn register_node_transform_pass_over_the_existing_nodes() {
    let (editor, _seen) = mount();
    editor.update(set_text("remote"), skipping()).unwrap();
    let registered = Rc::new(RefCell::new(Vec::<String>::new()));
    let r = registered.clone();
    let _unregister = editor.register_node_transform("text", move |node| {
        r.borrow_mut().push(node.get_text_content());
        Ok(())
    });
    editor.read(|| ()).unwrap();
    assert!(registered.borrow().iter().any(|t| t == "remote"));
}

// upstream: lexical/src/__tests__/unit/SkipTransformsMutationRevert.test.ts::other updates that join a pending state made with skipTransforms run transforms > edits a SELECTION_CHANGE_COMMAND handler makes as it commits
#[test]
fn edits_a_selection_change_command_handler_makes_as_it_commits() {
    let (editor, seen) = mount();
    crate::upstream_tests::support::mount_in_jsdom(&editor);
    let handled = Rc::new(Cell::new(false));
    let h = handled.clone();
    let _unregister = editor.register_command(
        &SELECTION_CHANGE_COMMAND,
        move |_, _| {
            if !h.get() {
                h.set(true);
                let paragraph = create_paragraph_node();
                paragraph.append(&[create_text_node("handler")])?;
                get_root().append(&[paragraph])?;
            }
            Ok(false)
        },
        COMMAND_PRIORITY_EDITOR,
    );
    editor
        .update(
            || {
                set_text("remote")()?;
                let paragraph: NodeRef = get_root().get_first_child().unwrap();
                if paragraph.get_type() == "paragraph" {
                    paragraph.select_end()?;
                }
                Ok(())
            },
            discrete(true),
        )
        .unwrap();
    assert!(handled.get());
    assert!(root_text(&editor).contains("handler"));
    assert!(seen.borrow().iter().any(|t| t == "handler"));
}

// upstream: lexical/src/__tests__/unit/SkipTransformsMutationRevert.test.ts::the next update cycle runs transforms
#[test]
fn the_next_update_cycle_runs_transforms() {
    let (editor, seen) = mount();
    editor.update(set_text("remote"), discrete(true)).unwrap();
    editor.update(set_text("local"), discrete(false)).unwrap();
    assert_eq!(*seen.borrow(), ["local"]);
}
