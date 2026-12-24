import { describe, expect, it } from "vitest";
import { MORPHLEX_EXAMPLES } from "./morphlex";
import { analyzeMorphlex } from "./morphlexParser";

describe("Morphlex spoken-language lexer", () => {
  it("keeps exact source offsets and classifies pragmatic tokens", () => {
    const result = analyzeMorphlex(MORPHLEX_EXAMPLES[0].source);
    expect(result.valid).toBe(true);
    expect(result.frame.actions).toEqual(expect.arrayContaining(["build", "use", "add"]));
    expect(result.frame.deliverables).toEqual(expect.arrayContaining(["portal", "login", "dashboard"]));
    expect(result.frame.preferences).toEqual(expect.arrayContaining(["calm", "minimal"]));
    expect(result.frame.technologies).toContain("react");
    for (const token of result.tokens) {
      expect(MORPHLEX_EXAMPLES[0].source.slice(token.startOffset, token.endOffset)).toBe(token.lexeme);
    }
  });

  it("separates a spoken safety boundary from action clauses", () => {
    const result = analyzeMorphlex(MORPHLEX_EXAMPLES[1].source);
    expect(result.handoff.tasks.length).toBeGreaterThanOrEqual(2);
    expect(result.handoff.constraints).toContain("Don't change the public API");
    expect(result.handoff.acceptanceCriteria.some((item) => item.includes("public API"))).toBe(true);
  });

  it("treats polite question-form commands as actions and preserves clause offsets", () => {
    const source = "Can you build a portal and add login? Do not add a sidebar.";
    const result = analyzeMorphlex(source);
    expect(result.valid).toBe(true);
    expect(result.handoff.objective).toBe("Build a portal");
    expect(result.handoff.tasks).toEqual(["Build a portal", "Add login"]);
    expect(result.handoff.constraints).toEqual(["Do not add a sidebar"]);
    expect(result.clauses.every((clause) => clause.kind !== "question")).toBe(true);
    expect(result.tokens.find((token) => token.normalized === "do")?.category).toBe("CONSTRAINT");
    for (const clause of result.clauses) {
      expect(source.slice(clause.startOffset, clause.startOffset + clause.text.length)).toBe(clause.text);
    }
  });

  it("turns vague speech into explicit clarification questions", () => {
    const result = analyzeMorphlex(MORPHLEX_EXAMPLES[2].source);
    expect(result.frame.openQuestions).toContain("What exact date or elapsed time does “soon” mean?");
    expect(result.frame.openQuestions.some((question) => question.includes("pronouns"))).toBe(true);
    expect(result.diagnostics.some((item) => item.code === "VAGUE_REFERENCE")).toBe(true);
  });

  it("does not invent an action when the transcript has none", () => {
    const result = analyzeMorphlex("About the client portal sometime next week.");
    expect(result.valid).toBe(false);
    expect(result.handoff.tasks).toEqual([]);
    expect(result.handoff.objective).toBe("Clarify the requested outcome before starting.");
    expect(result.diagnostics[0].code).toBe("NO_EXPLICIT_ACTION");
  });

  it("preserves smart apostrophes and supports multiline source locations", () => {
    const source = "Create a report.\nDon’t include estimates.";
    const result = analyzeMorphlex(source);
    const last = result.tokens.at(-1);
    expect(last?.line).toBe(2);
    expect(result.normalizedTranscript).toContain("Don't");
    expect(result.handoff.constraints.length).toBe(1);
  });

  it("keeps deadline-qualified action clauses as actions", () => {
    const result = analyzeMorphlex("Make it ready by Friday");
    expect(result.valid).toBe(true);
    expect(result.handoff.tasks).toEqual(["Make it ready by Friday"]);
    expect(result.handoff.constraints).toEqual([]);
  });

  it("classifies a requested regression test as a deliverable", () => {
    const result = analyzeMorphlex("Add a regression test");
    expect(result.frame.actions).toContain("add");
    expect(result.frame.deliverables).toContain("test");
    expect(result.handoff.tasks).toEqual(["Add a regression test"]);
  });

  it("is deterministic", () => {
    expect(analyzeMorphlex(MORPHLEX_EXAMPLES[0].source)).toEqual(analyzeMorphlex(MORPHLEX_EXAMPLES[0].source));
  });
});
