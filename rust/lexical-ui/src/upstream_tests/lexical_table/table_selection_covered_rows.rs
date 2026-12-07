//! Ports of `packages/lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts`.
//!
//! A table whose rows have different numbers of cells, as collaborators'
//! concurrent row and column inserts can leave it (remote updates skip the
//! table transform). Cells are `(text, colSpan, rowSpan)`.
//!
//! Upstream's highlight check reads the `tableCellSelected` class off the
//! rendered cells, which `$updateDOMForSelection` sets on the cells among
//! the selection's nodes, and `getTableObserverFromTableElement` reaches
//! `$clearText` from the rendered `<table>`. Neither the highlight nor that
//! DOM getter is ported (rust/PARITY.md), so this checks the selection's
//! cells, and reaches `$clearText` with Backspace, which routes to it.

use super::support_c::key_event;
use super::support_d::{discrete, discrete_skip_transforms};
use crate::clipboard::{
    generate_nodes_from_serialized_nodes, get_clipboard_data_from_selection,
    insert_data_transfer_for_rich_text,
};
use crate::dom::parse_from_string;
use crate::extension::{LexicalEditorWithDispose, build_editor_from_extensions};
use crate::json::Value;
use crate::table::{
    TableConfigOverrides, compute_table_cell_rect_boundary, compute_table_map_skip_cell_check,
    create_table_cell_node, create_table_node, create_table_row_node, create_table_selection_from,
    insert_table_into_grid, is_table_cell_node, is_table_node, is_table_row_node, table_extension,
};
use crate::upstream_tests::support::mount_in_jsdom;
use crate::{
    CUT_COMMAND, ClipboardEvent, ClipboardOrKeyboardEvent, DataTransfer, Direction, Editor,
    FORMAT_ELEMENT_COMMAND, KEY_BACKSPACE_COMMAND, LexicalExtension, NodeRef, config_extension,
    create_paragraph_node, create_text_node, define_extension, get_root, get_selection,
    set_selection,
};
use std::collections::HashSet;
use std::rc::Rc;

type Spec = Vec<Vec<(String, usize, usize)>>;

const LEXICAL: &str = "application/x-lexical-editor";
const HTML: &str = "text/html";

/// Rows of single cells named by their text.
fn spec(rows: &[&[&str]]) -> Spec {
    rows.iter()
        .map(|cells| cells.iter().map(|t| ((*t).to_owned(), 1, 1)).collect())
        .collect()
}

/// `build(rows)`: a mounted editor with nested tables, whose table has
/// exactly these rows, built without transforms.
fn build(rows: Spec) -> LexicalEditorWithDispose {
    let editor = build_editor_from_extensions([define_extension(LexicalExtension {
        dependencies: vec![config_extension(
            &table_extension(),
            [TableConfigOverrides {
                has_nested_tables: Some(true),
                ..TableConfigOverrides::default()
            }],
        )],
        // Lexical clipboard data pastes into an editor of the same namespace.
        namespace: Some("table-selection-covered-rows".to_owned()),
        theme: Some(
            crate::json::parse(
                r#"{"tableCellSelected":"selected","tableScrollableWrapper":"table-scrollable-wrapper"}"#,
            )
            .unwrap()
            .as_object()
            .unwrap()
            .clone(),
        ),
        ..LexicalExtension::<(), (), ()>::new("[table-selection-covered-rows]", ())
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
                    for (text, col_span, row_span) in specs {
                        let cell = create_table_cell_node(0, 1.0, None);
                        cell.set_col_span(*col_span as f64);
                        cell.set_row_span(*row_span as f64);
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

fn find_table() -> Option<NodeRef> {
    get_root().get_children().into_iter().find(is_table_node)
}

/// `$table()`.
fn table() -> NodeRef {
    find_table().expect("expected a table")
}

/// `$cell(name)`.
fn cell(name: &str) -> NodeRef {
    let cell = table()
        .get_children()
        .iter()
        .flat_map(NodeRef::get_children)
        .find(|node| node.get_text_content() == name);
    let cell = cell.filter(is_table_cell_node);
    cell.unwrap_or_else(|| panic!("expected a cell {name}"))
}

/// `select(editor, anchor, focus)`.
fn select(editor: &Editor, anchor: &str, focus: &str) {
    let (anchor, focus) = (anchor.to_owned(), focus.to_owned());
    editor
        .update(
            move || {
                set_selection(Some(create_table_selection_from(
                    &table(),
                    &cell(&anchor),
                    &cell(&focus),
                )?));
                Ok(())
            },
            discrete(),
        )
        .unwrap();
}

/// `$getClipboardDataFromSelection($getSelection())[mime]`.
fn copied(editor: &Editor, mime: &str) -> String {
    editor
        .read(|| {
            let data = get_clipboard_data_from_selection(get_selection().as_ref()).unwrap();
            data.into_iter()
                .find(|(k, _)| k == mime)
                .map(|(_, v)| v)
                .expect("copied data")
        })
        .unwrap()
}

/// `paste(source, target, a, f, targetA, targetF, mime)`.
fn paste(
    source: &Editor,
    target: &Editor,
    a: &str,
    f: &str,
    target_a: &str,
    target_f: Option<&str>,
    mime: &str,
) {
    select(source, a, f);
    let data = DataTransfer::new();
    data.set_data(mime, &copied(source, mime));
    let (target_a, target_f) = (target_a.to_owned(), target_f.map(str::to_owned));
    let e = target.clone();
    target
        .update(
            move || {
                let selection = match &target_f {
                    Some(target_f) => {
                        create_table_selection_from(&table(), &cell(&target_a), &cell(target_f))?
                    }
                    None => cell(&target_a).select_start()?,
                };
                set_selection(Some(selection.clone()));
                insert_data_transfer_for_rich_text(&data, &selection, &e)
            },
            discrete(),
        )
        .unwrap();
}

/// `$texts()`.
fn texts() -> Vec<Vec<String>> {
    table()
        .get_children()
        .iter()
        .map(|row| {
            row.get_children()
                .iter()
                .map(NodeRef::get_text_content)
                .collect()
        })
        .collect()
}

/// `COVERED`: A and B span rows 0 and 1, which has no cells of its own.
fn covered() -> Spec {
    vec![
        vec![("A".to_owned(), 1, 2), ("B".to_owned(), 1, 2)],
        vec![],
        vec![("E".to_owned(), 1, 1), ("F".to_owned(), 1, 1)],
    ]
}

/// `[['KEEP0', ['B', 1, 3]], ['KEEP1'], ['KEEP2'], ['KEEP3', 'F']]`.
fn partial_column() -> Spec {
    let mut rows = spec(&[&["KEEP0"], &["KEEP1"], &["KEEP2"], &["KEEP3", "F"]]);
    rows[0].push(("B".to_owned(), 1, 3));
    rows
}

/// The number of cells in each row of the copied table.
fn copied_row_counts(copied: &str, mime: &str) -> Vec<usize> {
    if mime == LEXICAL {
        let json = crate::json::parse(copied).unwrap();
        let nodes = json.get("nodes").and_then(Value::as_array).unwrap();
        let rows = nodes[0].get("children").and_then(Value::as_array).unwrap();
        rows.iter()
            .map(|r| r.get("children").and_then(Value::as_array).unwrap().len())
            .collect()
    } else {
        parse_from_string(copied)
            .query_selector_all("tr")
            .unwrap()
            .iter()
            .map(|r| r.query_selector_all("td,th").unwrap().len())
            .collect()
    }
}

fn survives_standalone_copy_and_paste(
    spec: Spec,
    anchor: &str,
    focus: &str,
    row_counts: &[usize],
    mime: &'static str,
) {
    let source = build(spec);
    let target = build(self::spec(&[&["DISCARD"]]));
    select(&source, anchor, focus);
    let copied = copied(&source, mime);
    assert_eq!(copied_row_counts(&copied, mime), row_counts);
    let e = (*target).clone();
    target
        .update(
            move || {
                let root = get_root();
                root.clear()?;
                root.append(&[create_paragraph_node()])?;
                let selection = root.get_first_child_or_throw()?.select_start()?;
                let data = DataTransfer::new();
                data.set_data(mime, &copied);
                insert_data_transfer_for_rich_text(&data, &selection, &e)
            },
            discrete(),
        )
        .unwrap();
    let source_texts = source
        .read(|| {
            get_selection()
                .unwrap()
                .get_nodes()
                .unwrap()
                .into_iter()
                .filter(is_table_cell_node)
                .flat_map(|c| {
                    c.get_all_text_nodes()
                        .iter()
                        .map(NodeRef::get_text_content)
                        .collect::<Vec<_>>()
                })
                .collect::<Vec<_>>()
        })
        .unwrap();
    target
        .read(|| {
            let counts: Vec<usize> = table()
                .get_children()
                .iter()
                .map(NodeRef::get_children_size)
                .collect();
            assert_eq!(counts, row_counts);
            let texts: Vec<String> = table()
                .get_all_text_nodes()
                .iter()
                .map(NodeRef::get_text_content)
                .collect();
            assert_eq!(texts, source_texts);
        })
        .unwrap();
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::middle row survives standalone copy and paste (application/x-lexical-editor)
#[test]
fn middle_row_survives_standalone_copy_and_paste_lexical() {
    survives_standalone_copy_and_paste(covered(), "A", "F", &[2, 0, 2], LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::middle row survives standalone copy and paste (text/html)
#[test]
fn middle_row_survives_standalone_copy_and_paste_html() {
    survives_standalone_copy_and_paste(covered(), "A", "F", &[2, 0, 2], HTML);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::partial column with unselected physical cells survives standalone copy and paste (application/x-lexical-editor)
#[test]
fn partial_column_survives_standalone_copy_and_paste_lexical() {
    survives_standalone_copy_and_paste(partial_column(), "B", "F", &[1, 0, 0, 1], LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::partial column with unselected physical cells survives standalone copy and paste (text/html)
#[test]
fn partial_column_survives_standalone_copy_and_paste_html() {
    survives_standalone_copy_and_paste(partial_column(), "B", "F", &[1, 0, 0, 1], HTML);
}

fn cut_and_paste_into_a_growing_target(mime: &'static str) {
    let source = build(covered());
    let target = build(spec(&[&["KEEP", "START"]]));
    select(&source, "A", "F");
    let data = Rc::new(DataTransfer::new());
    let (s, d) = ((*source).clone(), data.clone());
    source
        .update(
            move || {
                s.dispatch_command(
                    &CUT_COMMAND,
                    Some(ClipboardOrKeyboardEvent::Clipboard(Rc::new(
                        ClipboardEvent::new("cut", Some(d)),
                    ))),
                )?;
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    assert!(!source.read(|| find_table().is_some()).unwrap());
    let payload = data.get_data(mime);
    let e = (*target).clone();
    target
        .update(
            move || {
                let only = DataTransfer::new();
                only.set_data(mime, &payload);
                insert_data_transfer_for_rich_text(&only, &cell("START").select_start()?, &e)
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        target.read(texts).unwrap(),
        [vec!["KEEP", "A", "B"], vec![""], vec!["", "E", "F"]]
    );
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::cut whole covered-row rectangle and paste into a growing target (application/x-lexical-editor)
#[test]
fn cut_whole_covered_row_rectangle_and_paste_into_a_growing_target_lexical() {
    cut_and_paste_into_a_growing_target(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::cut whole covered-row rectangle and paste into a growing target (text/html)
#[test]
fn cut_whole_covered_row_rectangle_and_paste_into_a_growing_target_html() {
    cut_and_paste_into_a_growing_target(HTML);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered rows do not add cells to highlight, text, alignment or clearText
#[test]
fn covered_rows_do_not_add_cells_to_highlight_text_alignment_or_clear_text() {
    let editor = build(partial_column());
    select(&editor, "F", "B");
    editor
        .read(|| {
            let selection = get_selection().unwrap();
            assert_eq!(selection.get_text_content().unwrap(), "B\n\n\nF\n");
            let nodes = selection.get_nodes().unwrap();
            let rows: Vec<String> = nodes
                .iter()
                .filter(|n| is_table_row_node(n))
                .map(|n| n.get_key().to_owned())
                .collect();
            let table_rows: Vec<String> = table()
                .get_children()
                .iter()
                .map(|n| n.get_key().to_owned())
                .collect();
            assert_eq!(rows, table_rows);
            let keys: HashSet<String> = nodes.iter().map(|n| n.get_key().to_owned()).collect();
            assert_eq!(keys.len(), nodes.len());
            // The cells `$updateDOMForSelection` highlights.
            let highlighted: Vec<String> = nodes
                .iter()
                .filter(|n| is_table_cell_node(n))
                .map(NodeRef::get_text_content)
                .collect();
            assert_eq!(highlighted, ["B", "F"]);
        })
        .unwrap();
    let e = (*editor).clone();
    editor
        .update(
            move || {
                e.dispatch_command(&FORMAT_ELEMENT_COMMAND, "right".to_owned())?;
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    editor
        .read(|| {
            assert_eq!(cell("B").element_data().get_format_type(), "right");
            assert_eq!(cell("F").element_data().get_format_type(), "right");
            for name in ["KEEP0", "KEEP1", "KEEP2", "KEEP3"] {
                assert_eq!(cell(name).element_data().get_format_type(), "");
            }
        })
        .unwrap();
    // `observer.$clearText()`, which Backspace over a table selection runs.
    let e = (*editor).clone();
    editor
        .update(
            move || {
                e.dispatch_command(&KEY_BACKSPACE_COMMAND, key_event("Backspace", false))?;
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        editor.read(texts).unwrap(),
        [
            vec!["KEEP0", ""],
            vec!["KEEP1"],
            vec!["KEEP2"],
            vec!["KEEP3", ""]
        ]
    );
    editor.dispose();
}

fn insert_nodes_uses_focus(reversed: bool) {
    let editor = build(covered());
    if reversed {
        select(&editor, "F", "A");
    } else {
        select(&editor, "A", "F");
    }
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
    let expected: [Vec<&str>; 3] = if reversed {
        [vec!["NEW", "B"], vec![], vec!["E", "F"]]
    } else {
        [vec!["A", "B"], vec![], vec!["E", "NEW"]]
    };
    assert_eq!(editor.read(texts).unwrap(), expected);
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::insertNodes uses focus despite a trailing covered row (reversed=false)
#[test]
fn insert_nodes_uses_focus_despite_a_trailing_covered_row_not_reversed() {
    insert_nodes_uses_focus(false);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::insertNodes uses focus despite a trailing covered row (reversed=true)
#[test]
fn insert_nodes_uses_focus_despite_a_trailing_covered_row_reversed() {
    insert_nodes_uses_focus(true);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::insertTableIntoGrid with a physically empty template row preserves its target
#[test]
fn insert_table_into_grid_with_a_physically_empty_template_row_preserves_its_target() {
    let template = build(spec(&[&["X", "Y"], &[], &["Z", "W"]]));
    let mut target_spec = spec(&[&["A", "B"], &["KEEP0"], &["C"]]);
    target_spec[1].push(("KEEP1".to_owned(), 1, 2));
    let target = build(target_spec);
    let json = template.get_editor_state().to_json(false);
    let json = json
        .get("root")
        .and_then(|r| r.get("children"))
        .and_then(Value::as_array)
        .unwrap()[0]
        .clone();
    target
        .update(
            move || {
                let nodes = generate_nodes_from_serialized_nodes(&[json])?;
                let node = &nodes[0];
                assert!(is_table_node(node));
                assert!(insert_table_into_grid(node, &cell("A").select_start()?)?);
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    assert_eq!(
        target.read(texts).unwrap(),
        [vec!["X", "Y"], vec!["KEEP0", "KEEP1"], vec!["Z", "W"]]
    );
    template.dispose();
    target.dispose();
}

/// `rectangle(seed)`: a rectangular grid filled with valid, nonoverlapping
/// merges. Some physical rows have no cells, although every grid position
/// is covered.
fn rectangle(seed: u32) -> Spec {
    let mut state: u32 = seed + 1;
    let mut random = |n: u32| {
        state = state.wrapping_mul(1664525).wrapping_add(1013904223);
        (state % n) as usize
    };
    let (height, width) = (5, 5);
    let mut used = vec![vec![false; width]; height];
    let mut rows: Spec = Vec::new();
    for r in 0..height {
        let mut cells = Vec::new();
        for c in 0..width {
            if used[r][c] {
                continue;
            }
            let mut cs = (1 + random(4)).min(width - c);
            let mut rs = (1 + random(4)).min(height - r);
            let free = |cs: usize, rs: usize, used: &Vec<Vec<bool>>| {
                (r..r + rs).all(|y| (c..c + cs).all(|x| !used[y][x]))
            };
            while !free(cs, rs, &used) {
                if cs > 1 {
                    cs -= 1;
                } else {
                    rs -= 1;
                }
            }
            cells.push((format!("S{seed}R{r}C{c}"), cs, rs));
            for row in used.iter_mut().skip(r).take(rs) {
                for slot in row.iter_mut().skip(c).take(cs) {
                    *slot = true;
                }
            }
        }
        rows.push(cells);
    }
    rows
}

fn generated_rectangular_merged_selections(mime: &'static str) {
    let mut covered = 0;
    for seed in 0..80u32 {
        let spec = rectangle(seed);
        let names: Vec<String> = spec.iter().flatten().map(|s| s.0.clone()).collect();
        let source = build(spec.clone());
        for pair in 0..3usize {
            let a = names[(seed as usize + pair) % names.len()].clone();
            let f = names[(names.len() - 1 + pair * 3) % names.len()].clone();
            select(&source, &a, &f);
            let (a2, f2, spec2) = (a.clone(), f.clone(), spec.clone());
            let (expected, newly_covered) = source
                .read(move || {
                    let (map, am, fm) = compute_table_map_skip_cell_check(
                        &table(),
                        Some(&cell(&a2)),
                        Some(&cell(&f2)),
                    )
                    .unwrap();
                    let b = compute_table_cell_rect_boundary(&map, &am.unwrap(), &fm.unwrap());
                    // Trailing rows covered only by row spans stay out of a
                    // copy, as before: the copy ends at the last row with a
                    // cell of its own.
                    let mut last_row = b.min_row;
                    for (r, cells) in map.iter().enumerate().take(b.max_row + 1).skip(b.min_row) {
                        let columns = &cells[b.min_column..=b.max_column];
                        if columns.iter().any(|v| v.as_ref().unwrap().start_row == r) {
                            last_row = r;
                        }
                    }
                    let mut grid: Vec<Vec<String>> = Vec::new();
                    let mut covered = 0;
                    for r in b.min_row..=last_row {
                        grid.push(
                            (b.min_column..=b.max_column)
                                .map(|c| map[r][c].as_ref().unwrap().cell.get_text_content())
                                .collect(),
                        );
                        if spec2[r].is_empty() {
                            covered += 1;
                        }
                    }
                    (grid, covered)
                })
                .unwrap();
            covered += newly_covered;
            let target = build(if pair == 0 {
                self::spec(&[&["KEEP0", "START"]])
            } else {
                (0..7)
                    .map(|r| (0..7).map(|c| (format!("KEEP{r}:{c}"), 1, 1)).collect())
                    .collect()
            });
            paste(
                &source,
                &target,
                &a,
                &f,
                if pair == 0 { "START" } else { "KEEP1:1" },
                None,
                mime,
            );
            let context = format!("{a} {f} pair={pair} seed={seed} {spec:?}");
            target
                .read(|| {
                    let (map, _, _) =
                        compute_table_map_skip_cell_check(&table(), None, None).unwrap();
                    let start_row = if pair == 0 { 0 } else { 1 };
                    for (r, cells) in map.iter().enumerate() {
                        for (c, value) in cells.iter().enumerate() {
                            let pasted = r
                                .checked_sub(start_row)
                                .zip(c.checked_sub(1))
                                .and_then(|(pr, pc)| expected.get(pr)?.get(pc).cloned());
                            let wanted = pasted.unwrap_or_else(|| {
                                if pair == 0 {
                                    if r == 0 && c == 0 {
                                        "KEEP0".to_owned()
                                    } else {
                                        String::new()
                                    }
                                } else {
                                    format!("KEEP{r}:{c}")
                                }
                            });
                            assert_eq!(
                                value.as_ref().unwrap().cell.get_text_content(),
                                wanted,
                                "r={r} c={c} {context}"
                            );
                        }
                    }
                    assert_eq!(map.len(), if pair == 0 { expected.len() } else { 7 });
                    assert_eq!(
                        map[0].len(),
                        if pair == 0 { expected[0].len() + 1 } else { 7 }
                    );
                })
                .unwrap();
            target.dispose();
        }
        source.dispose();
    }
    assert!(covered > 0);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::generated rectangular merged selections keep coordinates when pasted or grown (application/x-lexical-editor)
#[test]
fn generated_rectangular_merged_selections_keep_coordinates_when_pasted_or_grown_lexical() {
    generated_rectangular_merged_selections(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::generated rectangular merged selections keep coordinates when pasted or grown (text/html)
#[test]
fn generated_rectangular_merged_selections_keep_coordinates_when_pasted_or_grown_html() {
    generated_rectangular_merged_selections(HTML);
}

fn covered_row_height_and_direction_survive_export(mime: &'static str) {
    let editor = build(covered());
    editor
        .update(
            || {
                let row = table().get_child_at_index(1).expect("a row");
                row.set_row_height(Some(47.0));
                row.set_direction(Some(Direction::Rtl));
                Ok(())
            },
            discrete(),
        )
        .unwrap();
    select(&editor, "A", "F");
    let data = copied(&editor, mime);
    if mime == LEXICAL {
        let json = crate::json::parse(&data).unwrap();
        let nodes = json.get("nodes").and_then(Value::as_array).unwrap();
        let rows = nodes[0].get("children").and_then(Value::as_array).unwrap();
        assert_eq!(rows.len(), 3);
        let row = &rows[1];
        assert_eq!(
            row.get("children").and_then(Value::as_array).map(Vec::len),
            Some(0)
        );
        assert_eq!(row.get("direction").and_then(Value::as_str), Some("rtl"));
        assert_eq!(row.get("height").and_then(Value::as_f64), Some(47.0));
    } else {
        let rows = parse_from_string(&data).query_selector_all("tr").unwrap();
        assert_eq!(rows.len(), 3);
        assert_eq!(rows[1].style().get_property_value("height"), "47px");
        assert_eq!(rows[1].get_attribute("dir").as_deref(), Some("rtl"));
        assert_eq!(rows[1].children().len(), 0);
    }
    editor.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered row height and direction survive selected DOM/JSON export (application/x-lexical-editor)
#[test]
fn covered_row_height_and_direction_survive_selected_export_lexical() {
    covered_row_height_and_direction_survive_export(LEXICAL);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered row height and direction survive selected DOM/JSON export (text/html)
#[test]
fn covered_row_height_and_direction_survive_selected_export_html() {
    covered_row_height_and_direction_survive_export(HTML);
}

fn replaces_a_merged_target(mime: &'static str, table_selection: bool) {
    let source = build(covered());
    let mut target_spec = spec(&[
        &["K00", "K01", "K02", "K03"],
        &["K10"],
        &["K20", "K23"],
        &["K30", "K33"],
        &["K40", "K41", "K42", "K43"],
    ]);
    target_spec[1].extend([("OLD".to_owned(), 2, 3), ("K13".to_owned(), 1, 1)]);
    let target = build(target_spec);
    paste(
        &source,
        &target,
        "A",
        "F",
        "OLD",
        table_selection.then_some("OLD"),
        mime,
    );
    assert_eq!(
        target.read(texts).unwrap(),
        [
            vec!["K00", "K01", "K02", "K03"],
            vec!["K10", "A", "B", "K13"],
            vec!["K20", "K23"],
            vec!["K30", "E", "F", "K33"],
            vec!["K40", "K41", "K42", "K43"],
        ]
    );
    let all_attached = target
        .read(|| {
            get_selection()
                .unwrap()
                .get_nodes()
                .unwrap()
                .iter()
                .all(NodeRef::is_attached)
        })
        .unwrap();
    assert!(all_attached);
    source.dispose();
    target.dispose();
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered-row rectangle replaces a merged target without touching its neighbors (application/x-lexical-editor, tableSelection=false)
#[test]
fn covered_row_rectangle_replaces_a_merged_target_lexical_range() {
    replaces_a_merged_target(LEXICAL, false);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered-row rectangle replaces a merged target without touching its neighbors (application/x-lexical-editor, tableSelection=true)
#[test]
fn covered_row_rectangle_replaces_a_merged_target_lexical_table() {
    replaces_a_merged_target(LEXICAL, true);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered-row rectangle replaces a merged target without touching its neighbors (text/html, tableSelection=false)
#[test]
fn covered_row_rectangle_replaces_a_merged_target_html_range() {
    replaces_a_merged_target(HTML, false);
}

// upstream: lexical-table/src/__tests__/unit/TableSelectionCoveredRows.test.ts::covered-row rectangle replaces a merged target without touching its neighbors (text/html, tableSelection=true)
#[test]
fn covered_row_rectangle_replaces_a_merged_target_html_table() {
    replaces_a_merged_target(HTML, true);
}
