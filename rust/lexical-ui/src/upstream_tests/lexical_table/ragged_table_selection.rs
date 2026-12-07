//! Ports of `packages/lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts`.

use super::support_a::{first_table, read, row, table, text_paragraph, update};
use super::support_d::discrete_skip_transforms;
use crate::clipboard::get_clipboard_data_from_selection;
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::table::{
    TableCellHeaderStates, create_table_cell_node, create_table_selection, is_table_cell_node,
    pad_table_rows, table_extension,
};
use crate::upstream_tests::support::mount_in_jsdom;
use crate::{
    Editor, FORMAT_ELEMENT_COMMAND, LexicalExtension, NodeRef, create_paragraph_node,
    define_extension, get_root, get_selection, set_selection,
};
use std::cell::RefCell;
use std::rc::Rc;

// A table whose rows have different lengths, as a merge of concurrent row and
// column inserts by collaborators can leave it (remote updates skip the table
// transform, and the transform leaves rows it did not change alone). Cells
// are named `r<row>c<index>`, each with its row span.
type Spec = &'static [&'static [(&'static str, f64)]];

/// `buildEditor(rows)`.
fn build_editor(rows: Spec) -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![table_extension().into()],
        ..LexicalExtension::<(), (), ()>::new("[ragged-table-selection]", ())
    })
    .into()])
    .unwrap();
    // `afterRegistration`: the table selection observer, which handles
    // FORMAT_ELEMENT_COMMAND, needs the editor to have a root element.
    mount_in_jsdom(&editor);
    editor
        .update(
            move || {
                let rows: Vec<_> = rows
                    .iter()
                    .map(|cells| {
                        let cells: Vec<_> = cells
                            .iter()
                            .map(|&(text, row_span)| {
                                let cell = create_table_cell_node(
                                    TableCellHeaderStates::NO_STATUS,
                                    1.0,
                                    None,
                                );
                                cell.set_row_span(row_span);
                                cell.append(&[text_paragraph(text)]).unwrap();
                                cell
                            })
                            .collect();
                        row(&cells)
                    })
                    .collect();
                get_root().clear()?;
                // As a remote update applies it: without the table transform.
                get_root().append(&[table(&rows), create_paragraph_node()])
            },
            discrete_skip_transforms(),
        )
        .unwrap();
    editor
}

/// `$cellNamed(name)`.
fn cell_named(name: &str) -> NodeRef {
    first_table()
        .get_all_text_nodes()
        .into_iter()
        .find(|node| node.get_text_content() == name)
        .expect("a text")
        .get_parent_or_throw()
        .unwrap()
        .get_parent_or_throw()
        .unwrap()
}

/// `names(rows)`.
fn names(rows: Spec) -> Vec<&'static str> {
    rows.iter()
        .flat_map(|cells| cells.iter().map(|&(name, _)| name))
        .collect()
}

/// `selectedCells(editor, anchor, focus)`: the texts of the cells a table
/// selection from `anchor` to `focus` holds.
fn selected_cells(editor: &Editor, anchor: &'static str, focus: &'static str) -> Vec<String> {
    let cells = Rc::new(RefCell::new(Vec::new()));
    let out = cells.clone();
    update(editor, move || {
        let selection = create_table_selection();
        selection.with_table(|t| {
            t.set(
                first_table().get_key(),
                cell_named(anchor).get_key(),
                cell_named(focus).get_key(),
            );
        });
        set_selection(Some(selection));
        let table_selection = get_selection().expect("a selection");
        *out.borrow_mut() = table_selection
            .get_nodes()?
            .into_iter()
            .filter(is_table_cell_node)
            .map(|cell| cell.get_text_content())
            .collect();
        // Copying it reads the same nodes.
        let copied = get_clipboard_data_from_selection(Some(&table_selection))?;
        assert!(!copied.is_empty());
        Ok(())
    });
    cells.take()
}

const SHORT_MIDDLE_ROW: Spec = &[
    &[("r0c0", 1.0), ("r0c1", 1.0), ("r0c2", 1.0), ("r0c3", 1.0)],
    &[("r1c0", 1.0), ("r1c1", 1.0)],
    &[("r2c0", 1.0), ("r2c1", 1.0), ("r2c2", 1.0), ("r2c3", 1.0)],
];

const SHORT_FIRST_ROW: Spec = &[
    &[("r0c0", 1.0), ("r0c1", 1.0)],
    &[("r1c0", 1.0), ("r1c1", 1.0), ("r1c2", 1.0), ("r1c3", 1.0)],
    &[("r2c0", 1.0), ("r2c1", 1.0), ("r2c2", 1.0)],
];

const SHORT_LAST_ROW_UNDER_A_ROW_SPAN: Spec = &[
    &[("r0c0", 1.0), ("r0c1", 2.0), ("r0c2", 1.0)],
    &[("r1c0", 1.0), ("r1c1", 1.0)],
    &[("r2c0", 1.0)],
];

/// `holds the cells it holds once the table is padded`.
fn holds_the_cells_it_holds_once_the_table_is_padded(rows: Spec) {
    let ragged = build_editor(rows);
    let padded = build_editor(rows);
    update(&padded, || {
        pad_table_rows(&first_table(), |_| true).map(|_| ())
    });
    for anchor in names(rows) {
        for focus in names(rows) {
            let expected: Vec<_> = selected_cells(&padded, anchor, focus)
                .into_iter()
                .filter(|text| !text.is_empty())
                .collect();
            assert_eq!(
                selected_cells(&ragged, anchor, focus),
                expected,
                "{anchor} to {focus}"
            );
        }
    }
    ragged.dispose();
    padded.dispose();
}

/// `aligns every cell it holds`.
fn aligns_every_cell_it_holds(rows: Spec) {
    for anchor in names(rows) {
        for focus in names(rows) {
            let editor = build_editor(rows);
            let mut cells = selected_cells(&editor, anchor, focus);
            let e = editor.clone();
            update(&editor, move || {
                e.dispatch_command(&FORMAT_ELEMENT_COMMAND, "center".to_owned())?;
                Ok(())
            });
            let mut centered: Vec<String> = read(&editor, || {
                first_table()
                    .get_all_text_nodes()
                    .into_iter()
                    .filter(|node| {
                        let paragraph = node.get_parent_or_throw().unwrap();
                        let cell = paragraph.get_parent_or_throw().unwrap();
                        // The cell and the paragraph in it are both aligned.
                        cell.element_data().get_format_type() == "center"
                            && paragraph.element_data().get_format_type() == "center"
                    })
                    .map(|node| node.get_text_content())
                    .collect()
            });
            let table_format = read(&editor, || first_table().element_data().get_format_type());
            if table_format == "center" {
                // A selection spanning the table's first row and every row
                // formats the table itself.
                assert_eq!(centered, Vec::<String>::new(), "{anchor} to {focus}");
            } else {
                centered.sort();
                cells.sort();
                assert_eq!(centered, cells, "{anchor} to {focus}");
            }
            editor.dispose();
        }
    }
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > holds the cells it holds once the table is padded: a short middle row
#[test]
fn holds_the_cells_it_holds_once_the_table_is_padded_a_short_middle_row() {
    holds_the_cells_it_holds_once_the_table_is_padded(SHORT_MIDDLE_ROW);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > aligns every cell it holds: a short middle row
#[test]
fn aligns_every_cell_it_holds_a_short_middle_row() {
    aligns_every_cell_it_holds(SHORT_MIDDLE_ROW);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > holds the cells it holds once the table is padded: a short first row
#[test]
fn holds_the_cells_it_holds_once_the_table_is_padded_a_short_first_row() {
    holds_the_cells_it_holds_once_the_table_is_padded(SHORT_FIRST_ROW);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > aligns every cell it holds: a short first row
#[test]
fn aligns_every_cell_it_holds_a_short_first_row() {
    aligns_every_cell_it_holds(SHORT_FIRST_ROW);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > holds the cells it holds once the table is padded: a short last row under a row span
#[test]
fn holds_the_cells_it_holds_once_the_table_is_padded_a_short_last_row_under_a_row_span() {
    holds_the_cells_it_holds_once_the_table_is_padded(SHORT_LAST_ROW_UNDER_A_ROW_SPAN);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelection.test.ts::a table selection in a ragged table > aligns every cell it holds: a short last row under a row span
#[test]
fn aligns_every_cell_it_holds_a_short_last_row_under_a_row_span() {
    aligns_every_cell_it_holds(SHORT_LAST_ROW_UNDER_A_ROW_SPAN);
}
