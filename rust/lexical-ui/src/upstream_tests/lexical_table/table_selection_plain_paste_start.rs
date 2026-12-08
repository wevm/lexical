//! Ports of `packages/lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts`.
//!
//! Plain text pasted into a table selection is spread over the cells as
//! tab- and newline-separated values, starting at the selection's top-left
//! cell (and growing the table when the text has more rows or columns). A
//! selection can be made from any corner: one made right to left or
//! upwards must start at the same cell as one made the other way.

use super::support_c::{build_mounted_table_editor, map_cell};
use super::support_d::{discrete, discrete_skip_transforms};
use crate::clipboard::insert_data_transfer_for_rich_text;
use crate::extension::LexicalEditorWithDispose;
use crate::table::{
    create_table_cell_node, create_table_node, create_table_row_node, create_table_selection_from,
    is_table_cell_node, is_table_node, is_table_row_node,
};
use crate::utils::find_matching_parent;
use crate::{
    DataTransfer, Editor, NodeRef, create_paragraph_node, create_text_node, get_root,
    get_selection, set_selection,
};

/// A cell: `(text, colSpan, rowSpan)`.
type Spec = &'static [&'static [(&'static str, usize, usize)]];

/// `build(rows)`: built as a remote update applies it (a ragged table
/// stays ragged).
fn build(rows: Spec) -> LexicalEditorWithDispose {
    let editor = build_mounted_table_editor("[table-selection-plain-paste-start]");
    editor
        .update(
            move || {
                let table = create_table_node();
                for specs in rows {
                    let row = create_table_row_node(None);
                    for &(text, col_span, row_span) in *specs {
                        let cell = create_table_cell_node(0, 1.0, None);
                        cell.set_col_span(col_span as f64);
                        cell.set_row_span(row_span as f64);
                        let paragraph = create_paragraph_node();
                        paragraph.append(&[create_text_node(text)])?;
                        cell.append(&[paragraph])?;
                        row.append(&[cell])?;
                    }
                    table.append(&[row])?;
                }
                let root = get_root();
                root.clear()?;
                root.append(&[table, create_paragraph_node()])
            },
            discrete_skip_transforms(),
        )
        .unwrap();
    editor
}

fn table() -> NodeRef {
    get_root()
        .get_children()
        .into_iter()
        .find(is_table_node)
        .expect("a table")
}

/// `$cellAt(row, column)`.
fn cell_at(row: usize, column: usize) -> NodeRef {
    map_cell(&table(), row, column)
}

/// `$texts()`.
fn texts() -> Vec<Vec<String>> {
    table()
        .get_children()
        .into_iter()
        .filter(is_table_row_node)
        .map(|row| {
            row.get_children()
                .iter()
                .map(NodeRef::get_text_content)
                .collect()
        })
        .collect()
}

/// `pastePlain(editor, anchor, focus, text, mime)`.
fn paste(
    editor: &Editor,
    anchor: (usize, usize),
    focus: (usize, usize),
    text: &'static str,
    mime: &'static str,
) -> Vec<Vec<String>> {
    let e = editor.clone();
    editor
        .update(
            move || {
                let selection = create_table_selection_from(
                    &table(),
                    &cell_at(anchor.0, anchor.1),
                    &cell_at(focus.0, focus.1),
                )?;
                set_selection(Some(selection.clone()));
                let data_transfer = DataTransfer::new();
                data_transfer.set_data(mime, text);
                insert_data_transfer_for_rich_text(&data_transfer, &selection, &e)
            },
            discrete(),
        )
        .unwrap();
    editor.read(texts).unwrap()
}

fn paste_plain(
    editor: &Editor,
    anchor: (usize, usize),
    focus: (usize, usize),
    text: &'static str,
) -> Vec<Vec<String>> {
    paste(editor, anchor, focus, text, "text/plain")
}

const GRID: Spec = &[
    &[("a", 1, 1), ("b", 1, 1), ("c", 1, 1), ("d", 1, 1)],
    &[("e", 1, 1), ("f", 1, 1), ("g", 1, 1), ("h", 1, 1)],
    &[("i", 1, 1), ("j", 1, 1), ("k", 1, 1), ("l", 1, 1)],
];

fn pasted_into_grid(
    anchor: (usize, usize),
    focus: (usize, usize),
    text: &'static str,
) -> Vec<Vec<String>> {
    let editor = build(GRID);
    let texts = paste_plain(&editor, anchor, focus, text);
    editor.dispose();
    texts
}

const ROW: [[&str; 4]; 3] = [
    ["X", "Y", "Z", "d"],
    ["e", "f", "g", "h"],
    ["i", "j", "k", "l"],
];

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a row selected left to right
#[test]
fn a_row_selected_left_to_right() {
    assert_eq!(pasted_into_grid((0, 0), (0, 2), "X\tY\tZ"), ROW);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a row selected right to left
#[test]
fn a_row_selected_right_to_left() {
    assert_eq!(pasted_into_grid((0, 2), (0, 0), "X\tY\tZ"), ROW);
}

const COLUMN: [[&str; 4]; 3] = [
    ["a", "X", "c", "d"],
    ["e", "Y", "g", "h"],
    ["i", "Z", "k", "l"],
];

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a column selected downwards
#[test]
fn a_column_selected_downwards() {
    assert_eq!(pasted_into_grid((0, 1), (2, 1), "X\nY\nZ"), COLUMN);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a column selected upwards
#[test]
fn a_column_selected_upwards() {
    assert_eq!(pasted_into_grid((2, 1), (0, 1), "X\nY\nZ"), COLUMN);
}

const BLOCK: [[&str; 4]; 3] = [
    ["a", "W", "X", "d"],
    ["e", "Y", "Z", "h"],
    ["i", "j", "k", "l"],
];

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a block selected from the top left
#[test]
fn a_block_selected_from_the_top_left() {
    assert_eq!(pasted_into_grid((0, 1), (1, 2), "W\tX\nY\tZ"), BLOCK);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a block selected from the bottom right
#[test]
fn a_block_selected_from_the_bottom_right() {
    assert_eq!(pasted_into_grid((1, 2), (0, 1), "W\tX\nY\tZ"), BLOCK);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a block selected from the top right
#[test]
fn a_block_selected_from_the_top_right() {
    assert_eq!(pasted_into_grid((0, 2), (1, 1), "W\tX\nY\tZ"), BLOCK);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a block selected from the bottom left
#[test]
fn a_block_selected_from_the_bottom_left() {
    assert_eq!(pasted_into_grid((1, 1), (0, 2), "W\tX\nY\tZ"), BLOCK);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a selection made right to left that starts on a merged cell
#[test]
fn a_selection_made_right_to_left_that_starts_on_a_merged_cell() {
    // t2 spans two columns; the selection runs from t2 back to t0.
    let editor = build(&[
        &[("t0", 1, 1), ("t1", 1, 1), ("t2", 2, 1), ("t3", 1, 1)],
        &[
            ("t4", 1, 1),
            ("t5", 1, 1),
            ("t6", 1, 1),
            ("t7", 1, 1),
            ("t8", 1, 1),
        ],
    ]);
    assert_eq!(
        paste_plain(&editor, (0, 2), (0, 0), "X\tY\tZ"),
        [
            vec!["X", "Y", "Z", "", "t3"],
            vec!["t4", "t5", "t6", "t7", "t8"]
        ]
    );
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a selection made upwards in a ragged table
#[test]
fn a_selection_made_upwards_in_a_ragged_table() {
    let editor = build(&[
        &[("a", 1, 1), ("b", 1, 1), ("c", 1, 1)],
        &[("d", 1, 1)],
        &[("g", 1, 1), ("h", 1, 1), ("i", 1, 1), ("j", 1, 1)],
    ]);
    assert_eq!(
        paste_plain(&editor, (2, 1), (0, 0), "P\tQ\nR\tS\nT\tU"),
        [
            vec!["P", "Q", "c", ""],
            vec!["R", "S", "", ""],
            vec!["T", "U", "i", "j"]
        ]
    );
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a selection whose rectangle a row span stretches upwards starts at its top-left
#[test]
fn a_selection_whose_rectangle_a_row_span_stretches_upwards_starts_at_its_top_left() {
    // SPAN starts in row 0 and covers (1, 2), so a selection from (1, 0) to
    // (2, 2) holds rows 0 to 2.
    let editor = build(&[
        &[("a", 1, 1), ("b", 1, 1), ("SPAN", 1, 2)],
        &[("d", 1, 1), ("e", 1, 1)],
        &[("g", 1, 1), ("h", 1, 1), ("i", 1, 1)],
    ]);
    assert_eq!(
        paste_plain(&editor, (1, 0), (2, 2), "P\tQ\nR\tS"),
        [vec!["P", "Q", "SPAN"], vec!["R", "S"], vec!["g", "h", "i"]]
    );
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a grid larger than a selection made upwards is pasted whole
#[test]
fn a_grid_larger_than_a_selection_made_upwards_is_pasted_whole() {
    // Plain text that reaches past the selection is still pasted whole from
    // its top-left, as for a selection made from its top-left.
    assert_eq!(
        pasted_into_grid((1, 1), (0, 0), "A\tB\tC\nD\tE\tF\nG\tH\tI"),
        [
            ["A", "B", "C", "d"],
            ["D", "E", "F", "h"],
            ["G", "H", "I", "l"]
        ]
    );
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > the caret lands at the start of the pasted grid after a paste from the bottom right
#[test]
fn the_caret_lands_at_the_start_of_the_pasted_grid_after_a_paste_from_the_bottom_right() {
    let editor = build(GRID);
    paste_plain(&editor, (1, 2), (0, 1), "W\tX\nY\tZ");
    editor
        .read(|| {
            let selection = get_selection().filter(|s| s.is_range());
            let selection = selection.expect("Expected a range selection");
            let range = selection.range().unwrap();
            assert!(range.is_collapsed());
            assert_eq!(range.anchor.offset, 0);
            let anchor_node = range.anchor.get_node().unwrap();
            let cell = find_matching_parent(&anchor_node, is_table_cell_node);
            assert_eq!(cell.unwrap().get_key(), cell_at(0, 1).get_key());
            assert_eq!(cell_at(0, 1).get_text_content(), "W");
        })
        .unwrap();
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a single value goes to the cell the selection was started from
#[test]
fn a_single_value_goes_to_the_cell_the_selection_was_started_from() {
    assert_eq!(
        pasted_into_grid((1, 2), (0, 1), "X"),
        [
            ["a", "b", "c", "d"],
            ["e", "f", "X", "h"],
            ["i", "j", "k", "l"]
        ]
    );
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > pasted HTML without a table is placed as plain text is
#[test]
fn pasted_html_without_a_table_is_placed_as_plain_text_is() {
    // A single formatted word goes to the cell the selection started from;
    // several paragraphs are laid over the selection from its top-left.
    let editor = build(GRID);
    assert_eq!(
        paste(&editor, (0, 2), (0, 0), "<p><b>X</b></p>", "text/html"),
        [
            ["a", "b", "X", "d"],
            ["e", "f", "g", "h"],
            ["i", "j", "k", "l"]
        ]
    );
    editor.dispose();
    let editor = build(GRID);
    assert_eq!(
        paste(
            &editor,
            (2, 1),
            (0, 1),
            "<p>X</p><p>Y</p><p>Z</p>",
            "text/html"
        ),
        COLUMN
    );
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionPlainPasteStart.test.ts::TableSelection.insertRawText: where the pasted grid starts > a single selected cell still starts the grid there
#[test]
fn a_single_selected_cell_still_starts_the_grid_there() {
    assert_eq!(
        pasted_into_grid((1, 2), (1, 2), "X\tY\nZ\tW"),
        [
            ["a", "b", "c", "d"],
            ["e", "f", "X", "Y"],
            ["i", "j", "Z", "W"]
        ]
    );
}
