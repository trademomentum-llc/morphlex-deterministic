export const MORPHLEX_GRAMMAR_VERSION = "spoken-intent-0.1";

export type SourceLocation = {
  line: number;
  column: number;
  endLine: number;
  endColumn: number;
};

export type TokenCategory =
  | "ACTION"
  | "DELIVERABLE"
  | "CONSTRAINT"
  | "CONTEXT"
  | "QUALIFIER"
  | "FILLER"
  | "TERM"
  | "PUNCTUATION";

export type MorphlexToken = {
  id: number;
  lexeme: string;
  normalized: string;
  category: TokenCategory;
  startOffset: number;
  endOffset: number;
  line: number;
  column: number;
};

export type ClauseKind = "action" | "constraint" | "question" | "context";

export type MorphlexClause = {
  id: number;
  text: string;
  cleaned: string;
  kind: ClauseKind;
  startOffset: number;
};

export type MorphlexFrame = {
  goal: string;
  actions: string[];
  deliverables: string[];
  preferences: string[];
  technologies: string[];
  constraints: string[];
  openQuestions: string[];
};

export type AgentHandoff = {
  title: string;
  objective: string;
  tasks: string[];
  constraints: string[];
  acceptanceCriteria: string[];
  questions: string[];
  sourceTranscript: string;
  extraction: "deterministic-rules";
};

export type MorphlexDiagnostic = {
  code: string;
  message: string;
  severity: "warning" | "info";
};

export type MorphlexAnalysis = {
  valid: boolean;
  grammarVersion: string;
  transcript: string;
  normalizedTranscript: string;
  tokens: MorphlexToken[];
  clauses: MorphlexClause[];
  frame: MorphlexFrame;
  handoff: AgentHandoff;
  diagnostics: MorphlexDiagnostic[];
  stats: {
    tokenCount: number;
    meaningfulTokenCount: number;
    clauseCount: number;
    explicitConstraintCount: number;
  };
};

export type MorphlexAnalyzeResponse = MorphlexAnalysis & {
  durationMs: number;
  telemetryRecorded: boolean;
};

export const MORPHLEX_EXAMPLES = [
  {
    id: "portal",
    name: "Build a product",
    description: "A request with deliverables, preferences, technology, and a deadline.",
    source:
      "Hey, can you build a client portal with login and a project dashboard? Use React, keep it calm and minimal, and don't add a sidebar. I need it ready for Friday's demo.",
  },
  {
    id: "debug",
    name: "Debug safely",
    description: "A spoken engineering task with an explicit safety boundary.",
    source:
      "My checkout totals change after I refresh. Find the cause, fix it, and add a regression test. Don't change the public API.",
  },
  {
    id: "ambiguous",
    name: "Reveal ambiguity",
    description: "A vague request becomes a set of useful clarification questions.",
    source: "Can you make this feel better and ship it soon?",
  },
] as const;
