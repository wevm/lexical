//! Ports of `packages/lexical-markdown/src/__tests__/unit/MarkdownEmptyParagraph.test.ts`.

use super::support::{all, export, import, markdown_test_editor};
use crate::constants::IS_BOLD;
use crate::upstream_tests::support::update;
use crate::{NodeRef, create_paragraph_node, create_text_node, get_root};

/// `exportBlocks($blocks)`.
fn export_blocks(blocks: impl FnOnce() -> Vec<NodeRef> + 'static) -> String {
    let editor = markdown_test_editor();
    update(&editor, move || {
        let root = get_root();
        root.clear()?;
        root.append(&blocks())
    });
    export(&editor, &all())
}

/// `importBlockCount(markdown)`.
fn import_block_count(markdown: &str) -> usize {
    let editor = markdown_test_editor();
    import(&editor, markdown, &all());
    editor.read(|| get_root().get_children_size()).unwrap()
}

/// `$paragraph(...texts)`.
fn paragraph(texts: &[&str]) -> NodeRef {
    let paragraph = create_paragraph_node();
    let children: Vec<NodeRef> = texts.iter().map(|t| create_text_node(t)).collect();
    paragraph.append(&children).unwrap();
    paragraph
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownEmptyParagraph.test.ts::Markdown export of empty paragraphs > writes an empty paragraph between paragraphs as their blank line
#[test]
fn writes_an_empty_paragraph_between_paragraphs_as_their_blank_line() {
    assert_eq!(
        export_blocks(|| vec![paragraph(&["a"]), paragraph(&[]), paragraph(&["b"])]),
        export_blocks(|| vec![paragraph(&["a"]), paragraph(&["b"])])
    );
}

// upstream: lexical-markdown/src/__tests__/unit/MarkdownEmptyParagraph.test.ts::Markdown export of empty paragraphs > keeps a paragraph of whitespace and formatted text apart
#[test]
fn keeps_a_paragraph_of_whitespace_and_formatted_text_apart() {
    let markdown = export_blocks(|| {
        let bold = create_text_node("x");
        bold.set_format(f64::from(IS_BOLD));
        let middle = create_paragraph_node();
        middle.append(&[create_text_node(" "), bold]).unwrap();
        vec![paragraph(&["a"]), middle, paragraph(&["b"])]
    });
    assert_eq!(import_block_count(&markdown), 3);
}
