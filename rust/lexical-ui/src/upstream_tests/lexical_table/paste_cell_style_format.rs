//! Ports of `packages/lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts`.

use super::support_a::{read, update};
use crate::clipboard::insert_data_transfer_for_rich_text;
use crate::extension::build_editor_from_extensions;
use crate::rich_text::rich_text_extension;
use crate::table::{TableConfigOverrides, table_extension};
use crate::{
    DataTransfer, InitialEditorStateType, LexicalExtension, config_extension,
    create_paragraph_node, define_extension, get_editor, get_root,
};
use std::rc::Rc;

const FORMATS: [&str; 4] = ["bold", "italic", "underline", "strikethrough"];

/// `pasteRow(cells)`: pastes `cells` as one table row of text/html into an
/// empty editor, through the default rich-text clipboard handler, and lists
/// each text node with the formats it ends up with.
fn paste_row(cells: &str) -> Vec<String> {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        initial_editor_state: Some(InitialEditorStateType::Update(Rc::new(|_| {
            get_root().append(&[create_paragraph_node()])
        }))),
        dependencies: vec![
            rich_text_extension().into(),
            config_extension(
                &table_extension(),
                [TableConfigOverrides {
                    has_horizontal_scroll: Some(false),
                    ..TableConfigOverrides::default()
                }],
            ),
        ],
        ..LexicalExtension::<(), (), ()>::new("paste-cell-style-format", ())
    })
    .into()])
    .unwrap();
    let data = DataTransfer::new();
    data.set_data("text/html", &format!("<table><tr>{cells}</tr></table>"));
    update(&editor, move || {
        let selection = get_root().select_end()?;
        insert_data_transfer_for_rich_text(&data, &selection, &get_editor())
    });
    let texts = read(&editor, || {
        get_root()
            .get_all_text_nodes()
            .iter()
            .map(|node| {
                let formats: Vec<_> = FORMATS
                    .into_iter()
                    .filter(|format| node.has_format(format))
                    .collect();
                format!("{}:{}", node.get_text_content(), formats.join(","))
            })
            .collect()
    });
    editor.dispose();
    texts
}

// upstream: lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style="font-weight: bold">Total</td> keeps its format
#[test]
fn a_cell_bold_by_its_style_keeps_its_format() {
    assert_eq!(
        paste_row(r#"<td style="font-weight: bold">Total</td>"#),
        ["Total:bold"]
    );
}

// upstream: lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td><b>Total</b></td> keeps its format
#[test]
fn a_cell_of_bold_markup_keeps_its_format() {
    assert_eq!(paste_row("<td><b>Total</b></td>"), ["Total:bold"]);
}

// A cell made bold, italic, underlined or struck through by its own style
// adds that format to its text. Text that has the format already, from
// markup inside the cell, keeps it rather than having it toggled off.

// upstream: lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style="font-weight: bold"><b>Total</b></td> keeps the format its text already has
#[test]
fn a_bold_cell_of_b_keeps_the_format_its_text_already_has() {
    assert_eq!(
        paste_row(r#"<td style="font-weight: bold"><b>Total</b></td>"#),
        ["Total:bold"]
    );
}

// upstream: lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style="font-weight: bold"><strong>Total</strong></td> keeps the format its text already has
#[test]
fn a_bold_cell_of_strong_keeps_the_format_its_text_already_has() {
    assert_eq!(
        paste_row(r#"<td style="font-weight: bold"><strong>Total</strong></td>"#),
        ["Total:bold"]
    );
}

// Spreadsheet-style rich text: the cell's format on the <td> and each run's
// full format on its own <span>.
// upstream: lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style="font-weight:bold;"><span style="font-weight:bold;font-style:italic;">ab</span><span style="font-weight:bold;">cd</span></td> keeps the format its text already has
#[test]
fn a_bold_cell_of_formatted_spans_keeps_the_format_its_text_already_has() {
    assert_eq!(
        paste_row(
            r#"<td style="font-weight:bold;"><span style="font-weight:bold;font-style:italic;">ab</span><span style="font-weight:bold;">cd</span></td>"#
        ),
        ["ab:bold,italic", "cd:bold"]
    );
}

// upstream: lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style="font-style: italic"><em>x</em></td> keeps the format its text already has
#[test]
fn an_italic_cell_of_em_keeps_the_format_its_text_already_has() {
    assert_eq!(
        paste_row(r#"<td style="font-style: italic"><em>x</em></td>"#),
        ["x:italic"]
    );
}

// upstream: lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style="text-decoration: underline"><u>x</u></td> keeps the format its text already has
#[test]
fn an_underlined_cell_of_u_keeps_the_format_its_text_already_has() {
    assert_eq!(
        paste_row(r#"<td style="text-decoration: underline"><u>x</u></td>"#),
        ["x:underline"]
    );
}

// upstream: lexical-table/src/__tests__/unit/PasteCellStyleFormat.test.ts::a cell pasted as <td style="text-decoration: line-through"><s>x</s></td> keeps the format its text already has
#[test]
fn a_struck_through_cell_of_s_keeps_the_format_its_text_already_has() {
    assert_eq!(
        paste_row(r#"<td style="text-decoration: line-through"><s>x</s></td>"#),
        ["x:strikethrough"]
    );
}
