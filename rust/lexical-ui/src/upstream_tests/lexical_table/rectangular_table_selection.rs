//! Ports of `packages/lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts`.

use super::support_a::{cell_texts, discrete, first_table};
use super::support_c::key_event;
use super::support_d::discrete_skip_transforms;
use crate::clipboard::{get_clipboard_data_from_selection, insert_data_transfer_for_rich_text};
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::json::{Object, Value};
use crate::table::{
    TableCellHeaderStates, TableConfigOverrides, create_table_cell_node, create_table_node,
    create_table_row_node, create_table_selection_from, is_table_cell_node, table_extension,
};
use crate::upstream_tests::support::mount_in_jsdom;
use crate::{
    DataTransfer, Editor, KEY_DELETE_COMMAND, LexicalExtension, NodeRef, config_extension,
    create_paragraph_node, create_text_node, define_extension, get_editor, get_root, get_selection,
    set_selection,
};

const LEXICAL: &str = "application/x-lexical-editor";
const HTML: &str = "text/html";

/// A cell of a `Spec`: its text, or `[text, colSpan, rowSpan]`.
type CellSpec = (&'static str, f64, f64);
type Spec = Vec<Vec<CellSpec>>;

/// A cell spanning one row and one column.
const fn t(text: &'static str) -> CellSpec {
    (text, 1.0, 1.0)
}

/// `build(rows)`: a mounted editor with exactly the given table, built with
/// transforms skipped, whose namespace its Lexical clipboard data pastes
/// into.
fn build(rows: Spec) -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![config_extension(
            &table_extension(),
            [TableConfigOverrides {
                has_nested_tables: Some(true),
                ..TableConfigOverrides::default()
            }],
        )],
        namespace: Some("rectangular-table-selection".to_owned()),
        theme: Some(
            crate::json::parse(r#"{"tableScrollableWrapper":"table-scrollable-wrapper"}"#)
                .unwrap()
                .as_object()
                .unwrap()
                .clone(),
        ),
        ..LexicalExtension::<(), (), ()>::new("[rectangular-table-selection]", ())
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

/// `$getClipboardDataFromSelection($getSelection())` in a read of `editor`.
fn copy(editor: &Editor) -> Vec<(String, String)> {
    editor
        .read(|| get_clipboard_data_from_selection(get_selection().as_ref()))
        .unwrap()
        .unwrap()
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
    let copied = copy(source);
    let found = copied.into_iter().find(|(k, _)| k == mime);
    let value = found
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

/// `fingerprint(text)`: FNV-1a, 32 bit, over `text`'s UTF-16 code units,
/// in lowercase hex without leading zeros.
fn fingerprint(text: &str) -> String {
    let mut hash: u32 = 0x811c_9dc5;
    for unit in text.encode_utf16() {
        hash ^= u32::from(unit);
        hash = hash.wrapping_mul(0x0100_0193);
    }
    format!("{hash:x}")
}

/// `JSON.stringify(copied)`.
fn stringify_clipboard_data(copied: Vec<(String, String)>) -> String {
    let mut json = Object::new();
    for (k, v) in copied {
        json.insert(k, Value::String(v));
    }
    Value::Object(json).to_string()
}

/// `JSON.stringify(editor.getEditorState().toJSON())`.
fn stringify_state(editor: &Editor) -> String {
    editor.get_editor_state().to_json(false).to_string()
}

fn plain() -> Spec {
    vec![
        vec![t("A"), t("B"), t("C")],
        vec![t("D"), t("E"), t("F")],
        vec![t("G"), t("H"), t("I")],
    ]
}

fn column_span() -> Spec {
    vec![
        vec![("A", 2.0, 1.0), t("C")],
        vec![t("D"), t("E"), t("F")],
        vec![t("G"), t("H"), t("I")],
    ]
}

/// `ROW_SPAN`: the row under A is covered within a selection from A to G
/// only by A's row span.
fn row_span() -> Spec {
    vec![
        vec![("A", 1.0, 2.0), t("B"), t("C")],
        vec![t("E"), t("F")],
        vec![t("G"), t("H"), t("I")],
    ]
}

/// `TARGET`.
fn target_spec() -> Spec {
    vec![
        vec![t("T0"), t("T1"), t("T2")],
        vec![t("T3"), t("T4"), t("T5")],
        vec![t("T6"), t("T7"), t("T8")],
    ]
}

/// Tables without holes: copying, deleting and pasting every selection from
/// `anchor` gives exactly what it gave before the ragged-table changes, as
/// fingerprinted by `expected`. One source and one target are reset to
/// their first state for each selection.
fn copy_delete_and_paste_from(rows: Spec, anchor: &'static str, expected: &str) {
    let names: Vec<&'static str> = rows.iter().flatten().map(|spec| spec.0).collect();
    let mut outputs: Vec<String> = Vec::new();
    let source = build(rows);
    let target = build(target_spec());
    let source_state = source.get_editor_state();
    let target_state = target.get_editor_state();
    for focus in names {
        source.set_editor_state(&source_state, None).unwrap();
        select(&source, anchor, focus);
        outputs.push(stringify_clipboard_data(copy(&source)));
        for mime in [LEXICAL, HTML] {
            target.set_editor_state(&target_state, None).unwrap();
            paste(&source, &target, anchor, focus, "T0", mime);
            outputs.push(stringify_state(&target));
        }
        let s = source.clone();
        source
            .update(
                move || {
                    s.dispatch_command(&KEY_DELETE_COMMAND, key_event("", false))?;
                    Ok(())
                },
                discrete(),
            )
            .unwrap();
        outputs.push(stringify_state(&source));
    }
    assert_eq!(fingerprint(&outputs.join("\n")), expected);
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from A are unchanged: plain
#[test]
fn plain_from_a() {
    copy_delete_and_paste_from(plain(), "A", "5ab19be");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from B are unchanged: plain
#[test]
fn plain_from_b() {
    copy_delete_and_paste_from(plain(), "B", "e7022808");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from C are unchanged: plain
#[test]
fn plain_from_c() {
    copy_delete_and_paste_from(plain(), "C", "c701f8e8");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from D are unchanged: plain
#[test]
fn plain_from_d() {
    copy_delete_and_paste_from(plain(), "D", "d94fee24");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from E are unchanged: plain
#[test]
fn plain_from_e() {
    copy_delete_and_paste_from(plain(), "E", "d49b1ceb");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from F are unchanged: plain
#[test]
fn plain_from_f() {
    copy_delete_and_paste_from(plain(), "F", "33577522");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from G are unchanged: plain
#[test]
fn plain_from_g() {
    copy_delete_and_paste_from(plain(), "G", "8d6f2d7a");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from H are unchanged: plain
#[test]
fn plain_from_h() {
    copy_delete_and_paste_from(plain(), "H", "570c9f7a");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from I are unchanged: plain
#[test]
fn plain_from_i() {
    copy_delete_and_paste_from(plain(), "I", "57167d28");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from A are unchanged: column span
#[test]
fn column_span_from_a() {
    copy_delete_and_paste_from(column_span(), "A", "39f16cf6");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from C are unchanged: column span
#[test]
fn column_span_from_c() {
    copy_delete_and_paste_from(column_span(), "C", "d98c4395");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from D are unchanged: column span
#[test]
fn column_span_from_d() {
    copy_delete_and_paste_from(column_span(), "D", "ee97e59f");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from E are unchanged: column span
#[test]
fn column_span_from_e() {
    copy_delete_and_paste_from(column_span(), "E", "c6f94ac");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from F are unchanged: column span
#[test]
fn column_span_from_f() {
    copy_delete_and_paste_from(column_span(), "F", "b2354392");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from G are unchanged: column span
#[test]
fn column_span_from_g() {
    copy_delete_and_paste_from(column_span(), "G", "6c1b16b3");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from H are unchanged: column span
#[test]
fn column_span_from_h() {
    copy_delete_and_paste_from(column_span(), "H", "5aa57a18");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from I are unchanged: column span
#[test]
fn column_span_from_i() {
    copy_delete_and_paste_from(column_span(), "I", "f32fd53b");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from A are unchanged: row span
#[test]
fn row_span_from_a() {
    copy_delete_and_paste_from(row_span(), "A", "468eba6e");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from B are unchanged: row span
#[test]
fn row_span_from_b() {
    copy_delete_and_paste_from(row_span(), "B", "1010e1a5");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from C are unchanged: row span
#[test]
fn row_span_from_c() {
    copy_delete_and_paste_from(row_span(), "C", "4c07bceb");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from E are unchanged: row span
#[test]
fn row_span_from_e() {
    copy_delete_and_paste_from(row_span(), "E", "17e03be8");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from F are unchanged: row span
#[test]
fn row_span_from_f() {
    copy_delete_and_paste_from(row_span(), "F", "634eba2a");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from G are unchanged: row span
#[test]
fn row_span_from_g() {
    copy_delete_and_paste_from(row_span(), "G", "420fb5b9");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from H are unchanged: row span
#[test]
fn row_span_from_h() {
    copy_delete_and_paste_from(row_span(), "H", "967da8f0");
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::copy, delete and paste of every selection from I are unchanged: row span
#[test]
fn row_span_from_i() {
    copy_delete_and_paste_from(row_span(), "I", "9fdba547");
}

fn pasting_a_copy_of_a_and_g_puts_g_in_its_row(mime: &'static str) {
    let source = build(row_span());
    let target = build(target_spec());
    paste(&source, &target, "A", "G", "T0", mime);
    // Main dropped G: [['A', 'T1', 'T2'], ['T4', 'T5'], ['T6', 'T7', 'T8']].
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["A", "T1", "T2"], &["T4", "T5"], &["G", "T7", "T8"]])
    );
    source.dispose();
    target.dispose();
}

fn pasting_a_copy_of_a_alone_pastes_it_into_one_cell(mime: &'static str) {
    let source = build(row_span());
    let target = build(target_spec());
    paste(&source, &target, "A", "A", "T0", mime);
    assert_eq!(
        target.read(texts).unwrap(),
        strings(&[&["A", "T1", "T2"], &["T3", "T4", "T5"], &["T6", "T7", "T8"]])
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::pasting a copy of A and G puts G in its row (application/x-lexical-editor)
#[test]
fn pasting_a_copy_of_a_and_g_puts_g_in_its_row_lexical() {
    pasting_a_copy_of_a_and_g_puts_g_in_its_row(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::pasting a copy of A alone pastes it into one cell, as before (application/x-lexical-editor)
#[test]
fn pasting_a_copy_of_a_alone_pastes_it_into_one_cell_lexical() {
    pasting_a_copy_of_a_alone_pastes_it_into_one_cell(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::pasting a copy of A and G puts G in its row (text/html)
#[test]
fn pasting_a_copy_of_a_and_g_puts_g_in_its_row_html() {
    pasting_a_copy_of_a_and_g_puts_g_in_its_row(HTML);
}

// upstream: lexical-table/src/__tests__/unit/RectangularTableSelection.test.ts::pasting a copy of A alone pastes it into one cell, as before (text/html)
#[test]
fn pasting_a_copy_of_a_alone_pastes_it_into_one_cell_html() {
    pasting_a_copy_of_a_alone_pastes_it_into_one_cell(HTML);
}
