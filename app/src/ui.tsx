import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react';
import { back } from './lib/router';
import { humanError } from './lib/supabase';

export function TopBar({ title, backTo, right }: { title: string; backTo?: string; right?: ReactNode }) {
  return (
    <div className="topbar">
      {backTo !== undefined ? (
        <button className="icon-btn" aria-label="Retour" onClick={() => back(backTo)}>
          ‹
        </button>
      ) : (
        <span className="logo-mini" aria-hidden>
          W
        </span>
      )}
      <h1>{title}</h1>
      <div className="topbar-right">{right}</div>
    </div>
  );
}

export function Card({ children, className = '', onClick }: { children: ReactNode; className?: string; onClick?: () => void }) {
  return (
    <section className={`card ${onClick ? 'clickable' : ''} ${className}`} onClick={onClick} role={onClick ? 'button' : undefined}>
      {children}
    </section>
  );
}

export function Pill({ tone = 'grey', children }: { tone?: string; children: ReactNode }) {
  return <span className={`pill pill-${tone}`}>{children}</span>;
}

export function Empty({ children }: { children: ReactNode }) {
  return <p className="empty">{children}</p>;
}

export function Loading() {
  return <p className="loading">Chargement…</p>;
}

export function ErrorBox({ error }: { error: string | null }) {
  if (!error) return null;
  return (
    <p className="error" role="alert">
      {error}
    </p>
  );
}

export function Field({ label, children, hint }: { label: string; children: ReactNode; hint?: string }) {
  return (
    <label className="field">
      <span>{label}</span>
      {children}
      {hint && <small>{hint}</small>}
    </label>
  );
}

export function Btn({
  children, onClick, kind = 'primary', disabled, type = 'button', small,
}: {
  children: ReactNode; onClick?: () => unknown; kind?: 'primary' | 'secondary' | 'danger' | 'ghost' | 'ok';
  disabled?: boolean; type?: 'button' | 'submit'; small?: boolean;
}) {
  const [busy, setBusy] = useState(false);
  return (
    <button
      type={type}
      className={`btn btn-${kind} ${small ? 'btn-small' : ''}`}
      disabled={disabled || busy}
      onClick={
        onClick
          ? async () => {
              setBusy(true);
              try { await onClick(); } finally { setBusy(false); }
            }
          : undefined
      }
    >
      {busy ? '…' : children}
    </button>
  );
}

export function Tabs<T extends string>({ tabs, value, onChange }: { tabs: [T, string][]; value: T; onChange: (t: T) => void }) {
  return (
    <div className="tabs" role="tablist">
      {tabs.map(([k, l]) => (
        <button key={k} role="tab" aria-selected={k === value} className={k === value ? 'on' : ''} onClick={() => onChange(k)}>
          {l}
        </button>
      ))}
    </div>
  );
}

/** Charge des données et gère chargement / erreur / rechargement. */
export function useLoad<T>(fn: () => Promise<T>, deps: unknown[], pollMs?: number) {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const fnRef = useRef(fn);
  fnRef.current = fn;
  const reload = useCallback(async () => {
    try {
      const d = await fnRef.current();
      setData(d);
      setError(null);
    } catch (e) {
      setError(humanError(e));
    } finally {
      setLoading(false);
    }
  }, []);
  useEffect(() => {
    setLoading(true);
    void reload();
    if (!pollMs) return;
    const t = window.setInterval(() => {
      if (document.visibilityState === 'visible') void reload();
    }, pollMs);
    return () => window.clearInterval(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);
  return { data, error, loading, reload, setData };
}

/** Petit message temporaire en bas d'écran */
let toastFn: ((m: string) => void) | null = null;
export function toast(m: string) {
  toastFn?.(m);
}
export function ToastHost() {
  const [msg, setMsg] = useState<string | null>(null);
  useEffect(() => {
    let t = 0;
    toastFn = (m) => {
      setMsg(m);
      window.clearTimeout(t);
      t = window.setTimeout(() => setMsg(null), 3200);
    };
    return () => { toastFn = null; };
  }, []);
  return msg ? <div className="toast" role="status">{msg}</div> : null;
}

/** Partage d'un lien : feuille de partage iPhone, sinon copie. */
export async function shareLink(url: string, text: string) {
  const nav = navigator as Navigator & { share?: (d: ShareData) => Promise<void> };
  if (nav.share) {
    try {
      await nav.share({ title: 'WESHA CONNECT', text, url });
      return;
    } catch { /* annulé : on copie */ }
  }
  try {
    await navigator.clipboard.writeText(url);
    toast('Lien copié');
  } catch {
    window.prompt('Copiez ce lien :', url);
  }
}
