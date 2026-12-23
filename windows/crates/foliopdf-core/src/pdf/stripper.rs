use std::collections::{HashMap, HashSet};

use regex::Regex;

use crate::models::Rect;
use crate::pdf::lexer::{self, StreamToken};
use crate::pdf::stripper_bounds::{
    estimate_text_operator_bounds, last_six_f64, last_two_f64, Affine,
};
use crate::pdf::tokenizer::{self, IndirectObject, ParsedDocument};

#[derive(Debug, Clone, Copy)]
struct GraphicsState {
    ctm: Affine,
    font_size: f64,
    leading: f64,
    rise: f64,
}

impl GraphicsState {
    fn new(ctm: Affine) -> Self {
        Self {
            ctm,
            font_size: 12.0,
            leading: 0.0,
            rise: 0.0,
        }
    }
}

#[derive(Debug, Clone, Copy)]
pub struct StripReport {
    pub stripped_operator_count: usize,
    pub visited_stream_count: usize,
}

/// Parses PDF content streams, tracks graphics state (`q`/`Q`/`cm`) and text state
/// (`BT`/`ET`/`Tm`/`Td`/`TD`/`T*`/`TL`), recursively traverses Form XObjects (`/Do`),
/// clones shared Form XObjects on modification, and strips text-showing operators
/// (`Tj`/`TJ`/`'`/`"`) overlapping any target region.
pub struct ContentStreamTextStripper;

impl ContentStreamTextStripper {
    pub fn strip_text(pdf_data: &[u8], regions: &[Rect]) -> Option<(Vec<u8>, StripReport)> {
        if regions.is_empty() {
            return Some((
                pdf_data.to_vec(),
                StripReport {
                    stripped_operator_count: 0,
                    visited_stream_count: 0,
                },
            ));
        }

        let mut doc = tokenizer::parse_document(pdf_data)?;
        let expanded: Vec<Rect> = regions.iter().map(|r| r.inset_by(-3.0, -3.0)).collect();

        let page_obj = doc.objects.values().find(|o| is_page_object(o))?.clone();
        let resources = resolve_resources_dict(&page_obj, &doc);
        let content_refs = resolve_content_refs(&page_obj, &doc);
        if content_refs.is_empty() {
            return Some((
                pdf_data.to_vec(),
                StripReport {
                    stripped_operator_count: 0,
                    visited_stream_count: 0,
                },
            ));
        }

        let mut stripped_count = 0usize;
        let mut visited_count = 0usize;
        let mut active_stack = HashSet::new();
        let mut updated_resources = resources;
        let mut resources_changed = false;

        for content_ref in content_refs {
            let Some(mut content_obj) = doc.objects.get(&content_ref).cloned() else {
                continue;
            };
            let Some(plain) = tokenizer::decode_stream_data(&content_obj) else {
                return None;
            };
            visited_count += 1;
            let res = strip_stream_bytes(
                &plain,
                Affine::IDENTITY,
                &updated_resources,
                &mut doc,
                &expanded,
                &mut active_stack,
            )?;
            stripped_count += res.stripped_count;
            visited_count += res.nested_visited;
            if let Some(new_res) = res.updated_resources {
                updated_resources = new_res;
                resources_changed = true;
            }
            tokenizer::encode_stream_data(&res.output_bytes, &mut content_obj);
            doc.objects.insert(content_ref, content_obj);
        }

        if resources_changed {
            apply_updated_resources(&updated_resources, page_obj.number, &mut doc);
        }

        Some((
            tokenizer::serialize_document(&doc),
            StripReport {
                stripped_operator_count: stripped_count,
                visited_stream_count: visited_count,
            },
        ))
    }
}

struct StripStreamResult {
    output_bytes: Vec<u8>,
    stripped_count: usize,
    nested_visited: usize,
    updated_resources: Option<String>,
}

fn strip_stream_bytes(
    bytes: &[u8],
    initial_ctm: Affine,
    resources_dict: &str,
    doc: &mut ParsedDocument,
    regions: &[Rect],
    active_stack: &mut HashSet<usize>,
) -> Option<StripStreamResult> {
    let tokens = lexer::tokenize(bytes);
    let xobject_map = resolve_xobject_map(resources_dict, doc);

    let mut state_stack = Vec::new();
    let mut state = GraphicsState::new(initial_ctm);
    let mut text_matrix = Affine::IDENTITY;
    let mut text_line_matrix = Affine::IDENTITY;
    let mut pending: Vec<StreamToken> = Vec::new();
    let mut output = Vec::with_capacity(bytes.len());
    let mut stripped_count = 0usize;
    let mut nested_visited = 0usize;
    let mut current_resources = resources_dict.to_string();
    let mut resources_changed = false;

    for token in tokens {
        if !token.is_operator {
            pending.push(token);
            continue;
        }
        let op = token.text();
        let operands = std::mem::take(&mut pending);

        match op.as_str() {
            "q" => {
                state_stack.push(state);
                emit_op(&mut output, &operands, &token);
            }
            "Q" => {
                if let Some(restored) = state_stack.pop() {
                    state = restored;
                }
                emit_op(&mut output, &operands, &token);
            }
            "cm" => {
                if let Some(nums) = last_six_f64(&operands) {
                    let m = Affine {
                        a: nums[0],
                        b: nums[1],
                        c: nums[2],
                        d: nums[3],
                        tx: nums[4],
                        ty: nums[5],
                    };
                    state.ctm = m.concat(state.ctm);
                }
                emit_op(&mut output, &operands, &token);
            }
            "BT" => {
                text_matrix = Affine::IDENTITY;
                text_line_matrix = Affine::IDENTITY;
                emit_op(&mut output, &operands, &token);
            }
            "ET" => emit_op(&mut output, &operands, &token),
            "Tf" => {
                if operands.len() >= 2 {
                    if let Ok(size) = operands[operands.len() - 1].text().parse::<f64>() {
                        state.font_size = size.abs();
                    }
                }
                emit_op(&mut output, &operands, &token);
            }
            "TL" => {
                if let Some(last) = operands.last() {
                    if let Ok(leading) = last.text().parse::<f64>() {
                        state.leading = leading;
                    }
                }
                emit_op(&mut output, &operands, &token);
            }
            "Ts" => {
                if let Some(last) = operands.last() {
                    if let Ok(rise) = last.text().parse::<f64>() {
                        state.rise = rise;
                    }
                }
                emit_op(&mut output, &operands, &token);
            }
            "Tm" => {
                if let Some(nums) = last_six_f64(&operands) {
                    let m = Affine {
                        a: nums[0],
                        b: nums[1],
                        c: nums[2],
                        d: nums[3],
                        tx: nums[4],
                        ty: nums[5],
                    };
                    text_matrix = m;
                    text_line_matrix = m;
                }
                emit_op(&mut output, &operands, &token);
            }
            "Td" => {
                if let Some((tx, ty)) = last_two_f64(&operands) {
                    text_line_matrix = Affine::translation(tx, ty).concat(text_line_matrix);
                    text_matrix = text_line_matrix;
                }
                emit_op(&mut output, &operands, &token);
            }
            "TD" => {
                if let Some((tx, ty)) = last_two_f64(&operands) {
                    state.leading = -ty;
                    text_line_matrix = Affine::translation(tx, ty).concat(text_line_matrix);
                    text_matrix = text_line_matrix;
                }
                emit_op(&mut output, &operands, &token);
            }
            "T*" => {
                text_line_matrix =
                    Affine::translation(0.0, -state.leading).concat(text_line_matrix);
                text_matrix = text_line_matrix;
                emit_op(&mut output, &operands, &token);
            }
            "Tj" | "TJ" | "'" | "\"" => {
                if op == "'" || op == "\"" {
                    text_line_matrix =
                        Affine::translation(0.0, -state.leading).concat(text_line_matrix);
                    text_matrix = text_line_matrix;
                }
                let combined = text_matrix.concat(state.ctm);
                let op_rect = estimate_text_operator_bounds(
                    &operands,
                    combined,
                    state.font_size,
                    state.rise,
                );
                if regions.iter().any(|r| r.intersects(&op_rect)) {
                    stripped_count += 1;
                    if op == "'" || op == "\"" {
                        output.extend_from_slice(b"T*\n");
                    }
                } else {
                    emit_op(&mut output, &operands, &token);
                }
            }
            "Do" => {
                let mut form_target = None;
                if let Some(name_tok) = operands.last() {
                    let t = name_tok.text();
                    if let Some(name) = t.strip_prefix('/') {
                        if let Some(&ref_num) = xobject_map.get(name) {
                            if !active_stack.contains(&ref_num) {
                                if let Some(form_obj) = doc.objects.get(&ref_num).cloned() {
                                    if form_obj.has_stream
                                        && form_obj.dictionary_text.contains("/Form")
                                    {
                                        // Fail closed if a nested Form XObject cannot be decoded.
                                        let form_plain = tokenizer::decode_stream_data(&form_obj)?;
                                        form_target = Some((ref_num, form_obj, form_plain));
                                    }
                                }
                            }
                        }
                    }
                }

                if let Some((ref_num, form_obj, form_plain)) = form_target {
                    active_stack.insert(ref_num);
                    nested_visited += 1;

                    let form_matrix =
                        tokenizer::extract_number_array("/Matrix", &form_obj.dictionary_text)
                            .filter(|v| v.len() == 6)
                            .map(|v| Affine {
                                a: v[0],
                                b: v[1],
                                c: v[2],
                                d: v[3],
                                tx: v[4],
                                ty: v[5],
                            })
                            .unwrap_or(Affine::IDENTITY);
                    let nested_ctm = form_matrix.concat(state.ctm);
                    let nested_res = resolve_resources_dict(&form_obj, doc);
                    let used_res = if nested_res.is_empty() {
                        current_resources.clone()
                    } else {
                        nested_res.clone()
                    };
                    let nested = strip_stream_bytes(
                        &form_plain,
                        nested_ctm,
                        &used_res,
                        doc,
                        regions,
                        active_stack,
                    )?;
                    active_stack.remove(&ref_num);
                    stripped_count += nested.stripped_count;
                    nested_visited += nested.nested_visited;

                    if nested.stripped_count > 0 {
                        // Clone Form XObject so untouched `/Do` invocations remain intact.
                        let cloned_num = tokenizer::next_available_object_number(doc);
                        let cloned_name = format!("FolioClone{cloned_num}");
                        let mut cloned_obj = IndirectObject {
                            number: cloned_num,
                            generation: 0,
                            dictionary_text: form_obj.dictionary_text.clone(),
                            stream_data: form_obj.stream_data.clone(),
                            has_stream: true,
                            non_stream_body: Vec::new(),
                        };
                        tokenizer::encode_stream_data(&nested.output_bytes, &mut cloned_obj);
                        tokenizer::append_object(cloned_obj, doc);
                        if let Some(ref updated_nested_res) = nested.updated_resources {
                            if !nested_res.is_empty() {
                                apply_updated_resources(updated_nested_res, cloned_num, doc);
                            }
                        }

                        let indirect_xobj_ref =
                            tokenizer::extract_first_ref("/XObject", &current_resources);
                        let mut patched_indirect = false;
                        if let Some(xobj_ref) = indirect_xobj_ref {
                            if let Some(xobj_dict_obj) = doc.objects.get_mut(&xobj_ref) {
                                if !xobj_dict_obj.has_stream {
                                    if let Some(close_pos) =
                                        xobj_dict_obj.dictionary_text.rfind(">>")
                                    {
                                        xobj_dict_obj.dictionary_text.insert_str(
                                            close_pos,
                                            &format!(" /{cloned_name} {cloned_num} 0 R "),
                                        );
                                        xobj_dict_obj.non_stream_body =
                                            xobj_dict_obj.dictionary_text.as_bytes().to_vec();
                                        patched_indirect = true;
                                    }
                                }
                            }
                        }
                        if !patched_indirect {
                            current_resources = tokenizer::adding_xobject_entry(
                                &cloned_name,
                                cloned_num,
                                &current_resources,
                            );
                            resources_changed = true;
                        }

                        let mut rewritten = operands;
                        if let Some(last) = rewritten.last_mut() {
                            last.raw_bytes = format!("/{cloned_name}").into_bytes();
                            last.is_operator = false;
                        }
                        emit_op(&mut output, &rewritten, &token);
                    } else {
                        emit_op(&mut output, &operands, &token);
                    }
                } else {
                    emit_op(&mut output, &operands, &token);
                }
            }
            _ => emit_op(&mut output, &operands, &token),
        }
    }

    for operand in pending {
        output.extend_from_slice(&operand.raw_bytes);
        output.push(b' ');
    }

    Some(StripStreamResult {
        output_bytes: output,
        stripped_count,
        nested_visited,
        updated_resources: if resources_changed {
            Some(current_resources)
        } else {
            None
        },
    })
}

fn emit_op(output: &mut Vec<u8>, operands: &[StreamToken], op: &StreamToken) {
    for operand in operands {
        output.extend_from_slice(&operand.raw_bytes);
        output.push(b' ');
    }
    output.extend_from_slice(&op.raw_bytes);
    output.push(b'\n');
}

fn apply_updated_resources(new_resources: &str, owner_num: usize, doc: &mut ParsedDocument) {
    let Some(owner) = doc.objects.get(&owner_num).cloned() else {
        return;
    };
    if let Some(res_ref) = tokenizer::extract_first_ref("/Resources", &owner.dictionary_text) {
        if let Some(res_obj) = doc.objects.get_mut(&res_ref) {
            if !res_obj.has_stream {
                res_obj.dictionary_text = new_resources.to_string();
                res_obj.non_stream_body = new_resources.as_bytes().to_vec();
                return;
            }
        }
    }
    if let Some(inline) = tokenizer::extract_inline_dictionary("/Resources", &owner.dictionary_text)
    {
        if let Some(owner_mut) = doc.objects.get_mut(&owner_num) {
            owner_mut.dictionary_text =
                owner_mut.dictionary_text.replacen(&inline, new_resources, 1);
            if !owner_mut.has_stream {
                owner_mut.non_stream_body = owner_mut.dictionary_text.as_bytes().to_vec();
            }
        }
    }
}

fn is_page_object(obj: &IndirectObject) -> bool {
    if obj.has_stream {
        return false;
    }
    let d = &obj.dictionary_text;
    (d.contains("/Type /Page") && !d.contains("/Type /Pages"))
        || (d.contains("/Type/Page") && !d.contains("/Type/Pages"))
}

fn resolve_content_refs(page_obj: &IndirectObject, doc: &ParsedDocument) -> Vec<usize> {
    let dict = &page_obj.dictionary_text;
    if let Some(single_ref) = tokenizer::extract_first_ref("/Contents", dict) {
        if let Some(target) = doc.objects.get(&single_ref) {
            if !target.has_stream {
                return tokenizer::extract_all_refs(&target.dictionary_text);
            }
        }
        return vec![single_ref];
    }
    if let Some(pos) = dict.find("/Contents") {
        let after = &dict[pos + "/Contents".len()..];
        if let (Some(open), Some(close)) = (after.find('['), after.find(']')) {
            if open < close {
                return tokenizer::extract_all_refs(&after[open + 1..close]);
            }
        }
    }
    Vec::new()
}

fn resolve_resources_dict(obj: &IndirectObject, doc: &ParsedDocument) -> String {
    let dict = &obj.dictionary_text;
    if let Some(r) = tokenizer::extract_first_ref("/Resources", dict) {
        if let Some(target) = doc.objects.get(&r) {
            return target.dictionary_text.clone();
        }
    }
    tokenizer::extract_inline_dictionary("/Resources", dict).unwrap_or_default()
}

fn resolve_xobject_map(resources_dict: &str, doc: &ParsedDocument) -> HashMap<String, usize> {
    let xobj_dict = if let Some(r) = tokenizer::extract_first_ref("/XObject", resources_dict) {
        doc.objects
            .get(&r)
            .map(|o| o.dictionary_text.clone())
            .unwrap_or_default()
    } else {
        tokenizer::extract_inline_dictionary("/XObject", resources_dict).unwrap_or_default()
    };
    if xobj_dict.is_empty() {
        return HashMap::new();
    }
    let Ok(re) = Regex::new(r"/([^\s/<>\[\]()]+)\s+(\d+)\s+\d+\s+R") else {
        return HashMap::new();
    };
    let mut map = HashMap::new();
    for cap in re.captures_iter(&xobj_dict) {
        if let (Some(name), Some(ref_str)) = (cap.get(1), cap.get(2)) {
            if let Ok(ref_num) = ref_str.as_str().parse::<usize>() {
                map.insert(name.as_str().to_string(), ref_num);
            }
        }
    }
    map
}
