import { useEffect, useRef, useState } from "react";
import {
  AlertTriangle,
  ArrowRight,
  Bookmark,
  Check,
  CheckCircle2,
  Clipboard,
  Download,
  FileJson,
  Info,
  LoaderCircle,
  List,
  Mic,
  MicOff,
  Play,
  RotateCcw,
  ShieldCheck,
  Sparkles,
  Trash2,
  Waypoints,
} from "lucide-react";
import { Link } from "react-router";
import { MORPHLEX_EXAMPLES, type MorphlexAnalysis, type MorphlexAnalyzeResponse } from "@contracts/morphlex";
import { TokenTopology } from "@/components/TokenTopology";
import { trpc } from "@/providers/trpc";
import { useAuth } from "@/hooks/useAuth";
import { useSpeechInput } from "@/hooks/useSpeechInput";

const DEFAULT_SOURCE = MORPHLEX_EXAMPLES[0].source;
type OutputTab = "tokens" | "frame" | "handoff" | "diagnostics";
const tabs: Array<{ id: OutputTab; label: string }> = [
  { id: "tokens", label: "Token stream" },
  { id: "frame", label: "Intent frame" },
  { id: "handoff", label: "Agent brief" },
  { id: "diagnostics", label: "Diagnostics" },
];

function ListBlock({ title, items, empty }: { title: string; items: string[]; empty: string }) {
  return (
    <section className="frame-block">
      <h4>{title}</h4>
      {items.length ? (
        <ul>{items.map((item) => <li key={item}>{item}</li>)}</ul>
      ) : <p className="muted-copy">{empty}</p>}
    </section>
  );
}

function HandoffView({ analysis }: { analysis: MorphlexAnalysis }) {
  const { handoff } = analysis;
  return (
    <div className="handoff-view">
      <div className="handoff-heading">
        <span>DERIVED HANDOFF / REVIEW BEFORE USE</span>
        <h4>{handoff.title}</h4>
      </div>
      <ListBlock title="Objective" items={[handoff.objective]} empty="No objective extracted." />
      <ListBlock title="Explicit tasks" items={handoff.tasks} empty="No action clauses recognized." />
      <ListBlock title="Constraints" items={handoff.constraints} empty="No explicit constraints recognized." />
      <ListBlock title="Acceptance checks" items={handoff.acceptanceCriteria} empty="Add an action to derive acceptance checks." />
      <ListBlock title="Ask before acting" items={handoff.questions} empty="No clarification questions derived." />
      <p className="handoff-source"><strong>Source transcript</strong>{handoff.sourceTranscript}</p>
    </div>
  );
}

export function ParserWorkbench() {
  const [source, setSource] = useState<string>(DEFAULT_SOURCE);
  const [lastParsedSource, setLastParsedSource] = useState("");
  const [result, setResult] = useState<MorphlexAnalyzeResponse | null>(null);
  const [activeTab, setActiveTab] = useState<OutputTab>("tokens");
  const [tokenView, setTokenView] = useState<"topology" | "list">("topology");
  const [runtimeError, setRuntimeError] = useState("");
  const [copyState, setCopyState] = useState<"idle" | "copied" | "failed">("idle");
  const [savedId, setSavedId] = useState<number | null>(null);
  const [saveMessage, setSaveMessage] = useState("");
  const initialized = useRef(false);
  const runId = useRef(0);
  const { isAuthenticated } = useAuth();
  const utils = trpc.useUtils();
  const analyze = trpc.morphlex.analyze.useMutation();
  const save = trpc.morphlex.save.useMutation({
    onSuccess: async (saved) => {
      setSavedId(saved.id);
      setSaveMessage("Saved to your library.");
      await utils.morphlex.list.invalidate();
    },
    onError: (error) => setSaveMessage(error.message),
  });
  const speech = useSpeechInput((value) => {
    setSource(value);
    setSavedId(null);
    setSaveMessage("");
  });

  const runParser = async (nextSource = source) => {
    if (!nextSource.trim()) {
      setRuntimeError("Say or write a request before running the lexer.");
      setResult(null);
      return;
    }
    const currentRun = ++runId.current;
    setRuntimeError("");
    setCopyState("idle");
    setSaveMessage("");
    try {
      const data = await analyze.mutateAsync({ source: nextSource });
      if (currentRun !== runId.current) return;
      setResult(data);
      setLastParsedSource(nextSource);
      setSavedId(null);
    } catch (error) {
      if (currentRun === runId.current) {
        setRuntimeError(error instanceof Error ? error.message : "The lexer could not process this request. Try again.");
      }
    }
  };

  useEffect(() => {
    if (initialized.current) return;
    initialized.current = true;
    void runParser(DEFAULT_SOURCE);
    // Initial analysis runs once; all subsequent runs are explicit.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const selectExample = (exampleSource: string) => {
    speech.stop();
    setSource(exampleSource);
    setActiveTab("tokens");
    void runParser(exampleSource);
  };

  const clearEditor = () => {
    runId.current += 1;
    speech.stop();
    setSource("");
    setResult(null);
    setLastParsedSource("");
    setRuntimeError("");
    setSaveMessage("");
    setSavedId(null);
  };

  const hasUnparsedChanges = Boolean(result && source !== lastParsedSource);
  const activeData = result
    ? activeTab === "tokens" ? result.tokens
      : activeTab === "frame" ? result.frame
        : activeTab === "handoff" ? result.handoff
          : result.diagnostics
    : null;

  const copyOutput = async () => {
    if (!activeData) return;
    try {
      await navigator.clipboard.writeText(JSON.stringify(activeData, null, 2));
      setCopyState("copied");
      window.setTimeout(() => setCopyState("idle"), 1800);
    } catch {
      setCopyState("failed");
    }
  };

  const downloadOutput = () => {
    if (!result) return;
    const analysis: Partial<MorphlexAnalyzeResponse> = { ...result };
    delete analysis.durationMs;
    delete analysis.telemetryRecorded;
    const blob = new Blob([JSON.stringify(analysis, null, 2)], { type: "application/json;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = "morphlex-spoken-analysis.json";
    link.click();
    URL.revokeObjectURL(url);
  };

  const saveAnalysis = () => {
    setSaveMessage("");
    if (!result || hasUnparsedChanges) return;
    if (!isAuthenticated) {
      setSaveMessage("Sign in to save this analysis across sessions and devices.");
      return;
    }
    save.mutate({ source: result.transcript });
  };

  return (
    <div className="workbench" id="workbench">
      <div className="workbench__topbar">
        <div className="workbench__identity">
          <span className="status-dot" />
          <span>MORPHLEX / SPOKEN LANGUAGE LAB</span>
          <span className="workbench__version">{result?.grammarVersion ?? "spoken-intent-0.1"}</span>
        </div>
        <div className="workbench__actions-top">
          <button type="button" className="icon-text-button" onClick={copyOutput} disabled={!activeData}>
            {copyState === "copied" ? <Check size={16} /> : <Clipboard size={16} />}
            <span>{copyState === "copied" ? "Copied" : copyState === "failed" ? "Copy failed" : "Copy view"}</span>
          </button>
          <button type="button" className="icon-text-button" onClick={downloadOutput} disabled={!result}>
            <Download size={16} /><span>Export JSON</span>
          </button>
        </div>
      </div>

      <div className="example-strip" aria-label="Example spoken requests">
        <span className="example-strip__label">TRY A REQUEST</span>
        <div className="example-strip__scroll">
          {MORPHLEX_EXAMPLES.map((example) => (
            <button
              type="button"
              key={example.id}
              className={source === example.source ? "example-button is-active" : "example-button"}
              onClick={() => selectExample(example.source)}
              title={example.description}
            >
              {example.name}
            </button>
          ))}
        </div>
      </div>

      <div className="workbench__grid">
        <section className="editor-pane" aria-label="Spoken request editor">
          <div className="pane-heading pane-heading--dark">
            <div><span className="pane-index">HUMAN INPUT</span><h2>Say it like you mean it.</h2></div>
            <button type="button" className="icon-button icon-button--dark" onClick={clearEditor} disabled={!source} aria-label="Clear transcript">
              <Trash2 size={17} />
            </button>
          </div>

          <div className="transcript-field">
            <textarea
              value={source}
              onChange={(event) => {
                setSource(event.target.value);
                setSavedId(null);
                setSaveMessage("");
                speech.clearError();
              }}
              onKeyDown={(event) => {
                if ((event.metaKey || event.ctrlKey) && event.key === "Enter") {
                  event.preventDefault();
                  void runParser();
                }
              }}
              maxLength={4_000}
              spellCheck
              aria-label="Spoken or written natural language request"
              placeholder="Say what you want, what matters, and where the boundaries are…"
            />
            <div className="transcript-wave" aria-hidden="true">
              {Array.from({ length: 26 }, (_, index) => <i key={index} style={{ "--wave": `${8 + ((index * 13) % 28)}px` } as React.CSSProperties} />)}
            </div>
          </div>

          <div className="editor-footer">
            <span>{source.length.toLocaleString()} / 4,000 characters</span>
            <span>⌘ / CTRL + ENTER TO LEX</span>
          </div>
          {speech.isListening && <p className="listening-note" role="status"><span className="status-dot" /> Listening. Speak naturally; pause when you are done.</p>}
          {speech.error && <p className="inline-error" role="alert"><MicOff size={16} />{speech.error}</p>}

          <div className="run-row">
            <button type="button" className="run-button" onClick={() => void runParser()} disabled={analyze.isPending}>
              {analyze.isPending ? <LoaderCircle className="spin" size={18} /> : <Play size={18} fill="currentColor" />}
              {analyze.isPending ? "Lexing speech…" : "Extract intent"}
            </button>
            <button
              type="button"
              className={speech.isListening ? "mic-button is-listening" : "mic-button"}
              onClick={() => speech.start(source)}
              aria-pressed={speech.isListening}
              title={speech.supported ? "Toggle microphone" : "Check voice input availability"}
            >
              {speech.isListening ? <MicOff size={18} /> : <Mic size={18} />}
              {speech.isListening ? "Stop" : "Speak"}
            </button>
            <button type="button" className="reset-button" onClick={() => selectExample(DEFAULT_SOURCE)} aria-label="Reset example">
              <RotateCcw size={16} /><span>Reset</span>
            </button>
          </div>
          {runtimeError && <p className="inline-error" role="alert"><AlertTriangle size={16} />{runtimeError}</p>}
        </section>

        <section className="output-pane" aria-label="Lexer output">
          <div className="pane-heading">
            <div><span className="pane-index">SHARED STRUCTURE</span><h2>See what the agent receives.</h2></div>
            {result && <span className={result.valid ? "parse-status is-valid" : "parse-status is-invalid"}>
              {result.valid ? <CheckCircle2 size={15} /> : <AlertTriangle size={15} />}
              {result.valid ? "ACTIONABLE" : "NEEDS CLARITY"}
            </span>}
          </div>

          <div className="output-tabs" role="tablist" aria-label="Analysis views">
            {tabs.map((tab) => (
              <button
                type="button"
                role="tab"
                aria-selected={activeTab === tab.id}
                aria-controls={`output-${tab.id}`}
                id={`tab-${tab.id}`}
                key={tab.id}
                className={activeTab === tab.id ? "output-tab is-active" : "output-tab"}
                onClick={() => setActiveTab(tab.id)}
              >
                {tab.label}
                {tab.id === "diagnostics" && result && <span className="tab-count">{result.diagnostics.length}</span>}
              </button>
            ))}
          </div>

          <div className="output-content" role="tabpanel" id={`output-${activeTab}`} aria-labelledby={`tab-${activeTab}`}>
            {analyze.isPending && !result ? (
              <div className="output-loading" aria-live="polite"><LoaderCircle className="spin" size={24} /><p>Separating words, intent, and constraints…</p></div>
            ) : result ? (
              <>
                {hasUnparsedChanges && <div className="stale-notice"><Info size={15} /> Transcript changed. Run the lexer to refresh this output.</div>}
                {activeTab === "tokens" && (
                  <div className="token-output">
                    <div className="token-view-controls" aria-label="Token visualization mode">
                      <button type="button" className={tokenView === "topology" ? "is-active" : ""} onClick={() => setTokenView("topology")} aria-pressed={tokenView === "topology"}><Waypoints size={15} />3D topology</button>
                      <button type="button" className={tokenView === "list" ? "is-active" : ""} onClick={() => setTokenView("list")} aria-pressed={tokenView === "list"}><List size={15} />Exact list</button>
                    </div>
                    {tokenView === "topology" ? (
                      <TokenTopology key={result.normalizedTranscript} tokens={result.tokens} goal={result.frame.goal} />
                    ) : (
                      <div className="token-list">
                        <div className="token-list__header"><span>LOC</span><span>PRAGMATIC TYPE</span><span>LEXEME</span></div>
                        {result.tokens.map((token) => (
                          <div className="token-row" key={token.id} title={`Offsets ${token.startOffset}–${token.endOffset}`}>
                            <span className="token-position">{token.line}:{token.column}</span>
                            <span className={`token-type token-type--${token.category.toLowerCase()}`}>{token.category}</span>
                            <code>{token.lexeme}</code>
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                )}
                {activeTab === "frame" && (
                  <div className="frame-view">
                    <div className="frame-goal"><span>PRIMARY GOAL</span><p>{result.frame.goal}</p></div>
                    <div className="frame-grid">
                      <ListBlock title="Actions" items={result.frame.actions} empty="No actions recognized." />
                      <ListBlock title="Deliverables" items={result.frame.deliverables} empty="No named deliverables." />
                      <ListBlock title="Preferences" items={result.frame.preferences} empty="No stated preferences." />
                      <ListBlock title="Technologies" items={result.frame.technologies} empty="No recognized technologies." />
                    </div>
                    <ListBlock title="Open questions" items={result.frame.openQuestions} empty="No open questions derived." />
                  </div>
                )}
                {activeTab === "handoff" && <HandoffView analysis={result} />}
                {activeTab === "diagnostics" && (
                  <div className="diagnostic-list">
                    {result.diagnostics.map((item) => (
                      <article className={`diagnostic-item diagnostic-item--${item.severity}`} key={item.code}>
                        <div>{item.severity === "warning" ? <AlertTriangle size={17} /> : <Info size={17} />}<strong>{item.code}</strong></div>
                        <p>{item.message}</p>
                      </article>
                    ))}
                  </div>
                )}
              </>
            ) : (
              <div className="output-placeholder"><FileJson size={34} /><h3>Your shared structure will appear here.</h3><p>Speak or write a request, then extract its intent.</p></div>
            )}
          </div>

          <div className="output-footer">
            {result ? <><span>{result.stats.tokenCount} tokens</span><span>{result.stats.clauseCount} clauses</span><span>{result.durationMs} ms</span></> : <span>Awaiting input</span>}
            <span className="telemetry-note" title="Anonymous telemetry excludes transcript text. Saving is always explicit.">
              <ShieldCheck size={14} />{result?.telemetryRecorded ? "Server lexed · anonymous counts only" : "Server lexed · transcript not stored"}
            </span>
          </div>
        </section>
      </div>

      <div className="save-row">
        <div>
          <Sparkles size={17} />
          <span>{savedId ? "This exact analysis is in your library." : "Keep the transcript and its server-derived structure together."}</span>
          {saveMessage && <span className="save-message" role="status">{saveMessage} {!isAuthenticated && <Link to="/login">Sign in <ArrowRight size={13} /></Link>}</span>}
        </div>
        <button type="button" className="save-button" onClick={saveAnalysis} disabled={!result || hasUnparsedChanges || save.isPending || Boolean(savedId)}>
          {save.isPending ? <LoaderCircle className="spin" size={17} /> : savedId ? <Check size={17} /> : <Bookmark size={17} />}
          {save.isPending ? "Saving…" : savedId ? "Saved" : "Save analysis"}
        </button>
      </div>
    </div>
  );
}
