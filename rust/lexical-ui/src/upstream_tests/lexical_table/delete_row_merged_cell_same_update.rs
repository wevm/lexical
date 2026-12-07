//! Ports of `packages/lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts`.

use super::support_a::{build_table_editor, first_table, read, update};
use super::support_c::table_with_dimensions;
use crate::table::{create_table_selection_from, delete_table_row_at_selection, merge_cells};
use crate::{LexicalError, NodeRef, create_text_node, get_root, set_selection};

// $deleteTableRowAtSelection trims the row span of a merged cell that reaches
// past the deleted rows. When that cell is already writable in the current
// update (for example, merged earlier in the same update), setRowSpan changes
// it in place, so the span must not be read again after it is trimmed.

/// A `Case`: the table's size, the cells to merge, the anchor and focus of
/// the rows to delete, and the rows the table is left with.
struct Case {
    rows: usize,
    columns: usize,
    merge: &'static [(usize, usize)],
    delete_rows: [(usize, usize); 2],
    expected: &'static [&'static str],
}

/// Deleting the top row of a 2-row merged cell.
const TWO_ROW: Case = Case {
    columns: 2,
    delete_rows: [(0, 0), (0, 0)],
    expected: &["A2 | B1 B2"],
    merge: &[(0, 1), (1, 1)],
    rows: 2,
};

/// Deleting the top row of a 2x2 merged cell.
const TWO_BY_TWO: Case = Case {
    columns: 3,
    delete_rows: [(0, 0), (0, 0)],
    expected: &["A2 | B1 C1 B2 C2 cs2", "A3 | B3 | C3"],
    merge: &[(0, 1), (0, 2), (1, 1), (1, 2)],
    rows: 3,
};

/// Deleting two middle rows of a 4-row merged cell.
const FOUR_ROW: Case = Case {
    columns: 2,
    delete_rows: [(1, 0), (2, 0)],
    expected: &["A1 | B1 B2 B3 B4 rs2", "A4"],
    merge: &[(0, 1), (1, 1), (2, 1), (3, 1)],
    rows: 4,
};

/// `$cellAt(table, row, column)`.
fn cell_at(table: &NodeRef, row: usize, column: usize) -> NodeRef {
    let row_node = table
        .get_child_at_index(row)
        .expect("expected a TableRowNode");
    row_node
        .get_child_at_index(column)
        .expect("expected a TableCellNode")
}

fn merge(c: &'static Case) -> Result<(), LexicalError> {
    let table = first_table();
    let cells: Vec<_> = c
        .merge
        .iter()
        .map(|&(row, column)| cell_at(&table, row, column))
        .collect();
    merge_cells(&cells).map(|_| ())
}

fn delete(c: &'static Case) -> Result<(), LexicalError> {
    let table = first_table();
    let [(ar, ac), (fr, fc)] = c.delete_rows;
    set_selection(Some(create_table_selection_from(
        &table,
        &cell_at(&table, ar, ac),
        &cell_at(&table, fr, fc),
    )?));
    delete_table_row_at_selection()
}

fn run(c: &'static Case, same_update: bool) -> Vec<String> {
    let editor = build_table_editor("delete-row-merged-cell-host");
    update(&editor, move || {
        let table = table_with_dimensions(c.rows, c.columns, false);
        get_root().clear()?;
        get_root().append(std::slice::from_ref(&table))?;
        for row in 0..c.rows {
            for column in 0..c.columns {
                let paragraph = cell_at(&table, row, column)
                    .get_first_child()
                    .expect("expected a paragraph");
                let text = format!("{}{}", char::from(b'A' + column as u8), row + 1);
                paragraph.append(&[create_text_node(&text)])?;
            }
        }
        Ok(())
    });
    if same_update {
        update(&editor, move || {
            merge(c)?;
            delete(c)
        });
    } else {
        update(&editor, move || merge(c));
        update(&editor, move || delete(c));
    }
    let rows = read(&editor, || {
        first_table()
            .get_children()
            .iter()
            .map(|row| {
                row.get_children()
                    .iter()
                    .map(|cell| {
                        let content = cell.get_text_content();
                        // `split(/\n+/)`: runs of newlines split once.
                        let pieces: Vec<_> = content.split('\n').collect();
                        let last = pieces.len() - 1;
                        let text: Vec<_> = pieces
                            .iter()
                            .enumerate()
                            .filter(|&(i, s)| !s.is_empty() || i == 0 || i == last)
                            .map(|(_, s)| *s)
                            .collect();
                        let mut text = text.join(" ");
                        let (row_span, col_span) = (cell.get_row_span(), cell.get_col_span());
                        if row_span > 1.0 {
                            text += &format!(" rs{row_span}");
                        }
                        if col_span > 1.0 {
                            text += &format!(" cs{col_span}");
                        }
                        text
                    })
                    .collect::<Vec<_>>()
                    .join(" | ")
            })
            .collect()
    });
    editor.dispose();
    rows
}

// upstream: lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting the top row of a 2-row merged …, in separate updates
#[test]
fn deleting_the_top_row_of_a_2_row_merged_cell_in_separate_updates() {
    assert_eq!(run(&TWO_ROW, false), TWO_ROW.expected);
}

// upstream: lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting the top row of a 2x2 merged ce…, in separate updates
#[test]
fn deleting_the_top_row_of_a_2x2_merged_cell_in_separate_updates() {
    assert_eq!(run(&TWO_BY_TWO, false), TWO_BY_TWO.expected);
}

// upstream: lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting two middle rows of a 4-row mer…, in separate updates
#[test]
fn deleting_two_middle_rows_of_a_4_row_merged_cell_in_separate_updates() {
    assert_eq!(run(&FOUR_ROW, false), FOUR_ROW.expected);
}

// upstream: lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting the top row of a 2-row merged …, in the same update as the merge
#[test]
fn deleting_the_top_row_of_a_2_row_merged_cell_in_the_same_update_as_the_merge() {
    assert_eq!(run(&TWO_ROW, true), TWO_ROW.expected);
}

// upstream: lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting the top row of a 2x2 merged ce…, in the same update as the merge
#[test]
fn deleting_the_top_row_of_a_2x2_merged_cell_in_the_same_update_as_the_merge() {
    assert_eq!(run(&TWO_BY_TWO, true), TWO_BY_TWO.expected);
}

// upstream: lexical-table/src/__tests__/unit/DeleteRowMergedCellSameUpdate.test.ts::$deleteTableRowAtSelection with a merged cell > deleting two middle rows of a 4-row mer…, in the same update as the merge
#[test]
fn deleting_two_middle_rows_of_a_4_row_merged_cell_in_the_same_update_as_the_merge() {
    assert_eq!(run(&FOUR_ROW, true), FOUR_ROW.expected);
}
