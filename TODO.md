# NNOS on TP-HCF - TODO

## Immediate Actions

### Morphlex ARM64 Port (Apple Silicon) -- ACTIVE

- [x] v1: Lexer -> Morphology -> Vectorizer assembles, links, runs on macOS arm64 (verified vs Rust-parity reference across 6 inputs)
- [x] v2: Full 5-phase pipeline (Lexer -> Morphology -> AST phrase grouping -> Semantics role annotation -> Vectorizer)
  - 36 prefix / 34 suffix (with class flags) / 131 lemma-POS entries ported from Rust ground truth
  - Contraction + hyphenated token morphology, preposition-role tables (spatial/temporal/instrumental), recipe pass
  - Verified: 48 inputs emulated bit-exact vs independent reference model (edge cases + fuzz to 500 words)
  - Fixed: x3 entry-pointer clobber before lemma loads; w1 lemma-len/flags register collision; match_len_table x5 clobber across calls in PP role lookup
  - Delivered: `morphlex_arm64.s` (sha256 45aee6fe31aae4118db0babc372bbae47b6217e784ed852908fb5eb9bde7beda) -- CONFIRMED on hardware (Mac, bit-for-bit smoke match)
- [x] v3: JStar raw tokenizer + resolve (`tokenize_jstar_raw` + `token_map::resolve`, phases 6-7)
  - 85-entry keyword table (FNV-1a, sorted), fused string/comment/hex preprocessing, i64 classification with u64 overflow guard
  - Verified: 12/12 battery + 85/85 keyword sweep + 40/40 fuzz + 1400-token stress, emulated bit-exact vs independent oracle
  - Delivered: `jstar_raw_arm64.s` (sha256 2e036ac96fc3d563883f1f78f8ad0fd3f0d024137e72992d8ab1cbcd697b29d6) -- Mac verification PENDING
  - NOTE: this is the self-hosting oracle -- compiler.jstr's byte-by-byte tokenizer must match it exactly
- [x] Semantics fidelity audit vs semantics.rs -- full parity confirmed (SVO/PP/isolated logic, ast.rs grouping, morphology order, vectorizer recipes)
- [ ] Continue down the pipeline: parser.rs -> typechecker.rs -> ir.rs -> optimizer.rs -> codegen -> linker.rs
- [ ] Self-hosting blocker: nested-while-loop codegen bug in compiler.jstr (see T-Diagram section below)
- [ ] Swap FNV-1a stand-in for BLAKE3 once vectorizer hashing is finalized (Rust uses BLAKE3)

### T-Diagram Stabilization

#### [DONE] Root Cause Identified (2026-04-01 16:00)

**jstar3 crash cause:** Missing .data section (1.7MB)!

- jstar2 (Rust): 1.8MB with .text + .data
- jstar3 (jstar2 output): 68KB with .text ONLY

**Missing in compiler.jstr Phase 5:**
1. String literal emission to `datasec`
2. Global variable data emission
3. `data_len` increment logic

#### [IN PROGRESS] Fix In Progress

- [ ] Add string literal data emission (~100 lines)
  - Copy string bytes from input to datasec at data_len
  - Increment data_len by string length
  - Patch token offsets to point to datasec

- [ ] Add global variable data emission (~100 lines)
  - Zero-initialize globals in datasec at data_len
  - Increment data_len by variable size
  - Track global_vreg -> datasec offset mapping

- [ ] Test with simple program first
  ```
  return 42
  ```

- [ ] Test with string literal
  ```
  print "hello"
  return 0
  ```

- [ ] Full self-host test
  ```bash
  cargo run -- jstar compile --input jstar/compiler.jstr --output jstar2.bin
  ./jstar2.bin < jstar/compiler.jstr > jstar3.bin
  cmp jstar2.bin jstar3.bin  # Should match!
  ```

## Grok Trauma Framework Integration (Phase 3 Neural Enhancement)

### [DONE] neuro_screen.jstr -- 5-Step Recognition Protocol

- [x] screen_broadly() -- indirect ACE-inspired screening, 10 theme vectors
- [x] cluster_analysis() -- cross-domain weighted scoring
- [x] language_markers() -- NLP-style marker detection (self-minimization, avoidance, somatic, fragmentation, should/deprecation)
- [x] output_template() -- 4-part trauma-informed output (observations, interpretations, recommendations, strengths)
- [x] escalation_check() -- safety risk assessment with bus event trigger
- [x] screen_process(pid) -- main entry point with consent check

### [DONE] neuro_ethical.jstr -- Ethical Guardrails + Nudge v2 + Bus

- [x] ethical_init() -- initialize policies, zero consent table, zero nudge buffers
- [x] check_consent(pid) -- per-process consent lookup
- [x] grant_consent(pid, level) -- consent management with validation
- [x] enforce_never_diagnose(output_buf) -- diagnostic language filter
- [x] generate_nudge_v2() -- 4-part nudge with probability language, cultural disclaimer, care disclaimer
- [x] bus_escalation_send(concern_level) -- NINL trauma ring event publication
- [x] issue_mandatory_referral() -- crisis line + provider resources via IPC
- [x] neuro_screen_shell_cmd(cmd_buf) -- handles neuro-screen, neuro-status, neuro-refer

### [PENDING] Remaining Integration Work

- [ ] data.jstr enhancements -- add 6 new morph flags, cluster analysis engine, health vs trauma differentiation
- [ ] kernel.jstr updates -- add ethical_init to kernel_main sequence, register shell commands
- [ ] Makefile update -- add neuro_screen.jstr and neuro_ethical.jstr to JSTR_SRCS
- [ ] Bus integration test -- verify trauma ring EVENT_THREAT_INDICATOR propagation
- [ ] End-to-end test -- screen a process, verify nudge output, test escalation path

## NNOS Ports (Ready for Commit)

### Validation Module
- [ ] Commit validation port
- [ ] Add tests for TP-HCF integration

### Morph Module
- [ ] Commit morph port
- [ ] Integrate with Morphlex pipeline

### Morphlex Pipeline
- [ ] Commit full Morphlex with LLM
- [ ] Document training data requirements

### LDS Sensor Fusion
- [ ] Integrate into Morphlex pipeline
- [ ] Test with real sensor data

## Audio Processing Pipeline

### Berktay Pre-Distortion
- [ ] Port nnos_berktay_predistortion
- [ ] Integrate with audio pipeline
- [ ] Test with ultrasonic transducers

### Neural Analyzer
- [ ] Port nnos_neuro_analyzer
- [ ] Connect to MorphlexLLM
- [ ] Test pattern recognition

## System Integration

### Daemon Coordination
- [ ] Connect ConvergenceManager to LLM training
- [ ] Add SITREP reporting for training jobs
- [ ] Implement AAR for training completion

### Security Hardening
- [ ] Enable GuardianAgent for LLM outputs
- [ ] Add threat detection for model poisoning
- [ ] Implement secure model checkpointing

## Documentation

- [ ] Update CUSTOM_LLM_PLAN.md with current status
- [ ] Add T-Diagram debugging guide
- [ ] Document daemon setup and monitoring
- [ ] Document neuro_screen.jstr and neuro_ethical.jstr API

---

## Status Legend

- [DONE] Complete
- [!] In Progress / Partial
- [X] Not Started / Blocked
- [~] In Review

---

**Priority:** T-Diagram stabilization -> Grok Framework integration completion -> NNOS ports -> Audio pipeline -> System integration
