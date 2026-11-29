import { useEffect, useState } from 'react';
import { useSession } from '../lib/session';
import { vault } from '../lib/offline';
import { freshnessLabel } from '../lib/offlineCore';
import { GENERAL_THRESHOLDS, PHENOMENON_LABEL, summarize, uncertaintyLabel, type DaySummary, type ForecastPayload } from '../lib/weatherCore';
import { humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, Empty, ErrorBox, Field, Pill, toast, useLoad } from '../ui';

/**
 * Météo du chantier (§133 V1).
 * Source actuelle : Open-Meteo, modèles Météo-France (licence CC BY 4.0).
 * L'offre gratuite d'Open-Meteo est réservée à un usage non commercial :
 * avant la commercialisation, passer à une offre payante ou à l'API officielle
 * de Météo-France (voir docs/EXIGENCES.md, WX-4).
 */
const SOURCE = 'Open-Meteo, modèles Météo-France';
const SOURCE_URL = 'https://open-meteo.com/';

async function fetchForecast(lat: number, lng: number): Promise<ForecastPayload> {
  const q = new URLSearchParams({
    latitude: String(lat), longitude: String(lng), models: 'meteofrance_seamless', forecast_days: '4', timezone: 'Europe/Paris',
    hourly: 'temperature_2m,apparent_temperature,precipitation,snowfall,wind_speed_10m,wind_gusts_10m,weather_code',
  });
  const r = await fetch(`https://api.open-meteo.com/v1/forecast?${q}`);
  if (!r.ok) throw new Error('Météo indisponible pour le moment.');
  return (await r.json()) as ForecastPayload;
}

const r0 = (n: number | null) => (n == null ? '—' : String(Math.round(n)));

export function SiteWeather({ siteId, lat, lng }: { siteId: string; lat: number | null; lng: number | null }) {
  const s = useSession();
  const [days, setDays] = useState<DaySummary[] | null>(null);
  const [at, setAt] = useState<number | null>(null);
  const [live, setLive] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (lat == null || lng == null || !s.userId) return;
    let alive = true;
    (async () => {
      const key = `weather:${siteId}`;
      if (navigator.onLine) {
        try {
          const p = await fetchForecast(lat, lng);
          if (!alive) return;
          setDays(summarize(p)); setAt(Date.now()); setLive(true); setError(null);
          void vault.save(key, s.userId!, p, 2).catch(() => undefined); // copie hors ligne, 2 jours
          return;
        } catch (x) { if (alive) setError(humanError(x)); }
      }
      try {
        const c = await vault.load<ForecastPayload>(key, s.userId!);
        if (alive && c) { setDays(summarize(c.data)); setAt(c.savedAt); setLive(false); }
      } catch { /* pas de copie */ }
    })();
    return () => { alive = false; };
  }, [siteId, lat, lng, s.userId]);

  if (lat == null || lng == null) {
    return <Card><h3>Météo</h3><Empty>Ajoutez le point GPS du chantier pour afficher la météo.</Empty></Card>;
  }
  return (
    <Card>
      <h3>Météo du chantier</h3>
      {!live && at && <p className="warn small">{freshnessLabel(at)}</p>}
      <ErrorBox error={days ? null : error} />
      {days?.length === 0 && <Empty>La source ne fournit pas de prévision pour ce point.</Empty>}
      {days?.map((d, i) => (
        <div key={d.date} className="wx-day">
          <div className="wx-head">
            <strong>{new Date(d.date + 'T12:00:00').toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'short' })}</strong>
            <Pill tone={d.level === 'vigilance' ? 'yellow' : 'blue'}>{d.level === 'vigilance' ? 'À surveiller' : 'Information'}</Pill>
          </div>
          <p className="small">
            {r0(d.tMin)}° / {r0(d.tMax)}° (ressenti {r0(d.feltMin)}° à {r0(d.feltMax)}°) · pluie {d.rainMm} mm
            {d.snowCm > 0 ? ` · neige ${d.snowCm} cm` : ''} · vent {r0(d.windMax)} km/h, rafales {r0(d.gustMax)} km/h
          </p>
          {d.phenomena.length > 0 && <p className="small">⚠️ {d.phenomena.map((p) => PHENOMENON_LABEL[p]).join(', ')}</p>}
          <p className="small muted">{uncertaintyLabel(i)} · heures de chantier {d.workHours}</p>
        </div>
      ))}
      {at && (
        <p className="small muted">
          Source : <a className="link" href={SOURCE_URL} target="_blank" rel="noreferrer">{SOURCE}</a> (CC BY 4.0) · mise à jour {new Date(at).toLocaleTimeString('fr-FR', { hour: '2-digit', minute: '2-digit' })}.
          « À surveiller » repose sur des repères généraux (rafales ≥ {GENERAL_THRESHOLDS.gustKmh} km/h, pluie ≥ {GENERAL_THRESHOLDS.rainMmPerHour} mm/h,
          ressenti ≥ {GENERAL_THRESHOLDS.hotApparentC}° ou ≤ {GENERAL_THRESHOLDS.coldApparentC}°, orage, neige, gel). Ils ne remplacent ni les limites de vos
          équipements (grue, nacelle, échafaudage), ni les consignes du chantier, ni une mesure sur place. Une prévision favorable n’autorise jamais seule une opération dangereuse.
        </p>
      )}
      <p className="small">
        Vigilance officielle : <a className="link" href="https://vigilance.meteofrance.fr/fr" target="_blank" rel="noreferrer">Météo-France</a> ·
        crues : <a className="link" href="https://www.vigicrues.gouv.fr/" target="_blank" rel="noreferrer">Vigicrues</a>
      </p>
    </Card>
  );
}

type Stop = { id: string; reason: string; zone: string | null; started_at: string; ended_at: string | null; decision: string;
  protection_measures: string | null; resume_conditions: string | null; technical_impact: string | null; created_label: string | null;
  intervention_id: string | null; closed_note: string | null; organization_id: string };
const REASONS: Record<string, string> = { pluie: 'Pluie', vent: 'Vent', orage: 'Orage', grele: 'Grêle', neige: 'Neige', gel: 'Gel', verglas: 'Verglas',
  chaleur: 'Forte chaleur', froid: 'Grand froid', brouillard: 'Brouillard', inondation: 'Inondation', autre: 'Autre' };

/** Arrêts pour intempéries (§133.8) : décidés et levés par un responsable. */
export function WeatherStops({ siteId, orgId, canManage, interventions }: { siteId: string; orgId: string | null; canManage: boolean; interventions: { id: string; title: string }[] }) {
  const stops = useLoad(async () => {
    try { return (await must(supabase.from('weather_stops').select('*').eq('site_id', siteId).order('started_at', { ascending: false }))) as Stop[]; }
    catch { return null; } // base pas encore à jour
  }, [siteId]);
  const [f, setF] = useState({ reason: 'vent', decision: '', int: '', zone: '', measures: '', resume: '', technical: '', financial: '', shared: false });
  const [error, setError] = useState<string | null>(null);
  if (stops.data === null) return null;
  return (
    <Card>
      <h3>Arrêts pour intempéries</h3>
      <ErrorBox error={error} />
      {(stops.data ?? []).map((w) => (
        <div key={w.id} className="member-block">
          <p><Pill tone={w.ended_at ? 'grey' : 'red'}>{w.ended_at ? 'Terminé' : 'En cours'}</Pill> <strong>{REASONS[w.reason]}</strong>{w.zone ? ` · ${w.zone}` : ''}</p>
          <p className="small">{w.decision}</p>
          <p className="small muted">Depuis le {new Date(w.started_at).toLocaleString('fr-FR')}{w.created_label ? ` · ${w.created_label}` : ''}
            {w.ended_at ? ` · fin le ${new Date(w.ended_at).toLocaleString('fr-FR')} (${w.closed_note})` : ''}</p>
          {w.protection_measures && <p className="small">🛡️ {w.protection_measures}</p>}
          {w.resume_conditions && <p className="small">▶️ Reprise si : {w.resume_conditions}</p>}
          {canManage && !w.ended_at && (
            <Btn small kind="secondary" onClick={async () => {
              const note = window.prompt('Pourquoi l’arrêt est-il terminé ? (ex. vent mesuré à 30 km/h)') ?? '';
              try { await rpc('close_weather_stop', { p_stop: w.id, p_note: note }); toast('Arrêt terminé — l’intervention reste bloquée jusqu’à votre décision de reprise'); await stops.reload(); }
              catch (x) { setError(humanError(x)); }
            }}>Terminer l’arrêt</Btn>
          )}
        </div>
      ))}
      {stops.data?.length === 0 && <Empty>Aucun arrêt enregistré.</Empty>}
      {canManage && orgId && (
        <details>
          <summary>Enregistrer un arrêt</summary>
          <Field label="Motif">
            <select value={f.reason} onChange={(e) => setF({ ...f, reason: e.target.value })}>
              {Object.entries(REASONS).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
            </select>
          </Field>
          <Field label="Intervention concernée (elle sera bloquée)">
            <select value={f.int} onChange={(e) => setF({ ...f, int: e.target.value })}>
              <option value="">— Tout le chantier / aucune —</option>
              {interventions.map((i) => <option key={i.id} value={i.id}>{i.title}</option>)}
            </select>
          </Field>
          <Field label="Décision"><input value={f.decision} placeholder="Ex. arrêt travaux en hauteur, nacelle descendue" onChange={(e) => setF({ ...f, decision: e.target.value })} /></Field>
          <Field label="Zone"><input value={f.zone} onChange={(e) => setF({ ...f, zone: e.target.value })} /></Field>
          <Field label="Mesures de protection"><input value={f.measures} onChange={(e) => setF({ ...f, measures: e.target.value })} /></Field>
          <Field label="Conditions de reprise"><input value={f.resume} placeholder="Ex. rafales < 45 km/h mesurées sur place" onChange={(e) => setF({ ...f, resume: e.target.value })} /></Field>
          <Field label="Conséquences techniques"><input value={f.technical} onChange={(e) => setF({ ...f, technical: e.target.value })} /></Field>
          <Field label="Conséquences financières (interne, jamais montré aux techniciens ni aux autres entreprises)"><input value={f.financial} onChange={(e) => setF({ ...f, financial: e.target.value })} /></Field>
          <label className="check"><input type="checkbox" checked={f.shared} onChange={(e) => setF({ ...f, shared: e.target.checked })} /> Partager l’arrêt (sans le coût) avec le donneur d’ordre</label>
          <Btn kind="danger" disabled={f.decision.trim().length < 3} onClick={async () => {
            try {
              await rpc('record_weather_stop', { p_site: siteId, p_org: orgId, p_reason: f.reason, p_decision: f.decision, p_int: f.int || null,
                p_zone: f.zone, p_measures: f.measures, p_resume_conditions: f.resume, p_technical: f.technical, p_financial: f.financial, p_shared: f.shared });
              toast('Arrêt enregistré, équipes prévenues'); setF({ ...f, decision: '', zone: '', measures: '', resume: '', technical: '', financial: '' }); await stops.reload();
            } catch (x) { setError(humanError(x)); }
          }}>Enregistrer l’arrêt</Btn>
        </details>
      )}
    </Card>
  );
}
