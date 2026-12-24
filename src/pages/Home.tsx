import { lazy, Suspense, useState } from "react";
import { ArrowDown, ArrowRight, AudioLines, Braces, Check, MessageSquareText, MousePointer2, Pause, Play, RotateCcw, RotateCw } from "lucide-react";
import { Link } from "react-router";
import { SiteFooter } from "@/components/SiteFooter";

const MorphlexScene = lazy(() => import("@/components/MorphlexScene").then((module) => ({ default: module.MorphlexScene })));

const stages = [
  {
    id: "hear",
    label: "01 / HEAR",
    title: "Keep the human phrasing.",
    text: "“Hey, can you build a portal… keep it calm, and don’t add a sidebar.”",
    note: "The transcript remains the source of truth.",
  },
  {
    id: "lex",
    label: "02 / LEX",
    title: "Classify pragmatic roles.",
    text: "BUILD → action   PORTAL → deliverable   DON’T → constraint   CALM → preference",
    note: "Tokens retain their wording and exact source offsets.",
  },
  {
    id: "frame",
    label: "03 / FRAME",
    title: "Expose the shape of intent.",
    text: "Goal + explicit tasks + boundaries + open questions",
    note: "Missing context becomes visible instead of silently guessed.",
  },
  {
    id: "handoff",
    label: "04 / HAND OFF",
    title: "Give both sides the same brief.",
    text: "A reviewable agent instruction with acceptance checks and the original transcript attached.",
    note: "Humans can inspect what the agent is being asked to do.",
  },
];

function MorphlexWordmark() {
  const [active, setActive] = useState<number | null>(null);
  return (
    <div className="wordmark" aria-label="Morphlex" onPointerLeave={() => setActive(null)}>
      {"MORPHLEX".split("").map((letter, index) => {
        const distance = active === null ? 0 : Math.abs(active - index);
        const weight = active === null ? 540 : distance === 0 ? 760 : distance === 1 ? 620 : distance === 2 ? 460 : 330;
        return (
          <span
            aria-hidden="true"
            key={`${letter}-${index}`}
            style={{
              fontVariationSettings: `"wght" ${weight}`,
              "--letter-lift": `${active === index ? -0.07 : 0}em`,
              "--letter-depth": `${active === index ? 56 : 0}px`,
              "--letter-turn": `${active === null ? 0 : (index - active) * 2.5}deg`,
            } as React.CSSProperties}
            onPointerEnter={() => setActive(index)}
            onClick={() => setActive(index)}
          >
            {letter}
          </span>
        );
      })}
    </div>
  );
}

function SignalMap() {
  const [active, setActive] = useState(0);
  const [paused, setPaused] = useState(() => window.matchMedia("(prefers-reduced-motion: reduce)").matches);
  const [rotationOffset, setRotationOffset] = useState(0);
  const stage = stages[active]!;
  return (
    <div className="signal-map glass-panel">
      <div className="signal-map__top"><span>LIVE SEMANTIC PIPELINE</span><span className="signal-state"><i />{paused ? "MOTION PAUSED" : "SIGNAL OPEN"}</span></div>
      <div className="signal-scene-wrap">
        <Suspense fallback={<div className="morphlex-scene morphlex-scene--loading"><div className="scene-poster" aria-hidden="true"><i /><i /><i /><i /><span>M</span></div></div>}>
          <MorphlexScene stage={active} paused={paused} rotationOffset={rotationOffset} onRotationChange={setRotationOffset} />
        </Suspense>
        <div className="scene-stage-label" aria-hidden="true"><span>0{active + 1}</span>{stage.id.toUpperCase()}</div>
      </div>
      <div className="scene-toolbar" aria-label="3D scene controls">
        <button type="button" onClick={() => setRotationOffset((value) => value - Math.PI / 4)} aria-label="Rotate prism left"><RotateCcw size={16} /><span>Left</span></button>
        <button type="button" onClick={() => setPaused((value) => !value)} aria-label={paused ? "Resume 3D motion" : "Pause 3D motion"}>{paused ? <Play size={16} /> : <Pause size={16} />}<span>{paused ? "Play" : "Pause"}</span></button>
        <button type="button" onClick={() => setRotationOffset(0)} aria-label="Reset prism view"><span>Reset</span></button>
        <button type="button" onClick={() => setRotationOffset((value) => value + Math.PI / 4)} aria-label="Rotate prism right"><RotateCw size={16} /><span>Right</span></button>
      </div>
      <div className="signal-copy" aria-live="polite"><span>{stage.label}</span><h3>{stage.title}</h3><p>{stage.text}</p><small>{stage.note}</small></div>
      <div className="signal-controls" aria-label="Explore the Morphlex pipeline">
        {stages.map((item, index) => <button type="button" key={item.id} className={index === active ? "is-active" : ""} onClick={() => setActive(index)} aria-pressed={index === active}>{item.id.toUpperCase()}</button>)}
      </div>
    </div>
  );
}

export default function Home() {
  return (
    <main>
      <section className="hero page-shell" id="top">
        <div className="hero-meta"><span>NATURAL LANGUAGE, AS IT IS ACTUALLY SPOKEN</span><span>HUMAN INPUT → AGENT-READY STRUCTURE</span></div>
        <MorphlexWordmark />
        <div className="hero-grid">
          <div className="hero-copy">
            <p className="hero-kicker"><AudioLines size={17} />A lexer for the vibe-coding era</p>
            <h1>Speak like a human.<br /><em>Hand off like a spec.</em></h1>
            <p className="hero-intro">Morphlex is a spoken-language lexer concept for people who think out loud. It turns conversational requests into visible intent, constraints, and questions—so you can direct an AI agent without learning to write perfect prompts.</p>
            <div className="hero-actions">
              <Link to="/lab" className="primary-link">Open the lexer lab<ArrowRight size={19} /></Link>
              <a href="#concept" className="text-link">Understand the concept<ArrowDown size={17} /></a>
            </div>
            <p className="hero-footnote"><MousePointer2 size={14} /> Drag the prism. Switch the pipeline. Touch the wordmark.</p>
          </div>
          <SignalMap />
        </div>
      </section>

      <div className="signal-rail" aria-label="Morphlex principles"><span>SPEECH IS NOT SLOPPY CODE <i /></span><span>AMBIGUITY SHOULD BE VISIBLE <i /></span><span>THE TRANSCRIPT STAYS ATTACHED <i /></span></div>

      <section className="concept-section page-shell" id="concept">
        <div className="section-index"><span>THE CONCEPT</span><span>MPLX / 001</span></div>
        <div className="concept-heading"><h2>A normal lexer reads characters.<br />Morphlex reads <em>collaboration.</em></h2></div>
        <div className="concept-body">
          <p>Traditional natural-language processing often starts by cleaning text: remove filler, normalize words, distill a command. That is useful, but spoken intent carries more than a command. It carries hesitation, preferences, corrections, context, and boundaries.</p>
          <p>Morphlex treats those signals as first-class lexical material. It does not make speech rigid. It makes the structure inside speech inspectable.</p>
        </div>
        <div className="lexer-comparison">
          <article>
            <span className="comparison-label"><Braces size={17} />CONVENTIONAL TEXT LEXER</span>
            <h3>“What tokens are in this text?”</h3>
            <ul><li>Keywords and identifiers</li><li>Strings, numbers, punctuation</li><li>Syntax-oriented categories</li><li>Formal grammar as the destination</li></ul>
          </article>
          <article className="comparison-accent">
            <span className="comparison-label"><MessageSquareText size={17} />SPOKEN MORPHLEX</span>
            <h3>“What is this person asking an agent to do?”</h3>
            <ul><li>Actions and deliverables</li><li>Preferences and safety boundaries</li><li>Filler, qualifiers, vague references</li><li>A shared intent frame as the destination</li></ul>
          </article>
        </div>
      </section>

      <section className="pipeline-section page-shell">
        <div className="section-index"><span>FROM SOUND TO SHARED MEANING</span><span>FOUR DISTINCT PASSES</span></div>
        <div className="pipeline-rows">
          <article><span className="pipeline-number">01</span><div><h3>Transcribe, don’t sterilize.</h3><p>Browser speech recognition, where available, turns voice into text. The original phrasing stays available for review. Typing and pasting use the same path.</p></div><span className="pipeline-tag">TRANSCRIPT</span></article>
          <article><span className="pipeline-number">02</span><div><h3>Lex for pragmatic roles.</h3><p>Beyond “word” and “punctuation,” tokens are labeled as actions, deliverables, constraints, context, qualifiers, and conversational filler.</p></div><span className="pipeline-tag">TOKEN STREAM</span></article>
          <article><span className="pipeline-number">03</span><div><h3>Surface the gaps.</h3><p>“Ship it soon” should not quietly become a made-up deadline. Morphlex moves vague terms and unresolved references into explicit questions.</p></div><span className="pipeline-tag">DIAGNOSTICS</span></article>
          <article><span className="pipeline-number">04</span><div><h3>Build a two-sided handoff.</h3><p>The human gets a readable brief. The agent gets structured tasks, constraints, acceptance checks, and the source transcript. Neither side has to guess what the other saw.</p></div><span className="pipeline-tag">INTENT FRAME</span></article>
        </div>
      </section>

      <section className="bridge-section">
        <div className="page-shell">
          <div className="section-index section-index--light"><span>THE COMMUNICATION BRIDGE</span><span>ONE REQUEST / TWO READABLE VIEWS</span></div>
          <div className="bridge-grid">
            <div className="human-side">
              <span className="section-label">HUMAN SAYS</span>
              <blockquote>“My checkout totals change after I refresh. Find the cause, fix it, and add a regression test. Don’t change the public API.”</blockquote>
              <p>No special syntax. No prompt formula. A correction and a safety boundary arrive in the same breath.</p>
            </div>
            <div className="agent-side">
              <span className="section-label">AGENT RECEIVES</span>
              <dl>
                <div><dt>OBJECTIVE</dt><dd>Find the cause of checkout totals changing after refresh.</dd></div>
                <div><dt>TASKS</dt><dd>Investigate → fix → add regression coverage</dd></div>
                <div><dt>BOUNDARY</dt><dd>Do not change the public API.</dd></div>
                <div><dt>CHECK</dt><dd><Check size={15} />The fix and the constraint are both reviewable.</dd></div>
              </dl>
            </div>
          </div>
        </div>
      </section>

      <section className="principles-section page-shell">
        <div className="principles-title"><span className="section-label">DESIGN PRINCIPLES</span><h2>Helpful structure.<br />No hidden mind reading.</h2></div>
        <div className="principles-list">
          <article><span>01 / PRESERVE</span><h3>The transcript is evidence.</h3><p>Derived structure can be regenerated. The person’s original words remain attached so every interpretation can be checked.</p></article>
          <article><span>02 / SEPARATE</span><h3>Explicit is not inferred.</h3><p>Morphlex distinguishes tasks that were actually said from checks and questions derived by the interface.</p></article>
          <article><span>03 / CLARIFY</span><h3>A question beats a confident guess.</h3><p>Unknown targets, fuzzy deadlines, and missing completion criteria become prompts for the human—not silent assumptions.</p></article>
        </div>
      </section>

      <section className="lab-invite page-shell">
        <div><span className="section-label">THE WORKING DEMONSTRATOR</span><h2>Watch your words<br />become a shared brief.</h2></div>
        <div><p>Use voice input in a supported browser, or type a request. Inspect exact token offsets, intent categories, diagnostics, and a deterministic agent handoff. Sign in only if you want to keep the result.</p><Link to="/lab" className="primary-link">Start with a spoken request<ArrowRight size={19} /></Link></div>
      </section>
      <SiteFooter />
    </main>
  );
}
