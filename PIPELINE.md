# Morphlex -> JStar Compiler Pipeline
## Complete Grounding Document

Current scope is defined by Requirements.md and its amendments. This document
describes the historical upstream pipeline. The new assembly bootstrap targets
both ARM64/macOS and x86-64, with self-hosting and systems programming as the
goal. The full NLP bridge and external integrations remain deferred.

The current native path is raw Jasterish -> typed AST -> straight-line IR ->
ARM64/x86-64 machine function -> Mach-O/ELF executable. Packaging is implemented
in assembly (`jstar_macho_arm64.s`, `jstar_elf_x86_64.s`); the Mach-O path also
computes its own ad-hoc code signature with `sha256_arm64.inc`. See README.md
for commands and AMEND-003 for the startup profiles and verification limits.
`jasterish.s` now combines those paths in one ARM64-hosted assembly CLI, sharing
the frontend/IR and selecting the backend at runtime. AMEND-004 defines its
source-file input, target selection, and atomic executable-output contract.
AMEND-005 extends this path with IR v2 locals, scalar snapshots, typed loads/stores,
indexed buffers, and checked local pointers. The frontend remains unchanged;
`jstar_memory_ir.inc` and the two `jstar_memory_*64.inc` backends implement it.
AMEND-006 adds structured IR v3 with immediate returns, branch fixups, native
functions and bounded recursion. `jstar_flow_ir.inc`, `jstar_flow_codegen.inc`,
and the two target flow includes implement this stage; the raw frontend remains
unchanged. Legacy straight-line IR is retained where its tail-return form suffices.

**Source:** https://github.com/trademomentum-llc/apps (master branch)

---

## The Big Picture

Raw English text -> 12-byte integer vectors -> JStar instructions -> x86-64 machine code.

```
"return 42"
    |
    v
+-----------------+
|  1. LEXER       |  lexer.rs      raw text -> Vec<Token>
|  (Phase 1)      |                "return" -> Word, "42" -> Number
+-----------------+
    |
    v
+-----------------+
|  2. MORPHOLOGY  |  morphology.rs tokens -> Vec<MorphAnalysis>
|  (Phase 2)      |                "return" -> [Prefix(re), Root(turn)]
|                 |                lemma = "turn"
+-----------------+
    |
    v
+-----------------+
|  3. AST         |  ast.rs        MorphAnalysis -> AstNode
|  (Phase 3)      |                POS inference: suffix/lemma -> PartOfSpeech
|                 |                "return" -> Verb (via lemma lookup)
+-----------------+
    |
    v
+-----------------+
|  4. SEMANTICS   |  semantics.rs  AstNode -> Vec<SemanticNode>
|  (Phase 4)      |                SVO roles: Agent, Action, Patient...
|                 |                "return" -> Action
+-----------------+
    |
    v
+-----------------+
|  5. VECTORIZER  |  vectorizer.rs SemanticNode -> TokenVector (12 bytes)
|  (Phase 5)      |                id = BLAKE3("return") -> i32
|                 |                lemma_id = BLAKE3("turn") -> i32
|                 |                pos = 1 (Verb), role = 1 (Action)
+-----------------+
    |
    v
+-----------------+
|  6. JSTAR       |  jstar/mod.rs  Injects POS_LITERAL for numbers
|  TOKENIZER      |                (Morphlex drops numbers by design)
|                 |                "42" -> TokenVector{pos=10, id=hash("42")}
+-----------------+
    |
    v
+-----------------+
|  7. TOKEN MAP   |  token_map.rs  TokenVector -> TokenCategory
|  (Phase 0)      |                Phase 1: i32 keyword hash lookup
|                 |                  BLAKE3("return") -> Operation(Return)
|                 |                Phase 2: POS dispatch (fallback)
+-----------------+
    |
    v
+-----------------+
|  8. PARSER      |  parser.rs     TokenCategory stream -> JStarProgram
|  (Phase 2)      |                Recursive descent, POS-driven
|                 |                Return{value: Some(Immediate(42))}
+-----------------+
    |
    v
+-----------------+
|  9. TYPECHECKER |  typechecker.rs JStarProgram -> Typed statements
|  (Phase 3)      |                Type inference, symbol table
+-----------------+
    |
    v
+-----------------+
| 10. IR          |  ir.rs         Typed -> SSA three-address code
|  (Phase 4)      |                Virtual registers, basic blocks
+-----------------+
    |
    v
+-----------------+
| 11. CODEGEN     |  codegen.rs    IR -> x86-64 machine code
|  (Phase 5)      |                Direct emission, no LLVM
+-----------------+
    |
    v
+-----------------+
| 12. LINKER      |  linker.rs     Machine code -> ELF64 binary
|  (Phase 6)      |                Static linking, PT_LOAD segments
+-----------------+
    |
    v
ELF binary that exits with code 42
```

---

## Key Files

### Phase 1: Lexer (`src/lexer.rs`)

**Input:** `&str` (raw English text)
**Output:** `Vec<Token>` -- classified as Word, Number, Punctuation, Whitespace, Contraction, Hyphenated

Handles:
- Contractions: `"don't"` -> single `Contraction` token
- Hyphenated: `"well-known"` -> single `Hyphenated` token
- Numbers: sequences of digits, `.`, `,`

```rust
pub fn lex(input: &str) -> MorphResult<Vec<Token>>
```

---

### Phase 2: Morphology (`src/morphology.rs`)

**Input:** `Vec<Token>`
**Output:** `Vec<MorphAnalysis>` -- morpheme decomposition + lemma

36 prefixes, 34 suffixes, greedy longest-match, `MIN_ROOT_LEN = 3`.

Examples:
- `"unhappy"` -> `[Prefix(un), Root(happi)]`, lemma = `"happi"`
- `"happiness"` -> `[Root(happi), Suffix(ness)]`, lemma = `"happi"`
- `"don't"` -> `[Root(don), Suffix('t)]`, lemma = `"don"`
- `"well-known"` -> `[Root(well), Root(known)]`, lemma = `"wellknown"`

**Critical:** Morphology decomposes "return" -> `re- + turn`. Lemma = `"turn"`.

```rust
pub fn analyze(tokens: &[Token]) -> MorphResult<Vec<MorphAnalysis>>
```

---

### Phase 3: AST Builder (`src/ast.rs`)

**Input:** `Vec<MorphAnalysis>`
**Output:** `AstNode` -- tree with POS tags and phrase structure

POS inference is **suffix-driven first**, then **lemma lookup**:

| Suffix Pattern | POS |
|---------------|-----|
| `-ness, -ment, -tion, -ity...` | Noun |
| `-able, -ful, -less, -ous...` | Adjective |
| `-ly, -ally, -ily` | Adverb |
| `-ize, -ify, -en, -ing, -ed` | Verb |
| `-s, -es` | Noun |

Then lemma fallback for function words:
- `the, a, an, this...` -> Determiner
- `i, me, you, it, they...` -> Pronoun
- `in, on, at, to, for...` -> Preposition
- `and, but, or, if, while...` -> Conjunction
- `is, am, are, was, go, get, make...` -> Verb

Phrase grouping:
- `(Det)? (Adj)* Noun+` -> NounPhrase
- `Verb (Adv)* (Particle)?` -> VerbPhrase
- `Prep (NP)` -> PrepositionalPhrase

```rust
pub fn build(analyses: &[MorphAnalysis]) -> MorphResult<AstNode>
```

---

### Phase 4: Semantic Analyzer (`src/semantics.rs`)

**Input:** `AstNode`
**Output:** `Vec<SemanticNode>` -- each node tagged with a role

SVO positional rules:
- First NounPhrase before verb -> **Agent**
- VerbPhrase -> **Action**
- NounPhrase after verb -> **Patient**
- PrepositionalPhrase -> Location/Temporal/Instrument (by preposition lemma)
- Adverbial/Adjectival -> Modifier

```rust
pub fn annotate(ast: &AstNode) -> MorphResult<Vec<SemanticNode>>
```

---

### Phase 5: Vectorizer (`src/vectorizer.rs`)

**Input:** `Vec<SemanticNode>`
**Output:** `Vec<TokenVector>` -- 12-byte integer structs

```rust
pub struct TokenVector {
    pub id: i32,       // BLAKE3(lexeme.to_lowercase()) truncated
    pub lemma_id: i32, // BLAKE3(lemma) truncated
    pub pos: i8,       // 0=Noun, 1=Verb, 2=Adj, 3=Adv, 4=Pronoun, 5=Prep, 6=Conj, 7=Det, 8=Interj, 9=Particle
    pub role: i8,      // 0=Agent, 1=Action, 2=Patient, 3=Instrument, 4=Location, 5=Temporal, 6=Modifier, 7=Quantifier, 8=Connector
    pub morph: i16,    // bitfield: HAS_PREFIX, HAS_SUFFIX, PREFIX_NEG, SUFFIX_NOUN, etc.
}
```

**Identity is `id` (i32). Comparison is `==`. No floats. 12 bytes per token.**

```rust
pub fn vectorize(nodes: &[SemanticNode]) -> MorphResult<Vec<TokenVector>>
```

---

### Phase 6: JStar Tokenizer (`src/jstar/mod.rs`)

Wraps the Morphlex pipeline and **injects number literals** that Morphlex drops.

Morphlex is NLP -- it discards numbers. JStar needs them. So the JStar tokenizer:
1. Runs the full Morphlex pipeline on words
2. Interleaves synthetic `POS_LITERAL` (10) tokens for numbers
3. Preserves original lexemes alongside lemmas

```rust
pub fn tokenize_jstar(input: &str) -> MorphResult<(Vec<String>, Vec<String>, Vec<TokenVector>)>
// Returns: (originals, lemmas, vectors)
```

---

### Phase 7: Token Map (`src/jstar/token_map.rs`)

**The critical bridge.** Maps TokenVectors to compiler instructions.

**Two-phase resolution:**

**Phase 1: i32 Keyword Hash Table (O(1))**

Pre-computed BLAKE3 hashes of keywords -> `TokenCategory`.

```rust
static KEYWORD_TABLE: LazyLock<HashMap<i32, TokenCategory>>
```

This is how "return" works despite Morphology decomposing it:
- Morphology: `"return"` -> `[Prefix(re), Root(turn)]`, lemma = `"turn"`
- But `tv.id = BLAKE3("return")` -- the **original** lexeme hash
- `KEYWORD_TABLE[BLAKE3("return")]` -> `Operation(Return)`
- One `i32 == i32` comparison. Done.

**Phase 2: POS Dispatch (fallback)**

If not in the keyword table, dispatch on `tv.pos`:

| POS | Category |
|-----|----------|
| Verb (1) | `Operation(resolve_verb(lemma))` |
| Noun (0) | `Data` |
| Adjective (2) | `TypeModifier(resolve_adjective(lemma))` |
| Adverb (3) | `ExecModifier(resolve_adverb(lemma))` |
| Preposition (5) | `Addressing(resolve_preposition(lemma))` |
| Determiner (7) | `Scope(resolve_determiner(lemma))` |
| Conjunction (6) | `ControlFlow(resolve_conjunction(lemma))` |
| Pronoun (4) | `Register(resolve_pronoun(lemma))` |
| Literal (10) | `Literal` |

```rust
pub fn resolve(tv: &TokenVector, lemma: &str) -> TokenCategory
```

---

### Phase 8: Parser (`src/jstar/parser.rs`)

**Input:** `(originals, lemmas, vectors)` from JStar tokenizer
**Output:** `JStarProgram` -- untyped AST

Recursive descent. POS of current token determines parse rule:

```rust
fn parse_statement(&mut self) -> MorphResult<JStarStatement> {
    match &current.category {
        TokenCategory::Operation(instr) => self.parse_execute(instr),
        TokenCategory::ControlFlow(kind) => self.parse_control_flow(kind),
        TokenCategory::FunctionDef => self.parse_function_def(),
        TokenCategory::Scope(_) => self.parse_declaration_or_operand_stmt(),
        TokenCategory::Data => self.parse_declaration_from_noun(),
        TokenCategory::Literal => self.parse_literal_statement(),
        TokenCategory::Ignored => { self.advance(); Ok(JStarStatement::Nop) }
        _ => { self.advance(); Ok(JStarStatement::Nop) }
    }
}
```

Key statements:
- `Execute { op, operands }` -- verb + arguments
- `Declare { scope, name, ty, size }` -- variable/array declaration
- `ControlFlow { kind, condition, body, else_body }` -- if/while/for
- `FunctionDef { name, params, body }` -- define ... end
- `Return { value }` -- return statement

---

## The "return" Problem (And How It's Solved)

This is the canonical example of why the i32 keyword hash table exists:

1. **Lexer:** `"return"` -> `Token{kind: Word, lexeme: "return"}`
2. **Morphology:** Prefix `re` stripped -> `[Prefix(re), Root(turn)]`, lemma = `"turn"`
3. **AST:** Lemma lookup for `"turn"` -> not a function word -> defaults to **Noun**
4. **Vectorizer:** `tv.id = BLAKE3("return")`, `tv.lemma_id = BLAKE3("turn")`, `pos = 0` (Noun)
5. **Token Map:** `KEYWORD_TABLE[BLAKE3("return")]` -> `Operation(Return)` [done]

Without the hash table, "return" would be classified as a Noun and the parser would treat it as a variable declaration. The hash table catches it by integer identity in O(1).

Same pattern for:
- `"integer"` -> morphology: `in- + teg + -er` -> POS=Adjective, lemma=`"teg"` -> but `BLAKE3("integer")` -> `Data`
- `"a"` / `"the"` / `"into"` -- too short for morphological heuristics -> caught by hash table

---

## Full Pipeline Call Chain

```
jstar compile --input program.jstr
    |
    v
src/main.rs --> src/jstar/mod.rs::compile_source()
    |
    v
tokenize_jstar(input)
    |
    +--> lexer::lex(input)              [src/lexer.rs]
    +--> morphology::analyze(tokens)    [src/morphology.rs]
    +--> ast::build(morphs)             [src/ast.rs]
    +--> semantics::annotate(tree)      [src/semantics.rs]
    +--> vectorizer::vectorize(semnodes) [src/vectorizer.rs]
    |
    v (originals, lemmas, vectors)
parser::parse(originals, lemmas, vectors)  [src/jstar/parser.rs]
    |
    v JStarProgram
typechecker::check(program)             [src/jstar/typechecker.rs]
    |
    v TypedProgram
ir::lower(program)                      [src/jstar/ir.rs]
    |
    v IR (SSA three-address code)
codegen::emit(ir)                       [src/jstar/codegen.rs]
    |
    v MachineCode { text, data, ... }
linker::link(machine_code)              [src/jstar/linker.rs]
    |
    v ELF64 binary
```

---

## File Index

| File | Purpose | Lines |
|------|---------|-------|
| `src/lexer.rs` | Raw text -> tokens | ~120 |
| `src/morphology.rs` | Tokens -> morphemes + lemmas | ~180 |
| `src/ast.rs` | Morphemes -> AST with POS + phrases | ~280 |
| `src/semantics.rs` | AST -> semantic roles | ~180 |
| `src/vectorizer.rs` | Semantics -> 12-byte TokenVectors | ~320 |
| `src/types.rs` | All ADTs (Token, Morpheme, AstNode, TokenVector, etc.) | ~250 |
| `src/lib.rs` | Pipeline orchestration + public API | ~120 |
| `src/jstar/token_map.rs` | TokenVector -> TokenCategory (keyword hash + POS dispatch) | ~420 |
| `src/jstar/parser.rs` | TokenCategory stream -> JStarProgram | ~650 |
| `src/jstar/grammar.rs` | JStar AST types (JStarStatement, JStarOperand, JStarType) | ~200 |
| `src/jstar/typechecker.rs` | Type inference + symbol table | ~250 |
| `src/jstar/ir.rs` | SSA three-address code | ~350 |
| `src/jstar/codegen.rs` | x86-64 machine code emission | ~600 |
| `src/jstar/linker.rs` | ELF64 binary assembly | ~200 |
| `src/jstar/mod.rs` | JStar tokenizer + compile orchestration | ~150 |

---

**Last Updated:** 2026-08-02
**Source:** https://github.com/trademomentum-llc/apps (master)
