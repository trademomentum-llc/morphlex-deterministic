import { useState } from "react";
import { ArrowUpRight, LogOut, Menu, UserRound, X } from "lucide-react";
import { Link, NavLink, useLocation } from "react-router";
import { useAuth } from "@/hooks/useAuth";

const navItems = [
  { to: "/#concept", label: "Concept" },
  { to: "/lab", label: "Lexer lab" },
  { to: "/library", label: "Library" },
];

export function SiteHeader() {
  const location = useLocation();
  const [openAtLocation, setOpenAtLocation] = useState<string | null>(null);
  const open = openAtLocation === location.key;
  const closeMenu = () => setOpenAtLocation(null);
  const { user, isAuthenticated, isLoading, logout } = useAuth({ redirectPath: "/" });

  return (
    <header className="site-header">
      <Link to="/" className="brand" aria-label="Morphlex home" onClick={closeMenu}>
        <img src="/morphlex-logo.webp" alt="" width="34" height="34" />
        <span>MORPHLEX</span>
        <small>SPOKEN LANGUAGE LEXER</small>
      </Link>
      <button type="button" className="menu-toggle" onClick={() => setOpenAtLocation(open ? null : location.key)} aria-expanded={open} aria-controls="primary-navigation" aria-label={open ? "Close navigation" : "Open navigation"}>
        {open ? <X size={22} /> : <Menu size={22} />}
      </button>
      <nav id="primary-navigation" className={open ? "primary-nav is-open" : "primary-nav"} aria-label="Primary navigation">
        <div className="nav-links">
          {navItems.map((item) => item.to.startsWith("/#") ? (
            <Link key={item.to} to={item.to} className="nav-link" onClick={closeMenu}>{item.label}</Link>
          ) : (
            <NavLink key={item.to} to={item.to} className={({ isActive }) => isActive ? "nav-link is-active" : "nav-link"} onClick={closeMenu}>{item.label}</NavLink>
          ))}
        </div>
        <div className="auth-area">
          {isLoading ? <span className="auth-loading">CHECKING SESSION</span> : isAuthenticated ? (
            <>
              <span className="user-label"><UserRound size={15} />{user?.name || "Signed in"}</span>
              <button type="button" className="auth-button" onClick={logout}><LogOut size={15} />Sign out</button>
            </>
          ) : (
            <Link to="/login" className="auth-button" onClick={closeMenu}>Sign in<ArrowUpRight size={15} /></Link>
          )}
        </div>
      </nav>
    </header>
  );
}
