//! Ports of `packages/lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts`.
//!
//! A cell whose row span reaches past the table's last row (#9759): the
//! table commands keep spans within the table, but a remote update or
//! imported JSON can leave one. The table map stops at the last row, and so
//! must the rectangle a table selection covers. `onError`'s errors are the
//! errors the updates return.

use super::support_c::{build_mounted_table_editor, key_event};
use super::support_d::{discrete, discrete_skip_transforms};
use crate::clipboard::{get_clipboard_data_from_selection, insert_data_transfer_for_rich_text};
use crate::extension::LexicalEditorWithDispose;
use crate::table::{
    TableCellRectBoundary, compute_table_cell_rect_boundary, compute_table_map,
    create_table_cell_node, create_table_node, create_table_row_node, create_table_selection_from,
    delete_table_column_at_selection, delete_table_row_at_selection,
    insert_table_column_at_selection, insert_table_row_at_selection, is_table_cell_node,
    is_table_node, merge_cells, unmerge_cell,
};
use crate::{
    DataTransfer, Editor, KEY_ARROW_UP_COMMAND, KEY_DELETE_COMMAND, KeyboardEvent, LexicalError,
    NodeRef, create_paragraph_node, create_text_node, get_root, get_selection, set_selection,
};
use std::cell::RefCell;
use std::rc::Rc;

/// `$createTableCellNode().setRowSpan(rowSpan).setColSpan(colSpan)` holding
/// a paragraph of `text`.
fn span_cell(text: &str, row_span: usize, col_span: usize) -> NodeRef {
    let cell = create_table_cell_node(0, 1.0, None);
    cell.set_row_span(row_span as f64);
    cell.set_col_span(col_span as f64);
    let paragraph = create_paragraph_node();
    paragraph.append(&[create_text_node(text)]).unwrap();
    cell.append(&[paragraph]).unwrap();
    cell
}

/// `buildRows(rows)`: an editor whose table has these rows of
/// `(text, rowSpan, colSpan)` cells, built without transforms as a remote
/// update applies it.
fn build_rows(
    rows: &'static [&'static [(&'static str, usize, usize)]],
) -> LexicalEditorWithDispose {
    let editor = build_mounted_table_editor("[table-row-span-past-last-row]");
    editor
        .update(
            move || {
                let table = create_table_node();
                for cells in rows {
                    let row = create_table_row_node(None);
                    for &(text, row_span, col_span) in *cells {
                        row.append(&[span_cell(text, row_span, col_span)])?;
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

/// `build()`: four rows; the first cell spans two columns and five rows.
fn build() -> LexicalEditorWithDispose {
    build_rows(&[
        &[("big", 5, 2), ("c", 1, 1)],
        &[("r1", 1, 1)],
        &[("r2", 1, 1)],
        &[("r3", 1, 1)],
    ])
}

/// `$table()`: the table among the root's children, if any.
fn find_table() -> Option<NodeRef> {
    get_root().get_children().into_iter().find(is_table_node)
}

fn table() -> NodeRef {
    find_table().expect("a table")
}

fn big_cell() -> NodeRef {
    table()
        .get_first_child()
        .and_then(|row| row.get_first_child())
        .expect("a cell")
}

fn last_cell() -> NodeRef {
    table()
        .get_last_child()
        .and_then(|row| row.get_last_child())
        .expect("a cell")
}

/// `$cellByText(text)`.
fn cell_by_text(text: &str) -> NodeRef {
    table()
        .get_children()
        .iter()
        .flat_map(NodeRef::get_children)
        .find(|node| node.get_text_content() == text)
        .expect("a cell")
}

/// The text of each table cell in the selection's nodes.
fn selected_cell_texts() -> Vec<String> {
    get_selection()
        .expect("a selection")
        .get_nodes()
        .unwrap()
        .into_iter()
        .filter(is_table_cell_node)
        .map(|node| node.get_text_content())
        .collect()
}

#[derive(Clone, Copy, PartialEq)]
enum Sel {
    BigCell,
    BigCellToLastRow,
}

type Op = Rc<dyn Fn(&Editor) -> Result<(), LexicalError>>;

/// `run(selection, op)`: selects from the big cell, runs `op` in the same
/// update, and returns the editor and the errors.
fn run(selection: Sel, op: Op) -> (LexicalEditorWithDispose, Vec<String>) {
    let editor = build();
    let e = (*editor).clone();
    let result = editor.update(
        move || {
            let focus = match selection {
                Sel::BigCell => big_cell(),
                Sel::BigCellToLastRow => last_cell(),
            };
            set_selection(Some(create_table_selection_from(
                &table(),
                &big_cell(),
                &focus,
            )?));
            op(&e)
        },
        discrete(),
    );
    let errors = result.err().map(|e| e.to_string()).into_iter().collect();
    (editor, errors)
}

fn op(f: impl Fn(&Editor) -> Result<(), LexicalError> + 'static) -> Op {
    Rc::new(f)
}

fn can_be_set(selection: Sel) {
    let (editor, errors) = run(selection, op(|_| Ok(())));
    assert_eq!(errors, Vec::<String>::new());
    editor.dispose();
}

fn get_nodes_returns_the_selected_cells(selection: Sel) {
    let texts = Rc::new(RefCell::new(Vec::new()));
    let t = texts.clone();
    let (editor, errors) = run(
        selection,
        op(move |_| {
            *t.borrow_mut() = selected_cell_texts();
            Ok(())
        }),
    );
    assert_eq!(errors, Vec::<String>::new());
    let expected: &[&str] = match selection {
        Sel::BigCell => &["big"],
        Sel::BigCellToLastRow => &["big", "c", "r1", "r2", "r3"],
    };
    assert_eq!(*texts.borrow(), expected);
    editor.dispose();
}

fn delete_clears_the_selected_cells(selection: Sel) {
    let (editor, errors) = run(
        selection,
        op(|ed| {
            ed.dispatch_command(&KEY_DELETE_COMMAND, Rc::new(KeyboardEvent::default()))?;
            Ok(())
        }),
    );
    assert_eq!(errors, Vec::<String>::new());
    editor
        .read(|| match selection {
            Sel::BigCell => {
                assert_eq!(big_cell().get_text_content(), "");
                assert!(table().get_text_content().contains("r3"));
            }
            // The selection covers the whole table, so Delete removes it.
            Sel::BigCellToLastRow => assert!(find_table().is_none()),
        })
        .unwrap();
    editor.dispose();
}

fn copy_holds_the_selected_cells(selection: Sel) {
    let html = Rc::new(RefCell::new(String::new()));
    let h = html.clone();
    let (editor, errors) = run(
        selection,
        op(move |_| {
            let data = get_clipboard_data_from_selection(get_selection().as_ref())?;
            *h.borrow_mut() = data
                .into_iter()
                .find(|(k, _)| k == "text/html")
                .map(|(_, v)| v)
                .unwrap_or_default();
            Ok(())
        }),
    );
    assert_eq!(errors, Vec::<String>::new());
    assert!(html.borrow().contains("big"), "{}", html.borrow());
    editor.dispose();
}

fn does_not_throw(selection: Sel, f: Op) {
    let (editor, errors) = run(selection, f);
    assert_eq!(errors, Vec::<String>::new());
    editor.dispose();
}

fn insert_column_after() -> Op {
    op(|_| insert_table_column_at_selection(true).map(drop))
}

fn delete_column() -> Op {
    op(|_| delete_table_column_at_selection())
}

/// `test.fails(...)`: the operation still reports an error (#9759).
fn still_throws(selection: Sel, f: Op) {
    let (editor, errors) = run(selection, f);
    assert_ne!(errors, Vec::<String>::new());
    editor.dispose();
}

fn plain_paste() -> Op {
    op(|ed| {
        let data = DataTransfer::new();
        data.set_data("text/plain", "x\ty\nz\tw");
        insert_data_transfer_for_rich_text(&data, &get_selection().expect("a selection"), ed)
    })
}

fn insert_row_after() -> Op {
    op(|_| insert_table_row_at_selection(true).map(drop))
}

fn unmerge() -> Op {
    op(|_| unmerge_cell())
}

fn merge() -> Op {
    op(|_| merge_cells(&[big_cell(), last_cell()]).map(drop))
}

fn delete_row() -> Op {
    op(|_| delete_table_row_at_selection())
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > can be set
#[test]
fn the_big_cell_can_be_set() {
    can_be_set(Sel::BigCell);
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > getNodes returns the selected cells
#[test]
fn the_big_cell_get_nodes_returns_the_selected_cells() {
    get_nodes_returns_the_selected_cells(Sel::BigCell);
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > Delete clears the selected cells
#[test]
fn the_big_cell_delete_clears_the_selected_cells() {
    delete_clears_the_selected_cells(Sel::BigCell);
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > copy holds the selected cells
#[test]
fn the_big_cell_copy_holds_the_selected_cells() {
    copy_holds_the_selected_cells(Sel::BigCell);
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > insert column after does not throw
#[test]
fn the_big_cell_insert_column_after_does_not_throw() {
    does_not_throw(Sel::BigCell, insert_column_after());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > delete column does not throw
#[test]
fn the_big_cell_delete_column_does_not_throw() {
    does_not_throw(Sel::BigCell, delete_column());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > plain paste still throws (#9759)
#[test]
fn the_big_cell_plain_paste_still_throws() {
    still_throws(Sel::BigCell, plain_paste());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > insert row after still throws (#9759)
#[test]
fn the_big_cell_insert_row_after_still_throws() {
    still_throws(Sel::BigCell, insert_row_after());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > unmerge still throws (#9759)
#[test]
fn the_big_cell_unmerge_still_throws() {
    still_throws(Sel::BigCell, unmerge());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > merge still throws (#9759)
#[test]
fn the_big_cell_merge_still_throws() {
    still_throws(Sel::BigCell, merge());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell > delete row still throws (#9759)
#[test]
fn the_big_cell_delete_row_still_throws() {
    still_throws(Sel::BigCell, delete_row());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > can be set
#[test]
fn to_the_last_row_can_be_set() {
    can_be_set(Sel::BigCellToLastRow);
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > getNodes returns the selected cells
#[test]
fn to_the_last_row_get_nodes_returns_the_selected_cells() {
    get_nodes_returns_the_selected_cells(Sel::BigCellToLastRow);
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > Delete clears the selected cells
#[test]
fn to_the_last_row_delete_clears_the_selected_cells() {
    delete_clears_the_selected_cells(Sel::BigCellToLastRow);
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > copy holds the selected cells
#[test]
fn to_the_last_row_copy_holds_the_selected_cells() {
    copy_holds_the_selected_cells(Sel::BigCellToLastRow);
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > insert column after does not throw
#[test]
fn to_the_last_row_insert_column_after_does_not_throw() {
    does_not_throw(Sel::BigCellToLastRow, insert_column_after());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > delete column does not throw
#[test]
fn to_the_last_row_delete_column_does_not_throw() {
    does_not_throw(Sel::BigCellToLastRow, delete_column());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > delete row does not throw
#[test]
fn to_the_last_row_delete_row_does_not_throw() {
    does_not_throw(Sel::BigCellToLastRow, delete_row());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > plain paste still throws (#9759)
#[test]
fn to_the_last_row_plain_paste_still_throws() {
    still_throws(Sel::BigCellToLastRow, plain_paste());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > insert row after still throws (#9759)
#[test]
fn to_the_last_row_insert_row_after_still_throws() {
    still_throws(Sel::BigCellToLastRow, insert_row_after());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > unmerge still throws (#9759)
#[test]
fn to_the_last_row_unmerge_still_throws() {
    still_throws(Sel::BigCellToLastRow, unmerge());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::a table selection on a cell whose row span reaches past the last row > the big cell to the last row > merge still throws (#9759)
#[test]
fn to_the_last_row_merge_still_throws() {
    still_throws(Sel::BigCellToLastRow, merge());
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::the rectangle of a table selection near a row span past the last row > grows to an overlong cell between its ends and stops at the last row
#[test]
fn grows_to_an_overlong_cell_between_its_ends_and_stops_at_the_last_row() {
    // a b / c(rowSpan 9) d / e: c covers rows 1 and 2 of three.
    let editor = build_rows(&[
        &[("a", 1, 1), ("b", 1, 1)],
        &[("c", 9, 1), ("d", 1, 1)],
        &[("e", 1, 1)],
    ]);
    let boundary = editor
        .read(|| {
            let (map, anchor, focus) =
                compute_table_map(&table(), &cell_by_text("a"), &cell_by_text("d")).unwrap();
            compute_table_cell_rect_boundary(&map, &anchor, &focus)
        })
        .unwrap();
    assert_eq!(
        boundary,
        TableCellRectBoundary {
            max_column: 1,
            max_row: 2,
            min_column: 0,
            min_row: 0,
        }
    );
    editor.dispose();
}

/// Selects from `anchor` to `focus`, presses Shift+Up, and returns the
/// errors and the selected cells' texts.
fn shift_up(editor: &Editor, anchor: &'static str, focus: &'static str) -> Vec<String> {
    editor
        .update(
            move || {
                set_selection(Some(create_table_selection_from(
                    &table(),
                    &cell_by_text(anchor),
                    &cell_by_text(focus),
                )?));
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    let e = editor.clone();
    let result = editor.update(
        move || {
            e.dispatch_command(&KEY_ARROW_UP_COMMAND, key_event("ArrowUp", true))?;
            Ok(())
        },
        discrete(),
    );
    assert!(result.is_ok(), "{result:?}");
    editor.read(selected_cell_texts).unwrap()
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::the rectangle of a table selection near a row span past the last row > Shift+Up shrinks it by the rows the overlong cell covers
#[test]
fn shift_up_shrinks_it_by_the_rows_the_overlong_cell_covers() {
    // a b / c d(rowSpan 5): d covers only the last row.
    let editor = build_rows(&[&[("a", 1, 1), ("b", 1, 1)], &[("c", 1, 1), ("d", 5, 1)]]);
    assert_eq!(shift_up(&editor, "a", "d"), ["a", "b"]);
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::the rectangle of a table selection near a row span past the last row > Shift+Up from an overlong cell on the last row keeps its corner
#[test]
fn shift_up_from_an_overlong_cell_on_the_last_row_keeps_its_corner() {
    // a b c / d(colSpan 2) e / f g h(rowSpan 2): h covers only the last row.
    let editor = build_rows(&[
        &[("a", 1, 1), ("b", 1, 1), ("c", 1, 1)],
        &[("d", 1, 2), ("e", 1, 1)],
        &[("f", 1, 1), ("g", 1, 1), ("h", 2, 1)],
    ]);
    assert_eq!(
        shift_up(&editor, "h", "b"),
        ["a", "b", "c", "d", "e", "f", "g", "h"]
    );
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableRowSpanPastLastRow.test.ts::the rectangle of a table selection near a row span past the last row > a selection of an overlong cell on the last row holds only that cell
#[test]
fn a_selection_of_an_overlong_cell_on_the_last_row_holds_only_that_cell() {
    // a / b / c(rowSpan 5)
    let editor = build_rows(&[&[("a", 1, 1)], &[("b", 1, 1)], &[("c", 5, 1)]]);
    editor
        .update(
            || {
                set_selection(Some(create_table_selection_from(
                    &table(),
                    &cell_by_text("c"),
                    &cell_by_text("c"),
                )?));
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(editor.read(selected_cell_texts).unwrap(), ["c"]);
    editor.dispose();
}
