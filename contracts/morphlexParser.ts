import {
  MORPHLEX_GRAMMAR_VERSION,
  type ClauseKind,
  type MorphlexAnalysis,
  type MorphlexClause,
  type MorphlexDiagnostic,
  type MorphlexToken,
  type TokenCategory,
} from "./morphlex";

const ACTIONS = new Set([
  "add", "analyse", "analyze", "build", "change", "compare", "create", "debug", "deploy",
  "design", "document", "explain", "find", "fix", "generate", "implement", "integrate",
  "investigate", "make", "migrate", "optimize", "plan", "refactor", "remove", "research",
  "review", "rewrite", "ship", "summarize", "test", "update", "use", "verify", "write",
]);

const DELIVERABLES = new Set([
  "agent", "api", "app", "application", "article", "auth", "backend", "blog", "brief",
  "checkout", "component", "dashboard", "database", "doc", "docs", "document", "email",
  "feature", "form", "frontend", "login", "model", "page", "pipeline", "plan", "portal",
  "prototype", "report", "script", "service", "sidebar", "site", "system", "table", "task",
  "test", "tests", "ui", "website", "workflow",
]);

const CONSTRAINT_WORDS = new Set([
  "avoid", "before", "by", "don't", "must", "never", "no", "not", "only", "until",
  "without", "within",
]);

const QUALIFIERS = new Set([
  "asap", "calm", "can", "carefully", "could", "fast", "just", "maybe", "please",
  "quickly", "safely", "should", "soon", "want", "would",
]);

const FILLERS = new Set(["actually", "basically", "hey", "hi", "hmm", "like", "okay", "so", "uh", "um", "well"]);
const PREFERENCES = [
  "accessible", "bold", "calm", "clean", "concise", "detailed", "enterprise", "friendly",
  "minimal", "playful", "professional", "responsive", "simple",
];
const TECHNOLOGIES = [
  "aws", "css", "docker", "excel", "figma", "graphql", "html", "javascript", "kubernetes",
  "mongodb", "mysql", "node", "postgres", "postgresql", "python", "react", "rust", "supabase",
  "tailwind", "typescript", "vite", "vue",
];
const VAGUE_TERMS = new Set(["etc", "something", "somehow", "soon", "stuff", "whatever"]);
const ACTION_PATTERN = Array.from(ACTIONS).join("|");
const CONSTRAINT_START = /^(?:and\s+)?(?:don't|do not|must|never|only|avoid|without|no)\b/i;
const DEADLINE = /\b(?:ready|done|complete|completed|finish|finished|due)\b.*\b(?:for|by|before|after)\b/i;

function unique(values: string[]): string[] {
  const seen = new Set<string>();
  return values.filter((value) => {
    const key = value.toLocaleLowerCase();
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

function sentenceCase(value: string): string {
  const clean = value.trim().replace(/^[,.!?;:]+|[,;:]+$/g, "").trim();
  return clean ? clean.charAt(0).toUpperCase() + clean.slice(1) : clean;
}

export function cleanSpokenClause(value: string): string {
  let clean = value.trim().replace(/\s+/g, " ");
  clean = clean.replace(/^(?:hey|hi|okay|ok|so|well)[,\s]+/i, "");
  clean = clean.replace(/^(?:please\s+)?(?:can|could|would|will)\s+you\s+/i, "");
  clean = clean.replace(/^i\s+(?:need|want)\s+you\s+to\s+/i, "");
  clean = clean.replace(/^(?:please\s+|and\s+then\s+|then\s+)/i, "");
  return sentenceCase(clean).replace(/[.!?]+$/, "");
}

function locationAt(source: string, offset: number): Pick<MorphlexToken, "line" | "column"> {
  const before = source.slice(0, offset);
  const lines = before.split("\n");
  return { line: lines.length, column: (lines.at(-1)?.length ?? 0) + 1 };
}

function categorize(lexeme: string, nextLexeme?: string, previousLexeme?: string): TokenCategory {
  const word = lexeme.toLocaleLowerCase().replace(/[’]/g, "'");
  const nextWord = nextLexeme?.toLocaleLowerCase().replace(/[’]/g, "'");
  const previousWord = previousLexeme?.toLocaleLowerCase().replace(/[’]/g, "'");
  if (/^[^\p{L}\p{N}]+$/u.test(word)) return "PUNCTUATION";
  if (ACTIONS.has(word) && DELIVERABLES.has(word)) {
    const actionPosition = !previousWord ||
      /^[^\p{L}\p{N}]+$/u.test(previousWord) ||
      ["and", "then", "please", "to", "you"].includes(previousWord);
    return actionPosition ? "ACTION" : "DELIVERABLE";
  }
  if (ACTIONS.has(word)) return "ACTION";
  if (DELIVERABLES.has(word)) return "DELIVERABLE";
  if (CONSTRAINT_WORDS.has(word) || (word === "do" && nextWord === "not")) return "CONSTRAINT";
  if (FILLERS.has(word)) return "FILLER";
  if (QUALIFIERS.has(word)) return "QUALIFIER";
  if (TECHNOLOGIES.includes(word) || PREFERENCES.includes(word)) return "CONTEXT";
  return "TERM";
}

export function tokenizeSpokenLanguage(source: string): MorphlexToken[] {
  const matches = Array.from(source.matchAll(/[\p{L}\p{N}]+(?:['’-][\p{L}\p{N}]+)*|[^\s]/gu));
  return matches.map((match, id) => {
    const lexeme = match[0];
    const startOffset = match.index;
    return {
      id,
      lexeme,
      normalized: lexeme.toLocaleLowerCase().replace(/[’]/g, "'"),
      category: categorize(lexeme, matches[id + 1]?.[0], matches[id - 1]?.[0]),
      startOffset,
      endOffset: startOffset + lexeme.length,
      ...locationAt(source, startOffset),
    };
  });
}

function splitClauses(source: string): MorphlexClause[] {
  const clauses: MorphlexClause[] = [];
  const sentencePattern = /[^.!?\n]+[.!?]?/g;
  for (const sentence of source.matchAll(sentencePattern)) {
    const rawSentence = sentence[0];
    const sentenceStart = sentence.index;
    const parts = rawSentence.split(
      new RegExp(
        `(\\s+and\\s+then\\s+|,\\s*(?=and\\s+(?:don't|do not|must|never|only|avoid|without)\\b)|,\\s*(?:and\\s+)?(?=(?:please\\s+|then\\s+)*(?:${ACTION_PATTERN})\\b)|\\s+and\\s+(?=(?:please\\s+|then\\s+)*(?:${ACTION_PATTERN})\\b))`,
        "i",
      ),
    );
    let localOffset = 0;
    for (const part of parts) {
      const start = rawSentence.indexOf(part, localOffset);
      localOffset = Math.max(0, start) + part.length;
      if (!part.trim() || /^[\s,]*(?:(?:and(?:\s+then)?)[\s,]*)?$/i.test(part)) continue;
      const trimmed = part.trim();
      const normalizedTrimmed = trimmed.replace(/[’]/g, "'");
      const leading = part.length - part.trimStart().length;
      const cleaned = cleanSpokenClause(trimmed);
      let kind: ClauseKind = "context";
      if (CONSTRAINT_START.test(normalizedTrimmed)) kind = "constraint";
      else if (new RegExp(`^(?:${ACTION_PATTERN})\\b`, "i").test(cleaned)) kind = "action";
      else if (DEADLINE.test(normalizedTrimmed)) kind = "constraint";
      else if (trimmed.includes("?")) kind = "question";
      clauses.push({
        id: clauses.length,
        text: trimmed,
        cleaned,
        kind,
        startOffset: sentenceStart + Math.max(0, start) + leading,
      });
    }
  }
  return clauses;
}

function buildDiagnostics(
  tokens: MorphlexToken[],
  clauses: MorphlexClause[],
  openQuestions: string[],
): MorphlexDiagnostic[] {
  const diagnostics: MorphlexDiagnostic[] = [];
  const actions = clauses.filter((clause) => clause.kind === "action");
  if (actions.length === 0) {
    diagnostics.push({
      code: "NO_EXPLICIT_ACTION",
      severity: "warning",
      message: "No action verb was recognized. Say what you want the agent to make, change, find, or explain.",
    });
  }
  const vague = unique(tokens.filter((token) => VAGUE_TERMS.has(token.normalized)).map((token) => token.normalized));
  if (vague.length > 0) {
    diagnostics.push({
      code: "VAGUE_REFERENCE",
      severity: "warning",
      message: `Vague language detected: ${vague.map((item) => `“${item}”`).join(", ")}. Replace it with an observable target or deadline.`,
    });
  }
  if (openQuestions.length > 0 && diagnostics.length === 0) {
    diagnostics.push({
      code: "CONTEXT_TO_CONFIRM",
      severity: "info",
      message: "The request is actionable, but the open questions should be confirmed before autonomous execution.",
    });
  }
  if (diagnostics.length === 0) {
    diagnostics.push({
      code: "STRUCTURE_EXTRACTED",
      severity: "info",
      message: "Explicit actions and constraints were separated. Review the derived brief before handing it to an agent.",
    });
  }
  return diagnostics;
}

export function analyzeMorphlex(source: string): MorphlexAnalysis {
  const transcript = source.trim();
  const normalizedTranscript = transcript.replace(/[’]/g, "'").replace(/\s+/g, " ");
  const tokens = tokenizeSpokenLanguage(transcript);
  const clauses = splitClauses(transcript);
  const actions = unique(tokens.filter((token) => token.category === "ACTION").map((token) => token.normalized));
  const deliverables = unique(
    tokens.filter((token) => token.category === "DELIVERABLE").map((token) => token.normalized),
  );
  const preferences = unique(PREFERENCES.filter((word) => new RegExp(`\\b${word}\\b`, "i").test(transcript)));
  const technologies = unique(TECHNOLOGIES.filter((word) => new RegExp(`\\b${word}\\b`, "i").test(transcript)));
  const actionClauses = clauses.filter((clause) => clause.kind === "action");
  const constraintClauses = clauses.filter((clause) => clause.kind === "constraint");
  const constraints = constraintClauses.map((clause) => clause.cleaned);
  const openQuestions: string[] = [];

  if (actionClauses.length === 0) openQuestions.push("What would you like the agent to do?");
  if (deliverables.length === 0) openQuestions.push("What artifact, system, or content should be changed or produced?");
  const vague = unique(tokens.filter((token) => VAGUE_TERMS.has(token.normalized)).map((token) => token.normalized));
  if (vague.includes("soon")) openQuestions.push("What exact date or elapsed time does “soon” mean?");
  if (vague.some((word) => word !== "soon")) openQuestions.push("Can the vague terms be replaced with specific names or examples?");
  if (deliverables.length === 0 && /\b(?:this|that|it|those|they)\b/i.test(transcript)) {
    openQuestions.push("What do the pronouns in this request refer to?");
  }
  if (!/\b(?:test|tests|verify|acceptance|criteria|done when|complete when)\b/i.test(transcript)) {
    openQuestions.push("How will you know the result is complete and correct?");
  }

  const questions = unique(openQuestions);
  const goal = actionClauses[0]?.cleaned || "Clarify the requested outcome before starting.";
  const titleSource = goal.replace(/^(?:build|create|make|design|implement|write|fix|find)\s+/i, "");
  const title = sentenceCase(titleSource).slice(0, 72) || "Untitled spoken request";
  const tasks = actionClauses.map((clause) => clause.cleaned);
  const acceptanceCriteria = unique([
    ...tasks.map((task) => `Address the explicit request: “${task}”.`),
    ...constraints.map((constraint) => `Preserve this boundary: “${constraint}”.`),
  ]);
  const diagnostics = buildDiagnostics(tokens, clauses, questions);

  return {
    valid: actionClauses.length > 0,
    grammarVersion: MORPHLEX_GRAMMAR_VERSION,
    transcript,
    normalizedTranscript,
    tokens,
    clauses,
    frame: {
      goal,
      actions,
      deliverables,
      preferences,
      technologies,
      constraints,
      openQuestions: questions,
    },
    handoff: {
      title,
      objective: goal,
      tasks,
      constraints,
      acceptanceCriteria,
      questions,
      sourceTranscript: transcript,
      extraction: "deterministic-rules",
    },
    diagnostics,
    stats: {
      tokenCount: tokens.length,
      meaningfulTokenCount: tokens.filter((token) => !["FILLER", "PUNCTUATION"].includes(token.category)).length,
      clauseCount: clauses.length,
      explicitConstraintCount: constraints.length,
    },
  };
}
