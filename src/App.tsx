import { useEffect } from "react";
import { Route, Routes, useLocation } from "react-router";
import { SiteHeader } from "@/components/SiteHeader";
import Home from "@/pages/Home";
import Lab from "@/pages/Lab";
import Library from "@/pages/Library";
import Login from "@/pages/Login";
import NotFound from "@/pages/NotFound";

function ScrollManager() {
  const location = useLocation();
  useEffect(() => {
    if (location.hash) {
      const frame = window.requestAnimationFrame(() => {
        document.querySelector(location.hash)?.scrollIntoView({ behavior: "smooth", block: "start" });
      });
      return () => window.cancelAnimationFrame(frame);
    }
    window.scrollTo({ top: 0, behavior: "instant" });
  }, [location.pathname, location.hash]);
  return null;
}

export default function App() {
  return (
    <div className="app-shell">
      <ScrollManager />
      <SiteHeader />
      <Routes>
        <Route path="/" element={<Home />} />
        <Route path="/lab" element={<Lab />} />
        <Route path="/library" element={<Library />} />
        <Route path="/login" element={<Login />} />
        <Route path="*" element={<NotFound />} />
      </Routes>
    </div>
  );
}
