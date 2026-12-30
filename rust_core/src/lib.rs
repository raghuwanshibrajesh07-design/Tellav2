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
    #[serde(default)]
    keywords: Vec<String>,
    #[serde(default)]
    query: Option<String>,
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

#[derive(Debug, Serialize)]
struct ChapterDensityOut {
    book_id: String,
    book_tag: String,
    chapter_index: usize,
    chapter_title: String,
    match_count: usize,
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
    chapter_density: Vec<ChapterDensityOut>,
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
                chapter_density: vec![],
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

    let re = {
        let pos_terms = extract_positive_terms_from_inputs(&req.keywords);
        build_keyword_regex(&pos_terms, req.whole_word).ok().flatten()
    };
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

#[derive(Debug)]
struct CompiledTerm {
    regex: Regex,
}

#[derive(Debug)]
struct ProximityClause {
    a: CompiledTerm,
    b: CompiledTerm,
    distance: usize,
}

#[derive(Debug)]
struct QueryBranch {
    required: Vec<CompiledTerm>,
    proximity: Vec<ProximityClause>,
}

#[derive(Debug)]
struct SearchPlan {
    branches: Vec<QueryBranch>,
    excluded: Vec<CompiledTerm>,
    highlight_regex: Option<Regex>,
}

#[derive(Debug, Clone)]
enum QueryToken {
    Term(String),
    Exclude(String),
    Proximity(usize),
    And,
    Or,
}

fn compile_term(term: &str, whole_word: bool) -> Result<CompiledTerm, String> {
    let escaped = regex::escape(term);
    let pattern = if whole_word {
        format!(r"(?i)\b{}\b", escaped)
    } else {
        format!(r"(?i){}", escaped)
    };
    let regex = Regex::new(&pattern).map_err(|e| format!("Regex build error: {}", e))?;
    Ok(CompiledTerm { regex })
}

fn has_query_operators(s: &str) -> bool {
    let trimmed = s.trim();
    if trimmed.is_empty() {
        return false;
    }
    if trimmed.contains('"') || trimmed.starts_with('-') || trimmed.contains(" -") {
        return true;
    }
    if Regex::new(r"(?:^|\s)~\d+(?:\s|$)").unwrap().is_match(trimmed) {
        return true;
    }
    if Regex::new(r"(?:^|\s)(?i:AND|OR)(?:\s|$)").unwrap().is_match(trimmed) {
        return true;
    }
    false
}

fn tokenize_query(raw: &str) -> Vec<QueryToken> {
    let mut tokens = Vec::new();
    let chars: Vec<char> = raw.chars().collect();
    let mut i = 0;

    while i < chars.len() {
        while i < chars.len() && chars[i].is_whitespace() {
            i += 1;
        }
        if i >= chars.len() {
            break;
        }

        let mut negated = false;
        if chars[i] == '-' && i + 1 < chars.len() && !chars[i + 1].is_whitespace() {
            negated = true;
            i += 1;
        }

        if i < chars.len() && chars[i] == '"' {
            i += 1;
            let start = i;
            while i < chars.len() && chars[i] != '"' {
                i += 1;
            }
            let phrase: String = chars[start..i].iter().collect();
            if i < chars.len() && chars[i] == '"' {
                i += 1;
            }
            let clean = phrase.trim().to_string();
            if !clean.is_empty() {
                if negated {
                    tokens.push(QueryToken::Exclude(clean));
                } else {
                    tokens.push(QueryToken::Term(clean));
                }
            }
            continue;
        }

        let start = i;
        while i < chars.len() && !chars[i].is_whitespace() {
            i += 1;
        }
        let word: String = chars[start..i].iter().collect();
        let word_trimmed = word.trim();
        if word_trimmed.is_empty() {
            continue;
        }

        if !negated {
            if let Some(rest) = word_trimmed.strip_prefix('~') {
                if let Ok(dist) = rest.parse::<usize>() {
                    tokens.push(QueryToken::Proximity(dist));
                    continue;
                }
            }
            if word_trimmed.eq_ignore_ascii_case("AND") {
                tokens.push(QueryToken::And);
                continue;
            }
            if word_trimmed.eq_ignore_ascii_case("OR") {
                tokens.push(QueryToken::Or);
                continue;
            }
        }

        if negated {
            tokens.push(QueryToken::Exclude(word_trimmed.to_string()));
        } else {
            tokens.push(QueryToken::Term(word_trimmed.to_string()));
        }
    }

    tokens
}

fn extract_positive_terms_from_inputs(inputs: &[String]) -> Vec<String> {
    let mut out = Vec::new();
    for item in inputs {
        let trimmed = item.trim();
        if trimmed.is_empty() {
            continue;
        }
        if has_query_operators(trimmed) {
            for tok in tokenize_query(trimmed) {
                if let QueryToken::Term(t) = tok {
                    out.push(t);
                }
            }
        } else {
            out.push(trimmed.to_string());
        }
    }
    out
}

fn parse_search_plan(
    query: Option<&str>,
    keywords: &[String],
    whole_word: bool,
) -> Result<Option<SearchPlan>, String> {
    let candidate = query
        .map(|q| q.trim())
        .filter(|q| !q.is_empty())
        .or_else(|| {
            if keywords.len() == 1 {
                Some(keywords[0].trim()).filter(|q| !q.is_empty())
            } else {
                None
            }
        });

    let use_advanced = candidate.map(has_query_operators).unwrap_or(false);

    if use_advanced {
        let raw = candidate.unwrap();
        let tokens = tokenize_query(raw);
        let mut excluded: Vec<CompiledTerm> = Vec::new();
        let mut raw_branches: Vec<Vec<QueryToken>> = vec![Vec::new()];
        let mut highlight_terms: Vec<String> = Vec::new();

        for tok in tokens {
            match tok {
                QueryToken::Exclude(ex) => {
                    excluded.push(compile_term(&ex, whole_word)?);
                }
                QueryToken::Or => {
                    if !raw_branches.last().map(|b| b.is_empty()).unwrap_or(true) {
                        raw_branches.push(Vec::new());
                    }
                }
                other => {
                    raw_branches.last_mut().unwrap().push(other);
                }
            }
        }

        let mut branches: Vec<QueryBranch> = Vec::new();
        for group in raw_branches {
            let mut required: Vec<CompiledTerm> = Vec::new();
            let mut proximity: Vec<ProximityClause> = Vec::new();
            let mut i = 0;

            while i < group.len() {
                if i + 2 < group.len() {
                    if let (
                        QueryToken::Term(a),
                        QueryToken::Proximity(dist),
                        QueryToken::Term(b),
                    ) = (&group[i], &group[i + 1], &group[i + 2])
                    {
                        highlight_terms.push(a.clone());
                        highlight_terms.push(b.clone());
                        proximity.push(ProximityClause {
                            a: compile_term(a, whole_word)?,
                            b: compile_term(b, whole_word)?,
                            distance: *dist,
                        });
                        i += 3;
                        continue;
                    }
                }

                match &group[i] {
                    QueryToken::Term(t) => {
                        highlight_terms.push(t.clone());
                        required.push(compile_term(t, whole_word)?);
                    }
                    QueryToken::And | QueryToken::Proximity(_) | QueryToken::Or | QueryToken::Exclude(_) => {}
                }
                i += 1;
            }

            if !required.is_empty() || !proximity.is_empty() {
                branches.push(QueryBranch { required, proximity });
            }
        }

        if branches.is_empty() {
            return Ok(None);
        }

        let highlight_regex = build_keyword_regex(&highlight_terms, whole_word)?;
        return Ok(Some(SearchPlan {
            branches,
            excluded,
            highlight_regex,
        }));
    }

    // Legacy plain/comma-separated mode: each keyword is an OR branch
    let clean: Vec<String> = keywords
        .iter()
        .map(|k| k.trim().to_string())
        .filter(|k| !k.is_empty())
        .collect();

    if clean.is_empty() {
        return Ok(None);
    }

    let mut branches = Vec::with_capacity(clean.len());
    for kw in &clean {
        branches.push(QueryBranch {
            required: vec![compile_term(kw, whole_word)?],
            proximity: vec![],
        });
    }
    let highlight_regex = build_keyword_regex(&clean, whole_word)?;
    Ok(Some(SearchPlan {
        branches,
        excluded: vec![],
        highlight_regex,
    }))
}

fn find_chapter_hits(
    paragraphs: &[String],
    plan: &SearchPlan,
    dialogue_only: bool,
) -> (Vec<usize>, HashMap<usize, Vec<[usize; 2]>>, usize) {
    let p_len = paragraphs.len();
    let mut eligible = vec![true; p_len];

    for (idx, para) in paragraphs.iter().enumerate() {
        if dialogue_only && !is_dialogue(para) {
            eligible[idx] = false;
            continue;
        }
        if plan.excluded.iter().any(|ex| ex.regex.is_match(para)) {
            eligible[idx] = false;
        }
    }

    let mut matched = vec![false; p_len];

    for branch in &plan.branches {
        // Compute proximity matches for this branch if any
        let has_prox = !branch.proximity.is_empty();
        let mut prox_hit = vec![false; p_len];

        if has_prox {
            for clause in &branch.proximity {
                let mut a_positions = Vec::new();
                let mut b_positions = Vec::new();
                for (idx, para) in paragraphs.iter().enumerate() {
                    if !eligible[idx] {
                        continue;
                    }
                    if clause.a.regex.is_match(para) {
                        a_positions.push(idx);
                    }
                    if clause.b.regex.is_match(para) {
                        b_positions.push(idx);
                    }
                }
                for &ai in &a_positions {
                    for &bi in &b_positions {
                        if ai.abs_diff(bi) <= clause.distance {
                            prox_hit[ai] = true;
                            prox_hit[bi] = true;
                        }
                    }
                }
            }
        }

        for idx in 0..p_len {
            if !eligible[idx] {
                continue;
            }
            let para = &paragraphs[idx];
            let req_ok = branch.required.iter().all(|t| t.regex.is_match(para));
            if !req_ok {
                continue;
            }
            if has_prox {
                if prox_hit[idx] {
                    matched[idx] = true;
                }
            } else if !branch.required.is_empty() {
                matched[idx] = true;
            }
        }
    }

    let mut hit_indices = Vec::new();
    let mut hit_spans_map: HashMap<usize, Vec<[usize; 2]>> = HashMap::new();
    let mut chapter_mentions: usize = 0;

    for (idx, is_match) in matched.into_iter().enumerate() {
        if !is_match {
            continue;
        }
        let spans = match &plan.highlight_regex {
            Some(rx) => find_utf16_highlights(rx, &paragraphs[idx]),
            None => vec![],
        };
        if !spans.is_empty() {
            chapter_mentions += spans.len();
            hit_indices.push(idx);
            hit_spans_map.insert(idx, spans);
        }
    }

    (hit_indices, hit_spans_map, chapter_mentions)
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
                chapter_density: vec![],
                error: Some(format!("Invalid request JSON: {}", e)),
            };
        }
    };

    let plan = match parse_search_plan(req.query.as_deref(), &req.keywords, req.whole_word) {
        Ok(Some(p)) => p,
        Ok(None) => {
            return ExtractResponse {
                ok: true,
                elapsed_ms: start.elapsed().as_secs_f64() * 1000.0,
                total_chapters: 0,
                total_mentions: 0,
                scenes: vec![],
                chapter_density: vec![],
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
                chapter_density: vec![],
                error: Some(e),
            };
        }
    };

    let ctx = req.context_paragraphs.min(5);
    let max_scenes = req.max_scenes.max(1);
    let mut total_chapters: usize = 0;
    let mut total_mentions: usize = 0;
    let mut scenes: Vec<SceneOut> = Vec::new();
    let mut chapter_density: Vec<ChapterDensityOut> = Vec::new();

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
                chapter_density.push(ChapterDensityOut {
                    book_id: book.id.clone(),
                    book_tag: book.tag.clone(),
                    chapter_index: ch_idx,
                    chapter_title: chapter.title.clone(),
                    match_count: 0,
                });
                continue;
            }

            let (hit_indices, mut hit_spans_map, chapter_mentions) =
                find_chapter_hits(&chapter.paragraphs, &plan, req.dialogue_only);

            chapter_density.push(ChapterDensityOut {
                book_id: book.id.clone(),
                book_tag: book.tag.clone(),
                chapter_index: ch_idx,
                chapter_title: chapter.title.clone(),
                match_count: chapter_mentions,
            });

            if hit_indices.is_empty() {
                continue;
            }

            total_mentions += chapter_mentions;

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
        chapter_density,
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
        assert_eq!(resp.chapter_density.len(), 2);
        assert_eq!(resp.chapter_density[0].match_count, 0);
        assert_eq!(resp.chapter_density[1].match_count, 1);

        let _ = fs::remove_file(&test_path);
    }

    #[test]
    fn test_precision_query_operators_and_proximity() {
        let dir = std::env::temp_dir();
        let test_path = dir.join("tella_unit_test_precision.txt");
        let mut f = File::create(&test_path).unwrap();
        writeln!(f, "Chapter 1: Operators").unwrap();
        writeln!(f, "Return by Death tore through his memories.").unwrap();
        writeln!(f, "The witch Echidna offered him tea.").unwrap();
        writeln!(f, "The witch spoke quietly in the shadows.").unwrap();
        writeln!(f, "Satella gazed silently at Subaru.").unwrap();
        writeln!(f, "Filler paragraph one.").unwrap();
        writeln!(f, "Filler paragraph two.").unwrap();
        writeln!(f, "Filler paragraph three.").unwrap();
        writeln!(f, "Filler paragraph four.").unwrap();
        writeln!(f, "Satella whispered from far away.").unwrap();
        writeln!(f, "Chapter 2: Far Apart").unwrap();
        writeln!(f, "Satella lingered alone.").unwrap();
        for i in 0..12 {
            writeln!(f, "Quiet line {}.", i).unwrap();
        }
        writeln!(f, "Subaru woke up gasping.").unwrap();

        let run_q = |q: &str| {
            run_extract(
                &serde_json::json!({
                    "books": [{
                        "id": "bp",
                        "tag": "VP",
                        "title": "Precision Vol",
                        "path": test_path.to_string_lossy()
                    }],
                    "keywords": [],
                    "query": q,
                    "dialogue_only": false,
                    "whole_word": true,
                    "context_paragraphs": 0,
                    "max_scenes": 50
                })
                .to_string(),
            )
        };

        // Quoted exact phrase
        let r_phrase = run_q("\"return by death\"");
        assert!(r_phrase.ok);
        assert_eq!(r_phrase.scenes.len(), 1);
        assert!(r_phrase.scenes[0].paragraphs[0].text.contains("Return by Death"));

        // Exclusion term
        let r_excl = run_q("witch -echidna");
        assert!(r_excl.ok);
        assert_eq!(r_excl.scenes.len(), 1);
        assert!(r_excl.scenes[0].paragraphs[0].text.contains("shadows"));

        // AND operator
        let r_and = run_q("satella AND subaru");
        assert!(r_and.ok);
        assert_eq!(r_and.scenes.len(), 1);
        assert_eq!(r_and.scenes[0].chapter_index, 0);

        // OR operator (adjacent matching paragraphs 0 and 1 merge into one scene)
        let r_or = run_q("echidna OR \"return by death\"");
        assert!(r_or.ok);
        assert_eq!(r_or.total_mentions, 2);
        assert_eq!(r_or.scenes[0].paragraphs.len(), 2);

        // Proximity ~10: matches in Ch 1 (distance <= 5), NOT in Ch 2 (distance = 13)
        let r_prox = run_q("satella ~10 subaru");
        assert!(r_prox.ok);
        assert_eq!(r_prox.chapter_density[0].match_count > 0, true);
        assert_eq!(r_prox.chapter_density[1].match_count, 0);

        let _ = fs::remove_file(&test_path);
    }
}
