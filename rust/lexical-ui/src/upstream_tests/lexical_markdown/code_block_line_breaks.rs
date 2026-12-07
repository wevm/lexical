//! Ports of `packages/lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts`.

use super::support::{all, export, import, markdown_test_editor};
use crate::code::is_code_node;
use crate::get_root;

/// `importCode(markdown)`: the first block, a code block: each child's type
/// and text, and its text.
fn import_code(markdown: &str) -> (Vec<(String, String)>, String) {
    let editor = markdown_test_editor();
    import(&editor, markdown, &all());
    editor
        .read(|| {
            let code = get_root().get_first_child_or_throw().unwrap();
            assert!(is_code_node(&code), "Expected a code block");
            (
                code.get_children()
                    .iter()
                    .map(|c| (c.get_type().to_owned(), c.get_text_content()))
                    .collect(),
                code.get_text_content(),
            )
        })
        .unwrap()
}

/// `roundTrip(markdown)`.
fn round_trip(markdown: &str) -> String {
    let editor = markdown_test_editor();
    import(&editor, markdown, &all());
    export(&editor, &all())
}

fn children(list: &[(&str, &str)]) -> Vec<(String, String)> {
    list.iter()
        .map(|(t, c)| ((*t).to_owned(), (*c).to_owned()))
        .collect()
}

// upstream: lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > imports a line feed as a LineBreakNode, not as text
#[test]
fn imports_a_line_feed_as_a_line_break_node() {
    assert_eq!(
        import_code("```js\nconst a = 1;\n\nconst b = 2;\n```"),
        (
            children(&[
                ("text", "const a = 1;"),
                ("linebreak", "\n"),
                ("linebreak", "\n"),
                ("text", "const b = 2;"),
            ]),
            "const a = 1;\n\nconst b = 2;".to_owned()
        )
    );
}

// upstream: lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > imports a tab as a TabNode
#[test]
fn imports_a_tab_as_a_tab_node() {
    assert_eq!(
        import_code("```\nif (a) {\n\treturn;\n}\n```"),
        (
            children(&[
                ("text", "if (a) {"),
                ("linebreak", "\n"),
                ("tab", "\t"),
                ("text", "return;"),
                ("linebreak", "\n"),
                ("text", "}"),
            ]),
            "if (a) {\n\treturn;\n}".to_owned()
        )
    );
}

// upstream: lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > imports an unclosed fence the same way
#[test]
fn imports_an_unclosed_fence_the_same_way() {
    assert_eq!(
        import_code("```js\na\nb").0,
        children(&[("text", "a"), ("linebreak", "\n"), ("text", "b")])
    );
}

// upstream: lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > keeps a single line as one TextNode
#[test]
fn keeps_a_single_line_as_one_text_node() {
    assert_eq!(
        import_code("```js\ncode\n```").0,
        children(&[("text", "code")])
    );
}

// upstream: lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > gives an empty block no children
#[test]
fn gives_an_empty_block_no_children() {
    assert_eq!(import_code("```js\n```"), (vec![], String::new()));
}

// upstream: lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > exports the same Markdown as before
#[test]
fn exports_the_same_markdown_as_before() {
    for markdown in [
        "```js\nconst a = 1;\n\nconst b = 2;\n```",
        "```\nif (a) {\n\treturn;\n}\n```",
        "```js\n\ncode\n```",
    ] {
        assert_eq!(round_trip(markdown), markdown);
    }
}

// upstream: lexical-markdown/src/__tests__/unit/CodeBlockLineBreaks.test.ts::code block line breaks on import > imports a CRLF line ending as a LineBreakNode, dropping its "\r"; the last line keeps its own, as before
#[test]
fn imports_a_crlf_line_ending_as_a_line_break_node() {
    // The markdown is split on a line feed only: each line but the block's
    // last joins the next with its carriage return, as one CRLF.
    assert_eq!(
        import_code("```js\r\na\r\nb\r\n```").0,
        children(&[("text", "a"), ("linebreak", "\n"), ("text", "b\r")])
    );
}
