// morphlex_arm64.s -- Morphlex pipeline in ARM64 (AArch64) assembly
// GAS syntax, Apple Silicon / macOS target
// No libc. Direct syscalls.
//
// Implements: Lexer -> Morphology -> Vectorizer
// Input:  stdin (raw English text)
// Output: stdout (TokenVector dump)
//
// Build:  as -arch arm64 -o morphlex_arm64.o morphlex_arm64.s
//         ld -o morphlex_arm64 morphlex_arm64.o -lSystem -syslibroot $(xcrun -sdk macosx --show-sdk-path)
// Run:    echo "the quick brown fox" | ./morphlex_arm64

// --- Constants ---------------------------------------------------------------

.equ TOKEN_WORD,        0
.equ TOKEN_NUMBER,      1
.equ TOKEN_PUNCT,       2
.equ TOKEN_WHITESPACE,  3
.equ TOKEN_CONTRACTION, 4
.equ TOKEN_HYPHENATED,  5

.equ POS_NOUN,          0
.equ POS_VERB,          1
.equ POS_ADJECTIVE,     2
.equ POS_ADVERB,        3
.equ POS_PRONOUN,       4
.equ POS_PREPOSITION,   5
.equ POS_CONJUNCTION,   6
.equ POS_DETERMINER,    7
.equ POS_INTERJECTION,  8
.equ POS_PARTICLE,      9
.equ POS_LITERAL,       10

.equ ROLE_AGENT,        0
.equ ROLE_ACTION,       1
.equ ROLE_PATIENT,      2
.equ ROLE_MODIFIER,     6

.equ MORPH_HAS_PREFIX,      1
.equ MORPH_HAS_SUFFIX,      2
.equ MORPH_IS_COMPOUND,     8
.equ MORPH_IS_CONTRACTION,  16
.equ MORPH_IS_ROOT_ONLY,    32
.equ MORPH_MULTI_ROOT,      64
.equ MORPH_PREFIX_NEG,      128
.equ MORPH_PREFIX_REP,      256
.equ MORPH_SUFFIX_NOUN,     512
.equ MORPH_SUFFIX_VERB,     1024
.equ MORPH_SUFFIX_ADJ,      2048
.equ MORPH_SUFFIX_ADV,      4096

.equ ROLE_INSTRUMENT,   3
.equ ROLE_LOCATION,     4
.equ ROLE_TEMPORAL,     5
.equ ROLE_QUANTIFIER,   7
.equ ROLE_CONNECTOR,    8

.equ PHRASE_NOUN,           0
.equ PHRASE_VERB,           1
.equ PHRASE_ADJECTIVAL,     2
.equ PHRASE_ADVERBIAL,      3
.equ PHRASE_PREPOSITIONAL,  4
.equ PHRASE_SINGLE,         0xFF

.equ WORDINFO_SIZE,     40
.equ PHRASEENT_SIZE,    16

.equ INPUT_BUF_SIZE,    262144      // 256 KB
.equ MAX_TOKENS,        65536
.equ TOKEN_SIZE,        24
.equ VECTOR_SIZE,       12

// macOS syscall numbers (BSD style)
.equ SYS_read,          3
.equ SYS_write,         4
.equ SYS_exit,          1

// --- Data Section ------------------------------------------------------------

.section __DATA,__data

.align 3

// Prefix table: length-prefixed strings, longest first
prefix_table:
    .byte 7
    .ascii "counter"
    .byte 5
    .ascii "extra"
    .byte 5
    .ascii "hyper"
    .byte 5
    .ascii "inter"
    .byte 5
    .ascii "multi"
    .byte 5
    .ascii "super"
    .byte 5
    .ascii "trans"
    .byte 5
    .ascii "ultra"
    .byte 5
    .ascii "under"
    .byte 4
    .ascii "anti"
    .byte 4
    .ascii "auto"
    .byte 4
    .ascii "down"
    .byte 4
    .ascii "fore"
    .byte 4
    .ascii "mega"
    .byte 4
    .ascii "mono"
    .byte 4
    .ascii "over"
    .byte 4
    .ascii "poly"
    .byte 4
    .ascii "post"
    .byte 4
    .ascii "semi"
    .byte 3
    .ascii "dis"
    .byte 3
    .ascii "mid"
    .byte 3
    .ascii "mis"
    .byte 3
    .ascii "non"
    .byte 3
    .ascii "out"
    .byte 3
    .ascii "pre"
    .byte 3
    .ascii "pro"
    .byte 3
    .ascii "sub"
    .byte 3
    .ascii "tri"
    .byte 2
    .ascii "de"
    .byte 2
    .ascii "il"
    .byte 2
    .ascii "im"
    .byte 2
    .ascii "in"
    .byte 2
    .ascii "ir"
    .byte 2
    .ascii "re"
    .byte 2
    .ascii "un"
    .byte 2
    .ascii "up"
    .byte 0
prefix_table_end:

// Suffix table: length-prefixed string + POS byte, longest first
// Format: [len][string][pos]
suffix_table:
    .byte 5
    .ascii "ation"
    .byte POS_NOUN
    .hword 512
    .byte 4
    .ascii "ment"
    .byte POS_NOUN
    .hword 512
    .byte 4
    .ascii "ness"
    .byte POS_NOUN
    .hword 512
    .byte 4
    .ascii "able"
    .byte POS_ADJECTIVE
    .hword 2048
    .byte 4
    .ascii "ible"
    .byte POS_ADJECTIVE
    .hword 2048
    .byte 3
    .ascii "ful"
    .byte POS_ADJECTIVE
    .hword 2048
    .byte 4
    .ascii "less"
    .byte POS_ADJECTIVE
    .hword 2048
    .byte 3
    .ascii "ous"
    .byte POS_ADJECTIVE
    .hword 2048
    .byte 3
    .ascii "ive"
    .byte POS_ADJECTIVE
    .hword 2048
    .byte 4
    .ascii "tion"
    .byte POS_NOUN
    .hword 512
    .byte 4
    .ascii "sion"
    .byte POS_NOUN
    .hword 512
    .byte 3
    .ascii "ing"
    .byte POS_VERB
    .hword 0
    .byte 4
    .ascii "ings"
    .byte POS_NOUN
    .hword 0
    .byte 4
    .ascii "ence"
    .byte POS_NOUN
    .hword 512
    .byte 4
    .ascii "ance"
    .byte POS_NOUN
    .hword 512
    .byte 3
    .ascii "ity"
    .byte POS_NOUN
    .hword 512
    .byte 3
    .ascii "ist"
    .byte POS_NOUN
    .hword 512
    .byte 3
    .ascii "ism"
    .byte POS_NOUN
    .hword 512
    .byte 3
    .ascii "ize"
    .byte POS_VERB
    .hword 1024
    .byte 3
    .ascii "ise"
    .byte POS_VERB
    .hword 1024
    .byte 3
    .ascii "ify"
    .byte POS_VERB
    .hword 1024
    .byte 3
    .ascii "ary"
    .byte POS_ADJECTIVE
    .hword 2048
    .byte 3
    .ascii "ory"
    .byte POS_ADJECTIVE
    .hword 2048
    .byte 3
    .ascii "ery"
    .byte POS_NOUN
    .hword 512
    .byte 4
    .ascii "ally"
    .byte POS_ADVERB
    .hword 4096
    .byte 3
    .ascii "ily"
    .byte POS_ADVERB
    .hword 4096
    .byte 2
    .ascii "ly"
    .byte POS_ADVERB
    .hword 4096
    .byte 2
    .ascii "er"
    .byte POS_ADJECTIVE
    .hword 0
    .byte 2
    .ascii "or"
    .byte POS_NOUN
    .hword 0
    .byte 2
    .ascii "ed"
    .byte POS_VERB
    .hword 0
    .byte 2
    .ascii "en"
    .byte POS_VERB
    .hword 1024
    .byte 2
    .ascii "es"
    .byte POS_NOUN
    .hword 0
    .byte 2
    .ascii "al"
    .byte POS_ADJECTIVE
    .hword 2048
    .byte 1
    .ascii "s"
    .byte POS_NOUN
    .hword 0
    .byte 0
suffix_table_end:

// Lemma -> POS lookup (function words)
// Format: [len][string][pos]
lemma_pos_table:
    .byte 3
    .ascii "the"
    .byte 7
    .byte 1
    .ascii "a"
    .byte 7
    .byte 2
    .ascii "an"
    .byte 7
    .byte 4
    .ascii "this"
    .byte 7
    .byte 4
    .ascii "that"
    .byte 7
    .byte 5
    .ascii "these"
    .byte 7
    .byte 5
    .ascii "those"
    .byte 7
    .byte 2
    .ascii "my"
    .byte 7
    .byte 4
    .ascii "your"
    .byte 7
    .byte 3
    .ascii "his"
    .byte 7
    .byte 3
    .ascii "her"
    .byte 7
    .byte 3
    .ascii "its"
    .byte 7
    .byte 3
    .ascii "our"
    .byte 7
    .byte 5
    .ascii "their"
    .byte 7
    .byte 4
    .ascii "some"
    .byte 7
    .byte 3
    .ascii "any"
    .byte 7
    .byte 2
    .ascii "no"
    .byte 7
    .byte 5
    .ascii "every"
    .byte 7
    .byte 4
    .ascii "each"
    .byte 7
    .byte 3
    .ascii "all"
    .byte 7
    .byte 4
    .ascii "both"
    .byte 7
    .byte 3
    .ascii "few"
    .byte 7
    .byte 4
    .ascii "many"
    .byte 7
    .byte 4
    .ascii "much"
    .byte 7
    .byte 7
    .ascii "several"
    .byte 7
    .byte 1
    .ascii "i"
    .byte 4
    .byte 2
    .ascii "me"
    .byte 4
    .byte 2
    .ascii "we"
    .byte 4
    .byte 2
    .ascii "us"
    .byte 4
    .byte 3
    .ascii "you"
    .byte 4
    .byte 2
    .ascii "he"
    .byte 4
    .byte 3
    .ascii "him"
    .byte 4
    .byte 3
    .ascii "she"
    .byte 4
    .byte 2
    .ascii "it"
    .byte 4
    .byte 4
    .ascii "they"
    .byte 4
    .byte 4
    .ascii "them"
    .byte 4
    .byte 3
    .ascii "who"
    .byte 4
    .byte 4
    .ascii "whom"
    .byte 4
    .byte 4
    .ascii "what"
    .byte 4
    .byte 5
    .ascii "which"
    .byte 4
    .byte 6
    .ascii "myself"
    .byte 4
    .byte 8
    .ascii "yourself"
    .byte 4
    .byte 2
    .ascii "in"
    .byte 5
    .byte 2
    .ascii "on"
    .byte 5
    .byte 2
    .ascii "at"
    .byte 5
    .byte 2
    .ascii "to"
    .byte 5
    .byte 3
    .ascii "for"
    .byte 5
    .byte 4
    .ascii "with"
    .byte 5
    .byte 2
    .ascii "by"
    .byte 5
    .byte 4
    .ascii "from"
    .byte 5
    .byte 2
    .ascii "of"
    .byte 5
    .byte 5
    .ascii "about"
    .byte 5
    .byte 4
    .ascii "into"
    .byte 5
    .byte 7
    .ascii "through"
    .byte 5
    .byte 6
    .ascii "during"
    .byte 5
    .byte 6
    .ascii "before"
    .byte 5
    .byte 5
    .ascii "after"
    .byte 5
    .byte 5
    .ascii "above"
    .byte 5
    .byte 5
    .ascii "below"
    .byte 5
    .byte 7
    .ascii "between"
    .byte 5
    .byte 5
    .ascii "under"
    .byte 5
    .byte 4
    .ascii "over"
    .byte 5
    .byte 2
    .ascii "up"
    .byte 5
    .byte 4
    .ascii "down"
    .byte 5
    .byte 3
    .ascii "out"
    .byte 5
    .byte 3
    .ascii "off"
    .byte 5
    .byte 4
    .ascii "near"
    .byte 5
    .byte 3
    .ascii "and"
    .byte 6
    .byte 3
    .ascii "but"
    .byte 6
    .byte 2
    .ascii "or"
    .byte 6
    .byte 3
    .ascii "nor"
    .byte 6
    .byte 2
    .ascii "so"
    .byte 6
    .byte 3
    .ascii "yet"
    .byte 6
    .byte 7
    .ascii "because"
    .byte 6
    .byte 8
    .ascii "although"
    .byte 6
    .byte 5
    .ascii "while"
    .byte 6
    .byte 2
    .ascii "if"
    .byte 6
    .byte 6
    .ascii "unless"
    .byte 6
    .byte 5
    .ascii "until"
    .byte 6
    .byte 5
    .ascii "since"
    .byte 6
    .byte 7
    .ascii "whether"
    .byte 6
    .byte 2
    .ascii "is"
    .byte 1
    .byte 2
    .ascii "am"
    .byte 1
    .byte 3
    .ascii "are"
    .byte 1
    .byte 3
    .ascii "was"
    .byte 1
    .byte 4
    .ascii "were"
    .byte 1
    .byte 2
    .ascii "be"
    .byte 1
    .byte 4
    .ascii "been"
    .byte 1
    .byte 5
    .ascii "being"
    .byte 1
    .byte 4
    .ascii "have"
    .byte 1
    .byte 3
    .ascii "has"
    .byte 1
    .byte 3
    .ascii "had"
    .byte 1
    .byte 2
    .ascii "do"
    .byte 1
    .byte 4
    .ascii "does"
    .byte 1
    .byte 3
    .ascii "did"
    .byte 1
    .byte 4
    .ascii "will"
    .byte 1
    .byte 5
    .ascii "would"
    .byte 1
    .byte 5
    .ascii "shall"
    .byte 1
    .byte 6
    .ascii "should"
    .byte 1
    .byte 3
    .ascii "may"
    .byte 1
    .byte 5
    .ascii "might"
    .byte 1
    .byte 3
    .ascii "can"
    .byte 1
    .byte 5
    .ascii "could"
    .byte 1
    .byte 4
    .ascii "must"
    .byte 1
    .byte 2
    .ascii "go"
    .byte 1
    .byte 3
    .ascii "get"
    .byte 1
    .byte 4
    .ascii "make"
    .byte 1
    .byte 4
    .ascii "know"
    .byte 1
    .byte 5
    .ascii "think"
    .byte 1
    .byte 4
    .ascii "take"
    .byte 1
    .byte 4
    .ascii "come"
    .byte 1
    .byte 3
    .ascii "see"
    .byte 1
    .byte 4
    .ascii "want"
    .byte 1
    .byte 4
    .ascii "give"
    .byte 1
    .byte 3
    .ascii "use"
    .byte 1
    .byte 4
    .ascii "find"
    .byte 1
    .byte 4
    .ascii "tell"
    .byte 1
    .byte 3
    .ascii "say"
    .byte 1
    .byte 4
    .ascii "said"
    .byte 1
    .byte 2
    .ascii "oh"
    .byte 8
    .byte 2
    .ascii "ah"
    .byte 8
    .byte 3
    .ascii "wow"
    .byte 8
    .byte 4
    .ascii "ouch"
    .byte 8
    .byte 3
    .ascii "hey"
    .byte 8
    .byte 5
    .ascii "hello"
    .byte 8
    .byte 2
    .ascii "hi"
    .byte 8
    .byte 3
    .ascii "yes"
    .byte 8
    .byte 6
    .ascii "please"
    .byte 8
    .byte 6
    .ascii "thanks"
    .byte 8
    .byte 3
    .ascii "not"
    .byte 9
    .byte 3
    .ascii "n't"
    .byte 9
    .byte 0
lemma_pos_table_end:

// Preposition -> semantic role tables (semantics.rs infer_prepositional_role)
// Format: [len][string], 0-terminated
prep_spatial_table:
    .byte 2
    .ascii "in"
    .byte 2
    .ascii "on"
    .byte 2
    .ascii "at"
    .byte 4
    .ascii "near"
    .byte 5
    .ascii "above"
    .byte 5
    .ascii "below"
    .byte 7
    .ascii "between"
    .byte 5
    .ascii "under"
    .byte 4
    .ascii "over"
    .byte 4
    .ascii "into"
    .byte 7
    .ascii "through"
    .byte 0

prep_temporal_table:
    .byte 6
    .ascii "before"
    .byte 5
    .ascii "after"
    .byte 6
    .ascii "during"
    .byte 5
    .ascii "until"
    .byte 5
    .ascii "since"
    .byte 0

prep_instrumental_table:
    .byte 4
    .ascii "with"
    .byte 2
    .ascii "by"
    .byte 0

// Negation prefixes (vectorizer.rs pack_morph_flags)
prefix_neg_table:
    .byte 2
    .ascii "un"
    .byte 3
    .ascii "dis"
    .byte 2
    .ascii "in"
    .byte 2
    .ascii "im"
    .byte 2
    .ascii "il"
    .byte 2
    .ascii "ir"
    .byte 3
    .ascii "non"
    .byte 4
    .ascii "anti"
    .byte 0

// --- BSS Section -------------------------------------------------------------

.section __DATA,__bss

.align 3
input_buf:      .zero INPUT_BUF_SIZE
input_len:      .zero 8

.align 3
token_buf:      .zero TOKEN_SIZE * MAX_TOKENS
token_count:    .zero 8

.align 3
vector_buf:     .zero VECTOR_SIZE * MAX_TOKENS
vector_count:   .zero 8

.align 3
wordinfo_buf:   .zero WORDINFO_SIZE * MAX_TOKENS
word_count:     .zero 8

.align 3
phrase_buf:     .zero PHRASEENT_SIZE * MAX_TOKENS
phrase_count:   .zero 8

.align 3
lemma_buf:      .zero INPUT_BUF_SIZE

// --- Text Section ------------------------------------------------------------

.section __TEXT,__text

// ===========================================================================
// FNV-1a 32-bit hash -- deterministic identity
// In Rust: blake3::hash(input) -> truncate to i32
// Here: FNV-1a for simplicity (same deterministic property)
// Production: link to real BLAKE3
//
// Input:  x0 = data pointer, x1 = length
// Output: w0 = 32-bit hash
// Clobbers: x2, x3, x4, x6  (w5 preserved -- callers hold live values there)
// ===========================================================================
.global _fnv1a_32
.align 4
_fnv1a_32:
    movz w6, #0x9DC5                // FNV offset basis low
    movk w6, #0x811C, lsl #16       // FNV offset basis high (w6 = hash)
    mov w2, #0                      // i = 0
1:  cmp w2, w1                      // while i < len
    b.ge 2f
    ldrb w3, [x0, x2]               // load byte -- x0 pointer preserved
    eor w6, w6, w3                  // hash ^= byte
    movz w4, #0x0193                // FNV prime low
    movk w4, #0x0100, lsl #16       // FNV prime high
    mul w6, w6, w4                  // hash *= prime
    add w2, w2, #1                  // i++
    b 1b
2:  mov w0, w6                      // return hash
    ret

// ===========================================================================
// consume_while -- consume characters while predicate holds
// In Rust: fn consume_while(chars, predicate) -> usize
//
// Input:  x0 = input pointer, x1 = current index, x2 = max_len
//         w3 = character class (0=whitespace, 1=alpha, 2=alnum, 3=numeric)
// Output: x0 = new index
// Clobbers: x4, x5
// ===========================================================================
consume_while:
    mov x4, x1                      // x4 = current index
1:  cmp x4, x2                      // while index < max_len
    b.ge 9f
    ldrb w5, [x0, x4]               // load char

    // Check class
    cmp w3, #0                      // whitespace?
    b.eq 2f
    cmp w3, #1                      // alphabetic?
    b.eq 3f
    cmp w3, #2                      // alphanumeric?
    b.eq 4f
    cmp w3, #3                      // numeric?
    b.eq 5f
    b 9f                            // unknown -> stop

2:  // Whitespace: space(32), tab(9), newline(10), CR(13)
    cmp w5, #' '
    b.eq 6f
    cmp w5, #9
    b.eq 6f
    cmp w5, #10
    b.eq 6f
    cmp w5, #13
    b.eq 6f
    b 9f

3:  // Alphabetic: a-z, A-Z
    cmp w5, #'a'
    b.lt 7f
    cmp w5, #'z'
    b.le 6f
7:  cmp w5, #'A'
    b.lt 9f
    cmp w5, #'Z'
    b.le 6f
    b 9f

4:  // Alphanumeric: a-z, A-Z, 0-9
    cmp w5, #'a'
    b.lt 8f
    cmp w5, #'z'
    b.le 6f
8:  cmp w5, #'A'
    b.lt 10f
    cmp w5, #'Z'
    b.le 6f
10: cmp w5, #'0'
    b.lt 9f
    cmp w5, #'9'
    b.le 6f
    b 9f

5:  // Numeric: 0-9, '.', ','
    cmp w5, #'0'
    b.lt 11f
    cmp w5, #'9'
    b.le 6f
11: cmp w5, #'.'
    b.eq 6f
    cmp w5, #','
    b.eq 6f
    b 9f

6:  add x4, x4, #1                  // match -> advance
    b 1b

9:  mov x0, x4                      // return new index
    ret

// ===========================================================================
// lex_word -- lex a word token (contraction / hyphenated detection)
// In Rust: fn lex_word(input, chars, start) -> Token
//
// Input:  x0 = input pointer, x1 = start index, x2 = max_len
// Output: x0 = end index, w1 = token kind
// Clobbers: x3, x4, x5, x6, x7
// ===========================================================================
lex_word:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!

    mov x19, x0                     // x19 = input pointer
    mov x20, x2                     // x20 = max_len

    // Consume alphabetic characters
    mov x0, x19
    mov x1, x1                      // current index (start)
    mov x2, x20
    mov w3, #1                      // alphabetic class
    bl consume_while
    mov x21, x0                     // x21 = end of base word

    mov w22, TOKEN_WORD             // default kind = Word

    // Check for contraction: apostrophe followed by letters
    cmp x21, x20
    b.ge 6f                         // at end -> done, return
    ldrb w3, [x19, x21]
    cmp w3, #0x27                   // '\''
    b.ne 2f                         // not apostrophe -> check hyphen

    // Found apostrophe -- peek next
    add x4, x21, #1
    cmp x4, x20
    b.ge 3f                         // apostrophe at end -> include it
    ldrb w5, [x19, x4]
    // Check if next char is alphabetic
    cmp w5, #'a'
    b.lt 4f
    cmp w5, #'z'
    b.le 5f
4:  cmp w5, #'A'
    b.lt 3f                         // not alpha -> apostrophe at end
    cmp w5, #'Z'
    b.le 5f
    b 3f

5:  // It IS a contraction -- consume the rest
    mov x0, x19
    mov x1, x4
    mov x2, x20
    mov w3, #1                      // alphabetic
    bl consume_while
    mov x21, x0
    mov w22, TOKEN_CONTRACTION
    b 6f

3:  // Apostrophe at end -- include it in word
    add x21, x21, #1
    b 6f

2:  // Check for hyphenated: '-' followed by letters
    ldrb w3, [x19, x21]
    cmp w3, #'-'
    b.ne 6f                         // not hyphen -> done

    add x4, x21, #1
    cmp x4, x20
    b.ge 7f                         // hyphen at end -> include it
    ldrb w5, [x19, x4]
    cmp w5, #'a'
    b.lt 8f
    cmp w5, #'z'
    b.le 9f
8:  cmp w5, #'A'
    b.lt 7f                         // not alpha -> hyphen at end
    cmp w5, #'Z'
    b.le 9f
    b 7f

9:  // It IS hyphenated -- consume the rest
    mov x0, x19
    mov x1, x4
    mov x2, x20
    mov w3, #1                      // alphabetic
    bl consume_while
    mov x21, x0
    mov w22, TOKEN_HYPHENATED
    b 6f

7:  // Hyphen at end -- include it
    add x21, x21, #1

6:  mov x0, x21                     // return end index
    mov w1, w22                     // return token kind

    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===========================================================================
// lex -- main lexer entry point
// In Rust: pub fn lex(input: &str) -> MorphResult<Vec<Token>>
//
// Input:  x0 = input pointer, x1 = input length
// Output: x0 = token buffer pointer, x1 = token count
// Clobbers: x2, x3, x4, x5, x6, x7
// ===========================================================================
.global _lex
.align 4
_lex:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!
    stp x25, x26, [sp, #-16]!

    mov x19, x0                     // x19 = input pointer
    mov x20, x1                     // x20 = input length
    adrp x21, token_buf@PAGE
    add x21, x21, token_buf@PAGEOFF // x21 = token buffer
    mov x22, #0                     // x22 = current input index
    mov x23, #0                     // x23 = token count

1:  cmp x22, x20                    // while index < length
    b.ge 9f
    cmp x23, MAX_TOKENS             // token buffer full?
    b.ge 9f

    ldrb w4, [x19, x22]             // peek char

    // Whitespace?
    cmp w4, #' '
    b.eq 2f
    cmp w4, #9
    b.eq 2f
    cmp w4, #10
    b.eq 2f
    cmp w4, #13
    b.eq 2f

    // Numeric?
    cmp w4, #'0'
    b.lt 3f
    cmp w4, #'9'
    b.le 4f
3:
    // Alphabetic?
    cmp w4, #'a'
    b.lt 5f
    cmp w4, #'z'
    b.le 6f
5:  cmp w4, #'A'
    b.lt 7f                         // punctuation
    cmp w4, #'Z'
    b.le 6f
    b 7f                            // punctuation

2:  // -- Whitespace token --
    mov x0, x19
    mov x1, x22
    mov x2, x20
    mov w3, #0                      // whitespace class
    bl consume_while
    mov x24, x0                     // x24 = end index

    // Emit token
    mov w5, TOKEN_WHITESPACE
    strb w5, [x21]
    str x22, [x21, #8]              // lexeme_start
    str x24, [x21, #16]             // lexeme_end
    add x21, x21, TOKEN_SIZE
    add x23, x23, #1
    mov x22, x24
    b 1b

4:  // -- Number token --
    mov x0, x19
    mov x1, x22
    mov x2, x20
    mov w3, #3                      // numeric class
    bl consume_while
    mov x24, x0

    mov w5, TOKEN_NUMBER
    strb w5, [x21]
    str x22, [x21, #8]
    str x24, [x21, #16]
    add x21, x21, TOKEN_SIZE
    add x23, x23, #1
    mov x22, x24
    b 1b

6:  // -- Word / Contraction / Hyphenated token --
    mov x0, x19
    mov x1, x22
    mov x2, x20
    bl lex_word
    mov x24, x0                     // end index
    mov w25, w1                     // token kind

    strb w25, [x21]
    str x22, [x21, #8]
    str x24, [x21, #16]
    add x21, x21, TOKEN_SIZE
    add x23, x23, #1
    mov x22, x24
    b 1b

7:  // -- Punctuation token --
    mov w5, TOKEN_PUNCT
    strb w5, [x21]
    str x22, [x21, #8]
    add x24, x22, #1
    str x24, [x21, #16]
    add x21, x21, TOKEN_SIZE
    add x23, x23, #1
    mov x22, x24
    b 1b

9:  // Done
    adrp x0, token_buf@PAGE
    add x0, x0, token_buf@PAGEOFF
    mov x1, x23
    adrp x2, token_count@PAGE
    add x2, x2, token_count@PAGEOFF
    str x23, [x2]

    ldp x25, x26, [sp], #16
    ldp x23, x24, [sp], #16
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===========================================================================
// strip_prefix -- try to strip a known prefix from a word
// In Rust: fn strip_prefix(word: &str) -> Option<(&'static str, &str)>
//
// Input:  x0 = word pointer, x1 = word length
// Output: x0 = prefix length (0 = no match), x1 = remainder pointer
// Clobbers: x2, x3, x4, x5, x6, x7
// ===========================================================================
strip_prefix:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!

    mov x19, x0                     // x19 = word pointer
    mov x20, x1                     // x20 = word length
    adrp x21, prefix_table@PAGE
    add x21, x21, prefix_table@PAGEOFF // x21 = table cursor

1:  adrp x2, prefix_table_end@PAGE
    add x2, x2, prefix_table_end@PAGEOFF
    cmp x21, x2
    b.ge 9f                         // end of table -> no match

    ldrb w3, [x21]                  // load prefix length
    cbz w3, 9f                      // zero length -> end

    // Check if word starts with this prefix AND remainder >= 3
    cmp w3, w20                     // prefix longer than word?
    b.ge 3f                         // skip

    // Compute remainder length
    sub w4, w20, w3                 // remainder = word_len - prefix_len
    cmp w4, #3                      // MIN_ROOT_LEN
    b.lt 3f                         // too short -> skip

    // Compare bytes
    add x5, x21, #1                 // prefix string start
    mov w6, #0                      // i = 0
2:  cmp w6, w3
    b.ge 8f                         // full match!
    ldrb w7, [x19, x6]
    ldrb w2, [x5, x6]
    cmp w7, w2
    b.ne 3f                         // mismatch -> try next prefix
    add w6, w6, #1
    b 2b

8:  // Match found
    mov x0, x3                      // return prefix length
    add x1, x19, x3                 // return remainder pointer
    b 10f

3:  // Advance to next prefix entry
    ldrb w3, [x21]
    add x21, x21, #1                // skip length byte
    add x21, x21, x3                // skip string bytes
    b 1b

9:  // No match
    mov x0, #0
    mov x1, x19                     // remainder = original word

10: ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===========================================================================
// strip_suffix -- try to strip a known suffix from a word
// In Rust: fn strip_suffix(word: &str) -> Option<(&'static str, &str)>
//
// Input:  x0 = word pointer, x1 = word length
// Output: x0 = suffix length (0 = no match), x1 = root length
//         w2 = POS if match found (0xFF if no match)
// Clobbers: x3, x4, x5, x6, x7
// ===========================================================================
strip_suffix:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!

    mov x19, x0                     // x19 = word pointer
    mov x20, x1                     // x20 = word length
    adrp x21, suffix_table@PAGE
    add x21, x21, suffix_table@PAGEOFF // x21 = table cursor

1:  adrp x2, suffix_table_end@PAGE
    add x2, x2, suffix_table_end@PAGEOFF
    cmp x21, x2
    b.ge 9f                         // end of table -> no match

    ldrb w3, [x21]                  // load suffix length
    cbz w3, 9f                      // zero length -> end

    // Check if word ends with this suffix AND root >= 3
    cmp w3, w20                     // suffix longer than word?
    b.ge 3f                         // skip

    // Compute root length
    sub w4, w20, w3                 // root_len = word_len - suffix_len
    cmp w4, #3                      // MIN_ROOT_LEN
    b.lt 3f                         // too short -> skip

    // Compare from end of word
    add x5, x21, #1                 // suffix string start
    sub w6, w20, w3                 // start of suffix in word
    mov w7, #0                      // i = 0
2:  cmp w7, w3
    b.ge 8f                         // full match!
    add x2, x19, x6
    ldrb w0, [x2, w7, uxtw]
    ldrb w1, [x5, w7, uxtw]
    cmp w0, w1
    b.ne 3f                         // mismatch -> try next suffix
    add w7, w7, #1
    b 2b

8:  // Match found -- read POS byte and class flag after string
    add x5, x21, #1                 // string start
    ldrb w2, [x5, w3, uxtw]         // load POS byte after string
    add x6, x5, x3
    ldrh w6, [x6, #1]               // load class flag hword after POS
    mov x0, x3                      // return suffix length
    mov x1, x4                      // return root length
    b 10f

3:  // Advance to next suffix entry
    ldrb w3, [x21]
    add x21, x21, #1                // skip length byte
    add x21, x21, x3                // skip string bytes
    add x21, x21, #1                // skip POS byte
    add x21, x21, #2                // skip class flag hword
    b 1b

9:  // No match
    mov x0, #0
    mov x1, x20                     // root = whole word
    mov w2, #0xFF                   // no POS
    mov w6, #0                      // no class flag

10: ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===========================================================================
// infer_pos -- infer part of speech from lemma (function words only)
// In Rust: fn infer_pos(analysis: &MorphAnalysis) -> PartOfSpeech
//
// Input:  x0 = lemma pointer, x1 = lemma length
// Output: w0 = POS constant
// Clobbers: x4, x5, x6, x7
// ===========================================================================
infer_pos:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!

    mov x19, x0                     // x19 = lemma pointer
    mov x20, x1                     // x20 = lemma length

    // Check lemma table (function words)
    adrp x4, lemma_pos_table@PAGE
    add x4, x4, lemma_pos_table@PAGEOFF
1:  ldrb w5, [x4]                   // load lemma length
    cbz w5, 8f                      // end of table -> default

    cmp w5, w20                     // length match?
    b.ne 7f                         // skip

    // Compare bytes
    add x6, x4, #1                  // lemma string start
    mov w7, #0
2:  cmp w7, w5
    b.ge 6f                         // full match!
    ldrb w0, [x19, w7, uxtw]
    ldrb w1, [x6, w7, uxtw]
    cmp w0, w1
    b.ne 7f                         // mismatch
    add w7, w7, #1
    b 2b

6:  // Match -- return POS
    add x6, x4, #1
    ldrb w0, [x6, w5, uxtw]         // load POS byte after string
    b 9f

7:  // Advance to next entry
    ldrb w5, [x4]
    add x4, x4, #1                  // skip length
    add x4, x4, x5                  // skip string
    add x4, x4, #1                  // skip POS byte
    b 1b

8:  // Default: Noun
    mov w0, POS_NOUN

9:  ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// build_wordinfo -- Phase 2: Morphology
// ===============================================================================
// Token stream -> word info array (Rust: morphology::analyze)
// Numbers, whitespace, punctuation are excluded (Rust analyze filter)
// WordInfo entry (40 bytes):
//   +0  lexeme ptr (8)      +8  lexeme len (8)
//   +16 lemma ptr (8)       +24 lemma len (8)
//   +32 pos (1)             +33 prefix_len (1)
//   +34 suffix_len (1)      +35 token kind (1)
//   +36 suffix class flag (2)
//   +38 root count (2)
//
// In:  x0 = token buf, x1 = token count, x2 = input buf
// Out: x0 = wordinfo buf, x1 = word count
build_wordinfo:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!
    stp x25, x26, [sp, #-16]!
    stp x27, x28, [sp, #-16]!

    mov x19, x0                     // token buf
    mov x20, x1                     // token count
    mov x21, x2                     // input buf
    adrp x22, wordinfo_buf@PAGE
    add x22, x22, wordinfo_buf@PAGEOFF // entry cursor
    mov x23, #0                     // token idx
    mov x24, #0                     // word count
    adrp x25, lemma_buf@PAGE
    add x25, x25, lemma_buf@PAGEOFF // lemma copy cursor

1:  cmp x23, x20
    b.ge 90f
    mov x0, #TOKEN_SIZE
    mul x0, x23, x0
    add x26, x19, x0                // x26 = token ptr
    ldrb w4, [x26]                  // kind
    cmp w4, #TOKEN_WORD
    b.eq 2f
    cmp w4, #TOKEN_CONTRACTION
    b.eq 3f
    cmp w4, #TOKEN_HYPHENATED
    b.eq 4f
    b 80f                           // number / whitespace / punct -> skip

2:  // -- simple word --
    ldr x27, [x26, #8]              // lexeme start
    ldr x28, [x26, #16]
    sub x28, x28, x27               // lexeme len
    add x27, x21, x27               // lexeme ptr
    str x27, [x22]
    str x28, [x22, #8]
    strb w4, [x22, #35]
    // strip prefix
    mov x0, x27
    mov x1, x28
    bl strip_prefix                 // x0 = prefix len, x1 = remainder ptr
    strb w0, [x22, #33]             // save prefix len
    mov x1, x28
    sub x1, x1, x0                  // remainder len
    add x0, x27, x0                 // remainder ptr
    bl strip_suffix                 // x0 = sfx len, x1 = root len, w2 = pos, w6 = class flag
    strb w0, [x22, #34]
    strh w6, [x22, #36]
    mov w7, w2                      // pos (or 0xFF)
    str x1, [x22, #24]              // lemma len = root len
    ldrb w2, [x22, #33]             // prefix len
    add x3, x27, x2                 // lemma ptr = lexeme ptr + prefix len
    str x3, [x22, #16]
    // resolve POS
    cmp w7, #0xFF
    b.ne 22f
    mov x0, x3
    // x1 still holds root len
    bl infer_pos
    strb w0, [x22, #32]
    b 23f
22: strb w7, [x22, #32]
23: mov w0, #1
    strh w0, [x22, #38]             // root count = 1
    ldr x6, [x22, #16]              // copy lemma into lemma_buf
    ldr x7, [x22, #24]
    b 70f

3:  // -- contraction: lemma = base before apostrophe; suffix = "'clitic" --
    ldr x27, [x26, #8]
    ldr x28, [x26, #16]
    sub x28, x28, x27
    add x27, x21, x27
    str x27, [x22]
    str x28, [x22, #8]
    strb w4, [x22, #35]
    mov w5, #0                      // scan for apostrophe
31: cmp w5, w28
    b.ge 32f
    ldrb w6, [x27, w5, uxtw]
    cmp w6, #0x27
    b.eq 32f
    add w5, w5, #1
    b 31b
32: mov w0, #0
    strb w0, [x22, #33]             // no prefix
    sub w6, w28, w5
    strb w6, [x22, #34]             // suffix = apostrophe + clitic
    strh w0, [x22, #36]             // class flag 0
    str x27, [x22, #16]             // lemma ptr = base (contiguous in input)
    str x5, [x22, #24]              // lemma len = base len
    mov x0, x27
    mov x1, x5
    bl infer_pos
    strb w0, [x22, #32]
    mov w0, #1
    strh w0, [x22, #38]             // root count = 1
    ldr x6, [x22, #16]
    ldr x7, [x22, #24]
    b 70f

4:  // -- hyphenated: roots = parts; lemma = concatenated parts --
    ldr x27, [x26, #8]
    ldr x28, [x26, #16]
    sub x28, x28, x27
    add x27, x21, x27
    str x27, [x22]
    str x28, [x22, #8]
    strb w4, [x22, #35]
    mov w0, #0
    strb w0, [x22, #33]             // no prefix
    strb w0, [x22, #34]             // no suffix
    strh w0, [x22, #36]             // class flag 0
    mov x6, x25                     // lemma dst = cursor
    mov w7, #0                      // lemma len
    mov w1, #0                      // i
    mov w2, #1                      // root count
41: cmp w1, w28
    b.ge 42f
    ldrb w3, [x27, w1, uxtw]
    cmp w3, #'-'
    b.ne 43f
    add w2, w2, #1                  // new root part
    b 44f
43: strb w3, [x25, w7, uxtw]
    add w7, w7, #1
44: add w1, w1, #1
    b 41b
42: strh w2, [x22, #38]             // root count
    str x6, [x22, #16]              // lemma ptr
    str x7, [x22, #24]              // lemma len (x7 zero-extended)
    add x25, x25, x7                // advance cursor
    mov x0, x6
    mov x1, x7
    bl infer_pos
    strb w0, [x22, #32]
    b 79f

70: // copy lemma into lemma_buf (src x6, len x7; dst x25 cursor)
    str x25, [x22, #16]
    str x7, [x22, #24]
    mov w1, #0
71: cmp w1, w7
    b.ge 72f
    ldrb w2, [x6, w1, uxtw]
    strb w2, [x25, w1, uxtw]
    add w1, w1, #1
    b 71b
72: add x25, x25, x7

79: add x22, x22, #WORDINFO_SIZE
    add x24, x24, #1

80: add x23, x23, #1
    b 1b

90: adrp x0, word_count@PAGE
    add x0, x0, word_count@PAGEOFF
    str x24, [x0]
    adrp x0, wordinfo_buf@PAGE
    add x0, x0, wordinfo_buf@PAGEOFF
    mov x1, x24
    ldp x27, x28, [sp], #16
    ldp x25, x26, [sp], #16
    ldp x23, x24, [sp], #16
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// build_phrases -- Phase 3: AST
// ===============================================================================
// Group words into phrases (Rust: ast::build / group_into_phrases)
// Phrase entry (16 bytes):
//   +0 kind (1)   +1 role (1, filled by semantics)
//   +2 word_start (2)   +4 word_count (4)   +8 pad (8)
//
// In:  x0 = wordinfo buf, x1 = word count
// Out: x0 = phrase buf, x1 = phrase count
build_phrases:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!

    mov x19, x0                     // wordinfo buf
    mov x20, x1                     // word count
    adrp x21, phrase_buf@PAGE
    add x21, x21, phrase_buf@PAGEOFF
    mov x22, #0                     // word idx
    mov x23, #0                     // phrase count

1:  cmp x22, x20
    b.ge 90f
    mov x0, #WORDINFO_SIZE
    mul x0, x22, x0
    add x0, x19, x0
    ldrb w1, [x0, #32]              // pos of first word
    strh w22, [x21, #2]             // word_start
    cmp w1, #POS_DETERMINER
    b.eq 2f
    cmp w1, #POS_ADJECTIVE
    b.eq 2f
    cmp w1, #POS_NOUN
    b.eq 2f
    cmp w1, #POS_PRONOUN
    b.eq 2f
    cmp w1, #POS_VERB
    b.eq 3f
    cmp w1, #POS_PREPOSITION
    b.eq 4f
    cmp w1, #POS_ADVERB
    b.eq 5f
    // single-word node (conjunction / interjection / particle)
    mov w2, #PHRASE_SINGLE
    strb w2, [x21]
    mov w3, #1
    str w3, [x21, #4]
    add x22, x22, #1
    b 8f

2:  // -- noun phrase: (Det)? (Adj)* (Noun|Pronoun)+ ; consume >=1 --
    mov w2, #PHRASE_NOUN
    strb w2, [x21]
    mov x3, x22                     // i
    cmp w1, #POS_DETERMINER         // optional determiner
    b.ne 21f
    add x3, x3, #1
21: cmp x3, x20                     // while adjective
    b.ge 22f
    mov x0, #WORDINFO_SIZE
    mul x0, x3, x0
    add x0, x19, x0
    ldrb w4, [x0, #32]
    cmp w4, #POS_ADJECTIVE
    b.ne 22f
    add x3, x3, #1
    b 21b
22: cmp x3, x20                     // while noun | pronoun
    b.ge 23f
    mov x0, #WORDINFO_SIZE
    mul x0, x3, x0
    add x0, x19, x0
    ldrb w4, [x0, #32]
    cmp w4, #POS_NOUN
    b.eq 24f
    cmp w4, #POS_PRONOUN
    b.eq 24f
    b 23f
24: add x3, x3, #1
    b 22b
23: sub x4, x3, x22                 // consumed
    cbnz x4, 25f
    mov x4, #1                      // must consume at least one
25: str w4, [x21, #4]
    add x22, x22, x4
    b 8f

3:  // -- verb phrase: Verb (Adv)* (Particle)? --
    mov w2, #PHRASE_VERB
    strb w2, [x21]
    mov x3, x22
    add x3, x3, #1                  // the verb itself
31: cmp x3, x20                     // while adverb
    b.ge 32f
    mov x0, #WORDINFO_SIZE
    mul x0, x3, x0
    add x0, x19, x0
    ldrb w4, [x0, #32]
    cmp w4, #POS_ADVERB
    b.ne 32f
    add x3, x3, #1
    b 31b
32: cmp x3, x20                     // optional particle
    b.ge 33f
    mov x0, #WORDINFO_SIZE
    mul x0, x3, x0
    add x0, x19, x0
    ldrb w4, [x0, #32]
    cmp w4, #POS_PARTICLE
    b.ne 33f
    add x3, x3, #1
33: sub x4, x3, x22
    str w4, [x21, #4]
    add x22, x22, x4
    b 8f

4:  // -- prepositional phrase: Prep (Det|Adj|Noun|Pronoun)* --
    mov w2, #PHRASE_PREPOSITIONAL
    strb w2, [x21]
    mov x3, x22
    add x3, x3, #1                  // the preposition
41: cmp x3, x20
    b.ge 42f
    mov x0, #WORDINFO_SIZE
    mul x0, x3, x0
    add x0, x19, x0
    ldrb w4, [x0, #32]
    cmp w4, #POS_DETERMINER
    b.eq 43f
    cmp w4, #POS_ADJECTIVE
    b.eq 43f
    cmp w4, #POS_NOUN
    b.eq 43f
    cmp w4, #POS_PRONOUN
    b.eq 43f
    b 42f
43: add x3, x3, #1
    b 41b
42: sub x4, x3, x22
    str w4, [x21, #4]
    add x22, x22, x4
    b 8f

5:  // -- adverbial phrase: one word --
    mov w2, #PHRASE_ADVERBIAL
    strb w2, [x21]
    mov w3, #1
    str w3, [x21, #4]
    add x22, x22, #1

8:  add x21, x21, #PHRASEENT_SIZE
    add x23, x23, #1
    b 1b

90: adrp x0, phrase_count@PAGE
    add x0, x0, phrase_count@PAGEOFF
    str x23, [x0]
    adrp x0, phrase_buf@PAGE
    add x0, x0, phrase_buf@PAGEOFF
    mov x1, x23
    ldp x23, x24, [sp], #16
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// match_len_table -- helper: is (ptr,len) in a [len][str] 0-terminated table?
// ===============================================================================
// In:  x0 = string ptr, x1 = string len, x2 = table ptr
// Out: w0 = 1 if match, 0 if not
// Clobbers: x3-x7
match_len_table:
1:  ldrb w3, [x2]                   // entry len
    cbz w3, 8f
    cmp w3, w1
    b.ne 7f
    add x4, x2, #1                  // entry string
    mov w5, #0
2:  cmp w5, w3
    b.ge 6f
    ldrb w6, [x0, w5, uxtw]
    ldrb w7, [x4, w5, uxtw]
    cmp w6, w7
    b.ne 7f
    add w5, w5, #1
    b 2b
6:  mov w0, #1
    ret
7:  add x2, x2, #1
    add x2, x2, x3
    b 1b
8:  mov w0, #0
    ret

// ===============================================================================
// str_starts / str_ends -- literal prefix/suffix checks for recipes
// ===============================================================================
// str_starts: w0 = 1 if (x0,len x1) starts with (x2, len w3)
// Clobbers: x4-x6
str_starts:
    cmp w3, w1
    b.gt 8f
    mov w4, #0
1:  cmp w4, w3
    b.ge 6f
    ldrb w5, [x0, w4, uxtw]
    ldrb w6, [x2, w4, uxtw]
    cmp w5, w6
    b.ne 8f
    add w4, w4, #1
    b 1b
6:  mov w0, #1
    ret
8:  mov w0, #0
    ret

// str_ends: w0 = 1 if (x0,len x1) ends with (x2, len w3)
// Clobbers: x4-x7
str_ends:
    cmp w3, w1
    b.gt 8f
    sub w4, w1, w3                  // start offset
    mov w5, #0
1:  cmp w5, w3
    b.ge 6f
    add w6, w4, w5
    ldrb w7, [x0, w6, uxtw]
    ldrb w6, [x2, w5, uxtw]
    cmp w7, w6
    b.ne 8f
    add w5, w5, #1
    b 1b
6:  mov w0, #1
    ret
8:  mov w0, #0
    ret

// ===============================================================================
// apply_recipes -- Moderne-style recipe pass on lemma (vectorizer.rs)
// ===============================================================================
// In:  x0 = lemma ptr, x1 = lemma len, w2 = pos, w3 = morph flags
// Out: w0 = pos, w1 = morph flags
apply_recipes:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    mov x19, x0                     // lemma ptr
    mov x20, x1                     // lemma len
    mov w21, w2                     // pos
    mov w22, w3                     // morph

    mov x0, x19
    mov x1, x20
    adrp x2, rc_un@PAGE
    add x2, x2, rc_un@PAGEOFF
    mov w3, #2
    bl str_starts
    cbz w0, 1f
    orr w22, w22, MORPH_PREFIX_NEG
1:
    mov x0, x19
    mov x1, x20
    adrp x2, rc_dis@PAGE
    add x2, x2, rc_dis@PAGEOFF
    mov w3, #3
    bl str_starts
    cbz w0, 2f
    orr w22, w22, MORPH_PREFIX_NEG
2:
    mov x0, x19
    mov x1, x20
    adrp x2, rc_ness@PAGE
    add x2, x2, rc_ness@PAGEOFF
    mov w3, #4
    bl str_ends
    cbz w0, 4f
    mov w21, #POS_NOUN
    orr w22, w22, MORPH_SUFFIX_NOUN
4:
    mov x0, x19
    mov x1, x20
    adrp x2, rc_ment@PAGE
    add x2, x2, rc_ment@PAGEOFF
    mov w3, #4
    bl str_ends
    cbz w0, 5f
    mov w21, #POS_NOUN
    orr w22, w22, MORPH_SUFFIX_NOUN
5:
    mov x0, x19
    mov x1, x20
    adrp x2, rc_ly@PAGE
    add x2, x2, rc_ly@PAGEOFF
    mov w3, #2
    bl str_ends
    cbz w0, 6f
    mov w21, #POS_ADVERB
    orr w22, w22, MORPH_SUFFIX_ADV
6:
    mov x0, x19
    mov x1, x20
    adrp x2, rc_ize@PAGE
    add x2, x2, rc_ize@PAGEOFF
    mov w3, #3
    bl str_ends
    cbz w0, 7f
    mov w21, #POS_VERB
    orr w22, w22, MORPH_SUFFIX_VERB
7:
    mov x0, x19
    mov x1, x20
    adrp x2, rc_able@PAGE
    add x2, x2, rc_able@PAGEOFF
    mov w3, #4
    bl str_ends
    cbz w0, 8f
    mov w21, #POS_ADJECTIVE
    orr w22, w22, MORPH_SUFFIX_ADJ
8:
    mov x0, x19
    mov x1, x20
    adrp x2, rc_ful@PAGE
    add x2, x2, rc_ful@PAGEOFF
    mov w3, #3
    bl str_ends
    cbz w0, 9f
    mov w21, #POS_ADJECTIVE
    orr w22, w22, MORPH_SUFFIX_ADJ
9:
    mov x0, x19
    mov x1, x20
    adrp x2, rc_less@PAGE
    add x2, x2, rc_less@PAGEOFF
    mov w3, #4
    bl str_ends
    cbz w0, 10f
    mov w21, #POS_ADJECTIVE
    orr w22, w22, MORPH_SUFFIX_ADJ
10:

    mov w0, w21
    mov w1, w22
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// annotate_phrases -- Phase 4: Semantics
// ===============================================================================
// Assign semantic roles (Rust: semantics::annotate_sentence)
// SVO structure: NP before verb -> Agent, after -> Patient; VP -> Action;
// prep phrase -> Location/Temporal/Instrument by preposition; else Modifier
//
// In:  x0 = phrase buf, x1 = phrase count
// Out: x0 = phrase buf, x1 = phrase count (roles stored in entries)
annotate_phrases:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!
    stp x25, x26, [sp, #-16]!
    stp x27, x28, [sp, #-16]!

    mov x19, x0                     // phrase buf
    mov x20, x1                     // phrase count
    adrp x21, wordinfo_buf@PAGE
    add x21, x21, wordinfo_buf@PAGEOFF

    // -- pass 1: locate verb (verb_index in w23, -1 if none) --
    mov x22, #0
    mov w23, #-1
1:  cmp x22, x20
    b.ge 2f
    mov x0, #PHRASEENT_SIZE
    mul x0, x22, x0
    add x0, x19, x0
    ldrb w3, [x0]                   // kind
    cmp w3, #PHRASE_VERB
    b.eq 11f
    cmp w3, #PHRASE_SINGLE
    b.ne 12f
    ldrh w4, [x0, #2]               // single word -- check its POS
    mov x5, #WORDINFO_SIZE
    mul x5, x4, x5
    add x5, x21, x5
    ldrb w6, [x5, #32]
    cmp w6, #POS_VERB
    b.eq 11f
12: add x22, x22, #1
    b 1b
11: mov w23, w22                    // verb_index = i

2:  // -- pass 2: assign roles --
    mov x22, #0                     // i
    mov w24, #0                     // found_verb
    mov w25, #0                     // noun phrases before verb
3:  cmp x22, x20
    b.ge 90f
    mov x0, #PHRASEENT_SIZE
    mul x0, x22, x0
    add x26, x19, x0                // entry ptr
    ldrb w3, [x26]                  // kind
    cmp w3, #PHRASE_NOUN
    b.eq 4f
    cmp w3, #PHRASE_VERB
    b.eq 5f
    cmp w3, #PHRASE_PREPOSITIONAL
    b.eq 6f
    cmp w3, #PHRASE_ADVERBIAL
    b.eq 7f
    cmp w3, #PHRASE_ADJECTIVAL
    b.eq 7f
    b 8f                            // PHRASE_SINGLE

4:  // -- NounPhrase --
    cmp w23, #-1
    b.eq 41f
    cmp w22, w23
    b.ge 42f
    add w25, w25, #1
    mov w3, #ROLE_AGENT             // NP before verb -> Agent
    b 49f
42: mov w3, #ROLE_PATIENT           // NP after verb -> Patient
    b 49f
41: cbnz w25, 43f                   // no verb: first NP -> Agent, rest -> Modifier
    add w25, w25, #1
    mov w3, #ROLE_AGENT
    b 49f
43: mov w3, #ROLE_MODIFIER
49: strb w3, [x26, #1]
    b 39f

5:  // -- VerbPhrase -> Action --
    mov w24, #1
    mov w3, #ROLE_ACTION
    strb w3, [x26, #1]
    b 39f

6:  // -- PrepPhrase -> role by preposition lemma --
    ldrh w4, [x26, #2]              // first word index
    mov x5, #WORDINFO_SIZE
    mul x5, x4, x5
    add x5, x21, x5
    ldr x27, [x5, #16]              // lemma ptr (callee-saved: match_len_table clobbers x0-x7)
    ldr x28, [x5, #24]              // lemma len
    mov x0, x27
    mov x1, x28
    adrp x2, prep_spatial_table@PAGE
    add x2, x2, prep_spatial_table@PAGEOFF
    bl match_len_table
    cbnz w0, 61f
    mov x0, x27
    mov x1, x28
    adrp x2, prep_temporal_table@PAGE
    add x2, x2, prep_temporal_table@PAGEOFF
    bl match_len_table
    cbnz w0, 62f
    mov x0, x27
    mov x1, x28
    adrp x2, prep_instrumental_table@PAGE
    add x2, x2, prep_instrumental_table@PAGEOFF
    bl match_len_table
    cbnz w0, 63f
    mov w3, #ROLE_MODIFIER
    b 69f
61: mov w3, #ROLE_LOCATION
    b 69f
62: mov w3, #ROLE_TEMPORAL
    b 69f
63: mov w3, #ROLE_INSTRUMENT
69: strb w3, [x26, #1]
    b 39f

7:  // -- Adverbial / Adjectival -> Modifier --
    mov w3, #ROLE_MODIFIER
    strb w3, [x26, #1]
    b 39f

8:  // -- single word -> role by POS --
    ldrh w4, [x26, #2]
    mov x5, #WORDINFO_SIZE
    mul x5, x4, x5
    add x5, x21, x5
    ldrb w6, [x5, #32]
    cmp w6, #POS_VERB
    b.ne 81f
    mov w24, #1
    mov w3, #ROLE_ACTION
    b 89f
81: cmp w6, #POS_CONJUNCTION
    b.ne 82f
    mov w3, #ROLE_CONNECTOR
    b 89f
82: cmp w6, #POS_ADVERB
    b.ne 83f
    mov w3, #ROLE_MODIFIER
    b 89f
83: cmp w6, #POS_ADJECTIVE
    b.ne 84f
    mov w3, #ROLE_MODIFIER
    b 89f
84: cmp w6, #POS_DETERMINER
    b.ne 85f
    mov w3, #ROLE_QUANTIFIER
    b 89f
85: cmp w6, #POS_INTERJECTION
    b.ne 86f
    mov w3, #ROLE_MODIFIER
    b 89f
86: cbnz w24, 87f                   // default: Agent before verb, Patient after
    mov w3, #ROLE_AGENT
    b 89f
87: mov w3, #ROLE_PATIENT
89: strb w3, [x26, #1]

39: add x22, x22, #1
    b 3b

90: mov x0, x19
    mov x1, x20
    ldp x27, x28, [sp], #16
    ldp x25, x26, [sp], #16
    ldp x23, x24, [sp], #16
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// vectorize_all -- Phase 5: Vectorizer
// ===============================================================================
// Emit one 12-byte TokenVector per word (Rust: vectorizer::vectorize)
// Every word in a phrase inherits the phrase's role
//
// In:  x0 = phrase buf, x1 = phrase count
// Out: x0 = vector buf, x1 = vector count
vectorize_all:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!
    stp x25, x26, [sp, #-16]!
    stp x27, x28, [sp, #-16]!
    sub sp, sp, #16                 // scratch: [sp]=entry ptr, [sp,#8]=flags

    mov x19, x0                     // phrase buf
    mov x20, x1                     // phrase count
    adrp x21, wordinfo_buf@PAGE
    add x21, x21, wordinfo_buf@PAGEOFF
    adrp x22, vector_buf@PAGE
    add x22, x22, vector_buf@PAGEOFF // slot cursor
    mov x23, #0                     // phrase idx
    mov x24, #0                     // vector count

1:  cmp x23, x20
    b.ge 90f
    mov x0, #PHRASEENT_SIZE
    mul x0, x23, x0
    add x25, x19, x0                // phrase entry
    ldrb w26, [x25, #1]             // role
    ldrh w27, [x25, #2]             // word start
    ldr w28, [x25, #4]              // word count
    add w28, w28, w27               // word end

2:  cmp w27, w28
    b.ge 8f
    mov x0, #WORDINFO_SIZE
    mul x0, x27, x0
    add x3, x21, x0                 // x3 = word entry
    str x3, [sp]
    // -- id = fnv(lexeme) --
    ldr x0, [x3]
    ldr x1, [x3, #8]
    bl _fnv1a_32
    str w0, [x22]                   // id
    // -- lemma_id = fnv(lemma) --
    ldr x3, [sp]
    ldr x0, [x3, #16]
    ldr x1, [x3, #24]
    bl _fnv1a_32
    str w0, [x22, #4]               // lemma_id
    // -- morph flags (Rust: pack_morph_flags) --
    ldr x3, [sp]
    ldrb w4, [x3, #33]              // prefix len
    ldrb w5, [x3, #34]              // suffix len
    ldrh w6, [x3, #36]              // suffix class flag
    ldrb w7, [x3, #35]              // token kind
    mov w1, #0                      // flags
    cbz w4, 21f
    orr w1, w1, MORPH_HAS_PREFIX
    // inline "re" repetition check
    cmp w4, #2
    b.ne 20f
    ldr x0, [x3]
    ldrb w2, [x0]
    cmp w2, #'r'
    b.ne 20f
    ldrb w2, [x0, #1]
    cmp w2, #'e'
    b.ne 20f
    orr w1, w1, MORPH_PREFIX_REP
20: // negation prefix check via table
    str w1, [sp, #8]
    ldr x0, [x3]
    mov x1, x4
    adrp x2, prefix_neg_table@PAGE
    add x2, x2, prefix_neg_table@PAGEOFF
    bl match_len_table
    ldr w1, [sp, #8]
    ldr x3, [sp]
    cbz w0, 21f
    orr w1, w1, MORPH_PREFIX_NEG
21: ldrb w4, [x3, #33]              // reload (call clobbered scratch)
    ldrb w5, [x3, #34]
    ldrh w6, [x3, #36]
    ldrb w7, [x3, #35]
    cbz w5, 22f
    orr w1, w1, MORPH_HAS_SUFFIX
    orr w1, w1, w6                  // suffix class bit from table
22: cbnz w4, 23f
    cbnz w5, 23f
    orr w1, w1, MORPH_IS_ROOT_ONLY
23: cmp w7, #TOKEN_HYPHENATED
    b.ne 24f
    orr w1, w1, MORPH_IS_COMPOUND
    ldrh w2, [x3, #38]              // root count
    cmp w2, #1
    b.le 24f
    orr w1, w1, MORPH_MULTI_ROOT
24: cmp w7, #TOKEN_CONTRACTION
    b.ne 25f
    orr w1, w1, MORPH_IS_CONTRACTION
25: // -- recipe pass (may override pos and add flags) --
    ldrb w2, [x3, #32]              // pos
    ldr x0, [x3, #16]               // lemma ptr
    ldr w5, [x3, #24]               // lemma len (scratch -- w1 still holds flags)
    mov w3, w1                      // morph so far -> arg3
    mov w1, w5                      // lemma len -> arg1
    bl apply_recipes                // w0 = pos, w1 = morph
    strb w0, [x22, #8]              // pos
    strb w26, [x22, #9]             // role
    strh w1, [x22, #10]             // morph
    add x22, x22, #VECTOR_SIZE
    add x24, x24, #1
    add w27, w27, #1
    b 2b

8:  add x23, x23, #1
    b 1b

90: adrp x0, vector_count@PAGE
    add x0, x0, vector_count@PAGEOFF
    str x24, [x0]
    adrp x0, vector_buf@PAGE
    add x0, x0, vector_buf@PAGEOFF
    mov x1, x24
    add sp, sp, #16
    ldp x27, x28, [sp], #16
    ldp x25, x26, [sp], #16
    ldp x23, x24, [sp], #16
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===========================================================================
// print_hex -- print a 32-bit value as hex to stdout
// Used for debugging output
// Input: w0 = value to print
// Clobbers: x1-x5
// ===========================================================================
print_hex:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!

    mov w19, w0                     // save value
    mov w20, #8                     // 8 hex digits
1:  ror w19, w19, #28               // rotate top nibble into bottom
    and w0, w19, #0xF
    cmp w0, #10
    b.lt 2f
    add w0, w0, #'a' - 10
    b 3f
2:  add w0, w0, #'0'
3:  adrp x1, hex_char@PAGE
    add x1, x1, hex_char@PAGEOFF
    strb w0, [x1]
    mov x0, #1                      // stdout
    mov x2, #1                      // length
    mov x16, #4                     // SYS_write
    svc #0x80
    subs w20, w20, #1
    b.ne 1b

    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===========================================================================
// _main -- entry point (no libc)
// Reads stdin, runs pipeline, prints vector dump
// ===========================================================================
.global _main
.align 4
_main:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!

    // Read stdin into input_buf
    mov x0, #0                      // stdin
    adrp x1, input_buf@PAGE
    add x1, x1, input_buf@PAGEOFF
    mov x2, INPUT_BUF_SIZE
    mov x16, #3                     // SYS_read
    svc #0x80
    adrp x1, input_len@PAGE
    add x1, x1, input_len@PAGEOFF
    str x0, [x1]

    // Lowercase input in place (Rust: to_lowercase on lexemes)
    adrp x1, input_buf@PAGE
    add x1, x1, input_buf@PAGEOFF
    adrp x2, input_len@PAGE
    add x2, x2, input_len@PAGEOFF
    ldr x2, [x2]
    mov x3, #0
0:  cmp x3, x2
    b.ge 0f
    ldrb w4, [x1, x3]
    cmp w4, #'A'
    b.lt 1f
    cmp w4, #'Z'
    b.gt 1f
    add w4, w4, #32
    strb w4, [x1, x3]
1:  add x3, x3, #1
    b 0b

0:  // Phase 1: Lexer
    adrp x0, input_buf@PAGE
    add x0, x0, input_buf@PAGEOFF
    adrp x1, input_len@PAGE
    add x1, x1, input_len@PAGEOFF
    ldr x1, [x1]                        // x1 = bytes actually read
    bl _lex
    // x0 = token_buf, x1 = token_count

    // Phase 2: Morphology
    adrp x2, input_buf@PAGE
    add x2, x2, input_buf@PAGEOFF
    bl build_wordinfo
    // x0 = wordinfo_buf, x1 = word_count

    // Phase 3: AST (phrase grouping)
    bl build_phrases
    // x0 = phrase_buf, x1 = phrase_count

    // Phase 4: Semantics (role annotation)
    bl annotate_phrases

    // Phase 5: Vectorizer (one TokenVector per word)
    bl vectorize_all
    // x0 = vector_buf, x1 = vector_count

    // Print results: one line per vector
    // Format: id:lemma_id:pos:role:morph\n
    mov x19, x0                     // x19 = vector pointer
    mov x20, x1                     // x20 = vector count
    mov x21, #0                     // i = 0

1:  cmp x21, x20
    b.ge 2f

    // Print id
    ldr w0, [x19]
    bl print_hex
    mov x0, #1
    adrp x1, colon@PAGE
    add x1, x1, colon@PAGEOFF
    mov x2, #1
    mov x16, #4                     // SYS_write
    svc #0x80

    // Print lemma_id
    ldr w0, [x19, #4]
    bl print_hex
    mov x0, #1
    adrp x1, colon@PAGE
    add x1, x1, colon@PAGEOFF
    mov x2, #1
    mov x16, #4                     // SYS_write
    svc #0x80

    // Print pos
    ldrb w0, [x19, #8]
    bl print_hex
    mov x0, #1
    adrp x1, colon@PAGE
    add x1, x1, colon@PAGEOFF
    mov x2, #1
    mov x16, #4                     // SYS_write
    svc #0x80

    // Print role
    ldrb w0, [x19, #9]
    bl print_hex
    mov x0, #1
    adrp x1, colon@PAGE
    add x1, x1, colon@PAGEOFF
    mov x2, #1
    mov x16, #4                     // SYS_write
    svc #0x80

    // Print morph
    ldrh w0, [x19, #10]
    bl print_hex
    mov x0, #1
    adrp x1, newline@PAGE
    add x1, x1, newline@PAGEOFF
    mov x2, #1
    mov x16, #4                     // SYS_write
    svc #0x80

    add x19, x19, VECTOR_SIZE
    add x21, x21, #1
    b 1b

2:  // Exit
    mov x0, #0
    mov x16, #1                     // SYS_exit
    svc #0x80

// --- Data for I/O ------------------------------------------------------------

.section __DATA,__data
hex_char: .byte 0
newline:  .byte 10
space:    .byte ' '
colon:    .byte ':'

// Recipe literal strings (vectorizer.rs build_recipes)
rc_un:   .ascii "un"
rc_dis:  .ascii "dis"
rc_ness: .ascii "ness"
rc_ment: .ascii "ment"
rc_ly:   .ascii "ly"
rc_ize:  .ascii "ize"
rc_able: .ascii "able"
rc_ful:  .ascii "ful"
rc_less: .ascii "less"
