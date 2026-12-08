//! Ports of `packages/lexical-markdown/src/__tests__/unit/MarkdownShortcutsReplacedNode.test.ts`.

use super::support::{Using, build, markdown_test_extension};
use crate::markdown::{register_markdown_shortcuts, transformers};
use crate::rich_text::is_heading_node;
use crate::upstream_tests::support::update;
use crate::{
    Editor, LexicalExtension, UpdateListenerPayload, create_paragraph_node, create_text_node,
    define_extension, get_root, get_selection,
};
use std::cell::Cell;
use std::rc::Rc;

/// `editorReadingAgainOnce()`: an editor whose update listener, when
/// `read_again_next` is set, sets the editor state to a copy parsed from
/// its JSON, as a collaboration binding reading the document again does.
fn editor_reading_again_once() -> (Using, Rc<Cell<bool>>) {
    let read_again_next = Rc::new(Cell::new(false));
    let flag = read_again_next.clone();
    let read_again = define_extension(LexicalExtension {
        register: Some(Rc::new(move |editor: &Editor, _, _| {
            let flag = flag.clone();
            let target = editor.clone();
            Ok(
                editor.register_update_listener(move |payload: &UpdateListenerPayload| {
                    if !flag.get() {
                        return;
                    }
                    flag.set(false);
                    let json = payload.editor_state.to_json(false).to_string();
                    let state = target.parse_editor_state(&json).unwrap();
                    target.set_editor_state(&state, None).unwrap();
                }),
            )
        })),
        ..LexicalExtension::<(), (), ()>::new("test/read-again", ())
    });
    let editor = build(vec![
        define_extension(LexicalExtension {
            // A dependency registers first, so its listener runs ahead of
            // the shortcut listener, which then reads a node the editor no
            // longer has.
            dependencies: vec![markdown_test_extension(), read_again.into()],
            register: Some(Rc::new(|editor: &Editor, _, _| {
                register_markdown_shortcuts(editor, &transformers())
            })),
            ..LexicalExtension::<(), (), ()>::new("test/markdown-shortcuts-read-again", ())
        })
        .into(),
    ]);
    (editor, read_again_next)
}

/// `startWith(editor, text)`.
fn start_with(editor: &Editor, text: &'static str) {
    update(editor, move || {
        let root = get_root();
        root.clear()?;
        let node = create_text_node(text);
        let paragraph = create_paragraph_node();
        paragraph.append(std::slice::from_ref(&node))?;
        root.append(&[paragraph])?;
        let end = text.len();
        node.select(Some(end), Some(end))?;
        Ok(())
    });
}

/// `type(editor, character)`.
fn type_text(editor: &Editor, character: &'static str) {
    update(editor, move || {
        if let Some(selection) = get_selection()
            && selection.range().is_some()
        {
            selection.insert_text(character)?;
        }
        Ok(())
    });
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownShortcutsReplacedNode.test.ts::registerMarkdownShortcuts > skips the shortcut, with no error, when the editor read the document again before its update ran
#[test]
fn skips_the_shortcut_when_the_editor_read_the_document_again() {
    let (editor, read_again_next) = editor_reading_again_once();
    start_with(&editor, "#");
    read_again_next.set(true);
    // An error would fail the update (or panic).
    type_text(&editor, " ");
    assert_eq!(
        editor
            .read(|| get_root()
                .get_children()
                .iter()
                .map(|n| (n.get_type().to_owned(), n.get_text_content()))
                .collect::<Vec<_>>())
            .unwrap(),
        vec![("paragraph".to_owned(), "# ".to_owned())]
    );
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownShortcutsReplacedNode.test.ts::registerMarkdownShortcuts > transforms on the next keystroke in the node the editor read again
#[test]
fn transforms_on_the_next_keystroke_in_the_node_the_editor_read_again() {
    let (editor, read_again_next) = editor_reading_again_once();
    start_with(&editor, "#");
    read_again_next.set(true);
    type_text(&editor, " ");
    // Back in the text node read again (the new editor state has no
    // selection): delete the space and type it again.
    update(&editor, || {
        if let Some(node) = get_root()
            .get_first_child()
            .filter(|p| p.is_element())
            .and_then(|p| p.get_first_child())
            .filter(|n| n.is_text())
        {
            node.select(Some(1), Some(2))?;
            if let Some(selection) = get_selection()
                && selection.range().is_some()
            {
                selection.remove_text()?;
            }
        }
        Ok(())
    });
    type_text(&editor, " ");
    assert!(
        editor
            .read(|| get_root()
                .get_first_child()
                .is_some_and(|n| is_heading_node(&n)))
            .unwrap()
    );
}
