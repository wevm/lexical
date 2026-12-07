//! Ports of `packages/lexical-code-core/src/__tests__/unit/CodeExtension.test.ts`.

#![cfg(feature = "rich-text")]

use super::super::support::update;
use crate::code::{code_extension, create_code_highlight_node, create_code_node, is_code_node};
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::lexical_selection::Which;
use crate::nodes::line_break::create_line_break_node;
use crate::nodes::tab::create_tab_node;
use crate::nodes::text::create_text_node;
use crate::{
    InitialEditorStateType, KEY_ENTER_COMMAND, KeyboardEvent, LexicalError, LexicalExtension,
    NodeRef, define_extension, get_root, get_selection,
};
use std::rc::Rc;

/// `buildEditorFromExtensions(defineExtension({$initialEditorState,
/// dependencies: [CodeExtension, RichTextExtension], name}))`, the code
/// block holding `children()`.
fn build(name: &str, children: fn() -> Vec<NodeRef>) -> LexicalEditorWithDispose {
    build_editor_from_extensions([define_extension(LexicalExtension {
        initial_editor_state: Some(InitialEditorStateType::Update(Rc::new(move |_| {
            let code_node = create_code_node(Some("javascript"), None);
            code_node.append(&children())?;
            get_root().append(&[code_node])?;
            Ok(())
        }))),
        dependencies: vec![
            code_extension().into(),
            crate::rich_text::rich_text_extension().into(),
        ],
        ..LexicalExtension::<(), (), ()>::new(name, ())
    })
    .into()])
    .unwrap()
}

/// `$assertNodeType($getRoot().getFirstChild(), $isCodeNode)`.
fn first_code_node() -> NodeRef {
    let node = get_root().get_first_child().unwrap();
    assert!(is_code_node(&node));
    node
}

/// `editor.dispatchCommand(KEY_ENTER_COMMAND, new KeyboardEvent('keydown',
/// {key: 'Enter'}))`.
fn press_enter(editor: &crate::Editor) {
    editor
        .dispatch_command(
            &KEY_ENTER_COMMAND,
            Some(Rc::new(KeyboardEvent {
                key: "Enter".to_owned(),
                ..KeyboardEvent::default()
            })),
        )
        .unwrap();
}

fn root_children_size_and_first_is_code(editor: &crate::Editor, size: usize) {
    update(editor, move || {
        let root = get_root();
        assert_eq!(root.get_children_size(), size);
        assert!(is_code_node(&root.get_first_child_or_throw()?));
        Ok::<(), LexicalError>(())
    });
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should not escape code block when content has consecutive blank lines (paste scenario)
#[test]
fn should_not_escape_code_block_when_content_has_consecutive_blank_lines() {
    let editor = build("[root]", || {
        vec![
            create_code_highlight_node("line1", None),
            create_line_break_node(),
            create_line_break_node(),
            create_line_break_node(),
            create_code_highlight_node("line2", None),
        ]
    });
    root_children_size_and_first_is_code(&editor, 1);
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should escape code block on Enter when cursor is after two trailing blank lines
#[test]
fn should_escape_code_block_on_enter_after_two_trailing_blank_lines() {
    let editor = build("[root-escape]", || {
        vec![
            create_code_highlight_node("hello", None),
            create_line_break_node(),
            create_line_break_node(),
        ]
    });
    update(&editor, || {
        let code_node = first_code_node();
        let size = code_node.get_children_size();
        code_node.select(Some(size), Some(size))?;
        Ok(())
    });
    press_enter(&editor);
    update(&editor, || {
        let root = get_root();
        assert_eq!(root.get_children_size(), 2);
        assert!(is_code_node(&root.get_first_child_or_throw()?));
        let second_child = root.get_last_child_or_throw()?;
        assert!(second_child.is_element());
        assert_eq!(second_child.get_type(), "paragraph");
        Ok(())
    });
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should not escape code block on Enter with only one trailing blank line
#[test]
fn should_not_escape_code_block_on_enter_with_one_trailing_blank_line() {
    let editor = build("[root-one-blank]", || {
        vec![
            create_code_highlight_node("hello", None),
            create_line_break_node(),
        ]
    });
    update(&editor, || {
        let code_node = first_code_node();
        let size = code_node.get_children_size();
        code_node.select(Some(size), Some(size))?;
        Ok(())
    });
    press_enter(&editor);
    root_children_size_and_first_is_code(&editor, 1);
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should strip format from TabNode inside CodeNode
#[test]
fn should_strip_format_from_tab_node_inside_code_node() {
    let editor = build("[tab-format]", || {
        vec![create_code_highlight_node("x", None), create_tab_node()]
    });
    update(&editor, || {
        let tab = first_code_node().get_last_child().unwrap();
        assert_eq!(tab.get_type(), "tab");
        tab.set_format(1.0);
        Ok(())
    });
    editor
        .read(|| {
            let tab = first_code_node().get_last_child().unwrap();
            assert_eq!(tab.get_type(), "tab");
            assert_eq!(tab.text_data().get_format(), 0.0);
        })
        .unwrap();
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > should not escape code block on Enter when cursor is not at the end
#[test]
fn should_not_escape_code_block_on_enter_when_cursor_is_not_at_the_end() {
    let editor = build("[root-middle]", || {
        vec![
            create_code_highlight_node("hello", None),
            create_line_break_node(),
            create_line_break_node(),
            create_code_highlight_node("world", None),
        ]
    });
    update(&editor, || {
        first_code_node().select(Some(1), Some(1))?;
        Ok(())
    });
    press_enter(&editor);
    root_children_size_and_first_is_code(&editor, 1);
}

// Without a highlighter a code block holds plain TextNodes, and the
// indentation they start with is kept on Enter as a CodeHighlightNode's is.
fn enter_keeps_the_indentation(
    line: fn() -> Vec<NodeRef>,
    text: &'static str,
    indent: &'static str,
    indent_type: &'static str,
) {
    let editor = build("[root-indent]", line);
    update(&editor, || {
        get_root().select_end()?;
        Ok(())
    });
    press_enter(&editor);
    editor
        .read(|| {
            let code_node = first_code_node();
            assert_eq!(code_node.get_text_content(), format!("{text}\n{indent}"));
            let last = code_node.get_last_child_or_throw().unwrap();
            assert_eq!(last.get_type(), indent_type);
            let selection = get_selection().expect("a selection");
            assert!(selection.is_range(), "Expected a RangeSelection");
            let anchor = selection.point(Which::Anchor).unwrap();
            assert_eq!(anchor, selection.point(Which::Focus).unwrap());
            assert_eq!(anchor.key, last.get_key());
            assert_eq!(anchor.offset, last.get_text_content_size());
        })
        .unwrap();
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter keeps the indentation of a line of a CodeHighlightNode
#[test]
fn enter_keeps_the_indentation_of_a_line_of_a_code_highlight_node() {
    enter_keeps_the_indentation(
        || vec![create_code_highlight_node("    run();", None)],
        "    run();",
        "    ",
        "code-highlight",
    );
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter keeps the indentation of a line of a TextNode
#[test]
fn enter_keeps_the_indentation_of_a_line_of_a_text_node() {
    enter_keeps_the_indentation(
        || vec![create_text_node("    run();")],
        "    run();",
        "    ",
        "text",
    );
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter keeps the indentation of a line of a tab and a TextNode
#[test]
fn enter_keeps_the_indentation_of_a_line_of_a_tab_and_a_text_node() {
    enter_keeps_the_indentation(
        || vec![create_tab_node(), create_text_node("  run();")],
        "\t  run();",
        "\t  ",
        "text",
    );
}

// Only the indentation before the caret is copied: with the caret at the
// start of a line or inside its indentation, the rest of the line moves to
// the new line with the indentation it has.
fn enter_copies_no_indentation_after_the_caret(
    offset: usize,
    line: fn() -> Vec<NodeRef>,
    expected: &'static str,
) {
    let editor = build("[root-indent-caret]", line);
    update(&editor, move || {
        let line = get_root().get_first_descendant().unwrap();
        assert!(line.is_text(), "Expected a TextNode");
        line.select(Some(offset), Some(offset))?;
        Ok(())
    });
    press_enter(&editor);
    editor
        .read(|| assert_eq!(get_root().get_text_content(), expected))
        .unwrap();
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter in a line of a CodeHighlightNode at offset 0 copies no indentation after the caret
#[test]
fn enter_in_a_line_of_a_code_highlight_node_at_offset_0() {
    enter_copies_no_indentation_after_the_caret(
        0,
        || vec![create_code_highlight_node("    run();", None)],
        "\n    run();",
    );
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter in a line of a CodeHighlightNode at offset 2 copies no indentation after the caret
#[test]
fn enter_in_a_line_of_a_code_highlight_node_at_offset_2() {
    enter_copies_no_indentation_after_the_caret(
        2,
        || vec![create_code_highlight_node("    run();", None)],
        "  \n    run();",
    );
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > Enter in a line of a TextNode at offset 0 copies no indentation after the caret
#[test]
fn enter_in_a_line_of_a_text_node_at_offset_0() {
    enter_copies_no_indentation_after_the_caret(
        0,
        || vec![create_text_node("    run();")],
        "\n    run();",
    );
}

// A paste inserts its text as written: each pasted line keeps its own
// indentation and gets none from the line above.
fn a_paste_keeps_each_pasted_line_as_written(line: fn() -> Vec<NodeRef>, text: &'static str) {
    const PASTED: &str = "\nif (x) {\n  run();\n    stop();\n}";
    let editor = build("[root-paste]", line);
    update(&editor, || {
        get_root().select_end()?;
        Ok(())
    });
    let clipboard_data = crate::DataTransfer::new();
    clipboard_data.set_data("text/plain", PASTED);
    let event = crate::ClipboardEvent::new("paste", Some(Rc::new(clipboard_data)));
    editor
        .dispatch_command(
            &crate::PASTE_COMMAND,
            crate::PasteCommandType::Clipboard(Rc::new(event)),
        )
        .unwrap();
    editor
        .read(|| assert_eq!(get_root().get_text_content(), format!("{text}{PASTED}")))
        .unwrap();
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > a paste into an empty code block keeps each pasted line as written
#[test]
fn a_paste_into_an_empty_code_block() {
    a_paste_keeps_each_pasted_line_as_written(Vec::new, "");
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > a paste into the end of an indented line of a TextNode keeps each pasted line as written
#[test]
fn a_paste_into_the_end_of_an_indented_line_of_a_text_node() {
    a_paste_keeps_each_pasted_line_as_written(
        || vec![create_text_node("    let x = 1;")],
        "    let x = 1;",
    );
}

// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > a paste into the end of an indented line of a CodeHighlightNode keeps each pasted line as written
#[test]
fn a_paste_into_the_end_of_an_indented_line_of_a_code_highlight_node() {
    a_paste_keeps_each_pasted_line_as_written(
        || vec![create_code_highlight_node("    let x = 1;", None)],
        "    let x = 1;",
    );
}

// Text inserted line by line outside a paste, as a drop does, is in plain
// TextNodes that bring their own indentation.
// upstream: lexical-code-core/src/__tests__/unit/CodeExtension.test.ts::CodeExtension > text inserted line by line outside a paste keeps each line as written
#[test]
fn text_inserted_line_by_line_outside_a_paste_keeps_each_line_as_written() {
    const INSERTED: &str = "if (x) {\n  run();\n    stop();\n}";
    let editor = build("[root-insert]", Vec::new);
    let active = editor.clone();
    update(&editor, move || {
        let data_transfer = crate::DataTransfer::new();
        data_transfer.set_data("text/plain", INSERTED);
        let selection = get_root().select_end()?;
        crate::clipboard::insert_data_transfer_for_rich_text(&data_transfer, &selection, &active)
    });
    editor
        .read(|| assert_eq!(get_root().get_text_content(), INSERTED))
        .unwrap();
}
