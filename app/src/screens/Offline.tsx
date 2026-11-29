import { useEffect, useState } from 'react';
import { mapLinks } from '../lib/format';
import { vault, type OfflineMission, type OfflineSite } from '../lib/offline';
import { btpOfflineStatus, freshnessLabel, type Loaded, type OfflineBtpCard } from '../lib/offlineCore';
import { supabase } from '../lib/supabase';
import { Card, Empty, Pill, TopBar } from '../ui';

export function useOnline(): boolean {
  const [on, setOn] = useState(navigator.onLine);
  useEffect(() => {
    const up = () => setOn(true); const down = () => setOn(false);
    window.addEventListener('online', up); window.addEventListener('offline', down);
    return () => { window.removeEventListener('online', up); window.removeEventListener('offline', down); };
  }, []);
  return on;
}

export function OfflineBanner() {
  const online = useOnline();
  if (online) return null;
  return (
    <a className="offline-banner" href="#/hors-ligne">
      Hors connexion — rien n’est envoyé. Voir les informations enregistrées sur ce téléphone ›
    </a>
  );
}

/**
 * Informations enregistrées sur le téléphone (§115, §130 V1).
 * Tout est présenté comme une copie datée, jamais comme une information
 * actuelle ou officielle.
 */
export function OfflinePage() {
  const online = useOnline();
  const [uid, setUid] = useState<string | null | undefined>(undefined);
  const [btp, setBtp] = useState<Loaded<OfflineBtpCard[]> | null>(null);
  const [mis, setMis] = useState<Loaded<{ missions: OfflineMission[]; sites: OfflineSite[] }> | null>(null);

  useEffect(() => {
    let alive = true;
    (async () => {
      const { data } = await supabase.auth.getSession(); // lue sur le téléphone, sans réseau
      const id = data.session?.user.id ?? null;
      if (!alive) return;
      setUid(id);
      if (!id) return;
      try {
        const [b, m] = await Promise.all([vault.load<OfflineBtpCard[]>('btp', id), vault.load<{ missions: OfflineMission[]; sites: OfflineSite[] }>('missions', id)]);
        if (alive) { setBtp(b); setMis(m); }
      } catch { /* stockage indisponible (navigation privée) */ }
    })();
    return () => { alive = false; };
  }, []);

  return (
    <div className="page">
      <TopBar title="Sur ce téléphone" backTo="/" />
      <p className={online ? 'banner-ok small' : 'warn'}>
        {online ? 'Vous êtes connecté : les écrans habituels affichent les informations à jour.'
          : 'Hors connexion : voici la dernière copie enregistrée. Rien de ce que vous voyez ici n’est actualisé.'}
      </p>
      {uid === null && <Card><Empty>Connectez-vous une première fois avec du réseau pour enregistrer vos informations.</Empty></Card>}

      <Card>
        <h3>Ma carte BTP</h3>
        {btp?.data.length ? btp.data.map((c, i) => {
          const st = btpOfflineStatus(c, btp.savedAt);
          return (
            <div key={i}>
              <p><strong>N° {c.card_number}</strong>{c.expires_on ? ` · fin de validité ${new Date(c.expires_on).toLocaleDateString('fr-FR')}` : ''}</p>
              <p><Pill tone={st.tone}>{st.label}</Pill></p>
            </div>
          );
        }) : <Empty>Aucune carte BTP enregistrée sur ce téléphone.</Empty>}
        {btp && <p className="small muted">{freshnessLabel(btp.savedAt)}</p>}
        <p className="small muted">La carte BTP n’est ni une pièce d’identité ni une autorisation d’accès : l’accès reste décidé par le responsable du site.</p>
      </Card>

      <Card>
        <h3>Mes chantiers des prochains jours</h3>
        {mis?.data.missions.length ? mis.data.missions.map((m) => {
          const s = mis.data.sites.find((x) => x.id === m.site_id);
          const address = s ? [s.address, s.postal_code, s.city].filter(Boolean).join(' ') : '';
          const links = s ? mapLinks(s.latitude, s.longitude, address) : null;
          return (
            <div key={m.id} className="member-block">
              <strong>{m.title}</strong>
              <p className="small">{m.date ? new Date(m.date).toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' }) : 'Date à confirmer'}
                {m.start_time ? ` · ${m.start_time.slice(0, 5)}` : ''}</p>
              {s && (
                <>
                  <p><strong>{s.name}</strong>{address ? ` — ${address}` : ''}</p>
                  {s.latitude != null && <p className="small">GPS : {s.latitude}, {s.longitude}</p>}
                  {s.access_notes && <p className="small">🚪 {s.access_notes}</p>}
                  {s.parking_notes && <p className="small">🅿️ {s.parking_notes}</p>}
                  {s.hours && <p className="small">🕒 {s.hours}</p>}
                  {s.safety_notes && <p className="small">🦺 {s.safety_notes}</p>}
                  {s.amenities && <p className="small">🏠 {s.amenities}</p>}
                  {s.contacts && <p className="small">📞 {s.contacts}</p>}
                  {links && (
                    <p className="small">Itinéraire (demande du réseau) : <a className="link" href={links.apple}>Plans</a> · <a className="link" href={links.google}>Google Maps</a> · <a className="link" href={links.waze}>Waze</a></p>
                  )}
                </>
              )}
            </div>
          );
        }) : <Empty>Aucun chantier enregistré pour les prochains jours.</Empty>}
        {mis && <p className="small muted">{freshnessLabel(mis.savedAt)}</p>}
        <p className="small muted">Les codes d’accès ne sont jamais copiés sur le téléphone : demandez-les en ligne le jour de l’intervention ou au responsable du site.</p>
      </Card>
    </div>
  );
}
