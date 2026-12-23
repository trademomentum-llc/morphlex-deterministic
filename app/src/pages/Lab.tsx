import { ParserWorkbench } from "@/components/ParserWorkbench";
import { SiteFooter } from "@/components/SiteFooter";

export default function Lab() {
  return (
    <main className="inner-page">
      <section className="inner-hero page-shell">
        <div className="section-index"><span>MORPHLEX / LEXER LAB</span><span>DETERMINISTIC DEMONSTRATOR</span></div>
        <div className="inner-hero-grid">
          <h1>Say the messy thing.<br /><em>Inspect the meaning.</em></h1>
          <p>This demonstrator uses explicit language rules, not an LLM. It extracts structure but does not execute the request. Voice transcription availability depends on your browser; typed text follows the identical analysis path.</p>
        </div>
      </section>
      <section className="lab-section page-shell"><ParserWorkbench /></section>
      <SiteFooter />
    </main>
  );
}
