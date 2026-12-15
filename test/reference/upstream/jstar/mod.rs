//! Tokenizer functions from the pinned upstream revision.
use crate::types::*;
pub mod grammar;
pub mod parser;
pub mod token_map;
pub mod typechecker;

pub fn tokenize_jstar(input: &str) -> MorphResult<(Vec<String>, Vec<String>, Vec<TokenVector>)> {
    // Phase 0: Strip comments first, preserving '#' inside quoted strings.
    // AArch64 assembly immediates use '#' (e.g. "mov x0, #1"), so comment
    // stripping must not truncate text inside quoted strings.
    let input = strip_comments(input);

    // Phase 1: Extract string literals so they aren't decomposed by morphlex.
    // Each segment between strings gets processed by morphlex separately.
    // Strings are interleaved at their original positions.
    struct Segment {
        kind: SegKind,
        text: String,
    }
    enum SegKind {
        Code,
        Str,
    }

    let mut segments: Vec<Segment> = Vec::new();
    let mut current = String::new();
    let mut chars = input.chars().peekable();

    while let Some(ch) = chars.next() {
        if ch == '"' {
            // Flush current code segment
            if !current.is_empty() {
                segments.push(Segment {
                    kind: SegKind::Code,
                    text: std::mem::take(&mut current),
                });
            }
            // Extract string literal
            let mut s = String::new();
            for c in chars.by_ref() {
                if c == '"' {
                    break;
                }
                s.push(c);
            }
            segments.push(Segment {
                kind: SegKind::Str,
                text: s,
            });
        } else {
            current.push(ch);
        }
    }
    if !current.is_empty() {
        segments.push(Segment {
            kind: SegKind::Code,
            text: current,
        });
    }

    // Process each segment
    let mut originals = Vec::new();
    let mut lemmas = Vec::new();
    let mut vectors = Vec::new();

    for seg in &segments {
        match seg.kind {
            SegKind::Str => {
                originals.push(seg.text.clone());
                lemmas.push(seg.text.clone());
                vectors.push(TokenVector {
                    id: crate::vectorizer::hash_to_i32(&seg.text),
                    lemma_id: crate::vectorizer::hash_to_i32(&seg.text),
                    pos: token_map::POS_STRING,
                    role: 0,
                    morph: 0,
                });
            }
            SegKind::Code => {
                // Strip comments from code segments only (lines starting with #).
                let no_comments: String = seg
                    .text
                    .lines()
                    .map(|line| {
                        if let Some(pos) = line.find('#') {
                            &line[..pos]
                        } else {
                            line
                        }
                    })
                    .collect::<Vec<_>>()
                    .join("\n");

                // Pre-process hex literals: replace 0x[0-9a-fA-F]+ with decimal
                let processed = preprocess_hex_literals(&no_comments);

                // JStar-specific tokenizer: split on whitespace, then
                // check each word against the keyword hash table.
                // Keywords go through morphlex for proper POS vectors.
                // Non-keywords (variable names) get synthetic POS_NOUN
                // vectors to avoid morphlex misclassification.
                let mut keyword_tokens: Vec<Token> = Vec::new();
                let mut keyword_indices: Vec<usize> = Vec::new();

                struct JStarToken {
                    original: String,
                    is_number: bool,
                    keyword_slot: Option<usize>,
                }
                let mut jstar_tokens: Vec<JStarToken> = Vec::new();

                for raw_token in processed.split_whitespace() {
                    let lower = raw_token.to_lowercase();
                    // Recognize decimal literals, including negative values emitted
                    // by preprocess_hex_literals for large unsigned hex constants
                    // such as 0xFFFF800000000000.
                    let is_number = lower
                        .chars()
                        .next()
                        .is_some_and(|c| c.is_ascii_digit() || c == '-')
                        && lower
                            .chars()
                            .skip(1)
                            .all(|c| c.is_ascii_digit() || c == ',');
                    if is_number {
                        jstar_tokens.push(JStarToken {
                            original: lower,
                            is_number: true,
                            keyword_slot: None,
                        });
                    } else {
                        let hash = crate::vectorizer::hash_to_i32(&lower);
                        let is_keyword = token_map::is_keyword(hash);
                        let slot = if is_keyword {
                            let alpha: String =
                                raw_token.chars().filter(|c| c.is_alphabetic()).collect();
                            let idx = keyword_tokens.len();
                            keyword_tokens.push(Token {
                                kind: TokenKind::Word,
                                lexeme: alpha.to_lowercase(),
                                span: Span {
                                    start: 0,
                                    end: raw_token.len(),
                                },
                            });
                            keyword_indices.push(jstar_tokens.len());
                            Some(idx)
                        } else {
                            None
                        };
                        jstar_tokens.push(JStarToken {
                            original: lower,
                            is_number: false,
                            keyword_slot: slot,
                        });
                    }
                }

                // Run only keyword tokens through morphlex
                let (kw_lemmas, kw_vectors) = if keyword_tokens.is_empty() {
                    (Vec::new(), Vec::new())
                } else {
                    let morphs = crate::morphology::analyze(&keyword_tokens)?;
                    let kw_lemmas: Vec<String> = morphs.iter().map(|m| m.lemma.clone()).collect();
                    let tree = crate::ast::build(&morphs)?;
                    let semnodes = crate::semantics::annotate(&tree)?;
                    let kw_vectors = crate::vectorizer::vectorize(&semnodes)?;
                    (kw_lemmas, kw_vectors)
                };

                for jt in &jstar_tokens {
                    if jt.is_number {
                        let clean = jt.original.replace(',', "");
                        originals.push(clean.clone());
                        lemmas.push(clean.clone());
                        vectors.push(TokenVector {
                            id: crate::vectorizer::hash_to_i32(&jt.original),
                            lemma_id: crate::vectorizer::hash_to_i32(&clean),
                            pos: token_map::POS_LITERAL,
                            role: 0,
                            morph: 0,
                        });
                    } else if let Some(ki) = jt.keyword_slot {
                        if ki < kw_lemmas.len() && ki < kw_vectors.len() {
                            originals.push(jt.original.clone());
                            lemmas.push(kw_lemmas[ki].clone());
                            let mut v = kw_vectors[ki];
                            // Ensure the id uses the original form's hash
                            // for keyword table lookup in resolve().
                            v.id = crate::vectorizer::hash_to_i32(&jt.original);
                            vectors.push(v);
                        } else {
                            // Morphlex pipeline produced fewer outputs than inputs
                            // (phrase merging or dropped tokens). Fall back to a
                            // synthetic POS_NOUN vector; the keyword table will still
                            // resolve the id deterministically.
                            let hash = crate::vectorizer::hash_to_i32(&jt.original);
                            originals.push(jt.original.clone());
                            lemmas.push(jt.original.clone());
                            vectors.push(TokenVector {
                                id: hash,
                                lemma_id: hash,
                                pos: 0, // POS_NOUN
                                role: 0,
                                morph: 0,
                            });
                        }
                    } else {
                        // Non-keyword identifier: synthetic POS_NOUN vector
                        let hash = crate::vectorizer::hash_to_i32(&jt.original);
                        originals.push(jt.original.clone());
                        lemmas.push(jt.original.clone());
                        vectors.push(TokenVector {
                            id: hash,
                            lemma_id: hash,
                            pos: 0, // POS_NOUN
                            role: 0,
                            morph: 0,
                        });
                    }
                }
            }
        }
    }

    Ok((originals, lemmas, vectors))
}

/// Strip `# ...` comments from source while preserving `#` inside double-quoted strings.
fn strip_comments(input: &str) -> String {
    let mut output = String::with_capacity(input.len());
    let mut in_string = false;
    let mut chars = input.chars().peekable();
    while let Some(ch) = chars.next() {
        if ch == '"' {
            in_string = !in_string;
            output.push(ch);
        } else if ch == '#' && !in_string {
            // Skip to end of line; preserve the newline so surrounding
            // whitespace / line structure stays intact.
            for c in chars.by_ref() {
                if c == '\n' {
                    output.push(c);
                    break;
                }
            }
        } else {
            output.push(ch);
        }
    }
    output
}

/// Pre-process hex literals in source text.
/// Replaces `0x[0-9a-fA-F]+` with the equivalent decimal string
/// so the morphlex lexer (which only handles decimal numbers) can parse them.
fn preprocess_hex_literals(input: &str) -> String {
    let mut result = String::with_capacity(input.len());
    let mut chars = input.chars().peekable();
    while let Some(ch) = chars.next() {
        if ch == '0' {
            if chars.peek() == Some(&'x') || chars.peek() == Some(&'X') {
                chars.next(); // consume 'x'/'X'
                let mut hex = String::new();
                while let Some(&c) = chars.peek() {
                    if c.is_ascii_hexdigit() {
                        hex.push(c);
                        chars.next();
                    } else {
                        break;
                    }
                }
                if !hex.is_empty() {
                    // Parse as u64 so values with bit 63 set (e.g. kernel high
                    // base addresses) preserve their bit pattern when stored as
                    // i64 in the IR.
                    if let Ok(val) = u64::from_str_radix(&hex, 16) {
                        result.push_str(&(val as i64).to_string());
                    } else {
                        // Overflow or invalid -- emit as-is
                        result.push_str("0x");
                        result.push_str(&hex);
                    }
                } else {
                    // Just "0x" with nothing after -- emit literal
                    result.push_str("0x");
                }
            } else {
                result.push(ch);
            }
        } else {
            result.push(ch);
        }
    }
    result
}

// --- Raw Tokenization (--raw mode for self-hosting verification) ----------
//
// Bypasses the morphlex NLP pipeline entirely. Tokenizes by whitespace,
// classifies by BLAKE3 keyword hash. Produces identical TokenCategory
// sequences as the NLP pipeline for valid JStar programs.
//
// The self-hosted compiler (compiler.jstr) tokenizes byte-by-byte, which
// is equivalent to this raw tokenizer. If both produce the same ELF binary,
// self-hosting is verified.

/// Tokenize input for JStar using raw whitespace splitting (no NLP).
///
/// Same contract as `tokenize_jstar()`: returns (lemmas, vectors).
/// Keywords resolve identically via BLAKE3 hash. Non-keywords get POS_NOUN (0)
/// which maps to TokenCategory::Data -- correct for variable names.
pub fn tokenize_jstar_raw(input: &str) -> MorphResult<(Vec<String>, Vec<TokenVector>)> {
    let mut lemmas = Vec::new();
    let mut vectors = Vec::new();

    // Phase 0: strip comments while preserving '#' inside quoted strings.
    let filtered = strip_comments(input);

    // Phase 1: extract string literals, split into Code/Str segments
    struct Seg {
        is_str: bool,
        text: String,
    }
    let mut segments: Vec<Seg> = Vec::new();
    let mut current = String::new();
    let mut chars = filtered.chars().peekable();

    while let Some(ch) = chars.next() {
        if ch == '"' {
            if !current.is_empty() {
                segments.push(Seg {
                    is_str: false,
                    text: std::mem::take(&mut current),
                });
            }
            let mut s = String::new();
            for c in chars.by_ref() {
                if c == '"' {
                    break;
                }
                s.push(c);
            }
            segments.push(Seg {
                is_str: true,
                text: s,
            });
        } else {
            current.push(ch);
        }
    }
    if !current.is_empty() {
        segments.push(Seg {
            is_str: false,
            text: current,
        });
    }

    for seg in &segments {
        if seg.is_str {
            // String literal
            lemmas.push(seg.text.clone());
            vectors.push(TokenVector {
                id: crate::vectorizer::hash_to_i32(&seg.text),
                lemma_id: crate::vectorizer::hash_to_i32(&seg.text),
                pos: token_map::POS_STRING,
                role: 0,
                morph: 0,
            });
        } else {
            // Code segment: preprocess hex, split on whitespace
            let processed = preprocess_hex_literals(&seg.text);
            for token in processed.split_whitespace() {
                let lower = token.to_lowercase();
                let clean = lower.replace(',', "");

                // Check if it is a number
                if clean.parse::<i64>().is_ok() {
                    lemmas.push(clean.clone());
                    vectors.push(TokenVector {
                        id: crate::vectorizer::hash_to_i32(&lower),
                        lemma_id: crate::vectorizer::hash_to_i32(&clean),
                        pos: token_map::POS_LITERAL,
                        role: 0,
                        morph: 0,
                    });
                } else {
                    // Word token: POS_NOUN for all (keywords resolved by id in resolve())
                    lemmas.push(lower.clone());
                    vectors.push(TokenVector {
                        id: crate::vectorizer::hash_to_i32(&lower),
                        lemma_id: crate::vectorizer::hash_to_i32(&lower),
                        pos: 0, // POS_NOUN
                        role: 0,
                        morph: 0,
                    });
                }
            }
        }
    }

    Ok((lemmas, vectors))
}
