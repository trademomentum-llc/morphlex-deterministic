import { useMemo, useState } from "react";
import { ArrowRight, BookOpen, Check, ChevronDown, Clipboard, LoaderCircle, LockKeyhole, Search, Trash2 } from "lucide-react";
import { Link } from "react-router";
import { SiteFooter } from "@/components/SiteFooter";
import { useAuth } from "@/hooks/useAuth";
import { trpc } from "@/providers/trpc";

export default function Library() {
  const { user, isAuthenticated, isLoading: authLoading } = useAuth();
  const [query, setQuery] = useState("");
  const [expandedId, setExpandedId] = useState<number | null>(null);
  const [confirmDeleteId, setConfirmDeleteId] = useState<number | null>(null);
  const [copiedId, setCopiedId] = useState<number | null>(null);
  const utils = trpc.useUtils();
  const saved = trpc.morphlex.list.useQuery(undefined, { enabled: isAuthenticated, retry: false });
  const remove = trpc.morphlex.remove.useMutation({
    onSuccess: async (_data, variables) => {
      setConfirmDeleteId(null);
      if (expandedId === variables.id) setExpandedId(null);
      await utils.morphlex.list.invalidate();
    },
  });

  const filtered = useMemo(() => {
    const needle = query.trim().toLocaleLowerCase();
    if (!needle) return saved.data ?? [];
    return (saved.data ?? []).filter((item) => `${item.title} ${item.transcript}`.toLocaleLowerCase().includes(needle));
  }, [query, saved.data]);

  const copyBrief = async (id: number, value: unknown) => {
    try {
      await navigator.clipboard.writeText(JSON.stringify(value, null, 2));
      setCopiedId(id);
      window.setTimeout(() => setCopiedId(null), 1600);
    } catch {
      setCopiedId(null);
    }
  };

  const totalConstraints = (saved.data ?? []).reduce((sum, item) => sum + item.analysis.frame.constraints.length, 0);

  return (
    <main className="inner-page library-page">
      <section className="inner-hero page-shell">
        <div className="section-index"><span>MORPHLEX / PERSONAL LIBRARY</span><span>SERVER-PERSISTED ANALYSES</span></div>
        <div className="inner-hero-grid">
          <h1>Your spoken intent,<br /><em>kept inspectable.</em></h1>
          <p>Saved entries retain the original transcript and the exact server-derived intent frame. They belong to your account and survive reloads, new sessions, and devices.</p>
        </div>
      </section>

      <section className="library-content page-shell">
        {authLoading ? (
          <div className="library-state"><LoaderCircle className="spin" size={25} /><p>Checking your session…</p></div>
        ) : !isAuthenticated ? (
          <div className="library-state library-signin">
            <LockKeyhole size={32} />
            <span>PRIVATE BY DEFAULT</span>
            <h2>Sign in to open your library.</h2>
            <p>The public lexer works without an account. Authentication is only needed to save and retrieve your analyses.</p>
            <Link to="/login" className="primary-link">Sign in with Kimi<ArrowRight size={18} /></Link>
          </div>
        ) : (
          <>
            <div className="library-toolbar">
              <div><span className="section-label">SIGNED IN AS {user?.name || "MORPHLEX USER"}</span><h2>{saved.data?.length ?? 0} saved {(saved.data?.length ?? 0) === 1 ? "analysis" : "analyses"}</h2></div>
              <div className="library-stat"><span>EXPLICIT BOUNDARIES CAPTURED</span><strong>{totalConstraints}</strong></div>
              <Link to="/lab" className="secondary-link">New analysis<ArrowRight size={17} /></Link>
            </div>
            <label className="library-search"><Search size={18} /><span className="sr-only">Search saved analyses</span><input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search transcripts or titles…" /></label>

            {saved.isLoading ? (
              <div className="library-state"><LoaderCircle className="spin" size={25} /><p>Reading your saved analyses…</p></div>
            ) : saved.error ? (
              <div className="library-state library-error"><h2>The library could not be read.</h2><p>{saved.error.message}</p><button type="button" className="secondary-link" onClick={() => void saved.refetch()}>Try again</button></div>
            ) : (saved.data?.length ?? 0) === 0 ? (
              <div className="library-state"><BookOpen size={32} /><h2>No saved analyses yet.</h2><p>Run the lexer, review the intent frame, then choose “Save analysis.”</p><Link to="/lab" className="primary-link">Create your first analysis<ArrowRight size={18} /></Link></div>
            ) : filtered.length === 0 ? (
              <div className="library-state"><Search size={30} /><h2>No match for “{query}”.</h2><p>Try another phrase or clear the search.</p><button type="button" className="secondary-link" onClick={() => setQuery("")}>Clear search</button></div>
            ) : (
              <div className="saved-list">
                <div className="saved-list-header"><span>REQUEST</span><span>CREATED</span><span>STRUCTURE</span><span>ACTIONS</span></div>
                {filtered.map((item) => {
                  const expanded = expandedId === item.id;
                  return (
                    <article className={expanded ? "saved-item is-expanded" : "saved-item"} key={item.id}>
                      <button type="button" className="saved-item__main" onClick={() => setExpandedId(expanded ? null : item.id)} aria-expanded={expanded}>
                        <span className="saved-title"><strong>{item.title}</strong><small>{item.transcript}</small></span>
                        <time dateTime={item.createdAt.toISOString()}>{new Intl.DateTimeFormat("en", { month: "short", day: "numeric", year: "numeric" }).format(item.createdAt)}</time>
                        <span className="saved-structure">{item.analysis.stats.tokenCount} tokens · {item.analysis.frame.constraints.length} boundaries</span>
                        <ChevronDown size={18} />
                      </button>
                      {expanded && (
                        <div className="saved-item__detail">
                          <div className="saved-transcript"><span>SOURCE TRANSCRIPT</span><p>{item.transcript}</p></div>
                          <div className="saved-detail-grid">
                            <div><span>OBJECTIVE</span><p>{item.analysis.handoff.objective}</p></div>
                            <div><span>EXPLICIT TASKS</span><ul>{item.analysis.handoff.tasks.map((task) => <li key={task}>{task}</li>)}</ul></div>
                            <div><span>CONSTRAINTS</span>{item.analysis.handoff.constraints.length ? <ul>{item.analysis.handoff.constraints.map((constraint) => <li key={constraint}>{constraint}</li>)}</ul> : <p>None recognized.</p>}</div>
                            <div><span>OPEN QUESTIONS</span>{item.analysis.handoff.questions.length ? <ul>{item.analysis.handoff.questions.map((question) => <li key={question}>{question}</li>)}</ul> : <p>None derived.</p>}</div>
                          </div>
                          <div className="saved-actions">
                            <button type="button" className="icon-text-button" onClick={() => void copyBrief(item.id, item.analysis.handoff)}>{copiedId === item.id ? <Check size={16} /> : <Clipboard size={16} />}{copiedId === item.id ? "Brief copied" : "Copy agent brief"}</button>
                            {confirmDeleteId === item.id ? (
                              <span className="delete-confirm"><span>Delete permanently?</span><button type="button" onClick={() => remove.mutate({ id: item.id })} disabled={remove.isPending}>{remove.isPending ? "Deleting…" : "Yes, delete"}</button><button type="button" onClick={() => setConfirmDeleteId(null)}>Cancel</button></span>
                            ) : (
                              <button type="button" className="delete-button" onClick={() => setConfirmDeleteId(item.id)}><Trash2 size={16} />Delete</button>
                            )}
                          </div>
                          {remove.error && confirmDeleteId === item.id && <p className="inline-error" role="alert">{remove.error.message}</p>}
                        </div>
                      )}
                    </article>
                  );
                })}
              </div>
            )}
          </>
        )}
      </section>
      <SiteFooter />
    </main>
  );
}
