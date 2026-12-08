//! Ports of `packages/lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts`.
//!
//! The table selection highlight is not ported (`table` module docs), so
//! where upstream reads the cells with the `tableCellSelected` class, this
//! checks the cells the selection holds, which the highlight is drawn from.

use super::support_a::{cell_texts, discrete, first_table};
use super::support_c::key_event;
use super::support_d::discrete_skip_transforms;
use crate::clipboard::{
    generate_json_from_selected_nodes, get_clipboard_data_from_selection,
    insert_data_transfer_for_rich_text,
};
use crate::dom::parse_from_string;
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::table::{
    TableCellHeaderStates, TableConfigOverrides, create_table_cell_node, create_table_node,
    create_table_row_node, create_table_selection_from, is_table_cell_node, table_extension,
};
use crate::upstream_tests::support::mount_in_jsdom;
use crate::{
    DataTransfer, Editor, FORMAT_ELEMENT_COMMAND, KEY_DELETE_COMMAND, LexicalExtension, NodeRef,
    config_extension, create_paragraph_node, create_text_node, define_extension, get_editor,
    get_root, get_selection, set_selection,
};

const LEXICAL: &str = "application/x-lexical-editor";
const HTML: &str = "text/html";

/// A cell of a `Spec`: its text, or `[text, colSpan, rowSpan]`.
type CellSpec = (&'static str, f64, f64);

/// A cell spanning one row and one column.
const fn t(text: &'static str) -> CellSpec {
    (text, 1.0, 1.0)
}

/// `build(rows)`: a table whose rows have different numbers of cells, as
/// collaborators' concurrent row and column inserts can leave it (remote
/// updates skip the table transform), in a mounted editor whose namespace
/// its Lexical clipboard data pastes into.
fn build(rows: Vec<Vec<CellSpec>>) -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![config_extension(
            &table_extension(),
            [TableConfigOverrides {
                has_nested_tables: Some(true),
                ..TableConfigOverrides::default()
            }],
        )],
        namespace: Some("ragged-table-selection-row-spans".to_owned()),
        theme: Some(
            crate::json::parse(
                r#"{"tableCellSelected":"selected","tableScrollableWrapper":"table-scrollable-wrapper"}"#,
            )
            .unwrap()
            .as_object()
            .unwrap()
            .clone(),
        ),
        ..LexicalExtension::<(), (), ()>::new("[ragged-table-selection-row-spans]", ())
    })
    .into()])
    .unwrap();
    // The table selection observer, which handles the commands below, needs
    // the editor to have a root element.
    mount_in_jsdom(&editor);
    editor
        .update(
            move || {
                let table = create_table_node();
                for specs in &rows {
                    let row = create_table_row_node(None);
                    for &(text, col_span, row_span) in specs {
                        let cell = create_table_cell_node(
                            TableCellHeaderStates::NO_STATUS,
                            col_span,
                            None,
                        );
                        cell.set_row_span(row_span);
                        let paragraph = create_paragraph_node();
                        paragraph.append(&[create_text_node(text)])?;
                        cell.append(&[paragraph])?;
                        row.append(&[cell])?;
                    }
                    table.append(&[row])?;
                }
                get_root().clear()?;
                get_root().append(&[table, create_paragraph_node()])
            },
            discrete_skip_transforms(),
        )
        .unwrap();
    editor
}

/// `[['X', 'Y', ['SPAN', 1, 3]], ['KEEP'], ['Q', 'R']]`.
fn span_source() -> Vec<Vec<CellSpec>> {
    vec![
        vec![t("X"), t("Y"), ("SPAN", 1.0, 3.0)],
        vec![t("KEEP")],
        vec![t("Q"), t("R")],
    ]
}

/// `$cell(name)`: the table's cell whose text is `name`.
fn cell(name: &str) -> NodeRef {
    let found = first_table()
        .get_children()
        .iter()
        .flat_map(NodeRef::get_children)
        .find(|node| node.get_text_content() == name);
    let found = found.filter(is_table_cell_node);
    found.unwrap_or_else(|| panic!("expected a cell {name}"))
}

fn select(editor: &Editor, anchor: &'static str, focus: &'static str) {
    editor
        .update(
            move || {
                set_selection(Some(create_table_selection_from(
                    &first_table(),
                    &cell(anchor),
                    &cell(focus),
                )?));
                Ok(())
            },
            discrete(),
        )
        .unwrap();
}

/// `$texts()`.
fn texts() -> Vec<Vec<String>> {
    cell_texts(&first_table())
}

fn strings(rows: &[&[&str]]) -> Vec<Vec<String>> {
    rows.iter()
        .map(|cells| cells.iter().map(|s| (*s).to_owned()).collect())
        .collect()
}

/// The texts of the cells the selection holds.
fn selected_cell_texts() -> Vec<String> {
    let nodes = get_selection().unwrap().get_nodes().unwrap();
    nodes
        .iter()
        .filter(|n| is_table_cell_node(n))
        .map(NodeRef::get_text_content)
        .collect()
}

/// `paste(source, target, a, f, targetA, undefined, mime)`.
fn paste(
    source: &Editor,
    target: &Editor,
    a: &'static str,
    f: &'static str,
    target_a: &'static str,
    mime: &'static str,
) {
    select(source, a, f);
    let copied = source
        .read(|| get_clipboard_data_from_selection(get_selection().as_ref()))
        .unwrap()
        .unwrap();
    let value = copied
        .into_iter()
        .find(|(k, _)| k == mime)
        .map(|(_, v)| v)
        .unwrap_or_else(|| panic!("no {mime} data"));
    target
        .update(
            move || {
                let data = DataTransfer::new();
                data.set_data(mime, &value);
                let selection = cell(target_a).select_start()?;
                set_selection(Some(selection.clone()));
                insert_data_transfer_for_rich_text(&data, &selection, &get_editor())
            },
            discrete(),
        )
        .unwrap();
}

fn an_interior_hole_row_crossed_by_a_selected_rowspan_keeps_its_position(mime: &'static str) {
    let source = build(span_source());
    select(&source, "Y", "SPAN");
    let s = source.clone();
    source
        .read(move || {
            let selection = get_selection().unwrap();
            assert_eq!(selected_cell_texts(), ["Y", "SPAN", "R"]);
            let widths: Vec<usize> = if mime == LEXICAL {
                let json = generate_json_from_selected_nodes(&s, Some(&selection)).unwrap();
                let rows = json.nodes[0].get("children").unwrap().as_array().unwrap();
                rows.iter()
                    .map(|r| r.as_object().unwrap().get("children").unwrap())
                    .map(|c| c.as_array().unwrap().len())
                    .collect()
            } else {
                let data = get_clipboard_data_from_selection(Some(&selection)).unwrap();
                let html = &data.iter().find(|(k, _)| k == HTML).unwrap().1;
                let dom = parse_from_string(html);
                dom.query_selector_all("tr")
                    .unwrap()
                    .iter()
                    .map(|r| r.query_selector_all("td,th").unwrap().len())
                    .collect()
            };
            assert_eq!(widths, [2, 0, 1]);
        })
        .unwrap();
    source.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::an interior-hole row crossed by a selected rowspan keeps its position (application/x-lexical-editor)
#[test]
fn an_interior_hole_row_crossed_by_a_selected_rowspan_keeps_its_position_lexical() {
    an_interior_hole_row_crossed_by_a_selected_rowspan_keeps_its_position(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::an interior-hole row crossed by a selected rowspan keeps its position (text/html)
#[test]
fn an_interior_hole_row_crossed_by_a_selected_rowspan_keeps_its_position_html() {
    an_interior_hole_row_crossed_by_a_selected_rowspan_keeps_its_position(HTML);
}

fn copy_paste_does_not_move_r_into_a_hole_beside_a_rowspan(mime: &'static str) {
    let source = build(span_source());
    let target = build(vec![
        vec![t("A"), t("B")],
        vec![t("HOLE"), t("D")],
        vec![t("E"), t("F")],
    ]);
    paste(&source, &target, "Y", "SPAN", "A", mime);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["Y", "SPAN"], &["HOLE"], &["R"]])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::copy/paste does not move R into a hole beside a rowspan (application/x-lexical-editor)
#[test]
fn copy_paste_does_not_move_r_into_a_hole_beside_a_rowspan_lexical() {
    copy_paste_does_not_move_r_into_a_hole_beside_a_rowspan(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::copy/paste does not move R into a hole beside a rowspan (text/html)
#[test]
fn copy_paste_does_not_move_r_into_a_hole_beside_a_rowspan_html() {
    copy_paste_does_not_move_r_into_a_hole_beside_a_rowspan(HTML);
}

fn an_uncovered_interior_hole_row_with_an_unselected_rowspan_farther_right_survives(
    mime: &'static str,
) {
    let source = build(span_source());
    let target = build(vec![vec![t("A")], vec![t("HOLE")], vec![t("E")]]);
    paste(&source, &target, "Y", "R", "A", mime);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["Y"], &["HOLE"], &["R"]])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::an uncovered interior hole row with an unselected rowspan farther right survives (application/x-lexical-editor)
#[test]
fn an_uncovered_interior_hole_row_with_an_unselected_rowspan_farther_right_survives_lexical() {
    an_uncovered_interior_hole_row_with_an_unselected_rowspan_farther_right_survives(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::an uncovered interior hole row with an unselected rowspan farther right survives (text/html)
#[test]
fn an_uncovered_interior_hole_row_with_an_unselected_rowspan_farther_right_survives_html() {
    an_uncovered_interior_hole_row_with_an_unselected_rowspan_farther_right_survives(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRowSpans.test.ts::ragged selected cell texts, DOM highlight, alignment and deletion agree beside a rowspan
#[test]
fn ragged_selected_cell_texts_dom_highlight_alignment_and_deletion_agree_beside_a_rowspan() {
    let editor = build(span_source());
    select(&editor, "Y", "R");
    editor
        .read(|| {
            let selection = get_selection().unwrap();
            assert_eq!(selection.get_text_content().unwrap(), "Y\n\nR\n");
            // Also the cells the highlight marks.
            assert_eq!(selected_cell_texts(), ["Y", "R"]);
        })
        .unwrap();
    let e = editor.clone();
    editor
        .update(
            move || {
                e.dispatch_command(&FORMAT_ELEMENT_COMMAND, "center".to_owned())?;
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    editor
        .read(|| {
            let format = |name: &str| cell(name).element_data().get_format_type();
            assert_eq!(format("Y"), "center");
            assert_eq!(format("R"), "center");
            assert_eq!(format("SPAN"), "");
            assert_eq!(format("KEEP"), "");
        })
        .unwrap();
    let e = editor.clone();
    editor
        .update(
            move || {
                e.dispatch_command(&KEY_DELETE_COMMAND, key_event("", false))?;
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        editor.read(texts).unwrap(),
        strings(&[&["X", "", "SPAN"], &["KEEP"], &["Q", ""]])
    );
    editor.dispose();
}
