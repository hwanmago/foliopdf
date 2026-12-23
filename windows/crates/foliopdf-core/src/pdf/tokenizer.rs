use std::collections::HashMap;
use std::io::{Read, Write};

use flate2::read::ZlibDecoder;
use flate2::write::ZlibEncoder;
use flate2::Compression;
use regex::Regex;

/// Lightweight pure-Rust PDF binary object parser and classic xref table rebuilder
/// for flat normalized PDFs (with optional `lopdf` conversion fallback for xref streams).
#[derive(Debug, Clone)]
pub struct IndirectObject {
    pub number: usize,
    pub generation: usize,
    pub dictionary_text: String,
    pub stream_data: Option<Vec<u8>>,
    pub has_stream: bool,
    pub non_stream_body: Vec<u8>,
}

#[derive(Debug, Clone)]
pub struct ParsedDocument {
    pub header: Vec<u8>,
    pub objects: HashMap<usize, IndirectObject>,
    pub object_order: Vec<usize>,
    pub trailer_dict_text: String,
}

pub fn parse_document(data: &[u8]) -> Option<ParsedDocument> {
    if let Some(doc) = parse_classic_document(data) {
        return Some(doc);
    }
    // Fallback: normalize PDF 1.5+ xref/object streams into a classic PDF via lopdf.
    let mut lo = lopdf::Document::load_mem(data).ok()?;
    lo.decompress();
    let mut classic = Vec::new();
    lo.save_to(&mut classic).ok()?;
    parse_classic_document(&classic)
}

fn parse_classic_document(bytes: &[u8]) -> Option<ParsedDocument> {
    let byte_string: String = bytes.iter().map(|&b| b as char).collect();

    let header_end = find_first_line_end(bytes, 0, bytes.len().min(16));
    let mut header_data = bytes[..header_end].to_vec();
    if header_data.last() != Some(&b'\n') {
        header_data.push(b'\n');
    }
    if header_end < bytes.len() && bytes[header_end] == b'%' {
        let bin_end = find_first_line_end(bytes, header_end, header_end);
        header_data = bytes[..bin_end].to_vec();
        if header_data.last() != Some(&b'\n') {
            header_data.push(b'\n');
        }
    }

    let trailer_dict = extract_trailer_dictionary(&byte_string)?;

    let mut objects = HashMap::new();
    let mut order = Vec::new();
    let end_obj = b"endobj";
    let stream_tok = b"stream";
    let end_stream = b"endstream";
    let xref_tok = b"xref";

    // Sequential object scanner: advances past raw stream payloads so binary data
    // containing `N G obj` never produces bogus parsed objects.
    let mut cursor = header_data.len().min(bytes.len());
    let total = bytes.len();
    while cursor < total {
        while cursor < total && is_pdf_space(bytes[cursor]) {
            cursor += 1;
        }
        if cursor >= total {
            break;
        }
        if bytes[cursor] == b'%' {
            while cursor < total && bytes[cursor] != b'\n' && bytes[cursor] != b'\r' {
                cursor += 1;
            }
            continue;
        }
        if cursor + xref_tok.len() <= total && matches_at(bytes, xref_tok, cursor) {
            break;
        }
        if let Some((obj_num, gen_num, body_start)) = parse_object_header(bytes, cursor) {
            let (parsed, next_cursor) =
                parse_object_body(bytes, body_start, obj_num, gen_num, end_obj, stream_tok, end_stream);
            if let Some(obj) = parsed {
                if !objects.contains_key(&obj_num) {
                    order.push(obj_num);
                }
                objects.insert(obj_num, obj);
            }
            cursor = next_cursor.max(body_start + 1);
            continue;
        }
        while cursor < total && bytes[cursor] != b'\n' && bytes[cursor] != b'\r' {
            cursor += 1;
        }
    }

    Some(ParsedDocument {
        header: header_data,
        objects,
        object_order: order,
        trailer_dict_text: trailer_dict,
    })
}

pub fn next_available_object_number(doc: &ParsedDocument) -> usize {
    doc.object_order.iter().copied().max().unwrap_or(0) + 1
}

pub fn append_object(obj: IndirectObject, doc: &mut ParsedDocument) {
    if !doc.objects.contains_key(&obj.number) {
        doc.object_order.push(obj.number);
    }
    doc.objects.insert(obj.number, obj);
}

pub fn adding_xobject_entry(name: &str, ref_num: usize, resources_dict: &str) -> String {
    let entry = format!(" /{name} {ref_num} 0 R ");
    if let Some(inline_xobj) = extract_inline_dictionary("/XObject", resources_dict) {
        if let Some(close_pos) = inline_xobj.rfind(">>") {
            let mut updated = inline_xobj.clone();
            updated.insert_str(close_pos, &entry);
            return resources_dict.replacen(&inline_xobj, &updated, 1);
        }
    }
    if let Some(close_pos) = resources_dict.rfind(">>") {
        let mut updated = resources_dict.to_string();
        updated.insert_str(close_pos, &format!(" /XObject <<{entry}>> "));
        return updated;
    }
    resources_dict.to_string()
}

pub fn serialize_document(doc: &ParsedDocument) -> Vec<u8> {
    let mut out = doc.header.clone();
    let mut offsets: HashMap<usize, usize> = HashMap::new();
    let max_obj = doc.object_order.iter().copied().max().unwrap_or(0);

    for &obj_num in &doc.object_order {
        let Some(obj) = doc.objects.get(&obj_num) else {
            continue;
        };
        offsets.insert(obj_num, out.len());
        out.extend_from_slice(format!("{} {} obj\n", obj.number, obj.generation).as_bytes());
        if obj.has_stream {
            if let Some(ref stream_bytes) = obj.stream_data {
                let updated_dict = replacing_length(&obj.dictionary_text, stream_bytes.len());
                out.extend_from_slice(updated_dict.as_bytes());
                out.extend_from_slice(b"\nstream\n");
                out.extend_from_slice(stream_bytes);
                out.extend_from_slice(b"\nendstream\nendobj\n");
                continue;
            }
        }
        out.extend_from_slice(&obj.non_stream_body);
        if out.last() != Some(&b'\n') {
            out.push(b'\n');
        }
        out.extend_from_slice(b"endobj\n");
    }

    let xref_offset = out.len();
    let table_size = max_obj + 1;
    out.extend_from_slice(format!("xref\n0 {table_size}\n").as_bytes());
    out.extend_from_slice(b"0000000000 65535 f \n");
    for idx in 1..table_size {
        if let Some(&offset) = offsets.get(&idx) {
            out.extend_from_slice(format!("{offset:010} 00000 n \n").as_bytes());
        } else {
            out.extend_from_slice(b"0000000000 65535 f \n");
        }
    }

    let trailer = updating_trailer_size(&doc.trailer_dict_text, table_size);
    out.extend_from_slice(
        format!("trailer\n{trailer}\nstartxref\n{xref_offset}\n%%EOF\n").as_bytes(),
    );
    out
}

pub fn decode_stream_data(obj: &IndirectObject) -> Option<Vec<u8>> {
    let raw = obj.stream_data.as_deref()?;
    let Some(filters) = parse_filter_names(&obj.dictionary_text) else {
        return Some(raw.to_vec());
    };
    if filters.is_empty() {
        return Some(raw.to_vec());
    }
    if filters.len() == 1 && filters[0] == "FlateDecode" {
        if obj.dictionary_text.contains("/Predictor") {
            return None;
        }
        let mut decoder = ZlibDecoder::new(raw);
        let mut out = Vec::new();
        decoder.read_to_end(&mut out).ok()?;
        return Some(out);
    }
    None
}

pub fn encode_stream_data(plain: &[u8], obj: &mut IndirectObject) {
    let filters = parse_filter_names(&obj.dictionary_text).unwrap_or_default();
    if filters.len() == 1
        && filters[0] == "FlateDecode"
        && !obj.dictionary_text.contains("/Predictor")
    {
        if let Ok(compressed) = deflate_zlib(plain) {
            obj.stream_data = Some(compressed);
        } else {
            obj.dictionary_text = removing_filter_key(&obj.dictionary_text);
            obj.stream_data = Some(plain.to_vec());
        }
    } else {
        obj.dictionary_text = removing_filter_key(&obj.dictionary_text);
        obj.stream_data = Some(plain.to_vec());
    }
    let len = obj.stream_data.as_ref().map_or(0, |s| s.len());
    obj.dictionary_text = replacing_length(&obj.dictionary_text, len);
}

fn deflate_zlib(data: &[u8]) -> std::io::Result<Vec<u8>> {
    let mut encoder = ZlibEncoder::new(Vec::new(), Compression::default());
    encoder.write_all(data)?;
    encoder.finish()
}

fn parse_filter_names(dict: &str) -> Option<Vec<String>> {
    let arr_re = Regex::new(r"/Filter\s*\[([^\]]*)\]").ok()?;
    if let Some(cap) = arr_re.captures(dict) {
        let inner = cap.get(1)?.as_str();
        let name_re = Regex::new(r"/([A-Za-z0-9_]+)").ok()?;
        let names = name_re
            .captures_iter(inner)
            .filter_map(|c| c.get(1).map(|m| m.as_str().to_string()))
            .collect();
        return Some(names);
    }
    let single_re = Regex::new(r"/Filter\s*/([A-Za-z0-9_]+)").ok()?;
    if let Some(cap) = single_re.captures(dict) {
        return Some(vec![cap.get(1)?.as_str().to_string()]);
    }
    None
}

pub fn extract_first_ref(key: &str, dict: &str) -> Option<usize> {
    let pat = format!(r"{}\s+(\d+)\s+\d+\s+R", regex::escape(key));
    let re = Regex::new(&pat).ok()?;
    re.captures(dict)?.get(1)?.as_str().parse().ok()
}

pub fn extract_all_refs(text: &str) -> Vec<usize> {
    let Ok(re) = Regex::new(r"(\d+)\s+\d+\s+R") else {
        return Vec::new();
    };
    re.captures_iter(text)
        .filter_map(|c| c.get(1).and_then(|m| m.as_str().parse().ok()))
        .collect()
}

pub fn extract_inline_dictionary(key: &str, dict: &str) -> Option<String> {
    let key_pos = dict.find(key)?;
    let after = &dict[key_pos + key.len()..];
    // Bail if key points directly to an indirect reference instead of an inline dict.
    let trimmed = after.trim_start();
    if !trimmed.starts_with("<<") {
        return None;
    }
    let start_rel = after.find("<<")?;
    let start = key_pos + key.len() + start_rel;
    extract_balanced_dict(&dict[start..]).map(|s| s.to_string())
}

pub fn extract_number_array(key: &str, dict: &str) -> Option<Vec<f64>> {
    let pat = format!(r"{}\s*\[\s*([^\]]+)\]", regex::escape(key));
    let re = Regex::new(&pat).ok()?;
    let inner = re.captures(dict)?.get(1)?.as_str();
    let vals: Vec<f64> = inner
        .split_whitespace()
        .filter_map(|s| s.parse().ok())
        .collect();
    if vals.is_empty() {
        None
    } else {
        Some(vals)
    }
}

fn extract_balanced_dict(text: &str) -> Option<&str> {
    let bytes = text.as_bytes();
    if bytes.len() < 2 || bytes[0] != b'<' || bytes[1] != b'<' {
        return None;
    }
    let mut depth = 0usize;
    let mut i = 0;
    while i + 1 < bytes.len() {
        if bytes[i] == b'<' && bytes[i + 1] == b'<' {
            depth += 1;
            i += 2;
        } else if bytes[i] == b'>' && bytes[i + 1] == b'>' {
            depth -= 1;
            if depth == 0 {
                return Some(&text[..i + 2]);
            }
            i += 2;
        } else {
            i += 1;
        }
    }
    None
}

fn parse_object_header(bytes: &[u8], start: usize) -> Option<(usize, usize, usize)> {
    let total = bytes.len();
    let mut i = start;
    if i >= total || !bytes[i].is_ascii_digit() {
        return None;
    }
    let mut obj_num = 0usize;
    while i < total && bytes[i].is_ascii_digit() {
        obj_num = obj_num.checked_mul(10)?.checked_add((bytes[i] - b'0') as usize)?;
        i += 1;
    }
    if i >= total || !is_pdf_space(bytes[i]) {
        return None;
    }
    while i < total && is_pdf_space(bytes[i]) {
        i += 1;
    }
    if i >= total || !bytes[i].is_ascii_digit() {
        return None;
    }
    let mut gen_num = 0usize;
    while i < total && bytes[i].is_ascii_digit() {
        gen_num = gen_num.checked_mul(10)?.checked_add((bytes[i] - b'0') as usize)?;
        i += 1;
    }
    if i >= total || !is_pdf_space(bytes[i]) {
        return None;
    }
    while i < total && is_pdf_space(bytes[i]) {
        i += 1;
    }
    if i + 3 > total || &bytes[i..i + 3] != b"obj" {
        return None;
    }
    if i + 3 < total && !is_pdf_space(bytes[i + 3]) {
        return None;
    }
    let mut body_start = i + 3;
    while body_start < total && matches!(bytes[body_start], b' ' | b'\t' | b'\r' | b'\n') {
        body_start += 1;
    }
    Some((obj_num, gen_num, body_start))
}

fn parse_object_body(
    bytes: &[u8],
    body_start: usize,
    obj_num: usize,
    gen_num: usize,
    end_obj: &[u8],
    stream_tok: &[u8],
    end_stream: &[u8],
) -> (Option<IndirectObject>, usize) {
    let Some(stream_pos) = find_subsequence(bytes, stream_tok, body_start, Some(end_obj)) else {
        let Some(end_obj_pos) = find_subsequence(bytes, end_obj, body_start, None) else {
            return (None, body_start + 1);
        };
        let raw_body = trim_trailing_space(&bytes[body_start..end_obj_pos]);
        let dict_text: String = raw_body.iter().map(|&b| b as char).collect();
        return (
            Some(IndirectObject {
                number: obj_num,
                generation: gen_num,
                dictionary_text: dict_text,
                stream_data: None,
                has_stream: false,
                non_stream_body: raw_body.to_vec(),
            }),
            end_obj_pos + end_obj.len(),
        );
    };

    let dict_slice = trim_trailing_space(&bytes[body_start..stream_pos]);
    let dict_text: String = dict_slice.iter().map(|&b| b as char).collect();
    let mut data_start = stream_pos + stream_tok.len();
    if data_start < bytes.len() && bytes[data_start] == b'\r' {
        data_start += 1;
    }
    if data_start < bytes.len() && bytes[data_start] == b'\n' {
        data_start += 1;
    }

    let mut data_end = None;
    let mut after_stream = data_start;
    if let Some(declared_len) = extract_direct_length(&dict_text) {
        if let Some(probe_start) = data_start.checked_add(declared_len) {
            if probe_start <= bytes.len() {
                let mut probe = probe_start;
                while probe < bytes.len() && matches!(bytes[probe], b'\r' | b'\n' | b' ') {
                    probe += 1;
                }
                if probe + end_stream.len() <= bytes.len() && matches_at(bytes, end_stream, probe) {
                    data_end = Some(probe_start);
                    after_stream = probe + end_stream.len();
                }
            }
        }
    }
    if data_end.is_none() {
        if let Some(found_end) = find_subsequence(bytes, end_stream, data_start, None) {
            let mut end = found_end;
            if end > data_start && bytes[end - 1] == b'\n' {
                end -= 1;
            }
            if end > data_start && bytes[end - 1] == b'\r' {
                end -= 1;
            }
            data_end = Some(end);
            after_stream = found_end + end_stream.len();
        }
    }

    let Some(resolved_end) = data_end.filter(|&e| e >= data_start) else {
        return (None, body_start + 1);
    };
    let next_cursor = find_subsequence(bytes, end_obj, after_stream, None)
        .map(|p| p + end_obj.len())
        .unwrap_or(after_stream);

    (
        Some(IndirectObject {
            number: obj_num,
            generation: gen_num,
            dictionary_text: dict_text,
            stream_data: Some(bytes[data_start..resolved_end].to_vec()),
            has_stream: true,
            non_stream_body: Vec::new(),
        }),
        next_cursor,
    )
}

fn extract_direct_length(dict: &str) -> Option<usize> {
    let re = Regex::new(r"/Length\s+(\d+)").ok()?;
    let cap = re.captures(dict)?;
    let full = cap.get(0)?;
    let tail = &dict[full.end()..];
    // Ensure it is not an indirect reference like `/Length 12 0 R`.
    let ref_tail = Regex::new(r"^\s+\d+\s+R").ok()?;
    if ref_tail.is_match(tail) {
        return None;
    }
    cap.get(1)?.as_str().parse().ok()
}

fn replacing_length(dict: &str, length: usize) -> String {
    if let Ok(re) = Regex::new(r"/Length\s+\d+(?:\s+\d+\s+R)?") {
        if re.is_match(dict) {
            return re
                .replace(dict, format!("/Length {length}").as_str())
                .into_owned();
        }
    }
    if let Some(pos) = dict.rfind(">>") {
        let mut copy = dict.to_string();
        copy.insert_str(pos, &format!(" /Length {length} "));
        return copy;
    }
    dict.to_string()
}

fn removing_filter_key(dict: &str) -> String {
    let mut out = dict.to_string();
    for pat in [r"/Filter\s*\[[^\]]*\]", r"/Filter\s*/[A-Za-z0-9_]+"] {
        if let Ok(re) = Regex::new(pat) {
            out = re.replace_all(&out, "").into_owned();
        }
    }
    out
}

fn updating_trailer_size(dict: &str, size: usize) -> String {
    if let Ok(re) = Regex::new(r"/Size\s+\d+") {
        return re.replace(dict, format!("/Size {size}").as_str()).into_owned();
    }
    dict.to_string()
}

fn extract_trailer_dictionary(text: &str) -> Option<String> {
    let pos = text.rfind("trailer")?;
    let tail = &text[pos + "trailer".len()..];
    let start = tail.find("<<")?;
    extract_balanced_dict(&tail[start..]).map(|s| s.to_string())
}

fn find_first_line_end(bytes: &[u8], start: usize, fallback: usize) -> usize {
    for i in start..bytes.len() {
        if bytes[i] == b'\n' {
            return i + 1;
        }
        if bytes[i] == b'\r' {
            return if i + 1 < bytes.len() && bytes[i + 1] == b'\n' {
                i + 2
            } else {
                i + 1
            };
        }
    }
    fallback
}

fn find_subsequence(
    haystack: &[u8],
    needle: &[u8],
    start: usize,
    stop_before: Option<&[u8]>,
) -> Option<usize> {
    if needle.is_empty() || start + needle.len() > haystack.len() {
        return None;
    }
    let limit = haystack.len() - needle.len();
    let mut i = start;
    while i <= limit {
        if let Some(stop) = stop_before {
            if i + stop.len() <= haystack.len() && matches_at(haystack, stop, i) {
                return None;
            }
        }
        if matches_at(haystack, needle, i) {
            if needle == b"stream"
                && i >= 3
                && haystack[i - 3] == b'e'
                && haystack[i - 2] == b'n'
                && haystack[i - 1] == b'd'
            {
                i += 1;
                continue;
            }
            let after = i + needle.len();
            if after < haystack.len()
                && !is_pdf_space(haystack[after])
                && needle != b"endobj"
                && needle != b"endstream"
            {
                i += 1;
                continue;
            }
            return Some(i);
        }
        i += 1;
    }
    None
}

#[inline]
fn matches_at(haystack: &[u8], needle: &[u8], index: usize) -> bool {
    haystack[index..].starts_with(needle)
}

#[inline]
fn is_pdf_space(b: u8) -> bool {
    matches!(b, 0x0A | 0x0D | 0x20 | 0x09 | 0x00 | 0x0C)
}

fn trim_trailing_space(slice: &[u8]) -> &[u8] {
    let mut end = slice.len();
    while end > 0 && is_pdf_space(slice[end - 1]) {
        end -= 1;
    }
    &slice[..end]
}
