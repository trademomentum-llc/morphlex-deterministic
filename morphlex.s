# morphlex.s -- Morphlex pipeline in x86-64 assembly (GAS Intel syntax)
# No libc. No LLVM. Direct syscalls. Machine language.
#
# Implements: Lexer -> Morphology -> Vectorizer
# Input:  stdin (raw English text)
# Output: stdout (TokenVector dump)
#
# Build:  as --64 -o morphlex.o morphlex.s && ld -o morphlex morphlex.o
# Run:    echo "the quick brown fox" | ./morphlex

.intel_syntax noprefix

# --- Constants ---------------------------------------------------------------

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
.equ MORPH_IS_ROOT_ONLY,    32
.equ MORPH_PREFIX_NEG,      128
.equ MORPH_SUFFIX_NOUN,     512

.equ FNV_OFFSET_BASIS,  2166136261
.equ FNV_PRIME,         16777619

.equ SYS_read,          0
.equ SYS_write,         1
.equ SYS_exit,          60

.equ INPUT_BUF_SIZE,    262144      # 256 KB
.equ MAX_TOKENS,        65536
.equ TOKEN_SIZE,        24          # padded to 8-byte alignment

# --- Data Section ------------------------------------------------------------

.section .rodata

# Prefix table: length-prefixed strings, longest first.
# Mirrors Rust: PREFIXES ordered longest-first for greedy match.
prefix_table:
    .byte 7
    .ascii "counter"
    .byte 5
    .ascii "trans"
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
    .byte 4
    .ascii "super"
    .byte 5
    .ascii "ultra"
    .byte 5
    .ascii "under"
    .byte 3
    .ascii "dis"
    .byte 3
    .ascii "extra"
    .byte 5
    .ascii "hyper"
    .byte 2
    .ascii "il"
    .byte 2
    .ascii "im"
    .byte 2
    .ascii "in"
    .byte 5
    .ascii "inter"
    .byte 2
    .ascii "ir"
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
    .byte 2
    .ascii "re"
    .byte 3
    .ascii "sub"
    .byte 3
    .ascii "tri"
    .byte 2
    .ascii "un"
    .byte 2
    .ascii "up"
prefix_table_end:

# Suffix table: length-prefixed, longest first.
suffix_table:
    .byte 5
    .ascii "ation"
    .byte 4
    .ascii "ment"
    .byte 4
    .ascii "ness"
    .byte 4
    .ascii "able"
    .byte 4
    .ascii "ible"
    .byte 3
    .ascii "ful"
    .byte 4
    .ascii "less"
    .byte 3
    .ascii "ous"
    .byte 3
    .ascii "ive"
    .byte 4
    .ascii "tion"
    .byte 4
    .ascii "sion"
    .byte 3
    .ascii "ing"
    .byte 4
    .ascii "ings"
    .byte 4
    .ascii "ence"
    .byte 4
    .ascii "ance"
    .byte 3
    .ascii "ity"
    .byte 3
    .ascii "ist"
    .byte 3
    .ascii "ism"
    .byte 3
    .ascii "ize"
    .byte 3
    .ascii "ise"
    .byte 3
    .ascii "ify"
    .byte 3
    .ascii "ary"
    .byte 3
    .ascii "ory"
    .byte 3
    .ascii "ery"
    .byte 4
    .ascii "ally"
    .byte 3
    .ascii "ily"
    .byte 2
    .ascii "ly"
    .byte 2
    .ascii "er"
    .byte 2
    .ascii "or"
    .byte 2
    .ascii "ed"
    .byte 2
    .ascii "en"
    .byte 2
    .ascii "es"
    .byte 2
    .ascii "al"
    .byte 1
    .ascii "s"
suffix_table_end:

# POS lookup: suffix -> part of speech
# Maps suffix string pointer to POS constant
pos_table_suffix:
    .quad suffix_ation, POS_NOUN
    .quad suffix_ment,  POS_NOUN
    .quad suffix_ness,  POS_NOUN
    .quad suffix_tion,  POS_NOUN
    .quad suffix_sion,  POS_NOUN
    .quad suffix_ence,  POS_NOUN
    .quad suffix_ance,  POS_NOUN
    .quad suffix_ist,   POS_NOUN
    .quad suffix_ism,   POS_NOUN
    .quad suffix_ery,   POS_NOUN
    .quad suffix_able,  POS_ADJECTIVE
    .quad suffix_ible,  POS_ADJECTIVE
    .quad suffix_ful,   POS_ADJECTIVE
    .quad suffix_less,  POS_ADJECTIVE
    .quad suffix_ous,   POS_ADJECTIVE
    .quad suffix_ive,   POS_ADJECTIVE
    .quad suffix_al,    POS_ADJECTIVE
    .quad suffix_ary,   POS_ADJECTIVE
    .quad suffix_ory,   POS_ADJECTIVE
    .quad suffix_ly,    POS_ADVERB
    .quad suffix_ally,  POS_ADVERB
    .quad suffix_ily,   POS_ADVERB
    .quad suffix_ize,   POS_VERB
    .quad suffix_ise,   POS_VERB
    .quad suffix_ify,   POS_VERB
    .quad suffix_en,    POS_VERB
    .quad suffix_ing,   POS_VERB
    .quad suffix_ed,    POS_VERB
    .quad suffix_s,     POS_NOUN
    .quad suffix_es,    POS_NOUN
    .quad suffix_er,    POS_ADJECTIVE
    .quad 0, 0

# Suffix strings for pos_table lookup
suffix_ation: .asciz "ation"
suffix_ment:  .asciz "ment"
suffix_ness:  .asciz "ness"
suffix_tion:  .asciz "tion"
suffix_sion:  .asciz "sion"
suffix_ence:  .asciz "ence"
suffix_ance:  .asciz "ance"
suffix_ist:   .asciz "ist"
suffix_ism:   .asciz "ism"
suffix_ery:   .asciz "ery"
suffix_able:  .asciz "able"
suffix_ible:  .asciz "ible"
suffix_ful:   .asciz "ful"
suffix_less:  .asciz "less"
suffix_ous:   .asciz "ous"
suffix_ive:   .asciz "ive"
suffix_al:    .asciz "al"
suffix_ary:   .asciz "ary"
suffix_ory:   .asciz "ory"
suffix_ly:    .asciz "ly"
suffix_ally:  .asciz "ally"
suffix_ily:   .asciz "ily"
suffix_ize:   .asciz "ize"
suffix_ise:   .asciz "ise"
suffix_ify:   .asciz "ify"
suffix_en:    .asciz "en"
suffix_ing:   .asciz "ing"
suffix_ed:    .asciz "ed"
suffix_s:     .asciz "s"
suffix_es:    .asciz "es"
suffix_er:    .asciz "er"

# Function word lemma -> POS lookup (for bare roots)
# Format: length-prefixed lemma string, then POS byte
lemma_pos_table:
    # Determiners
    .byte 3, "the",  POS_DETERMINER
    .byte 1, "a",    POS_DETERMINER
    .byte 2, "an",   POS_DETERMINER
    .byte 4, "this", POS_DETERMINER
    .byte 4, "that", POS_DETERMINER
    # Pronouns
    .byte 1, "i",    POS_PRONOUN
    .byte 2, "me",   POS_PRONOUN
    .byte 2, "we",   POS_PRONOUN
    .byte 2, "us",   POS_PRONOUN
    .byte 3, "you",  POS_PRONOUN
    .byte 2, "he",   POS_PRONOUN
    .byte 3, "him",  POS_PRONOUN
    .byte 3, "she",  POS_PRONOUN
    .byte 2, "it",   POS_PRONOUN
    .byte 4, "they", POS_PRONOUN
    .byte 4, "them", POS_PRONOUN
    # Prepositions
    .byte 2, "in",   POS_PREPOSITION
    .byte 2, "on",   POS_PREPOSITION
    .byte 2, "at",   POS_PREPOSITION
    .byte 2, "to",   POS_PREPOSITION
    .byte 3, "for",  POS_PREPOSITION
    .byte 4, "with", POS_PREPOSITION
    .byte 2, "by",   POS_PREPOSITION
    .byte 4, "from", POS_PREPOSITION
    .byte 2, "of",   POS_PREPOSITION
    .byte 4, "into", POS_PREPOSITION
    .byte 7, "through", POS_PREPOSITION
    # Conjunctions
    .byte 3, "and",  POS_CONJUNCTION
    .byte 3, "but",  POS_CONJUNCTION
    .byte 2, "or",   POS_CONJUNCTION
    .byte 2, "if",   POS_CONJUNCTION
    .byte 5, "while", POS_CONJUNCTION
    .byte 4, "else", POS_CONJUNCTION
    # Common verbs
    .byte 2, "is",   POS_VERB
    .byte 2, "am",   POS_VERB
    .byte 3, "are",  POS_VERB
    .byte 3, "was",  POS_VERB
    .byte 4, "were", POS_VERB
    .byte 2, "be",   POS_VERB
    .byte 4, "been", POS_VERB
    .byte 5, "being", POS_VERB
    .byte 4, "have", POS_VERB
    .byte 3, "has",  POS_VERB
    .byte 3, "had",  POS_VERB
    .byte 2, "do",   POS_VERB
    .byte 4, "does", POS_VERB
    .byte 3, "did",  POS_VERB
    .byte 4, "will", POS_VERB
    .byte 5, "would", POS_VERB
    .byte 5, "shall", POS_VERB
    .byte 6, "should", POS_VERB
    .byte 3, "may",  POS_VERB
    .byte 5, "might", POS_VERB
    .byte 3, "can",  POS_VERB
    .byte 5, "could", POS_VERB
    .byte 4, "must", POS_VERB
    .byte 2, "go",   POS_VERB
    .byte 3, "get",  POS_VERB
    .byte 4, "make", POS_VERB
    .byte 4, "know", POS_VERB
    .byte 5, "think", POS_VERB
    .byte 4, "take", POS_VERB
    .byte 4, "come", POS_VERB
    .byte 3, "see",  POS_VERB
    .byte 4, "want", POS_VERB
    .byte 4, "give", POS_VERB
    .byte 3, "use",  POS_VERB
    .byte 4, "find", POS_VERB
    .byte 4, "tell", POS_VERB
    .byte 3, "say",  POS_VERB
    .byte 4, "said", POS_VERB
    # Interjections
    .byte 2, "oh",   POS_INTERJECTION
    .byte 2, "ah",   POS_INTERJECTION
    .byte 3, "wow",  POS_INTERJECTION
    .byte 4, "ouch", POS_INTERJECTION
    .byte 3, "hey",  POS_INTERJECTION
    .byte 5, "hello", POS_INTERJECTION
    .byte 2, "hi",   POS_INTERJECTION
    .byte 3, "yes",  POS_INTERJECTION
    .byte 6, "please", POS_INTERJECTION
    .byte 6, "thanks", POS_INTERJECTION
    # Particle
    .byte 3, "not",  POS_PARTICLE
    .byte 3, "n't",  POS_PARTICLE
    # End marker
    .byte 0
lemma_pos_table_end:

# --- BSS Section -------------------------------------------------------------

.section .bss

.align 8
input_buf:      .zero INPUT_BUF_SIZE
input_len:      .zero 8

.align 8
token_buf:      .zero TOKEN_SIZE * MAX_TOKENS
token_count:    .zero 8

# TokenVector output buffer (12 bytes each)
.align 8
vector_buf:     .zero 12 * MAX_TOKENS
vector_count:   .zero 8

# Scratch for morphology
.align 8
morph_root_buf: .zero 256
morph_lemma_buf: .zero 256

# --- Text Section ------------------------------------------------------------

.section .text

# ===========================================================================
# FNV-1a 32-bit hash -- deterministic identity
# In Rust: blake3::hash(input) -> truncate to i32
# Here: FNV-1a for simplicity (same deterministic property)
# Production: link to real BLAKE3
#
# Input:  rdi = data pointer, rsi = length
# Output: eax = 32-bit hash
# Clobbers: rcx, rdx
# ===========================================================================
.global fnv1a_32
.type fnv1a_32, @function
fnv1a_32:
    mov eax, FNV_OFFSET_BASIS       # hash = offset_basis
    xor ecx, ecx                    # i = 0
1:  cmp rcx, rsi                    # while i < len
    jge 2f
    movzx edx, byte ptr [rdi + rcx] # load byte
    xor eax, edx                    # hash ^= byte
    imul eax, eax, FNV_PRIME        # hash *= prime
    inc rcx
    jmp 1b
2:  ret
.size fnv1a_32, . - fnv1a_32

# ===========================================================================
# consume_while -- consume characters while predicate holds
# In Rust: fn consume_while(chars, predicate) -> usize
#
# Input:  rdi = input pointer, rsi = current index, rdx = max_len
#         cl  = character class to match (see below)
# Output: rax = new index (first non-matching char)
# Clobbers: r8, r9
#
# Character classes (cl):
#   0 = whitespace (space, tab, newline, CR)
#   1 = alphabetic (a-z, A-Z)
#   2 = alphanumeric (a-z, A-Z, 0-9)
#   3 = numeric (0-9, '.', ',')
# ===========================================================================
consume_while:
    mov r8, rsi                     # r8 = current index
1:  cmp r8, rdx                     # while index < max_len
    jge 4f
    movzx r9d, byte ptr [rdi + r8]  # load char

    # Check class
    cmp cl, 0                       # whitespace?
    je 2f
    cmp cl, 1                       # alphabetic?
    je 3f
    cmp cl, 2                       # alphanumeric?
    je 5f
    cmp cl, 3                       # numeric?
    je 6f
    jmp 4f                          # unknown class -> stop

2:  # Whitespace check: space(32), tab(9), newline(10), CR(13)
    cmp r9b, ' '
    je 7f
    cmp r9b, 9
    je 7f
    cmp r9b, 10
    je 7f
    cmp r9b, 13
    je 7f
    jmp 4f                          # not whitespace -> stop

3:  # Alphabetic check: a-z, A-Z
    cmp r9b, 'a'
    jb 8f
    cmp r9b, 'z'
    jbe 7f
8:  cmp r9b, 'A'
    jb 4f
    cmp r9b, 'Z'
    jbe 7f
    jmp 4f                          # not alphabetic -> stop

5:  # Alphanumeric check: a-z, A-Z, 0-9
    cmp r9b, 'a'
    jb 9f
    cmp r9b, 'z'
    jbe 7f
9:  cmp r9b, 'A'
    jb 10f
    cmp r9b, 'Z'
    jbe 7f
10: cmp r9b, '0'
    jb 4f
    cmp r9b, '9'
    jbe 7f
    jmp 4f                          # not alphanumeric -> stop

6:  # Numeric check: 0-9, '.', ','
    cmp r9b, '0'
    jb 11f
    cmp r9b, '9'
    jbe 7f
11: cmp r9b, '.'
    je 7f
    cmp r9b, ','
    je 7f
    jmp 4f                          # not numeric -> stop

7:  inc r8                          # match -> advance
    jmp 1b

4:  mov rax, r8                     # return new index
    ret

# ===========================================================================
# lex_word -- lex a word token (contraction / hyphenated detection)
# In Rust: fn lex_word(input, chars, start) -> Token
#
# Input:  rdi = input pointer, rsi = start index, rdx = max_len
# Output: rax = end index, rcx = token kind
# Clobbers: r8, r9, r10, r11
# ===========================================================================
lex_word:
    push rbx
    push r12

    mov rbx, rdi                    # rbx = input pointer
    mov r12, rdx                    # r12 = max_len

    # Consume alphabetic characters
    mov rdi, rbx
    mov rsi, rsi                    # current index (start)
    mov rdx, r12
    mov cl, 1                       # alphabetic class
    call consume_while
    mov r8, rax                     # r8 = end of base word

    mov r9d, TOKEN_WORD             # default kind = Word

    # Check for contraction: apostrophe followed by letters
    cmp r8, r12
    jge 1f                          # at end -> skip
    cmp byte ptr [rbx + r8], 0x27   # '\''
    jne 2f                          # not apostrophe -> check hyphen

    # Found apostrophe -- peek next
    lea r10, [r8 + 1]
    cmp r10, r12
    jge 1f                          # apostrophe at end -> include it
    movzx r11d, byte ptr [rbx + r10]
    # Check if next char is alphabetic
    cmp r11b, 'a'
    jb 3f
    cmp r11b, 'z'
    jbe 4f
3:  cmp r11b, 'A'
    jb 1f                           # not alpha -> apostrophe at end
    cmp r11b, 'Z'
    jbe 4f
    jmp 1f

4:  # It IS a contraction -- consume the rest
    mov rdi, rbx
    mov rsi, r10
    mov rdx, r12
    mov cl, 1                       # alphabetic
    call consume_while
    mov r8, rax
    mov r9d, TOKEN_CONTRACTION
    jmp 5f

1:  # Apostrophe at end or not followed by alpha -- include it in word
    inc r8
    jmp 5f

2:  # Check for hyphenated: '-' followed by letters
    cmp byte ptr [rbx + r8], '-'
    jne 5f                          # not hyphen -> done

    lea r10, [r8 + 1]
    cmp r10, r12
    jge 5f                          # hyphen at end -> include it
    movzx r11d, byte ptr [rbx + r10]
    cmp r11b, 'a'
    jb 6f
    cmp r11b, 'z'
    jbe 7f
6:  cmp r11b, 'A'
    jb 8f                           # not alpha -> hyphen at end
    cmp r11b, 'Z'
    jbe 7f
    jmp 8f

7:  # It IS hyphenated -- consume the rest
    mov rdi, rbx
    mov rsi, r10
    mov rdx, r12
    mov cl, 1                       # alphabetic
    call consume_while
    mov r8, rax
    mov r9d, TOKEN_HYPHENATED
    jmp 5f

8:  # Hyphen at end -- include it
    inc r8

5:  mov rax, r8                     # return end index
    mov rcx, r9                     # return token kind

    pop r12
    pop rbx
    ret

# ===========================================================================
# lex -- main lexer entry point
# In Rust: pub fn lex(input: &str) -> MorphResult<Vec<Token>>
#
# Input:  rdi = input pointer, rsi = input length
# Output: rax = token buffer pointer, rdx = token count
# Clobbers: rcx, r8, r9, r10, r11
# ===========================================================================
.global lex
.type lex, @function
lex:
    push rbx
    push r12
    push r13
    push r14
    push r15

    mov rbx, rdi                    # rbx = input pointer
    mov r12, rsi                    # r12 = input length
    lea r13, [rip + token_buf]      # r13 = token buffer
    xor r14, r14                    # r14 = current input index
    xor r15, r15                    # r15 = token count

1:  cmp r14, r12                    # while index < length
    jge 9f
    cmp r15, MAX_TOKENS             # token buffer full?
    jge 9f

    movzx r10d, byte ptr [rbx + r14] # peek char

    # Whitespace?
    cmp r10b, ' '
    je 2f
    cmp r10b, 9
    je 2f
    cmp r10b, 10
    je 2f
    cmp r10b, 13
    je 2f

    # Numeric?
    cmp r10b, '0'
    jb 3f
    cmp r10b, '9'
    jbe 4f
3:
    # Alphabetic?
    cmp r10b, 'a'
    jb 5f
    cmp r10b, 'z'
    jbe 6f
5:  cmp r10b, 'A'
    jb 7f                           # punctuation
    cmp r10b, 'Z'
    jbe 6f
    jmp 7f                          # punctuation

2:  # -- Whitespace token --
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r12
    mov cl, 0                       # whitespace class
    call consume_while
    mov r8, rax                     # r8 = end index

    # Emit token
    mov byte ptr [r13], TOKEN_WHITESPACE
    mov qword ptr [r13 + 8], r14    # lexeme_start
    mov qword ptr [r13 + 16], r8    # lexeme_end
    add r13, TOKEN_SIZE
    inc r15
    mov r14, r8
    jmp 1b

4:  # -- Number token --
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r12
    mov cl, 3                       # numeric class
    call consume_while
    mov r8, rax

    mov byte ptr [r13], TOKEN_NUMBER
    mov qword ptr [r13 + 8], r14
    mov qword ptr [r13 + 16], r8
    add r13, TOKEN_SIZE
    inc r15
    mov r14, r8
    jmp 1b

6:  # -- Word / Contraction / Hyphenated token --
    mov rdi, rbx
    mov rsi, r14
    mov rdx, r12
    call lex_word
    mov r8, rax                     # end index
    mov r9, rcx                     # token kind

    mov byte ptr [r13], r9b
    mov qword ptr [r13 + 8], r14
    mov qword ptr [r13 + 16], r8
    add r13, TOKEN_SIZE
    inc r15
    mov r14, r8
    jmp 1b

7:  # -- Punctuation token --
    mov byte ptr [r13], TOKEN_PUNCT
    mov qword ptr [r13 + 8], r14
    lea r8, [r14 + 1]
    mov qword ptr [r13 + 16], r8
    add r13, TOKEN_SIZE
    inc r15
    mov r14, r8
    jmp 1b

9:  # Done
    lea rax, [rip + token_buf]
    mov rdx, r15
    mov [rip + token_count], r15

    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret
.size lex, . - lex

# ===========================================================================
# strip_prefix -- try to strip a known prefix from a word
# In Rust: fn strip_prefix(word: &str) -> Option<(&'static str, &str)>
#
# Input:  rdi = word pointer, rsi = word length
# Output: rax = prefix length (0 = no match), rdx = remainder pointer
# Clobbers: rcx, r8, r9, r10, r11
# ===========================================================================
strip_prefix:
    push rbx
    push r12
    push r13

    mov rbx, rdi                    # rbx = word pointer
    mov r12, rsi                    # r12 = word length
    lea r13, [rip + prefix_table]   # r13 = table cursor

1:  cmp r13, prefix_table_end
    jge 9f                          # end of table -> no match

    movzx ecx, byte ptr [r13]       # load prefix length
    test ecx, ecx
    jz 9f                           # zero length -> end

    # Check if word starts with this prefix AND remainder >= 3
    cmp rcx, r12                    # prefix longer than word?
    jge 3f                          # skip

    # Compute remainder length
    mov r8, r12
    sub r8, rcx                     # remainder = word_len - prefix_len
    cmp r8, 3                       # MIN_ROOT_LEN
    jl 3f                           # too short -> skip

    # Compare bytes
    lea r9, [r13 + 1]               # prefix string start
    xor r10, r10                    # i = 0
2:  cmp r10, rcx
    jge 8f                          # full match!
    movzx r11d, byte ptr [rbx + r10]
    cmp r11b, byte ptr [r9 + r10]
    jne 3f                          # mismatch -> try next prefix
    inc r10
    jmp 2b

8:  # Match found
    mov rax, rcx                    # return prefix length
    lea rdx, [rbx + rcx]            # return remainder pointer
    jmp 10f

3:  # Advance to next prefix entry
    inc r13                         # skip length byte
    movzx ecx, byte ptr [r13 - 1]
    add r13, rcx                    # skip string bytes
    jmp 1b

9:  # No match
    xor eax, eax
    mov rdx, rbx                    # remainder = original word

10: pop r13
    pop r12
    pop rbx
    ret

# ===========================================================================
# strip_suffix -- try to strip a known suffix from a word
# In Rust: fn strip_suffix(word: &str) -> Option<(&'static str, &str)>
#
# Input:  rdi = word pointer, rsi = word length
# Output: rax = suffix length (0 = no match), rdx = root length
# Clobbers: rcx, r8, r9, r10, r11
# ===========================================================================
strip_suffix:
    push rbx
    push r12
    push r13

    mov rbx, rdi                    # rbx = word pointer
    mov r12, rsi                    # r12 = word length
    lea r13, [rip + suffix_table]   # r13 = table cursor

1:  cmp r13, suffix_table_end
    jge 9f                          # end of table -> no match

    movzx ecx, byte ptr [r13]       # load suffix length
    test ecx, ecx
    jz 9f                           # zero length -> end

    # Check if word ends with this suffix AND root >= 3
    cmp rcx, r12                    # suffix longer than word?
    jge 3f                          # skip

    # Compute root length
    mov r8, r12
    sub r8, rcx                     # root_len = word_len - suffix_len
    cmp r8, 3                       # MIN_ROOT_LEN
    jl 3f                           # too short -> skip

    # Compare from end of word
    lea r9, [r13 + 1]               # suffix string start
    mov r10, r12
    sub r10, rcx                    # start of suffix in word
    xor r11, r11                    # i = 0
2:  cmp r11, rcx
    jge 8f                          # full match!
    lea rax, [rbx + r10]
    movzx eax, byte ptr [rax + r11]
    cmp al, byte ptr [r9 + r11]
    jne 3f                          # mismatch -> try next suffix
    inc r11
    jmp 2b

8:  # Match found
    mov rax, rcx                    # return suffix length
    mov rdx, r8                     # return root length
    jmp 10f

3:  # Advance to next suffix entry
    inc r13                         # skip length byte
    movzx ecx, byte ptr [r13 - 1]
    add r13, rcx                    # skip string bytes
    jmp 1b

9:  # No match
    xor eax, eax
    mov rdx, r12                    # root = whole word

10: pop r13
    pop r12
    pop rbx
    ret

# ===========================================================================
# infer_pos -- infer part of speech from suffix + lemma
# In Rust: fn infer_pos(analysis: &MorphAnalysis) -> PartOfSpeech
#
# Input:  rdi = lemma pointer, rsi = lemma length
#         rdx = suffix pointer (0 = none), rcx = suffix length
# Output: eax = POS constant
# Clobbers: r8, r9, r10, r11
# ===========================================================================
infer_pos:
    push rbx
    push r12
    push r13
    push r14

    mov rbx, rdi                    # rbx = lemma pointer
    mov r12, rsi                    # r12 = lemma length
    mov r13, rdx                    # r13 = suffix pointer
    mov r14, rcx                    # r14 = suffix length

    # Check suffix table first (if we have a suffix)
    test r13, r13
    jz 3f                           # no suffix -> check lemma table

    # Look up suffix in pos_table_suffix
    lea r8, [rip + pos_table_suffix]
1:  mov r9, [r8]                    # load suffix string pointer
    test r9, r9
    jz 3f                           # end of table -> check lemma

    # Compare suffix string with our suffix
    # Our suffix: r13 pointer, r14 length
    # Table suffix: r9 pointer, null-terminated
    xor r10, r10                    # i = 0
2:  cmp r10, r14
    jge 5f                          # checked all our bytes
    movzx r11d, byte ptr [r13 + r10]
    cmp r11b, byte ptr [r9 + r10]
    jne 6f                          # mismatch
    inc r10
    jmp 2b

5:  # Check table suffix is also exhausted (null terminator)
    cmp byte ptr [r9 + r10], 0
    jne 6f                          # table suffix longer -> mismatch

    # Match! Return the POS
    mov eax, [r8 + 8]               # load POS from table entry
    jmp 9f

6:  # Advance to next entry
    add r8, 16                      # each entry = 8(ptr) + 8(pos)
    jmp 1b

3:  # No suffix match -- check lemma table (function words)
    lea r8, [rip + lemma_pos_table]
4:  movzx ecx, byte ptr [r8]        # load lemma length
    test ecx, ecx
    jz 8f                           # end of table -> default

    cmp rcx, r12                    # length match?
    jne 7f                          # skip

    # Compare bytes
    lea r9, [r8 + 1]                # lemma string start
    xor r10, r10
5:  cmp r10, rcx
    jge 6f                          # full match!
    movzx r11d, byte ptr [rbx + r10]
    cmp r11b, byte ptr [r9 + r10]
    jne 7f                          # mismatch
    inc r10
    jmp 5b

6:  # Match -- return POS
    movzx eax, byte ptr [r9 + rcx]  # load POS byte after string
    jmp 9f

7:  # Advance to next entry
    inc r8                          # skip length
    movzx ecx, byte ptr [r8 - 1]
    add r8, rcx                     # skip string
    inc r8                          # skip POS byte
    jmp 4b

8:  # Default: Noun
    mov eax, POS_NOUN

9:  pop r14
    pop r13
    pop r12
    pop rbx
    ret

# ===========================================================================
# vectorize_token -- convert one token to TokenVector
# In Rust: fn pack_word(word: &WordNode, role: &SemanticRole) -> TokenVector
#
# Input:  rdi = token pointer (24-byte Token struct)
#         rsi = input buffer pointer (for lexeme extraction)
# Output: rax = vector buffer pointer (advanced by 12)
# Clobbers: rcx, rdx, r8, r9, r10, r11
#
# Token struct layout:
#   +0:  kind (1 byte)
#   +1:  padding (7 bytes)
#   +8:  lexeme_start (8 bytes)
#   +16: lexeme_end (8 bytes)
#
# TokenVector layout (12 bytes):
#   +0:  id (4 bytes, i32)
#   +4:  lemma_id (4 bytes, i32)
#   +8:  pos (1 byte, i8)
#   +9:  role (1 byte, i8)
#   +10: morph (2 bytes, i16)
# ===========================================================================
vectorize_token:
    push rbx
    push r12
    push r13
    push r14
    push r15

    mov rbx, rdi                    # rbx = token pointer
    mov r12, rsi                    # r12 = input buffer pointer

    # Extract lexeme
    mov r13, [rbx + 8]              # lexeme_start
    mov r14, [rbx + 16]             # lexeme_end
    sub r14, r13                    # r14 = lexeme length
    lea r15, [r12 + r13]            # r15 = lexeme pointer

    # Skip whitespace and punctuation tokens
    movzx eax, byte ptr [rbx]
    cmp eax, TOKEN_WHITESPACE
    je 9f
    cmp eax, TOKEN_PUNCT
    je 9f

    # -- Morphology: strip prefix and suffix --
    mov rdi, r15
    mov rsi, r14
    call strip_prefix
    mov r8, rax                     # prefix length
    mov r9, rdx                     # remainder pointer

    mov rdi, r9
    mov rsi, r14
    sub rsi, r8                     # remainder length
    call strip_suffix
    mov r10, rax                    # suffix length
    mov r11, rdx                    # root length

    # -- Compute id: hash of lexeme --
    mov rdi, r15
    mov rsi, r14
    call fnv1a_32
    mov r8d, eax                    # id

    # -- Compute lemma_id: hash of root (simplified lemma) --
    lea rdi, [r9]                   # root pointer (after prefix strip)
    mov rsi, r11                    # root length
    call fnv1a_32
    mov r9d, eax                    # lemma_id

    # -- Infer POS --
    # For simplicity: check suffix table only, default to Noun
    # Full implementation would also check lemma table
    mov rdi, r15
    mov rsi, r14
    xor rdx, rdx                    # no suffix pointer (simplified)
    xor rcx, rcx
    call infer_pos
    mov r10d, eax                   # pos

    # -- Determine role (simplified: all words = Modifier) --
    # Full SVO analysis would go here
    mov r11d, ROLE_MODIFIER

    # -- Pack morph flags --
    xor ecx, ecx                    # flags = 0
    test r8, r8                     # had prefix?
    jz 1f
    or ecx, MORPH_HAS_PREFIX
1:  test r10, r10                   # had suffix? (using r10 as temp)
    jz 2f
    or ecx, MORPH_HAS_SUFFIX
2:  cmp r8, 0
    jne 3f
    cmp r10, 0
    jne 3f
    or ecx, MORPH_IS_ROOT_ONLY

3:  # -- Write TokenVector to output --
    mov rax, [rip + vector_count]
    imul rax, rax, 12
    lea rdx, [rip + vector_buf]
    add rdx, rax                    # rdx = current vector slot

    mov [rdx], r8d                  # id
    mov [rdx + 4], r9d              # lemma_id
    mov [rdx + 8], r10b             # pos
    mov [rdx + 9], r11b             # role
    mov [rdx + 10], cx              # morph flags

    # Increment vector count
    inc qword ptr [rip + vector_count]

9:  pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    ret

# ===========================================================================
# vectorize -- process all tokens into TokenVectors
# In Rust: pub fn vectorize(nodes: &[SemanticNode]) -> Vec<TokenVector>
#
# Input:  rdi = token buffer pointer, rsi = token count
#         rdx = input buffer pointer
# Output: rax = vector buffer pointer, rdx = vector count
# Clobbers: rcx, r8, r9
# ===========================================================================
.global vectorize
.type vectorize, @function
vectorize:
    push rbx
    push r12
    push r13

    mov rbx, rdi                    # rbx = token buffer
    mov r12, rsi                    # r12 = token count
    mov r13, rdx                    # r13 = input buffer

    # Reset vector count
    mov qword ptr [rip + vector_count], 0

    xor r8, r8                      # i = 0
1:  cmp r8, r12
    jge 2f

    # Compute token address
    mov rax, r8
    imul rax, rax, TOKEN_SIZE
    add rax, rbx                    # rax = current token

    # Vectorize this token
    mov rdi, rax
    mov rsi, r13
    call vectorize_token

    inc r8
    jmp 1b

2:  # Return results
    lea rax, [rip + vector_buf]
    mov rdx, [rip + vector_count]

    pop r13
    pop r12
    pop rbx
    ret
.size vectorize, . - vectorize

# ===========================================================================
# print_hex -- print a 32-bit value as hex to stdout
# Used for debugging output
# ===========================================================================
print_hex:
    push rbx
    mov ebx, edi                    # save value
    mov ecx, 8                      # 8 hex digits
1:  rol ebx, 4                      # rotate top nibble into bottom
    mov eax, ebx
    and eax, 0xF
    cmp eax, 10
    jb 2f
    add eax, 'a' - 10
    jmp 3f
2:  add eax, '0'
3:  mov [rip + hex_char], al
    push rcx
    mov edi, 1                      # stdout
    lea rsi, [rip + hex_char]
    mov edx, 1
    mov eax, SYS_write
    syscall
    pop rcx
    dec ecx
    jnz 1b
    pop rbx
    ret

.section .data
hex_char: .byte 0
newline:  .byte 10
space:    .byte ' '
colon:    .byte ':'
.section .text

# ===========================================================================
# _start -- entry point (no libc)
# Reads stdin, runs pipeline, prints vector dump
# ===========================================================================
.global _start
_start:
    # Read stdin into input_buf
    mov edi, 0                      # stdin
    lea rsi, [rip + input_buf]
    mov edx, INPUT_BUF_SIZE
    mov eax, SYS_read
    syscall
    mov [rip + input_len], rax

    # Run lexer
    lea rdi, [rip + input_buf]
    mov rsi, [rip + input_len]
    call lex
    # rax = token_buf, rdx = token_count

    # Run vectorizer
    mov rdi, rax
    mov rsi, rdx
    lea rdx, [rip + input_buf]
    call vectorize
    # rax = vector_buf, rdx = vector_count

    # Print results: one line per vector
    # Format: id:lemma_id:pos:role:morph\n
    mov rbx, rax                    # rbx = vector pointer
    mov r12, rdx                    # r12 = vector count
    xor r13, r13                    # i = 0

1:  cmp r13, r12
    jge 2f

    # Print id
    mov edi, [rbx]
    call print_hex
    mov edi, 1
    lea rsi, [rip + colon]
    mov edx, 1
    mov eax, SYS_write
    syscall

    # Print lemma_id
    mov edi, [rbx + 4]
    call print_hex
    mov edi, 1
    lea rsi, [rip + colon]
    mov edx, 1
    mov eax, SYS_write
    syscall

    # Print pos
    movzx edi, byte ptr [rbx + 8]
    call print_hex
    mov edi, 1
    lea rsi, [rip + colon]
    mov edx, 1
    mov eax, SYS_write
    syscall

    # Print role
    movzx edi, byte ptr [rbx + 9]
    call print_hex
    mov edi, 1
    lea rsi, [rip + colon]
    mov edx, 1
    mov eax, SYS_write
    syscall

    # Print morph
    movzx edi, word ptr [rbx + 10]
    call print_hex
    mov edi, 1
    lea rsi, [rip + newline]
    mov edx, 1
    mov eax, SYS_write
    syscall

    add rbx, 12
    inc r13
    jmp 1b

2:  # Exit
    mov edi, 0
    mov eax, SYS_exit
    syscall
