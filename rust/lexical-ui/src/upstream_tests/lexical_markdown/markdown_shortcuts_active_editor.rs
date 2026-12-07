//! Ports of `packages/lexical-markdown/src/__tests__/unit/MarkdownShortcutsActiveEditor.test.ts`.

use super::support::{Using, build, markdown_test_extension};
use crate::markdown::{register_markdown_shortcuts, transformers};
use crate::nodes::text::TextData;
use crate::upstream_tests::support::update;
use crate::{
    COMPOSITION_END_TAG, Editor, LexicalExtension, LexicalNode, NodeBase, NodeClass, UpdateOptions,
    create, create_paragraph_node, create_text_node, define_extension, get_editor, get_root,
    get_selection,
};
use std::rc::Rc;

/// `EditorReadingTextNode`: a text node whose `getTextContent` reads the
/// editor, as one that reads an extension's config can
/// (https://github.com/meta/lexical/issues/9934).
#[derive(Clone, Debug, Default)]
struct EditorReadingTextNode {
    base: NodeBase,
    text: TextData,
}

impl LexicalNode for EditorReadingTextNode {
    fn get_type(&self) -> &'static str {
        "editor-reading-text"
    }
    fn super_types(&self) -> Vec<&'static str> {
        vec!["text"]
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
    fn get_text_content(&self) -> String {
        get_editor();
        self.text.text.clone()
    }
}

/// `createEditor(after)`: `ab` in an `EditorReadingTextNode`, then `after`
/// in a text node, with the caret at the end.
fn create_editor(after: &'static str) -> Using {
    let editor = build(vec![
        define_extension(LexicalExtension {
            dependencies: vec![markdown_test_extension()],
            nodes: vec![NodeClass::of::<EditorReadingTextNode>()],
            register: Some(Rc::new(|editor: &Editor, _, _| {
                register_markdown_shortcuts(editor, &transformers())
            })),
            ..LexicalExtension::<(), (), ()>::new("ShortcutsActiveEditorTest", ())
        })
        .into(),
    ]);
    update(&editor, move || {
        let custom = create::<EditorReadingTextNode>();
        custom.set_text_content("ab");
        let paragraph = create_paragraph_node();
        paragraph.append(std::slice::from_ref(&custom))?;
        let root = get_root();
        root.clear()?;
        root.append(std::slice::from_ref(&paragraph))?;
        if after.is_empty() {
            custom.select_end()?;
        } else {
            let text = create_text_node(after);
            paragraph.append(std::slice::from_ref(&text))?;
            text.select_end()?;
        }
        Ok(())
    });
    editor
}

/// `type(editor, text, tag)`.
fn type_text(editor: &Editor, text: &'static str, tag: Option<&str>) {
    editor
        .update(
            move || {
                let selection = get_selection().expect("a selection");
                assert!(selection.range().is_some());
                selection.insert_text(text)
            },
            UpdateOptions {
                discrete: true,
                tags: tag.map(str::to_owned).into_iter().collect(),
                ..UpdateOptions::default()
            },
        )
        .unwrap();
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownShortcutsActiveEditor.test.ts::registerMarkdownShortcuts reads nodes with the active editor > when measuring the text before the caret
#[test]
fn when_measuring_the_text_before_the_caret() {
    let editor = create_editor("cd");
    type_text(&editor, "e", None);
    assert_eq!(
        editor.read(|| get_root().get_text_content()).unwrap(),
        "abcde"
    );
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownShortcutsActiveEditor.test.ts::registerMarkdownShortcuts reads nodes with the active editor > when a composition ends
#[test]
fn when_a_composition_ends() {
    let editor = create_editor("");
    type_text(&editor, "*", Some(COMPOSITION_END_TAG));
    assert_eq!(
        editor.read(|| get_root().get_text_content()).unwrap(),
        "ab*"
    );
}
