//! Ports of `packages/lexical-history/src/__tests__/unit/HistoryActiveEditor.test.ts`.

use crate::extension::{
    LexicalEditorWithDispose, build_editor_from_extensions, get_extension_dependency_from_editor,
};
use crate::history::{HistoryConfigOverrides, HistoryNow, history_extension};
use crate::json::Object;
use crate::{
    COMPOSITION_END_TAG, COMPOSITION_START_TAG, Editor, LexicalExtension, LexicalNode, NodeBase,
    NodeClass, TextData, UpdateOptions, config_extension, create, create_paragraph_node,
    define_extension, get_editor, get_root,
};
use std::rc::Rc;

/// `EditorReadingTextNode`: exportJSON can depend on the editor, e.g. to
/// read an extension's config (https://github.com/meta/lexical/issues/9934).
#[derive(Clone, Debug, Default)]
struct EditorReadingTextNode {
    base: NodeBase,
    text: TextData,
}

impl LexicalNode for EditorReadingTextNode {
    fn get_type(&self) -> &'static str {
        "editor-reading-text"
    }
    fn base(&self) -> &NodeBase {
        &self.base
    }
    fn base_mut(&mut self) -> &mut NodeBase {
        &mut self.base
    }
    fn text(&self) -> Option<&TextData> {
        Some(&self.text)
    }
    fn text_mut(&mut self) -> Option<&mut TextData> {
        Some(&mut self.text)
    }
    fn export_json(&self, compact: bool) -> Object {
        get_editor();
        crate::schema::export_node_json_once(self, compact)
    }
}

fn update(editor: &Editor, f: fn() -> Result<(), crate::LexicalError>, tags: &[&str]) {
    editor
        .update(
            f,
            UpdateOptions {
                discrete: true,
                tags: tags.iter().map(|t| (*t).to_owned()).collect(),
                ..UpdateOptions::default()
            },
        )
        .unwrap();
}

/// `createEditor()`.
fn create_editor() -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![config_extension(
            &history_extension(),
            [HistoryConfigOverrides {
                delay: Some(1000.0),
                disabled: Some(false),
                now: Some(HistoryNow(Rc::new(|| 0.0))),
                ..Default::default()
            }],
        )],
        nodes: vec![NodeClass::of::<EditorReadingTextNode>()],
        ..LexicalExtension::<(), (), ()>::new("test", ())
    })
    .into()])
    .unwrap();
    update(
        &editor,
        || {
            let root = get_root();
            root.clear()?;
            let text = create::<EditorReadingTextNode>();
            text.set_text_content("ab");
            let paragraph = create_paragraph_node();
            paragraph.append(&[text])?;
            root.append(&[paragraph])
        },
        &[],
    );
    editor
}

/// `undoDepth(editor)`.
fn undo_depth(editor: &Editor) -> usize {
    get_extension_dependency_from_editor(editor, &history_extension())
        .unwrap()
        .output
        .unwrap()
        .history_state
        .peek()
        .0
        .borrow()
        .undo_stack
        .len()
}

/// `$markTextDirty()`.
fn mark_text_dirty() -> Result<(), crate::LexicalError> {
    get_root().get_all_text_nodes()[0].mark_dirty();
    Ok(())
}

fn text_content(editor: &Editor) -> String {
    editor.read(|| get_root().get_text_content()).unwrap()
}

// upstream: lexical-history/src/__tests__/unit/HistoryActiveEditor.test.ts::HistoryExtension serializes nodes with the active editor > when an unchanged TextNode is the only dirty leaf
#[test]
fn when_an_unchanged_text_node_is_the_only_dirty_leaf() {
    let editor = create_editor();
    let depth = undo_depth(&editor);
    update(&editor, mark_text_dirty, &[]);
    // Unchanged, so merged into the current entry rather than pushed.
    assert_eq!(undo_depth(&editor), depth);
    assert_eq!(text_content(&editor), "ab");
}

// upstream: lexical-history/src/__tests__/unit/HistoryActiveEditor.test.ts::HistoryExtension serializes nodes with the active editor > when a composition ends without changing its nodes
#[test]
fn when_a_composition_ends_without_changing_its_nodes() {
    let editor = create_editor();
    let depth = undo_depth(&editor);
    update(&editor, mark_text_dirty, &[COMPOSITION_START_TAG]);
    update(&editor, mark_text_dirty, &[COMPOSITION_END_TAG]);
    assert_eq!(undo_depth(&editor), depth);
    assert_eq!(text_content(&editor), "ab");
}
