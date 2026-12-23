import { ArrowRight, Braces, AudioLines } from "lucide-react";
import { Link } from "react-router";

export function SiteFooter() {
  return (
    <footer className="site-footer">
      <div className="footer-cta">
        <span className="section-label">LESS TRANSLATION LOSS</span>
        <h2>Keep the vibe.<br />Make the intent visible.</h2>
        <Link to="/lab" className="primary-link">Try the spoken lexer<ArrowRight size={19} /></Link>
      </div>
      <div className="footer-grid">
        <Link to="/" className="footer-brand"><img src="/morphlex-logo.webp" alt="" width="44" height="44" /><span>MORPHLEX</span></Link>
        <p>A proposed interface layer for spoken collaboration with AI agents. The lab uses transparent deterministic rules—not a language model—and does not execute tasks.</p>
        <div className="footer-links">
          <Link to="/#concept"><Braces size={15} />Concept</Link>
          <Link to="/lab"><AudioLines size={15} />Lexer lab</Link>
          <Link to="/library">Saved library</Link>
        </div>
      </div>
      <div className="footer-bottom"><span>MORPHLEX / HUMAN ↔ AGENT</span><span>SPEECH IN. SHARED MEANING OUT.</span></div>
    </footer>
  );
}
