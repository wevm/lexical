//! Ports of `packages/lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts`.
//!
//! The table selection highlight is not ported (`table` module docs), so
//! where upstream counts the cells with the `tableCellSelected` class, this
//! counts the cells the selection holds, which the highlight is drawn from.

use super::support_a::{cell_texts, discrete, first_table, grid};
use super::support_c::key_event;
use super::support_d::discrete_skip_transforms;
use crate::clipboard::{
    generate_json_from_selected_nodes, get_clipboard_data_from_selection,
    insert_data_transfer_for_rich_text,
};
use crate::dom::parse_from_string;
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::table::{
    TableCellHeaderStates, TableConfigOverrides, compute_table_cell_rect_boundary,
    create_table_cell_node, create_table_node, create_table_row_node, create_table_selection_from,
    is_table_cell_node, is_table_row_node, table_extension,
};
use crate::upstream_tests::support::mount_in_jsdom;
use crate::{
    DataTransfer, Editor, KEY_DELETE_COMMAND, LexicalExtension, NodeRef, config_extension,
    create_paragraph_node, create_text_node, define_extension, get_editor, get_root, get_selection,
    set_selection,
};
use std::collections::HashSet;

const LEXICAL: &str = "application/x-lexical-editor";
const HTML: &str = "text/html";

/// A cell of a `Spec`: its text, or `[text, colSpan, rowSpan]`.
type CellSpec = (&'static str, f64, f64);
type Spec = Vec<Vec<CellSpec>>;

/// A cell spanning one row and one column.
const fn t(text: &'static str) -> CellSpec {
    (text, 1.0, 1.0)
}

/// `build(rows)`: a table whose rows have different numbers of cells, as
/// collaborators' concurrent row and column inserts can leave it (remote
/// updates skip the table transform), in a mounted editor whose namespace
/// its Lexical clipboard data pastes into.
fn build(rows: Spec) -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![config_extension(
            &table_extension(),
            [TableConfigOverrides {
                has_nested_tables: Some(true),
                ..TableConfigOverrides::default()
            }],
        )],
        namespace: Some("ragged-table-selection-rows".to_owned()),
        theme: Some(
            crate::json::parse(
                r#"{"tableCellSelected":"selected","tableScrollableWrapper":"table-scrollable-wrapper"}"#,
            )
            .unwrap()
            .as_object()
            .unwrap()
            .clone(),
        ),
        ..LexicalExtension::<(), (), ()>::new("[ragged-table-selection-rows]", ())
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

/// A spec of cells of only text.
fn plain(rows: &[&[&'static str]]) -> Spec {
    rows.iter()
        .map(|r| r.iter().map(|s| t(s)).collect())
        .collect()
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

/// The selection's nodes.
fn selected_nodes() -> Vec<NodeRef> {
    get_selection().unwrap().get_nodes().unwrap()
}

/// The texts of the cells among `nodes`.
fn cell_texts_of(nodes: &[NodeRef]) -> Vec<String> {
    nodes
        .iter()
        .filter(|n| is_table_cell_node(n))
        .map(NodeRef::get_text_content)
        .collect()
}

/// `new Set(nodes.map(n => n.getKey())).size === nodes.length`.
fn keys_are_unique(nodes: &[NodeRef]) -> bool {
    nodes
        .iter()
        .map(NodeRef::get_key)
        .collect::<HashSet<_>>()
        .len()
        == nodes.len()
}

/// `json.nodes[0].children.map(r => r.children.length)` of the selection.
fn json_row_widths(editor: &Editor) -> Vec<usize> {
    let json = generate_json_from_selected_nodes(editor, get_selection().as_ref()).unwrap();
    let rows = json.nodes[0].get("children").unwrap().as_array().unwrap();
    rows.iter()
        .map(|r| r.as_object().unwrap().get("children").unwrap())
        .map(|c| c.as_array().unwrap().len())
        .collect()
}

/// The number of `td,th` in each `tr` of `html`.
fn html_row_widths(html: &str) -> Vec<usize> {
    let dom = parse_from_string(html);
    dom.query_selector_all("tr")
        .unwrap()
        .iter()
        .map(|r| r.query_selector_all("td,th").unwrap().len())
        .collect()
}

/// `copied[mime]`.
fn data_of(copied: &[(String, String)], mime: &str) -> String {
    let found = copied.iter().find(|(k, _)| k == mime);
    found
        .map(|(_, v)| v.clone())
        .unwrap_or_else(|| panic!("no {mime} data"))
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
    let value = data_of(&copied, mime);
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

fn delete(editor: &Editor) {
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
}

// Unlike an uncovered row, this empty physical row has map entries from above.
// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::a row fully covered by row spans belongs to the selection
#[test]
fn a_row_fully_covered_by_row_spans_belongs_to_the_selection() {
    let editor = build(vec![
        vec![("A", 1.0, 2.0), ("B", 1.0, 2.0)],
        vec![],
        vec![t("C"), t("D")],
    ]);
    select(&editor, "A", "D");
    editor
        .read(|| {
            let rows = first_table().get_children();
            let nodes = selected_nodes();
            let selected_rows: Vec<NodeRef> = nodes
                .iter()
                .filter(|n| is_table_row_node(n))
                .cloned()
                .collect();
            assert_eq!(selected_rows, rows);
            assert!(keys_are_unique(&nodes));
            assert_eq!(cell_texts_of(&nodes), ["A", "B", "C", "D"]);
        })
        .unwrap();
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::multiple uncovered rows export in order without leaking their unselected cells
#[test]
fn multiple_uncovered_rows_export_in_order_without_leaking_their_unselected_cells() {
    let editor = build(plain(&[
        &["A", "B"],
        &["KEEP1"],
        &["KEEP2"],
        &["C", "D"],
        &["KEEP3"],
        &["E", "F"],
    ]));
    select(&editor, "B", "F");
    let e = editor.clone();
    editor
        .read(move || {
            let nodes = selected_nodes();
            let selected_rows: Vec<NodeRef> = nodes
                .iter()
                .filter(|n| is_table_row_node(n))
                .cloned()
                .collect();
            assert_eq!(selected_rows, first_table().get_children());
            assert!(keys_are_unique(&nodes));
            assert_eq!(cell_texts_of(&nodes), ["B", "D", "F"]);
            assert_eq!(json_row_widths(&e), [1, 0, 0, 1, 0, 1]);
            let copied = get_clipboard_data_from_selection(get_selection().as_ref()).unwrap();
            let html = data_of(&copied, HTML);
            assert_eq!(html_row_widths(&html), [1, 0, 0, 1, 0, 1]);
            assert!(!data_of(&copied, LEXICAL).contains("KEEP"));
            assert!(!html.contains("KEEP"));
            assert_eq!(
                get_selection().unwrap().get_text_content().unwrap(),
                "B\n\n\nD\n\nF\n"
            );
            // The cells the highlight marks.
            assert_eq!(cell_texts_of(&nodes).len(), 3);
        })
        .unwrap();
    delete(&editor);
    assert_eq!(
        editor.read(texts).unwrap(),
        strings(&[
            &["A", ""],
            &["KEEP1"],
            &["KEEP2"],
            &["C", ""],
            &["KEEP3"],
            &["E", ""],
        ])
    );
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::insertNodes still uses the focus cell when uncovered rows are selected
#[test]
fn insert_nodes_still_uses_the_focus_cell_when_uncovered_rows_are_selected() {
    let editor = build(plain(&[&["A", "B"], &["KEEP"], &["C", "D"]]));
    select(&editor, "B", "D");
    editor
        .update(
            || {
                let paragraph = create_paragraph_node();
                paragraph.append(&[create_text_node("NEW")])?;
                get_selection().unwrap().insert_nodes(vec![paragraph])
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        editor.read(texts).unwrap(),
        strings(&[&["A", "B"], &["KEEP"], &["C", "NEW"]])
    );
    editor.dispose();
}

#[allow(clippy::too_many_arguments)]
fn mixed_overlap(
    label: &str,
    source_rows: Spec,
    target_rows: Spec,
    a: &'static str,
    f: &'static str,
    target_a: &'static str,
    expected: &[&[&str]],
    mime: &'static str,
) {
    let source = build(source_rows);
    let target = build(target_rows);
    paste(&source, &target, a, f, target_a, mime);
    assert_eq!(target.read(texts).unwrap(), strings(expected));
    let colspan_covered_only_by_holes = label == "colspan covered only by holes";
    target
        .read(move || {
            let table = first_table();
            let map = grid(&table);
            let keys: Vec<String> = table
                .get_children()
                .iter()
                .flat_map(NodeRef::get_children)
                .map(|c| c.get_key().to_owned())
                .collect();
            assert_eq!(keys.iter().collect::<HashSet<_>>().len(), keys.len());
            for row in &map {
                // JS's `for...of` visits a sparse array's holes as
                // `undefined`, whose `.cell` throws: there must be none.
                for value in row {
                    let value = value.as_ref().expect("no hole in the map");
                    assert!(value.cell.is_attached());
                    let expected_col_span = if colspan_covered_only_by_holes
                        && value.cell.get_text_content() == "KEEP"
                    {
                        2.0
                    } else {
                        1.0
                    };
                    assert_eq!(value.cell.get_col_span(), expected_col_span);
                    assert_eq!(value.cell.get_row_span(), 1.0);
                }
            }
        })
        .unwrap();
    source.dispose();
    target.dispose();
}

fn colspan_covered_only_by_holes(mime: &'static str) {
    mixed_overlap(
        "colspan covered only by holes",
        plain(&[&["X", "Y", "Z"], &["Q"], &["R", "S", "T"]]),
        vec![
            vec![t("A"), t("B"), t("C")],
            vec![t("D"), ("KEEP", 2.0, 1.0)],
            vec![t("E"), t("F"), t("G")],
        ],
        "X",
        "T",
        "A",
        &[&["X", "Y", "Z"], &["Q", "KEEP"], &["R", "S", "T"]],
        mime,
    );
}

fn colspan_starts_on_a_cell_ends_on_a_hole(mime: &'static str) {
    mixed_overlap(
        "colspan starts on a cell, ends on a hole",
        plain(&[&["X", "Y", "Z"], &["Q", "R"], &["S", "T", "U"]]),
        vec![
            vec![t("A"), t("B"), t("C")],
            vec![t("D"), ("OLD", 2.0, 1.0)],
            vec![t("E"), t("F"), t("G")],
        ],
        "X",
        "U",
        "A",
        &[&["X", "Y", "Z"], &["Q", "R", ""], &["S", "T", "U"]],
        mime,
    );
}

fn rowspan_starts_on_a_hole_ends_on_a_cell(mime: &'static str) {
    mixed_overlap(
        "rowspan starts on a hole, ends on a cell",
        plain(&[&["X", "Y"], &["Q"], &["R", "S"]]),
        vec![
            vec![t("A"), t("B")],
            vec![t("C"), ("KEEP", 1.0, 2.0)],
            vec![t("D")],
        ],
        "X",
        "S",
        "A",
        &[&["X", "Y"], &["Q", "KEEP"], &["R", "S"]],
        mime,
    );
}

fn rowspan_starts_on_a_cell_ends_on_a_hole(mime: &'static str) {
    mixed_overlap(
        "rowspan starts on a cell, ends on a hole",
        plain(&[&["X", "Y"], &["Q", "R"], &["S"]]),
        vec![
            vec![t("A"), t("B")],
            vec![t("C"), ("OLD", 1.0, 2.0)],
            vec![t("D")],
        ],
        "Y",
        "S",
        "A",
        &[&["X", "Y"], &["Q", "R"], &["S", ""]],
        mime,
    );
}

fn two_dimensional_merge_touches_one_pasted_corner(mime: &'static str) {
    mixed_overlap(
        "two-dimensional merge touches one pasted corner",
        plain(&[&["X", "Y", "Z"], &["Q"], &["R", "S"]]),
        vec![
            vec![t("A"), t("B"), t("C")],
            vec![t("D"), ("KEEP", 2.0, 2.0)],
            vec![t("E")],
        ],
        "Z",
        "R",
        "A",
        &[&["X", "Y", "Z"], &["Q", "KEEP", ""], &["R", "S", ""]],
        mime,
    );
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: colspan covered only by holes (application/x-lexical-editor)
#[test]
fn mixed_overlap_colspan_covered_only_by_holes_lexical() {
    colspan_covered_only_by_holes(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: colspan starts on a cell, ends on a hole (application/x-lexical-editor)
#[test]
fn mixed_overlap_colspan_starts_on_a_cell_ends_on_a_hole_lexical() {
    colspan_starts_on_a_cell_ends_on_a_hole(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: rowspan starts on a hole, ends on a cell (application/x-lexical-editor)
#[test]
fn mixed_overlap_rowspan_starts_on_a_hole_ends_on_a_cell_lexical() {
    rowspan_starts_on_a_hole_ends_on_a_cell(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: rowspan starts on a cell, ends on a hole (application/x-lexical-editor)
#[test]
fn mixed_overlap_rowspan_starts_on_a_cell_ends_on_a_hole_lexical() {
    rowspan_starts_on_a_cell_ends_on_a_hole(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: two-dimensional merge touches one pasted corner (application/x-lexical-editor)
#[test]
fn mixed_overlap_two_dimensional_merge_touches_one_pasted_corner_lexical() {
    two_dimensional_merge_touches_one_pasted_corner(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: colspan covered only by holes (text/html)
#[test]
fn mixed_overlap_colspan_covered_only_by_holes_html() {
    colspan_covered_only_by_holes(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: colspan starts on a cell, ends on a hole (text/html)
#[test]
fn mixed_overlap_colspan_starts_on_a_cell_ends_on_a_hole_html() {
    colspan_starts_on_a_cell_ends_on_a_hole(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: rowspan starts on a hole, ends on a cell (text/html)
#[test]
fn mixed_overlap_rowspan_starts_on_a_hole_ends_on_a_cell_html() {
    rowspan_starts_on_a_hole_ends_on_a_cell(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: rowspan starts on a cell, ends on a hole (text/html)
#[test]
fn mixed_overlap_rowspan_starts_on_a_cell_ends_on_a_hole_html() {
    rowspan_starts_on_a_cell_ends_on_a_hole(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::mixed overlap: two-dimensional merge touches one pasted corner (text/html)
#[test]
fn mixed_overlap_two_dimensional_merge_touches_one_pasted_corner_html() {
    two_dimensional_merge_touches_one_pasted_corner(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::copying a selection with an interior hole beside a rowspan does not throw
#[test]
fn copying_a_selection_with_an_interior_hole_beside_a_rowspan_does_not_throw() {
    let editor = build(vec![vec![t("X"), t("Y"), ("SPAN", 1.0, 2.0)], vec![t("Q")]]);
    select(&editor, "X", "SPAN");
    let e = editor.clone();
    editor
        .read(move || {
            assert_eq!(cell_texts_of(&selected_nodes()), ["X", "Y", "SPAN", "Q"]);
            assert_eq!(json_row_widths(&e), [3, 1]);
            assert!(get_clipboard_data_from_selection(get_selection().as_ref()).is_ok());
        })
        .unwrap();
    editor.dispose();
}

fn a_truly_empty_physical_row_is_retained_by_copy_and_paste(mime: &'static str) {
    let source = build(vec![vec![t("A"), t("B")], vec![], vec![t("C"), t("D")]]);
    let target = build(plain(&[&["T0", "T1"], &["KEEP0", "KEEP1"], &["T2", "T3"]]));
    paste(&source, &target, "A", "D", "T0", mime);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["A", "B"], &["KEEP0", "KEEP1"], &["C", "D"]])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::a truly empty physical row is retained by copy and paste (application/x-lexical-editor)
#[test]
fn a_truly_empty_physical_row_is_retained_by_copy_and_paste_lexical() {
    a_truly_empty_physical_row_is_retained_by_copy_and_paste(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::a truly empty physical row is retained by copy and paste (text/html)
#[test]
fn a_truly_empty_physical_row_is_retained_by_copy_and_paste_html() {
    a_truly_empty_physical_row_is_retained_by_copy_and_paste(HTML);
}

/// `visit(node, out)`: `node` and its descendants, in document order,
/// each added once.
fn visit(node: &NodeRef, out: &mut Vec<NodeRef>) {
    if !out.contains(node) {
        out.push(node.clone());
    }
    if node.is_element() {
        for child in node.get_children() {
            visit(&child, out);
        }
    }
}

fn all_anchor_focus_pairs(shape: Spec) {
    let editor = build(shape);
    editor
        .read(|| {
            let table = first_table();
            let cells: Vec<NodeRef> = table
                .get_children()
                .iter()
                .flat_map(NodeRef::get_children)
                .filter(is_table_cell_node)
                .collect();
            let map = grid(&table);
            let find = |cell: &NodeRef| {
                map.iter()
                    .flatten()
                    .flatten()
                    .find(|v| v.cell == *cell)
                    .unwrap()
                    .clone()
            };
            for anchor in &cells {
                for focus in &cells {
                    let selection = create_table_selection_from(&table, anchor, focus).unwrap();
                    let boundary =
                        compute_table_cell_rect_boundary(&map, &find(anchor), &find(focus));
                    let at = |r: usize, c: usize| map[r][c].as_ref().unwrap();
                    // Parents and cell subtrees in grid scan order.
                    let mut expected = vec![table.clone()];
                    // Every row up to the last one with a cell of its own in
                    // the selection, also one covered only by cells spanning
                    // from above.
                    let mut last_row = boundary.min_row;
                    for r in boundary.min_row..=boundary.max_row {
                        for c in boundary.min_column..=boundary.max_column {
                            if at(r, c).start_row == r {
                                last_row = r;
                            }
                        }
                    }
                    for r in boundary.min_row..=boundary.max_row {
                        if r <= last_row {
                            let row_node = table.get_child_at_index(r).unwrap();
                            if !expected.contains(&row_node) {
                                expected.push(row_node);
                            }
                        }
                        for c in boundary.min_column..=boundary.max_column {
                            let cell = &at(r, c).cell;
                            let row = cell.get_parent_or_throw().unwrap();
                            if !expected.contains(&row) {
                                expected.push(row);
                            }
                            visit(cell, &mut expected);
                        }
                    }
                    assert_eq!(selection.get_nodes().unwrap(), expected);
                }
            }
        })
        .unwrap();
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::all anchor/focus pairs give the spanned rows and the cells in grid order: ordinary rectangle
#[test]
fn all_anchor_focus_pairs_ordinary_rectangle() {
    all_anchor_focus_pairs(plain(&[&["A", "B"], &["C", "D"]]));
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::all anchor/focus pairs give the spanned rows and the cells in grid order: mixed row and column spans
#[test]
fn all_anchor_focus_pairs_mixed_row_and_column_spans() {
    all_anchor_focus_pairs(vec![
        vec![t("A"), ("B", 2.0, 2.0), t("C")],
        vec![t("D"), t("E")],
        vec![t("F"), t("G"), t("H"), t("I")],
    ]);
}

// upstream: lexical-table/src/__tests__/unit/RaggedTableSelectionRows.test.ts::all anchor/focus pairs give the spanned rows and the cells in grid order: entire row spanned from above
#[test]
fn all_anchor_focus_pairs_entire_row_spanned_from_above() {
    all_anchor_focus_pairs(vec![
        vec![("A", 2.0, 2.0), ("B", 2.0, 2.0)],
        vec![],
        vec![t("C"), t("D"), t("E"), t("F")],
    ]);
}
