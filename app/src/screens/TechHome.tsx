import { useEffect, useMemo, useState } from 'react';
import { Avatar, useAvatars } from '../lib/avatar';
import { addDays, frTime, isoDay, KIND_LABEL, mapLinks } from '../lib/format';
import { vault, type OfflineMission, type OfflineSite } from '../lib/offline';
import { freshnessLabel, type OfflineBtpCard } from '../lib/offlineCore';
import { qrMatrix, qrSvgPath } from '../lib/qr';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { supabase } from '../lib/supabase';
import { Loading, TopBar } from '../ui';

/**
 * Accueil du technicien, réduit à l'essentiel (§134, §136) :
 * qui je suis (photo, carte BTP), où je vais (mission du jour, accès,
 * itinéraire, QR du chantier), et 3 gros boutons. Le reste est ailleurs.
 * Fonctionne sans réseau grâce à la copie chiffrée du téléphone.
 */

interface Mission extends OfflineMission { kind?: string }
interface Data { missions: Mission[]; sites: OfflineSite[]; cards: OfflineBtpCard[]; savedAt: number | null }

const SITE_COLS = 'id, name, address, postal_code, city, latitude, longitude, access_notes, parking_notes, delivery_notes, hours, amenities, safety_notes, contacts';

async function loadTech(userId: string): Promise<Data> {
  const today = isoDay(), until = addDays(today, 3);
  try {
    if (!navigator.onLine) throw new Error('offline');
    const ints = await supabase.from('interventions').select('id, title, site_id, date_planned, date_confirmed, start_time, status, kind')
      .gte('date_planned', today).lte('date_planned', until).not('status', 'in', '(termine,receptionne)').order('date_planned').limit(20);
    if (ints.error) throw ints.error;
    const missions: Mission[] = (ints.data ?? []).map((i) => ({ id: i.id, title: i.title, site_id: i.site_id, date: i.date_confirmed ?? i.date_planned,
      start_time: i.start_time, status: i.status, kind: i.kind }));
    const ids = [...new Set(missions.map((m) => m.site_id))];
    const sites = ids.length ? ((await supabase.from('sites').select(SITE_COLS).in('id', ids)).data ?? []) as OfflineSite[] : [];
    const cards = ((await supabase.from('btp_cards').select('card_number, expires_on, status, verified_at, verification_note')
      .eq('holder_id', userId).neq('status', 'remplacee')).data ?? []) as OfflineBtpCard[];
    return { missions, sites, cards, savedAt: null };
  } catch {
    const m = await vault.load<{ missions: Mission[]; sites: OfflineSite[] }>('missions', userId).catch(() => null);
    const c = await vault.load<OfflineBtpCard[]>('btp', userId).catch(() => null);
    return { missions: m?.data.missions ?? [], sites: m?.data.sites ?? [], cards: c?.data ?? [], savedAt: m?.savedAt ?? c?.savedAt ?? null };
  }
}

function BtpLine({ cards }: { cards: OfflineBtpCard[] }) {
  const c = cards[0];
  if (!c) return <p className="id-line">🪪 Carte BTP : <b>non enregistrée</b></p>;
  const expired = c.expires_on && c.expires_on < isoDay();
  const state = expired ? '✖ expirée' : c.status === 'verifiee' ? '✔ vérifiée' : '⏳ à vérifier';
  return (
    <p className="id-line">🪪 Carte BTP n° <b>{c.card_number}</b>{c.expires_on ? ` · jusqu’au ${new Date(c.expires_on).toLocaleDateString('fr-FR')}` : ''} · <b>{state}</b></p>
  );
}

export function QrPanel({ url, title, onClose }: { url: string; title: string; onClose: () => void }) {
  const { path, size } = useMemo(() => qrSvgPath(qrMatrix(url)), [url]);
  return (
    <div className="qr-sheet" role="dialog" aria-label={`QR code : ${title}`}>
      <p className="qr-title">{title}</p>
      <svg viewBox={`0 0 ${size} ${size}`} className="qr" shapeRendering="crispEdges" role="img" aria-label="QR code du chantier">
        <rect width={size} height={size} fill="#fff" /><path d={path} fill="#000" />
      </svg>
      <p className="hint">À scanner avec l’appareil photo : ouvre directement ce chantier dans WESHA (connexion requise).</p>
      <button className="btn btn-secondary" onClick={onClose}>Fermer</button>
    </div>
  );
}

function MissionCard({ m, site }: { m: Mission; site?: OfflineSite }) {
  const [open, setOpen] = useState<'acces' | 'qr' | null>(null);
  const addr = site ? [site.address, site.postal_code, site.city].filter(Boolean).join(' ') : '';
  const links = site ? mapLinks(site.latitude, site.longitude, addr) : null;
  const day = m.date === isoDay() ? '' : new Date(m.date + 'T12:00').toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric' });
  const when = [day, m.start_time ? `🕗 ${frTime(m.start_time)}` : ''].filter(Boolean).join(' · ');
  const siteUrl = `${window.location.origin}/app/#/chantier/${m.site_id}`;
  return (
    <div className="mission">
      {when && <p className="mission-when">{when}</p>}
      <p className="mission-site">🏗️ {site?.name ?? 'Chantier'}</p>
      {addr && <p className="mission-addr">📍 {addr}</p>}
      <p className="mission-what">{m.kind ? `${KIND_LABEL[m.kind] ?? m.kind} · ` : ''}{m.title}</p>
      <div className="mission-actions">
        {links && <a className="m-btn" href={links.google} target="_blank" rel="noreferrer"><span aria-hidden>🧭</span>Y aller</a>}
        <button className="m-btn" onClick={() => setOpen(open === 'acces' ? null : 'acces')} aria-expanded={open === 'acces'}><span aria-hidden>🔑</span>Accès</button>
        <button className="m-btn" onClick={() => setOpen(open === 'qr' ? null : 'qr')} aria-expanded={open === 'qr'}><span aria-hidden>🔳</span>QR</button>
        {m.kind === 'releve'
          ? <button className="m-btn m-main" onClick={() => go(`/releve/${m.id}`)}><span aria-hidden>📐</span>Relevé</button>
          : <button className="m-btn m-main" onClick={() => go(`/intervention/${m.id}`)}><span aria-hidden>▶️</span>Ouvrir</button>}
      </div>
      {open === 'acces' && (
        <div className="acces">
          {site?.access_notes && <p>🚪 {site.access_notes}</p>}
          {site?.hours && <p>🕗 {site.hours}</p>}
          {site?.parking_notes && <p>🅿️ {site.parking_notes}</p>}
          {site?.safety_notes && <p>⛑️ {site.safety_notes}</p>}
          {site?.contacts && <p>📞 {site.contacts}</p>}
          {!site?.access_notes && !site?.hours && !site?.parking_notes && !site?.safety_notes && !site?.contacts && <p>Aucune information d’accès renseignée.</p>}
          <p className="hint">Les codes d’accès ne sont jamais affichés ici.</p>
        </div>
      )}
      {open === 'qr' && <QrPanel url={siteUrl} title={site?.name ?? 'Chantier'} onClose={() => setOpen(null)} />}
    </div>
  );
}

export function TechHome() {
  const s = useSession();
  const uid = s.userId!;
  const [d, setD] = useState<Data | null>(null);
  const photos = useAvatars([uid]);
  useEffect(() => {
    let alive = true;
    const load = () => void loadTech(uid).then((x) => alive && setD(x));
    load();
    window.addEventListener('online', load);
    return () => { alive = false; window.removeEventListener('online', load); };
  }, [uid]);
  const name = `${s.profile?.first_name ?? ''} ${s.profile?.last_name ?? ''}`.trim();
  const today = isoDay();
  const todays = d?.missions.filter((m) => m.date === today) ?? [];
  const next = d?.missions.filter((m) => m.date && m.date > today) ?? [];
  const list = todays.length ? todays : next.slice(0, 1);

  return (
    <div className="page tech-home">
      <TopBar title="WESHA" right={<a className="sos-mini" href="#/sos">SOS</a>} />
      <div className="id-card">
        <Avatar name={name || '?'} url={photos[uid]} size={72} />
        <div>
          <p className="id-name">{name || 'Mon profil'}</p>
          <p className="id-org">{s.current?.organizations.legal_name}</p>
          {d && <BtpLine cards={d.cards} />}
        </div>
      </div>
      {d?.savedAt && <p className="hint">📱 Sans réseau : informations {freshnessLabel(d.savedAt)}.</p>}

      {!d ? <Loading /> : list.length ? (
        <>
          <h2 className="tech-h">{todays.length ? 'Aujourd’hui' : 'Prochaine mission'}</h2>
          {list.map((m) => <MissionCard key={m.id} m={m} site={d.sites.find((x) => x.id === m.site_id)} />)}
        </>
      ) : <p className="tech-empty">Aucune mission prévue dans les 3 prochains jours.</p>}

      <div className="tech-actions">
        <button className="t-btn t-red" onClick={() => go('/signaler')}><span aria-hidden>⚠️</span>Signaler</button>
        <button className="t-btn" onClick={() => go('/materiel/nouveau')}><span aria-hidden>📦</span>Matériel</button>
        <button className="t-btn" onClick={() => go('/planning')}><span aria-hidden>📅</span>Planning</button>
      </div>
    </div>
  );
}
