use regex::Regex;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::fs::{self, File};
use std::io::Read;
use std::os::raw::c_char;
use std::path::Path;
use std::time::Instant;
use zip::ZipArchive;

#[derive(Debug, Deserialize)]
struct BookInput {
    id: String,
    tag: String,
    title: String,
    path: String,
}

#[derive(Debug, Deserialize)]
struct ExtractRequest {
    books: Vec<BookInput>,
    keywords: Vec<String>,
    #[serde(default)]
    dialogue_only: bool,
    #[serde(default)]
    whole_word: bool,
    #[serde(default = "default_context")]
    context_paragraphs: usize,
    #[serde(default = "default_max_scenes")]
    max_scenes: usize,
}

fn default_context() -> usize {
    1
}

fn default_max_scenes() -> usize {
    450
}

#[derive(Debug, Serialize)]
struct ParagraphOut {
    text: String,
    is_hit: bool,
    highlights: Vec<[usize; 2]>,
}

#[derive(Debug, Serialize)]
struct SceneOut {
    id: String,
    book_id: String,
    book_tag: String,
    book_title: String,
    book_path: String,
    chapter_index: usize,
    total_chapters: usize,
    chapter_title: String,
    match_paragraph_index: usize,
    start_paragraph_index: usize,
    end_paragraph_index: usize,
    hit_count: usize,
    paragraphs: Vec<ParagraphOut>,
}

#[derive(Debug, Deserialize)]
struct ChapterRequest {
    path: String,
    chapter_index: usize,
    #[serde(default)]
    keywords: Vec<String>,
    #[serde(default)]
    whole_word: bool,
}

#[derive(Debug, Serialize)]
struct ChapterResponse {
    ok: bool,
    chapter_index: usize,
    total_chapters: usize,
    chapter_title: String,
    paragraphs: Vec<ParagraphOut>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

#[derive(Debug, Serialize)]
struct ExtractResponse {
    ok: bool,
    elapsed_ms: f64,
    total_chapters: usize,
    total_mentions: usize,
    scenes: Vec<SceneOut>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

#[derive(Debug, Serialize)]
struct InspectResponse {
    ok: bool,
    chapters: usize,
    words: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
}

#[derive(Debug)]
struct Chapter {
    title: String,
    paragraphs: Vec<String>,
}

fn into_c_string(s: String) -> *mut c_char {
    let clean = s.replace('\0', "");
    match CString::new(clean) {
        Ok(c) => c.into_raw(),
        Err(_) => CString::new("{\"ok\":false,\"error\":\"CString error\"}")
            .unwrap()
            .into_raw(),
    }
}

#[no_mangle]
pub extern "C" fn tella_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

#[no_mangle]
pub extern "C" fn tella_inspect_file(path_ptr: *const c_char) -> *mut c_char {
    if path_ptr.is_null() {
        return into_c_string(
            serde_json::to_string(&InspectResponse {
                ok: false,
                chapters: 0,
                words: 0,
                title: None,
                error: Some("Null path pointer".to_string()),
            })
            .unwrap_or_default(),
        );
    }

    let path_str = unsafe { CStr::from_ptr(path_ptr) }.to_string_lossy().to_string();
    let resp = match parse_book_chapters(&path_str) {
        Ok((title, chapters)) => {
            let words: usize = chapters
                .iter()
                .flat_map(|c| c.paragraphs.iter())
                .map(|p| p.split_whitespace().count())
                .sum();
            InspectResponse {
                ok: true,
                chapters: chapters.len(),
                words,
                title,
                error: None,
            }
        }
        Err(e) => InspectResponse {
            ok: false,
            chapters: 0,
            words: 0,
            title: None,
            error: Some(e),
        },
    };

    into_c_string(serde_json::to_string(&resp).unwrap_or_default())
}

#[no_mangle]
pub extern "C" fn tella_extract(request_json_ptr: *const c_char) -> *mut c_char {
    if request_json_ptr.is_null() {
        return into_c_string(
            serde_json::to_string(&ExtractResponse {
                ok: false,
                elapsed_ms: 0.0,
                total_chapters: 0,
                total_mentions: 0,
                scenes: vec![],
                error: Some("Null request pointer".to_string()),
            })
            .unwrap_or_default(),
        );
    }

    let req_str = unsafe { CStr::from_ptr(request_json_ptr) }
        .to_string_lossy()
        .to_string();
    let resp = run_extract(&req_str);
    into_c_string(serde_json::to_string(&resp).unwrap_or_default())
}

#[no_mangle]
pub extern "C" fn tella_get_chapter(request_json_ptr: *const c_char) -> *mut c_char {
    if request_json_ptr.is_null() {
        return into_c_string(
            serde_json::to_string(&ChapterResponse {
                ok: false,
                chapter_index: 0,
                total_chapters: 0,
                chapter_title: String::new(),
                paragraphs: vec![],
                error: Some("Null request pointer".to_string()),
            })
            .unwrap_or_default(),
        );
    }

    let req_str = unsafe { CStr::from_ptr(request_json_ptr) }
        .to_string_lossy()
        .to_string();
    let resp = run_get_chapter(&req_str);
    into_c_string(serde_json::to_string(&resp).unwrap_or_default())
}

fn build_keyword_regex(keywords: &[String], whole_word: bool) -> Result<Option<Regex>, String> {
    let mut clean: Vec<String> = keywords
        .iter()
        .map(|k| k.trim().to_string())
        .filter(|k| !k.is_empty())
        .collect();

    if clean.is_empty() {
        return Ok(None);
    }

    // Match longest keywords first so multi-word phrases win over substrings
    clean.sort_by(|a, b| b.len().cmp(&a.len()));
    let escaped: Vec<String> = clean.iter().map(|k| regex::escape(k)).collect();
    let joined = escaped.join("|");
    let pattern = if whole_word {
        format!(r"(?i)\b(?:{})\b", joined)
    } else {
        format!(r"(?i)(?:{})", joined)
    };

    Regex::new(&pattern)
        .map(Some)
        .map_err(|e| format!("Regex build error: {}", e))
}

fn find_utf16_highlights(re: &Regex, text: &str) -> Vec<[usize; 2]> {
    let mut spans = Vec::new();
    for m in re.find_iter(text) {
        let utf16_start = text[..m.start()].encode_utf16().count();
        let utf16_end = text[..m.end()].encode_utf16().count();
        spans.push([utf16_start, utf16_end]);
    }
    spans
}

fn run_get_chapter(req_json: &str) -> ChapterResponse {
    let req: ChapterRequest = match serde_json::from_str(req_json) {
        Ok(r) => r,
        Err(e) => {
            return ChapterResponse {
                ok: false,
                chapter_index: 0,
                total_chapters: 0,
                chapter_title: String::new(),
                paragraphs: vec![],
                error: Some(format!("Invalid chapter request JSON: {}", e)),
            };
        }
    };

    let chapters = match parse_book_chapters(&req.path) {
        Ok((_, chs)) => chs,
        Err(e) => {
            return ChapterResponse {
                ok: false,
                chapter_index: req.chapter_index,
                total_chapters: 0,
                chapter_title: String::new(),
                paragraphs: vec![],
                error: Some(e),
            };
        }
    };

    let total_chapters = chapters.len();
    if req.chapter_index >= total_chapters {
        return ChapterResponse {
            ok: false,
            chapter_index: req.chapter_index,
            total_chapters,
            chapter_title: String::new(),
            paragraphs: vec![],
            error: Some(format!(
                "Chapter index {} out of range (total {})",
                req.chapter_index, total_chapters
            )),
        };
    }

    let re = build_keyword_regex(&req.keywords, req.whole_word).ok().flatten();
    let chapter = &chapters[req.chapter_index];
    let paragraphs: Vec<ParagraphOut> = chapter
        .paragraphs
        .iter()
        .map(|text| {
            let highlights = match &re {
                Some(rx) => find_utf16_highlights(rx, text),
                None => vec![],
            };
            let is_hit = !highlights.is_empty();
            ParagraphOut {
                text: text.clone(),
                is_hit,
                highlights,
            }
        })
        .collect();

    ChapterResponse {
        ok: true,
        chapter_index: req.chapter_index,
        total_chapters,
        chapter_title: chapter.title.clone(),
        paragraphs,
        error: None,
    }
}

fn run_extract(req_json: &str) -> ExtractResponse {
    let start = Instant::now();
    let req: ExtractRequest = match serde_json::from_str(req_json) {
        Ok(r) => r,
        Err(e) => {
            return ExtractResponse {
                ok: false,
                elapsed_ms: 0.0,
                total_chapters: 0,
                total_mentions: 0,
                scenes: vec![],
                error: Some(format!("Invalid request JSON: {}", e)),
            };
        }
    };

    let re = match build_keyword_regex(&req.keywords, req.whole_word) {
        Ok(Some(r)) => r,
        Ok(None) => {
            return ExtractResponse {
                ok: true,
                elapsed_ms: start.elapsed().as_secs_f64() * 1000.0,
                total_chapters: 0,
                total_mentions: 0,
                scenes: vec![],
                error: None,
            };
        }
        Err(e) => {
            return ExtractResponse {
                ok: false,
                elapsed_ms: start.elapsed().as_secs_f64() * 1000.0,
                total_chapters: 0,
                total_mentions: 0,
                scenes: vec![],
                error: Some(e),
            };
        }
    };

    let ctx = req.context_paragraphs.min(5);
    let max_scenes = req.max_scenes.max(1);
    let mut total_chapters: usize = 0;
    let mut total_mentions: usize = 0;
    let mut scenes: Vec<SceneOut> = Vec::new();

    for book in &req.books {
        let chapters = match parse_book_chapters(&book.path) {
            Ok((_, chs)) => chs,
            Err(_) => continue,
        };
        let book_chapter_count = chapters.len();
        total_chapters += book_chapter_count;

        for (ch_idx, chapter) in chapters.iter().enumerate() {
            let p_len = chapter.paragraphs.len();
            if p_len == 0 {
                continue;
            }

            let mut hit_indices: Vec<usize> = Vec::new();
            let mut hit_spans_map: HashMap<usize, Vec<[usize; 2]>> = HashMap::new();

            for (p_idx, para) in chapter.paragraphs.iter().enumerate() {
                if req.dialogue_only && !is_dialogue(para) {
                    continue;
                }
                let spans = find_utf16_highlights(&re, para);
                if !spans.is_empty() {
                    total_mentions += spans.len();
                    hit_indices.push(p_idx);
                    hit_spans_map.insert(p_idx, spans);
                }
            }

            if hit_indices.is_empty() {
                continue;
            }

            // Merge overlapping or adjacent context windows into clean scenes
            let mut ranges: Vec<(usize, usize)> = Vec::new();
            for &h_idx in &hit_indices {
                let r_start = h_idx.saturating_sub(ctx);
                let r_end = (h_idx + ctx).min(p_len - 1);
                if let Some(last) = ranges.last_mut() {
                    if r_start <= last.1 + 1 {
                        if r_end > last.1 {
                            last.1 = r_end;
                        }
                        continue;
                    }
                }
                ranges.push((r_start, r_end));
            }

            for (s_idx, (r_start, r_end)) in ranges.into_iter().enumerate() {
                if scenes.len() >= max_scenes {
                    break;
                }
                let mut scene_hits: usize = 0;
                let mut first_match_idx: Option<usize> = None;
                let mut paragraphs_out: Vec<ParagraphOut> = Vec::with_capacity(r_end - r_start + 1);
                for p_idx in r_start..=r_end {
                    let spans = hit_spans_map.remove(&p_idx).unwrap_or_default();
                    let is_hit = !spans.is_empty();
                    if is_hit && first_match_idx.is_none() {
                        first_match_idx = Some(p_idx);
                    }
                    scene_hits += spans.len();
                    paragraphs_out.push(ParagraphOut {
                        text: chapter.paragraphs[p_idx].clone(),
                        is_hit,
                        highlights: spans,
                    });
                }

                scenes.push(SceneOut {
                    id: format!("{}_{}_{}", book.id, ch_idx, s_idx),
                    book_id: book.id.clone(),
                    book_tag: book.tag.clone(),
                    book_title: book.title.clone(),
                    book_path: book.path.clone(),
                    chapter_index: ch_idx,
                    total_chapters: book_chapter_count,
                    chapter_title: chapter.title.clone(),
                    match_paragraph_index: first_match_idx.unwrap_or(r_start),
                    start_paragraph_index: r_start,
                    end_paragraph_index: r_end,
                    hit_count: scene_hits,
                    paragraphs: paragraphs_out,
                });
            }
        }
    }

    ExtractResponse {
        ok: true,
        elapsed_ms: (start.elapsed().as_secs_f64() * 10000.0).round() / 10.0,
        total_chapters,
        total_mentions,
        scenes,
        error: None,
    }
}

fn is_dialogue(text: &str) -> bool {
    text.contains('"')
        || text.contains('\u{201C}')
        || text.contains('\u{201D}')
        || text.contains('\u{300C}')
        || text.contains('\u{300D}')
        || text.contains('\u{300E}')
        || text.contains('\u{300F}')
}

fn parse_book_chapters(path_str: &str) -> Result<(Option<String>, Vec<Chapter>), String> {
    let path = Path::new(path_str);
    if !path.exists() {
        return Err(format!("File not found: {}", path_str));
    }

    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("")
        .to_lowercase();

    match ext.as_str() {
        "epub" => parse_epub(path),
        "html" | "htm" | "xhtml" => parse_single_html(path),
        _ => parse_txt(path),
    }
}

fn read_zip_entry_lossy(archive: &mut ZipArchive<File>, name: &str) -> Option<String> {
    let mut entry = archive.by_name(name).ok()?;
    let mut buf = Vec::new();
    entry.read_to_end(&mut buf).ok()?;
    Some(String::from_utf8_lossy(&buf).into_owned())
}

fn extract_attr(tag: &str, attr_name: &str) -> Option<String> {
    let lower = tag.to_ascii_lowercase();
    let needle_eq = format!("{}=", attr_name.to_ascii_lowercase());
    let mut search_from = 0;
    while let Some(pos) = lower[search_from..].find(&needle_eq) {
        let abs = search_from + pos;
        let boundary_ok = abs == 0 || !lower.as_bytes()[abs - 1].is_ascii_alphanumeric();
        if boundary_ok {
            let after = &tag[abs + needle_eq.len()..].trim_start();
            if let Some(quote) = after.chars().next() {
                if quote == '"' || quote == '\'' {
                    let rest = &after[1..];
                    if let Some(end) = rest.find(quote) {
                        return Some(rest[..end].to_string());
                    }
                }
            }
        }
        search_from = abs + needle_eq.len();
    }
    None
}

fn resolve_zip_path(base_dir: &str, href: &str) -> String {
    let decoded = decode_url_percent(href);
    let clean_href = decoded.split('#').next().unwrap_or(&decoded);
    let combined = if base_dir.is_empty() || clean_href.starts_with('/') {
        clean_href.trim_start_matches('/').to_string()
    } else {
        format!("{}/{}", base_dir.trim_end_matches('/'), clean_href)
    };

    let mut parts: Vec<&str> = Vec::new();
    for part in combined.split('/') {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop();
            }
            p => parts.push(p),
        }
    }
    parts.join("/")
}

fn decode_url_percent(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(val) = u8::from_str_radix(hex, 16) {
                    out.push(val);
                    i += 3;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn parse_epub(path: &Path) -> Result<(Option<String>, Vec<Chapter>), String> {
    let file = File::open(path).map_err(|e| format!("Failed to open EPUB: {}", e))?;
    let mut archive = ZipArchive::new(file).map_err(|e| format!("Invalid EPUB zip: {}", e))?;

    let mut book_title: Option<String> = None;
    let mut spine_files: Vec<String> = Vec::new();

    // Locate OPF via META-INF/container.xml
    let mut opf_path: Option<String> = None;
    if let Some(container_xml) = read_zip_entry_lossy(&mut archive, "META-INF/container.xml") {
        if let Ok(re_root) = Regex::new(r"(?i)<rootfile\b[^>]*>") {
            if let Some(m) = re_root.find(&container_xml) {
                opf_path = extract_attr(m.as_str(), "full-path");
            }
        }
    }

    if opf_path.is_none() {
        for i in 0..archive.len() {
            if let Ok(f) = archive.by_index(i) {
                let n = f.name().to_string();
                if n.to_lowercase().ends_with(".opf") {
                    opf_path = Some(n);
                    break;
                }
            }
        }
    }

    if let Some(opf) = opf_path {
        let opf_dir = match opf.rfind('/') {
            Some(pos) => opf[..pos].to_string(),
            None => String::new(),
        };
        if let Some(opf_xml) = read_zip_entry_lossy(&mut archive, &opf) {
            if let Ok(re_title) = Regex::new(r"(?is)<dc:title\b[^>]*>(.*?)</dc:title>") {
                if let Some(cap) = re_title.captures(&opf_xml) {
                    let t = decode_html_entities(&strip_tags(&cap[1])).trim().to_string();
                    if !t.is_empty() {
                        book_title = Some(t);
                    }
                }
            }

            let mut manifest: HashMap<String, String> = HashMap::new();
            if let Ok(re_item) = Regex::new(r"(?is)<item\b[^>]*>") {
                for m in re_item.find_iter(&opf_xml) {
                    let tag = m.as_str();
                    if let (Some(id), Some(href)) = (extract_attr(tag, "id"), extract_attr(tag, "href")) {
                        manifest.insert(id, resolve_zip_path(&opf_dir, &href));
                    }
                }
            }

            if let Ok(re_itemref) = Regex::new(r"(?is)<itemref\b[^>]*>") {
                for m in re_itemref.find_iter(&opf_xml) {
                    if let Some(idref) = extract_attr(m.as_str(), "idref") {
                        if let Some(target) = manifest.get(&idref) {
                            let lower = target.to_lowercase();
                            if lower.ends_with(".xhtml")
                                || lower.ends_with(".html")
                                || lower.ends_with(".htm")
                                || lower.ends_with(".xml")
                            {
                                spine_files.push(target.clone());
                            }
                        }
                    }
                }
            }
        }
    }

    // Fallback: collect all HTML/XHTML files in archive if spine was empty
    if spine_files.is_empty() {
        let mut fallback: Vec<String> = Vec::new();
        for i in 0..archive.len() {
            if let Ok(f) = archive.by_index(i) {
                let n = f.name().to_string();
                let lower = n.to_lowercase();
                if (lower.ends_with(".xhtml") || lower.ends_with(".html") || lower.ends_with(".htm"))
                    && !lower.contains("nav.")
                    && !lower.contains("toc.")
                {
                    fallback.push(n);
                }
            }
        }
        fallback.sort();
        spine_files = fallback;
    }

    let mut chapters: Vec<Chapter> = Vec::new();
    for (idx, file_name) in spine_files.iter().enumerate() {
        let html = match read_zip_entry_lossy(&mut archive, file_name) {
            Some(h) => h,
            None => continue,
        };
        let (detected_title, paragraphs) = html_to_chapter(&html, idx + 1);
        if paragraphs.is_empty() {
            continue;
        }
        chapters.push(Chapter {
            title: detected_title,
            paragraphs,
        });
    }

    Ok((book_title, chapters))
}

fn parse_single_html(path: &Path) -> Result<(Option<String>, Vec<Chapter>), String> {
    let bytes = fs::read(path).map_err(|e| format!("Failed to read HTML: {}", e))?;
    let html = String::from_utf8_lossy(&bytes);
    let fallback_name = path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("Document")
        .to_string();
    let (title, paragraphs) = html_to_chapter(&html, 1);
    let final_title = if title == "Chapter 1" { fallback_name.clone() } else { title };
    Ok((
        Some(fallback_name),
        vec![Chapter {
            title: final_title,
            paragraphs,
        }],
    ))
}

fn parse_txt(path: &Path) -> Result<(Option<String>, Vec<Chapter>), String> {
    let bytes = fs::read(path).map_err(|e| format!("Failed to read TXT: {}", e))?;
    let raw = String::from_utf8_lossy(&bytes);
    let file_title = path
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("Text Novel")
        .to_string();

    let re_heading = Regex::new(
        r"(?i)^(chapter\s+[0-9ivxlcdm]+|ch\.?\s*\d+|prologue|epilogue|interlude|intermission|afterword|arc\s+\d+|side\s+story)\b.*$",
    )
    .unwrap();

    let mut chapters: Vec<Chapter> = Vec::new();
    let mut current_title = file_title.clone();
    let mut current_paras: Vec<String> = Vec::new();
    let mut found_heading = false;

    for line in raw.lines() {
        let trimmed = normalize_spaces(line);
        if trimmed.is_empty() {
            continue;
        }
        if trimmed.len() <= 120 && re_heading.is_match(&trimmed) {
            if !current_paras.is_empty() {
                chapters.push(Chapter {
                    title: current_title,
                    paragraphs: std::mem::take(&mut current_paras),
                });
            }
            current_title = trimmed;
            found_heading = true;
        } else {
            current_paras.push(trimmed);
        }
    }

    if !current_paras.is_empty() {
        if !found_heading && current_paras.len() > 400 {
            for (idx, chunk) in current_paras.chunks(200).enumerate() {
                chapters.push(Chapter {
                    title: format!("{} — Part {}", file_title, idx + 1),
                    paragraphs: chunk.to_vec(),
                });
            }
        } else {
            chapters.push(Chapter {
                title: current_title,
                paragraphs: current_paras,
            });
        }
    }

    Ok((Some(file_title), chapters))
}

fn html_to_chapter(html: &str, fallback_index: usize) -> (String, Vec<String>) {
    // Detect best chapter heading from <h1>/<h2>/<h3> or <title>
    let mut title = format!("Chapter {}", fallback_index);
    for pat in [
        r"(?is)<h1\b[^>]*>(.*?)</h1>",
        r"(?is)<h2\b[^>]*>(.*?)</h2>",
        r"(?is)<h3\b[^>]*>(.*?)</h3>",
        r"(?is)<title\b[^>]*>(.*?)</title>",
    ] {
        if let Ok(re) = Regex::new(pat) {
            if let Some(cap) = re.captures(html) {
                let candidate = normalize_spaces(&decode_html_entities(&strip_tags(&cap[1])));
                if !candidate.is_empty() && candidate.len() <= 140 {
                    let lower = candidate.to_lowercase();
                    if lower != "unknown" && lower != "untitled" && !lower.ends_with(".xhtml") {
                        title = candidate;
                        break;
                    }
                }
            }
        }
    }

    // Remove head, style, script blocks
    let mut body = html.to_string();
    for pat in [
        r"(?is)<head\b[^>]*>.*?</head>",
        r"(?is)<script\b[^>]*>.*?</script>",
        r"(?is)<style\b[^>]*>.*?</style>",
        r"(?is)<!--.*?-->",
    ] {
        if let Ok(re) = Regex::new(pat) {
            body = re.replace_all(&body, "\n").into_owned();
        }
    }

    // Insert paragraph breaks around block tags
    let re_block = Regex::new(
        r"(?i)</?(?:p|div|h[1-6]|li|blockquote|section|article|tr|br|hr)\b[^>]*>",
    )
    .unwrap();
    let broken = re_block.replace_all(&body, "\n");
    let stripped = strip_tags(&broken);
    let decoded = decode_html_entities(&stripped);

    let mut paragraphs: Vec<String> = Vec::new();
    for line in decoded.lines() {
        let clean = normalize_spaces(line);
        if clean.len() >= 2 {
            paragraphs.push(clean);
        }
    }

    (title, paragraphs)
}

fn strip_tags(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut in_tag = false;
    for ch in s.chars() {
        match ch {
            '<' => in_tag = true,
            '>' => in_tag = false,
            _ if !in_tag => out.push(ch),
            _ => {}
        }
    }
    out
}

fn normalize_spaces(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut prev_space = true;
    for ch in s.chars() {
        if ch.is_whitespace() || ch == '\u{00A0}' {
            if !prev_space {
                out.push(' ');
                prev_space = true;
            }
        } else {
            out.push(ch);
            prev_space = false;
        }
    }
    if out.ends_with(' ') {
        out.pop();
    }
    out
}

fn decode_html_entities(s: &str) -> String {
    let mut res = s
        .replace("&nbsp;", " ")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&#39;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&mdash;", "\u{2014}")
        .replace("&ndash;", "\u{2013}")
        .replace("&hellip;", "\u{2026}")
        .replace("&ldquo;", "\u{201C}")
        .replace("&rdquo;", "\u{201D}")
        .replace("&lsquo;", "\u{2018}")
        .replace("&rsquo;", "\u{2019}");

    // Decode numeric entities &#123; and &#x1A;
    if res.contains("&#") {
        let re_num = Regex::new(r"&#(x[0-9a-fA-F]+|\d+);").unwrap();
        res = re_num
            .replace_all(&res, |caps: &regex::Captures| {
                let raw = &caps[1];
                let code = if let Some(hex) = raw.strip_prefix('x').or_else(|| raw.strip_prefix('X')) {
                    u32::from_str_radix(hex, 16).ok()
                } else {
                    raw.parse::<u32>().ok()
                };
                code.and_then(char::from_u32)
                    .map(|c| c.to_string())
                    .unwrap_or_else(|| caps[0].to_string())
            })
            .into_owned();
    }

    res.replace("&amp;", "&")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn test_utf16_highlight_and_dialogue_filter() {
        let dir = std::env::temp_dir();
        let test_path = dir.join("tella_unit_test_novel.txt");
        let mut f = File::create(&test_path).unwrap();
        writeln!(f, "Chapter 1: Shadow Garden").unwrap();
        writeln!(f, "The dark mist swirled quietly around Subaru.").unwrap();
        writeln!(f, "\u{201C}I love you,\u{201D} Satella whispered softly.").unwrap();
        writeln!(f, "He reached out into the darkness.").unwrap();

        let req = serde_json::json!({
            "books": [{
                "id": "b1",
                "tag": "V1",
                "title": "Test Vol",
                "path": test_path.to_string_lossy()
            }],
            "keywords": ["Satella"],
            "dialogue_only": true,
            "whole_word": true,
            "context_paragraphs": 1,
            "max_scenes": 50
        });

        let resp = run_extract(&req.to_string());
        assert!(resp.ok);
        assert_eq!(resp.total_chapters, 1);
        assert_eq!(resp.total_mentions, 1);
        assert_eq!(resp.scenes.len(), 1);
        assert_eq!(resp.scenes[0].paragraphs.len(), 3);
        let hit_p = &resp.scenes[0].paragraphs[1];
        assert!(hit_p.is_hit);
        let [start, end] = hit_p.highlights[0];
        let utf16: Vec<u16> = hit_p.text.encode_utf16().collect();
        let extracted = String::from_utf16(&utf16[start..end]).unwrap();
        assert_eq!(extracted, "Satella");
        assert_eq!(resp.scenes[0].book_path, test_path.to_string_lossy());
        assert_eq!(resp.scenes[0].chapter_index, 0);
        assert_eq!(resp.scenes[0].total_chapters, 1);
        assert_eq!(resp.scenes[0].match_paragraph_index, 1);
        assert_eq!(resp.scenes[0].start_paragraph_index, 0);
        assert_eq!(resp.scenes[0].end_paragraph_index, 2);

        let ch_req = serde_json::json!({
            "path": test_path.to_string_lossy(),
            "chapter_index": 0,
            "keywords": ["Satella"],
            "whole_word": true
        });
        let ch_resp = run_get_chapter(&ch_req.to_string());
        assert!(ch_resp.ok);
        assert_eq!(ch_resp.total_chapters, 1);
        assert_eq!(ch_resp.chapter_title, "Chapter 1: Shadow Garden");
        assert_eq!(ch_resp.paragraphs.len(), 3);
        assert!(ch_resp.paragraphs[1].is_hit);

        let oob_req = serde_json::json!({
            "path": test_path.to_string_lossy(),
            "chapter_index": 5
        });
        let oob_resp = run_get_chapter(&oob_req.to_string());
        assert!(!oob_resp.ok);
        assert!(oob_resp.error.is_some());

        let _ = fs::remove_file(&test_path);
    }

    #[test]
    fn test_get_chapter_multi_chapter_navigation() {
        let dir = std::env::temp_dir();
        let test_path = dir.join("tella_unit_test_multi_ch.txt");
        let mut f = File::create(&test_path).unwrap();
        writeln!(f, "Chapter 1: First").unwrap();
        writeln!(f, "Opening paragraph one.").unwrap();
        writeln!(f, "Chapter 2: Second").unwrap();
        writeln!(f, "Intro line before match.").unwrap();
        writeln!(f, "Satella appeared in the mist.").unwrap();
        writeln!(f, "Closing line after match.").unwrap();

        let req = serde_json::json!({
            "books": [{
                "id": "b2",
                "tag": "V2",
                "title": "Multi Ch Vol",
                "path": test_path.to_string_lossy()
            }],
            "keywords": ["Satella"],
            "dialogue_only": false,
            "whole_word": true,
            "context_paragraphs": 1,
            "max_scenes": 50
        });
        let resp = run_extract(&req.to_string());
        assert!(resp.ok);
        assert_eq!(resp.scenes.len(), 1);
        assert_eq!(resp.scenes[0].chapter_index, 1);
        assert_eq!(resp.scenes[0].total_chapters, 2);
        assert_eq!(resp.scenes[0].match_paragraph_index, 1);

        let ch0 = run_get_chapter(
            &serde_json::json!({
                "path": test_path.to_string_lossy(),
                "chapter_index": 0
            })
            .to_string(),
        );
        assert!(ch0.ok);
        assert_eq!(ch0.chapter_title, "Chapter 1: First");
        assert_eq!(ch0.paragraphs.len(), 1);

        let _ = fs::remove_file(&test_path);
    }
}
