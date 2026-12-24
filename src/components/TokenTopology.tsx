import { useMemo, useState, useSyncExternalStore } from "react";
import { Check, Clipboard, Focus, ScanLine } from "lucide-react";
import type { MorphlexToken, TokenCategory } from "@contracts/morphlex";

const MAX_VISIBLE_TOKENS = 24;
const COMPACT_VISIBLE_TOKENS = 14;
const COMPACT_QUERY = "(max-width: 600px)";

function subscribeToCompact(callback: () => void) {
  const media = window.matchMedia(COMPACT_QUERY);
  media.addEventListener("change", callback);
  return () => media.removeEventListener("change", callback);
}

function compactSnapshot() {
  return window.matchMedia(COMPACT_QUERY).matches;
}

function nodePosition(index: number, total: number) {
  const angle = -Math.PI / 2 + (index / Math.max(total, 1)) * Math.PI * 2;
  return {
    x: 50 + Math.cos(angle) * 39,
    y: 50 + Math.sin(angle) * 35,
    z: 18 + Math.sin(angle) * 14,
  };
}

export function TokenTopology({ tokens, goal }: { tokens: MorphlexToken[]; goal: string }) {
  const [category, setCategory] = useState<TokenCategory | "ALL">("ALL");
  const [selectedId, setSelectedId] = useState<number | null>(null);
  const [copied, setCopied] = useState(false);
  const compact = useSyncExternalStore(subscribeToCompact, compactSnapshot, () => false);
  const visibleLimit = compact ? COMPACT_VISIBLE_TOKENS : MAX_VISIBLE_TOKENS;
  const categories = useMemo(() => {
    const counts = new Map<TokenCategory, number>();
    tokens.forEach((token) => counts.set(token.category, (counts.get(token.category) ?? 0) + 1));
    return Array.from(counts, ([id, count]) => ({ id, count }));
  }, [tokens]);
  const filtered = category === "ALL" ? tokens : tokens.filter((token) => token.category === category);
  const visible = filtered.slice(0, visibleLimit);
  const selected = selectedId === null ? null : tokens.find((token) => token.id === selectedId) ?? null;

  const copyToken = async () => {
    if (!selected) return;
    try {
      await navigator.clipboard.writeText(JSON.stringify(selected, null, 2));
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1600);
    } catch {
      setCopied(false);
    }
  };

  return (
    <div className="token-topology">
      <div className="topology-filters" aria-label="Filter token categories">
        <button
          type="button"
          className={category === "ALL" ? "is-active" : ""}
          aria-pressed={category === "ALL"}
          onClick={() => {
            setCategory("ALL");
            setSelectedId(null);
          }}
        >
          All <span>{tokens.length}</span>
        </button>
        {categories.map((item) => (
          <button
            type="button"
            key={item.id}
            className={category === item.id ? "is-active" : ""}
            aria-pressed={category === item.id}
            onClick={() => {
              setCategory(item.id);
              setSelectedId(null);
            }}
          >
            {item.id.toLocaleLowerCase()} <span>{item.count}</span>
          </button>
        ))}
      </div>

      <div className="topology-stage" aria-label="Token relationship map">
        <div className="topology-orbit topology-orbit--outer" aria-hidden="true" />
        <div className="topology-orbit topology-orbit--inner" aria-hidden="true" />
        <svg className="topology-lines" viewBox="0 0 100 100" preserveAspectRatio="none" aria-hidden="true">
          {visible.map((token, index) => {
            const position = nodePosition(index, visible.length);
            return (
              <line
                key={token.id}
                x1="50"
                y1="50"
                x2={position.x}
                y2={position.y}
                className={selectedId === token.id ? "is-selected" : ""}
              />
            );
          })}
        </svg>
        <div className="topology-goal">
          <Focus size={15} aria-hidden="true" />
          <span>PRIMARY GOAL</span>
          <strong>{goal}</strong>
        </div>
        {visible.map((token, index) => {
          const position = nodePosition(index, visible.length);
          return (
            <button
              type="button"
              key={token.id}
              className={`topology-node topology-node--${token.category.toLowerCase()} ${selectedId === token.id ? "is-selected" : ""}`}
              style={{
                left: `${position.x}%`,
                top: `${position.y}%`,
                "--node-depth": `${position.z}px`,
              } as React.CSSProperties}
              onClick={() => setSelectedId(selectedId === token.id ? null : token.id)}
              aria-pressed={selectedId === token.id}
              aria-label={`${token.lexeme}, ${token.category}, line ${token.line}, column ${token.column}`}
            >
              <span>{token.lexeme}</span>
              <small>{token.line}:{token.column}</small>
            </button>
          );
        })}
        {filtered.length > visibleLimit && (
          <span className="topology-limit">First {visibleLimit} of {filtered.length} tokens</span>
        )}
      </div>

      <div className={selected ? "topology-inspector is-open" : "topology-inspector"} aria-live="polite">
        {selected ? (
          <>
            <div>
              <span className={`token-type token-type--${selected.category.toLowerCase()}`}>{selected.category}</span>
              <strong>{selected.lexeme}</strong>
              <p>Normalized as <code>{selected.normalized}</code></p>
            </div>
            <dl>
              <div><dt>Location</dt><dd>{selected.line}:{selected.column}</dd></div>
              <div><dt>UTF-16 offsets</dt><dd>{selected.startOffset}–{selected.endOffset}</dd></div>
              <div><dt>Token ID</dt><dd>{selected.id}</dd></div>
            </dl>
            <button type="button" className="icon-text-button" onClick={() => void copyToken()}>
              {copied ? <Check size={15} /> : <Clipboard size={15} />}
              {copied ? "Token copied" : "Copy token"}
            </button>
          </>
        ) : (
          <p><ScanLine size={16} /> Select a token to inspect its exact provenance.</p>
        )}
      </div>
    </div>
  );
}
