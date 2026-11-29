import { useEffect, useState } from 'react';
import { go, useRoute } from './lib/router';
import { useHomeProfile } from './lib/profile';
import { useSession } from './lib/session';
import { configError, must, supabase } from './lib/supabase';
import { Loading, ToastHost } from './ui';
import { AcceptMemberInvitation, AcceptSiteInvitation, Login, Signup } from './screens/Auth';
import { Home } from './screens/Home';
import { InterventionDetail, InterventionNew } from './screens/Intervention';
import { NewOrganization, Verification, Welcome } from './screens/Onboarding';
import { Admin, Notifications, Profile, Sos, Team } from './screens/Org';
import { Planning, ReportNew } from './screens/Planning';
import { MaterialDetail, MaterialList, MaterialNew } from './screens/Material';
import { BroadcastDetail, SiteDetail, SiteEdit, SiteForm, SitesList } from './screens/Sites';
import { OfflineBanner, OfflinePage } from './screens/Offline';
import { syncOffline } from './lib/offline';
import { SurveyScreen } from './screens/Survey';

function useUnread(enabled: boolean) {
  const [n, setN] = useState(0);
  useEffect(() => {
    if (!enabled) return;
    let alive = true;
    const load = async () => {
      try {
        const rows = (await must(supabase.from('notifications').select('id').is('read_at', null).limit(99))) as unknown[];
        if (alive) setN(rows.length);
      } catch { /* hors ligne */ }
    };
    void load();
    const t = window.setInterval(() => document.visibilityState === 'visible' && void load(), 30000);
    const onHash = () => void load();
    window.addEventListener('hashchange', onHash);
    return () => { alive = false; window.clearInterval(t); window.removeEventListener('hashchange', onHash); };
  }, [enabled]);
  return n;
}

function NavBar({ path }: { path: string }) {
  const unread = useUnread(true);
  const profile = useHomeProfile();
  const partner = profile === 'client' || profile === 'fournisseur';
  const items: [string, string, string][] = [
    ['/', 'Accueil', '🏠'],
    ['/chantiers', 'Chantiers', '🏗️'],
    ...(partner ? [] : ([['/planning', 'Planning', '📅']] as [string, string, string][])),
    ['/alertes', 'Alertes', '🔔'],
    ['/profil', 'Profil', '👤'],
  ];
  return (
    <nav className="nav" style={{ gridTemplateColumns: `repeat(${items.length}, 1fr)` }} aria-label="Navigation principale">
      {items.map(([to, label, icon]) => {
        const on = to === '/' ? path === '' : path.startsWith(to.slice(1));
        return (
          <a key={to} href={`#${to}`} className={on ? 'on' : ''}>
            <span className="nav-ico" aria-hidden>{icon}</span>
            <span>{label}</span>
            {to === '/alertes' && unread > 0 && <span className="badge">{unread}</span>}
          </a>
        );
      })}
    </nav>
  );
}

export default function App() {
  const s = useSession();
  const r = useRoute();
  const [p0, p1, p2] = r.path;

  // Copie hors ligne (§130 V1) : au démarrage, puis à chaque retour du réseau
  const uid = s.current ? s.userId : null;
  useEffect(() => {
    if (!uid) return;
    void syncOffline(uid, true);
    const again = () => void syncOffline(uid, true);
    window.addEventListener('online', again);
    const t = window.setInterval(() => void syncOffline(uid), 10 * 60_000);
    return () => { window.removeEventListener('online', again); window.clearInterval(t); };
  }, [uid]);

  if (configError) return <div className="page"><p className="error">{configError}</p></div>;
  if (p0 === 'hors-ligne') return <Shell nav={!!s.current}><OfflinePage /></Shell>;
  if (!s.ready) return <div className="splash"><img src="/icon-180.png" alt="" width={72} height={72} /><Loading /></div>;

  // Liens publics (invitations) — accessibles connecté ou non
  if (p0 === 'invitation') return <Shell nav={!!s.session}><AcceptMemberInvitation token={r.query.get('t') ?? ''} email={r.query.get('e') ?? ''} /></Shell>;
  if (p0 === 'chantier-invitation') return <Shell nav={!!s.session}><AcceptSiteInvitation token={r.query.get('t') ?? ''} /></Shell>;

  if (!s.session) {
    if (p0 === 'inscription') return <Shell nav={false}><Signup presetEmail={r.query.get('e') ?? undefined} /></Shell>;
    return <Shell nav={false}><Login /></Shell>;
  }

  if (p0 === 'connexion' || p0 === 'inscription') { go('/'); return null; }
  if (p0 === 'entreprise' && p1 === 'nouvelle') return <Shell nav={false}><NewOrganization /></Shell>;
  if (p0 === 'admin') return <Shell><Admin /></Shell>;
  if (p0 === 'sos') return <Shell><Sos /></Shell>;
  // sans réseau, le profil n'a pas pu être chargé : on montre la copie enregistrée
  if (!s.current && !navigator.onLine) return <Shell nav={false}><OfflinePage /></Shell>;
  if (!s.current) return <Shell nav={false}>{s.isAdmin && p0 === 'profil' ? <Profile /> : <Welcome />}</Shell>;

  let screen: JSX.Element;
  switch (p0) {
    case undefined: screen = <Home />; break;
    case 'chantiers': screen = <SitesList />; break;
    case 'chantier':
      if (p1 === 'nouveau') screen = <SiteForm />;
      else if (p2 === 'modifier') screen = <SiteEdit id={p1} />;
      else screen = <SiteDetail key={p1} id={p1} tab={r.query.get('t') ?? undefined} />;
      break;
    case 'intervention':
      screen = p1 === 'nouvelle' ? <InterventionNew siteId={r.query.get('site') ?? ''} /> : <InterventionDetail key={p1} id={p1} />;
      break;
    case 'releve': screen = <SurveyScreen key={p1} interventionId={p1} />; break;
    case 'planning': screen = <Planning filter={r.query.get('f') ?? undefined} />; break;
    case 'signaler': screen = <ReportNew siteId={r.query.get('site') ?? undefined} interventionId={r.query.get('int') ?? undefined} />; break;
    case 'diffusion': screen = <BroadcastDetail id={p1} />; break;
    case 'materiel':
      screen = !p1 ? <MaterialList /> : p1 === 'nouveau'
        ? <MaterialNew interventionId={r.query.get('int') ?? undefined} siteId={r.query.get('site') ?? undefined} />
        : <MaterialDetail key={p1} id={p1} />;
      break;
    case 'alertes': screen = <Notifications />; break;
    case 'profil': screen = <Profile />; break;
    case 'equipe': screen = <Team />; break;
    case 'entreprise': screen = <Verification />; break;
    default: screen = <Home />;
  }
  return <Shell path={r.path.join('/')}>{screen}</Shell>;
}

function Shell({ children, nav = true, path = '' }: { children: React.ReactNode; nav?: boolean; path?: string }) {
  return (
    <>
      <OfflineBanner />
      <main className={nav ? 'with-nav' : ''}>{children}</main>
      {nav && <NavBar path={path} />}
      <ToastHost />
    </>
  );
}
