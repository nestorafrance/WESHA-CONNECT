import { useEffect, useMemo, useRef, useState } from 'react';
import {
  check, CLIENT_FIELDS, HCREATION_DEFAULTS, FIELD_LABEL, INTERNAL_FIELDS, mergeLatest, nextField, parseSpokenNumber, parseTyped,
  POSITION_LABEL, prepare, profirstSheet, RAW_FIELDS, toCsvMany, type EntryLike, type Position, type Values,
} from '../lib/ebrasementCore';
import { vault } from '../lib/offline';
import { freshnessLabel } from '../lib/offlineCore';
import { enqueueSurvey, localPhotoUrl, useQueue } from '../lib/queue';
import { QUEUE_ICON, QUEUE_LABEL, type QueueItem } from '../lib/queueCore';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, Empty, ErrorBox, Field, Loading, Pill, TopBar, toast } from '../ui';

/**
 * WESHA STUDIO — relevé ultra-simple (§135), accessible (§136), libre et
 * hors ligne (§137).
 *
 * Technicien : il ouvre son intervention, choisit l'accès, puis UNE des
 * trois méthodes. Le contexte est déjà rempli. Il ne voit jamais les
 * paramètres internes ni Profirst. Tout part d'abord sur le téléphone.
 * Aucune intelligence artificielle n'est nécessaire ; la dictée est un
 * bouton en plus, et une dictée non comprise n'est jamais « devinée ».
 */

interface Ctx {
  intervention: { id: string; title: string; organization_id: string; site_id: string };
  siteName: string;
  structures: { id: string; label: string }[];
  levels: { id: string; structure_id: string; label: string; sort_order: number }[];
  accesses: { id: string; level_id: string; structure_id: string; face: string; access_type: string; added_on_site: boolean }[];
}
type Entry = EntryLike & { id: string; access_id: string; method: string; photo_path: string | null; author_label: string | null; created_at: string };

const TYPE_LABEL: Record<string, string> = {
  public: 'Porte palière', technique: 'Accès technique', sans_porte: 'Sans porte', non_concerne: 'Non concerné', a_renseigner: 'À renseigner',
};

function speak(text: string) {
  try {
    const u = new SpeechSynthesisUtterance(text);
    u.lang = 'fr-FR';
    window.speechSynthesis.cancel();
    window.speechSynthesis.speak(u);
  } catch { /* lecture vocale indisponible sur cet appareil */ }
}
/** §137 : les aides (lecture, dictée) peuvent être masquées par chacun, sur son téléphone. */
const ASSIST_KEY = 'wesha-assist-voice';
export function assistOn(): boolean { try { return localStorage.getItem(ASSIST_KEY) !== 'off'; } catch { return true; } }
function setAssist(on: boolean) { try { localStorage.setItem(ASSIST_KEY, on ? 'on' : 'off'); } catch { /* stockage bloqué */ } }

function SpeakBtn({ text }: { text: string }) {
  if (typeof window === 'undefined' || !('speechSynthesis' in window) || !assistOn()) return null;
  return <button type="button" className="speak" onClick={() => speak(text)} aria-label={`Écouter : ${text}`}>🔊</button>;
}

/** Contexte de l'intervention : en ligne, puis copie chiffrée pour le terrain sans réseau. */
async function loadCtx(intId: string, userId: string): Promise<{ ctx: Ctx; savedAt: number | null }> {
  const key = `survey:${intId}`;
  try {
    if (!navigator.onLine) throw new Error('offline');
    const it = await must(supabase.from('interventions').select('id, title, organization_id, site_id').eq('id', intId).single()) as Ctx['intervention'];
    const site = await must(supabase.from('sites').select('name').eq('id', it.site_id).single()) as { name: string };
    const structures = await must(supabase.from('survey_structures').select('id, label').eq('site_id', it.site_id).eq('organization_id', it.organization_id).order('label')) as Ctx['structures'];
    const levels = await must(supabase.from('survey_levels').select('id, structure_id, label, sort_order').eq('site_id', it.site_id).eq('organization_id', it.organization_id).order('sort_order')) as Ctx['levels'];
    const accesses = await must(supabase.from('survey_accesses').select('id, level_id, structure_id, face, access_type, added_on_site').eq('site_id', it.site_id).eq('organization_id', it.organization_id)) as Ctx['accesses'];
    const ctx = { intervention: it, siteName: site.name, structures, levels, accesses };
    try { await vault.save(key, userId, ctx, 7); } catch { /* stockage plein : on continue en ligne */ }
    return { ctx, savedAt: null };
  } catch (e) {
    const local = await vault.load<Ctx>(key, userId);
    if (local) return { ctx: local.data, savedAt: local.savedAt };
    throw e;
  }
}

export function SurveyScreen({ interventionId }: { interventionId: string }) {
  const s = useSession();
  const uid = s.userId!;
  const [data, setData] = useState<{ ctx: Ctx; savedAt: number | null } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [accessId, setAccessId] = useState<string | null>(null);
  const [mode, setMode] = useState<'choix' | 'cotes' | 'photo' | 'dessin' | 'bureau'>('choix');
  const queue = useQueue(uid);
  const [voice, setVoice] = useState(assistOn());
  const reload = async () => {
    try { setData(await loadCtx(interventionId, uid)); setError(null); }
    catch (x) { setError(navigator.onLine ? humanError(x) : 'Pas de réseau, et ce relevé n’a pas encore été ouvert sur ce téléphone. Ouvrez-le une fois avec du réseau.'); }
  };
  useEffect(() => { void reload(); }, [interventionId]); // eslint-disable-line react-hooks/exhaustive-deps

  if (!data) return <div className="page"><TopBar title="Relevé" backTo={`/intervention/${interventionId}`} />{error ? <ErrorBox error={error} /> : <Loading />}</div>;
  const { ctx } = data;
  const org = ctx.intervention.organization_id;
  const mine = s.memberships.find((m) => m.organization_id === org);
  const canOffice = s.managerOrgIds.includes(org) || mine?.role === 'manager';
  const access = ctx.accesses.find((a) => a.id === accessId) ?? null;
  const level = access ? ctx.levels.find((l) => l.id === access.level_id) : null;
  const structure = access ? ctx.structures.find((x) => x.id === access.structure_id) : null;
  const where = access ? `${structure?.label ?? ''} · ${level?.label ?? ''} · face ${access.face}` : '';
  const pending = queue.filter((q) => q.status !== 'envoye');

  return (
    <div className="page survey">
      <TopBar title="Relevé" backTo={`/intervention/${interventionId}`} />
      <Card>
        <p className="ctx-line">🏗️ {ctx.siteName}</p>
        <p className="ctx-line">🛠️ {ctx.intervention.title}</p>
        {access && <p className="ctx-line big">🚪 {where} <SpeakBtn text={`Ascenseur ${structure?.label}, niveau ${level?.label}, face ${access.face}`} /></p>}
        {data.savedAt && <p className="hint">📱 Sans réseau : informations {freshnessLabel(data.savedAt)}.</p>}
      </Card>
      {pending.length > 0 && <QueueSummary items={pending} />}

      {!access && (
        <AccessPicker ctx={ctx} canOffice={canOffice} onPick={(id) => { setAccessId(id); setMode('choix'); }} onChanged={reload} />
      )}

      {access && mode === 'choix' && (
        <>
          <div className="big-actions">
            <button className="big-action" onClick={() => setMode('photo')}><span aria-hidden>📷</span>Photographier mon dessin</button>
            <button className="big-action" onClick={() => setMode('cotes')}><span aria-hidden>🔢</span>Insérer mes cotes</button>
            <button className="big-action" onClick={() => setMode('dessin')}><span aria-hidden>✏️</span>Dessiner librement</button>
          </div>
          <AccessHistory accessId={access.id} queue={queue} canOffice={canOffice} />
          <div className="row2">
            <Btn kind="secondary" onClick={() => setAccessId(null)}>🚪 Autre porte</Btn>
            <Btn kind="secondary" onClick={() => setAccessId(nextAccess(ctx, access.id))} disabled={!nextAccess(ctx, access.id)}>➡️ Porte suivante</Btn>
          </div>
          {canOffice && <Btn kind="ghost" onClick={() => setMode('bureau')}>🗂️ Bureau : préparer, valider, exporter</Btn>}
          <label className="assist-toggle">
            <input type="checkbox" checked={voice} onChange={(e) => { setAssist(e.target.checked); setVoice(e.target.checked); }} />
            🔊🎤 Afficher l’écoute et la dictée
          </label>
        </>
      )}
      {access && mode === 'cotes' && (
        <CotesEntry onCancel={() => setMode('choix')} onSave={async (vals, position) => {
          await enqueueSurvey(uid, { access: access.id, org, site: ctx.intervention.site_id, intervention: ctx.intervention.id, category: 'brut', method: 'cotes', vals, position, note: null });
          toast('Enregistré sur le téléphone');
          setMode('choix');
        }} />
      )}
      {access && mode === 'photo' && (
        <PhotoEntry onCancel={() => setMode('choix')} onSave={async (blob, note) => {
          await enqueueSurvey(uid, { access: access.id, org, site: ctx.intervention.site_id, intervention: ctx.intervention.id, category: 'brut', method: 'photo', vals: {}, position: null, note }, blob);
          toast('Photo enregistrée sur le téléphone');
          setMode('choix');
        }} />
      )}
      {access && mode === 'dessin' && (
        <SketchEntry onCancel={() => setMode('choix')} onSave={async (blob) => {
          await enqueueSurvey(uid, { access: access.id, org, site: ctx.intervention.site_id, intervention: ctx.intervention.id, category: 'brut', method: 'dessin', vals: {}, position: null, note: null }, blob);
          toast('Dessin enregistré sur le téléphone');
          setMode('choix');
        }} />
      )}
      {access && mode === 'bureau' && canOffice && (
        <OfficePanel ctx={ctx} accessId={access.id} onBack={() => setMode('choix')} />
      )}
    </div>
  );
}

function nextAccess(ctx: Ctx, current: string): string | null {
  const order = [...ctx.accesses].sort((a, b) => {
    const la = ctx.levels.find((l) => l.id === a.level_id), lb = ctx.levels.find((l) => l.id === b.level_id);
    return (a.structure_id.localeCompare(b.structure_id)) || ((la?.sort_order ?? 0) - (lb?.sort_order ?? 0)) || a.face.localeCompare(b.face);
  });
  const i = order.findIndex((a) => a.id === current);
  return i >= 0 && i + 1 < order.length ? order[i + 1].id : null;
}

function QueueSummary({ items }: { items: QueueItem[] }) {
  const local = items.filter((i) => i.status === 'local' || i.status === 'envoi').length;
  const refused = items.filter((i) => i.status === 'refuse');
  return (
    <Card className="queue">
      {local > 0 && <p>📱 <b>{local}</b> relevé{local > 1 ? 's' : ''} sur le téléphone, pas encore envoyé{local > 1 ? 's' : ''}. {navigator.onLine ? 'Envoi en cours…' : 'Envoi automatique au retour du réseau.'}</p>}
      {refused.map((r) => <p key={r.opId}>⚠️ Relevé du {new Date(r.createdAt).toLocaleString('fr-FR')} refusé : {r.lastError}. Il reste sur le téléphone.</p>)}
    </Card>
  );
}

function AccessPicker({ ctx, canOffice, onPick, onChanged }: { ctx: Ctx; canOffice: boolean; onPick: (id: string) => void; onChanged: () => Promise<void> }) {
  const [err, setErr] = useState<string | null>(null);
  const [ref, setRef] = useState('');
  const [lvl, setLvl] = useState<Record<string, string>>({});
  const run = async (fn: string, args: Record<string, unknown>) => {
    try { await rpc(fn, args); setErr(null); await onChanged(); } catch (x) { setErr(humanError(x)); }
  };
  return (
    <Card>
      <h3>🚪 Quelle porte ?</h3>
      {!ctx.structures.length && <Empty>Aucun ascenseur préparé pour ce chantier.{canOffice ? '' : ' Demandez au bureau de le préparer.'}</Empty>}
      {ctx.structures.map((st) => (
        <div key={st.id} className="structure">
          <h4>🛗 {st.label}</h4>
          <div className="door-grid">
            {ctx.levels.filter((l) => l.structure_id === st.id).map((l) => (
              ctx.accesses.filter((a) => a.level_id === l.id).sort((a, b) => a.face.localeCompare(b.face)).map((a) => (
                <button key={a.id} className="door" onClick={() => onPick(a.id)}>
                  <b>{l.label}</b><span>Face {a.face}</span>
                  <small>{a.access_type === 'a_renseigner' ? '❓ ' : ''}{TYPE_LABEL[a.access_type]}</small>
                </button>
              ))
            ))}
          </div>
          {navigator.onLine && (
            <div className="row2">
              <input placeholder="Niveau (ex. R+2)" value={lvl[st.id] ?? ''} onChange={(e) => setLvl({ ...lvl, [st.id]: e.target.value })} aria-label="Nouveau niveau" />
              <Btn small kind="secondary" disabled={!(lvl[st.id] ?? '').trim()} onClick={async () => {
                try {
                  const l = await rpc<string>('add_survey_level', { p_structure: st.id, p_label: lvl[st.id] });
                  await rpc('add_survey_access', { p_level: l, p_face: 'A' });
                  setLvl({ ...lvl, [st.id]: '' });
                  await onChanged();
                } catch (x) { setErr(humanError(x)); }
              }}>➕ Porte</Btn>
            </div>
          )}
        </div>
      ))}
      {canOffice && navigator.onLine && (
        <div className="row2">
          <input placeholder="Nouvel ascenseur (ex. ASC1)" value={ref} onChange={(e) => setRef(e.target.value)} aria-label="Référence de l'ascenseur" />
          <Btn small kind="secondary" disabled={!ref.trim()} onClick={() => run('create_survey_structure', {
            p_site: ctx.intervention.site_id, p_org: ctx.intervention.organization_id, p_label: ref,
          }).then(() => setRef(''))}>➕ Ascenseur</Btn>
        </div>
      )}
      <ErrorBox error={err} />
    </Card>
  );
}

// ---------- 🔢 Insérer mes cotes ----------
function CotesEntry({ onSave, onCancel }: { onSave: (vals: Record<string, number>, position: Position | null) => Promise<void>; onCancel: () => void }) {
  const [vals, setVals] = useState<Values>({});
  const [cur, setCur] = useState<string | null>(RAW_FIELDS[0]);
  const [typed, setTyped] = useState('');
  const [position, setPosition] = useState<Position | null>(null);
  const [heard, setHeard] = useState<string | null>(null);
  const filled = Object.keys(vals).filter((k) => vals[k] != null).length;

  const commit = () => {
    if (!cur) return;
    const n = parseTyped(typed);
    if (n == null) { toast('Nombre non reconnu'); return; }
    const nv = { ...vals, [cur]: n };
    setVals(nv); setTyped(''); setHeard(null);
    setCur(nextField(cur, nv));
  };
  const SR = !assistOn() ? undefined : (window as unknown as { SpeechRecognition?: new () => SpeechRec; webkitSpeechRecognition?: new () => SpeechRec }).SpeechRecognition
    ?? (window as unknown as { webkitSpeechRecognition?: new () => SpeechRec }).webkitSpeechRecognition;
  const dictate = () => {
    if (!SR) return;
    const r = new SR();
    r.lang = 'fr-FR'; r.interimResults = false; r.maxAlternatives = 1;
    r.onresult = (e) => {
      const t = e.results[0][0].transcript;
      const n = parseSpokenNumber(t);
      setHeard(t);
      if (n == null) toast('Je n’ai pas compris un nombre. Tapez-le.');
      else setTyped(String(n).replace('.', ','));   // affiché, À CONFIRMER par « OK »
    };
    r.onerror = () => toast('Dictée indisponible. Tapez la cote.');
    r.start();
  };
  const key = (k: string) => {
    if (k === '⌫') setTyped((t) => t.slice(0, -1));
    else if (k === '±') setTyped((t) => (t.startsWith('-') ? t.slice(1) : '-' + t));
    else if (k === ',') setTyped((t) => (t.includes(',') ? t : (t || '0') + ','));
    else setTyped((t) => (t.length < 8 ? t + k : t));
  };

  return (
    <Card>
      <h3>🔢 Mes cotes <small>(en mm)</small></h3>
      <p className="hint">Schéma provisoire : il sera remplacé par le schéma de H-Creation. Touchez une case.</p>
      <div className="cote-grid" role="list">
        {RAW_FIELDS.map((k) => (
          <button key={k} role="listitem" className={`cote ${cur === k ? 'on' : ''} ${vals[k] == null ? 'empty' : 'full'}`}
            onClick={() => { setCur(k); setTyped(vals[k] != null ? String(vals[k]).replace('.', ',') : ''); }}
            aria-label={`${FIELD_LABEL[k]} : ${vals[k] ?? 'pas encore saisie'}`}>
            <span>{FIELD_LABEL[k]}</span>
            <b>{vals[k] != null ? String(vals[k]).replace('.', ',') : '—'}</b>
            <small>{vals[k] == null ? '○ à saisir' : '● saisie'}</small>
          </button>
        ))}
      </div>
      {cur && (
        <div className="keypad-wrap">
          <p className="ctx-line big">{FIELD_LABEL[cur]} <SpeakBtn text={FIELD_LABEL[cur]} /></p>
          <output className="display" aria-live="polite">{typed || '…'} mm</output>
          {heard && <p className="hint">Entendu : « {heard} » — vérifiez, puis OK.</p>}
          <div className="keypad">
            {['7', '8', '9', '4', '5', '6', '1', '2', '3', '±', '0', ','].map((k) => <button key={k} onClick={() => key(k)}>{k}</button>)}
            <button onClick={() => key('⌫')} aria-label="Effacer">⌫</button>
            {SR ? <button onClick={dictate} aria-label="Dicter la cote">🎤</button> : <span />}
            <button className="ok" onClick={commit} disabled={!typed}>OK ✓</button>
          </div>
        </div>
      )}
      <h4>Position de l’ébrasement</h4>
      <div className="row3">
        {(['saillie', 'ras', 'retrait'] as Position[]).map((p) => (
          <button key={p} className={`choice ${position === p ? 'on' : ''}`} onClick={() => setPosition(position === p ? null : p)} aria-pressed={position === p}>
            {position === p ? '✓ ' : ''}{POSITION_LABEL[p]}
          </button>
        ))}
      </div>
      <p className="hint">{filled} cote{filled > 1 ? 's' : ''} saisie{filled > 1 ? 's' : ''} sur {RAW_FIELDS.length}. Les cotes manquantes restent vides : rien n’est inventé.</p>
      <div className="row2">
        <Btn kind="ghost" onClick={onCancel}>Annuler</Btn>
        <Btn kind="ok" disabled={!filled && !position} onClick={() => {
          const out: Record<string, number> = {};
          for (const [k, v] of Object.entries(vals)) if (typeof v === 'number') out[k] = v;
          return onSave(out, position);
        }}>💾 Enregistrer</Btn>
      </div>
    </Card>
  );
}
interface SpeechRec {
  lang: string; interimResults: boolean; maxAlternatives: number; start: () => void;
  onresult: (e: { results: { 0: { 0: { transcript: string } } } }) => void; onerror: () => void;
}

// ---------- 📷 Photographier mon dessin ----------
function PhotoEntry({ onSave, onCancel }: { onSave: (b: Blob, note: string | null) => Promise<void>; onCancel: () => void }) {
  const ref = useRef<HTMLInputElement>(null);
  const [file, setFile] = useState<File | null>(null);
  const [url, setUrl] = useState<string | null>(null);
  const [note, setNote] = useState('');
  useEffect(() => () => { if (url) URL.revokeObjectURL(url); }, [url]);
  return (
    <Card>
      <h3>📷 Photo de mon dessin</h3>
      <input ref={ref} type="file" accept="image/*" capture="environment" hidden onChange={(e) => {
        const f = e.target.files?.[0]; e.target.value = '';
        if (!f) return;
        if (f.size > 10 * 1024 * 1024) { toast('Photo trop lourde (plus de 10 Mo). Reprenez-la.'); return; }
        setFile(f); setUrl(URL.createObjectURL(f));
      }} />
      {url ? <img src={url} alt="Votre dessin" className="survey-photo" /> : (
        <button className="big-action" onClick={() => ref.current?.click()}><span aria-hidden>📷</span>Prendre la photo</button>
      )}
      <p className="hint">La photo est gardée telle quelle. La lecture automatique des cotes n’est pas encore disponible : le bureau lira le dessin.</p>
      <Field label="Remarque (facultatif)"><input value={note} onChange={(e) => setNote(e.target.value)} /></Field>
      <div className="row2">
        <Btn kind="ghost" onClick={file ? () => { setFile(null); setUrl(null); } : onCancel}>{file ? 'Reprendre' : 'Annuler'}</Btn>
        <Btn kind="ok" disabled={!file} onClick={() => onSave(file!, note.trim() || null)}>💾 Enregistrer</Btn>
      </div>
    </Card>
  );
}

// ---------- ✏️ Dessiner librement ----------
function SketchEntry({ onSave, onCancel }: { onSave: (b: Blob) => Promise<void>; onCancel: () => void }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const [dirty, setDirty] = useState(false);
  useEffect(() => {
    const c = ref.current!;
    const w = c.parentElement!.clientWidth;
    c.width = w * 2; c.height = w * 2.6;
    c.style.width = `${w}px`; c.style.height = `${w * 1.3}px`;
    const g = c.getContext('2d')!;
    g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height);
    g.lineWidth = 5; g.lineCap = 'round'; g.lineJoin = 'round'; g.strokeStyle = '#111';
    let drawing = false;
    const pt = (e: PointerEvent) => { const r = c.getBoundingClientRect(); return [(e.clientX - r.left) * 2, (e.clientY - r.top) * 2]; };
    const down = (e: PointerEvent) => { drawing = true; c.setPointerCapture(e.pointerId); const [x, y] = pt(e); g.beginPath(); g.moveTo(x, y); };
    const move = (e: PointerEvent) => { if (!drawing) return; const [x, y] = pt(e); g.lineTo(x, y); g.stroke(); setDirty(true); };
    const up = () => { drawing = false; };
    c.addEventListener('pointerdown', down); c.addEventListener('pointermove', move); c.addEventListener('pointerup', up); c.addEventListener('pointercancel', up);
    return () => { c.removeEventListener('pointerdown', down); c.removeEventListener('pointermove', move); c.removeEventListener('pointerup', up); c.removeEventListener('pointercancel', up); };
  }, []);
  const clear = () => { const c = ref.current!; const g = c.getContext('2d')!; g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height); setDirty(false); };
  return (
    <Card>
      <h3>✏️ Mon dessin</h3>
      <p className="hint">Dessinez avec le doigt. Écrivez vos cotes sur le dessin si vous voulez.</p>
      <div className="sketch-wrap"><canvas ref={ref} className="sketch" aria-label="Zone de dessin" /></div>
      <div className="row3">
        <Btn kind="ghost" onClick={onCancel}>Annuler</Btn>
        <Btn kind="secondary" onClick={clear} disabled={!dirty}>🧽 Effacer</Btn>
        <Btn kind="ok" disabled={!dirty} onClick={async () => {
          const b = await new Promise<Blob | null>((r) => ref.current!.toBlob(r, 'image/png'));
          if (b) await onSave(b);
        }}>💾 Enregistrer</Btn>
      </div>
    </Card>
  );
}

// ---------- Ce qui a été fait sur cette porte ----------
function useEntries(accessId: string) {
  const [rows, setRows] = useState<Entry[] | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const load = async () => {
    if (!navigator.onLine) { setRows([]); return; }
    try {
      setRows(await must(supabase.from('survey_entries').select('id, access_id, category, version, vals, position, method, photo_path, author_label, created_at')
        .eq('access_id', accessId).order('created_at', { ascending: false })) as Entry[]);
    } catch (x) { setErr(humanError(x)); }
  };
  useEffect(() => { void load(); }, [accessId]); // eslint-disable-line react-hooks/exhaustive-deps
  return { rows, err, reload: load };
}

function AccessHistory({ accessId, queue, canOffice }: { accessId: string; queue: QueueItem[]; canOffice: boolean }) {
  const { rows, err } = useEntries(accessId);
  const local = queue.filter((q) => q.payload.access === accessId);
  const [urls, setUrls] = useState<Record<string, string>>({});
  useEffect(() => {
    let alive = true;
    void (async () => {
      const out: Record<string, string> = {};
      for (const q of local) if (q.payload.hasBlob) { const u = await localPhotoUrl(q.opId); if (u) out[q.opId] = u; }
      if (alive) setUrls(out);
    })();
    return () => { alive = false; };
  }, [local.map((q) => q.opId + q.status).join()]); // eslint-disable-line react-hooks/exhaustive-deps
  const validated = (rows ?? []).some((r) => r.category === 'valide');
  return (
    <Card>
      <h3>📋 Sur cette porte</h3>
      {validated && <p><Pill tone="green">✔ Validé par le bureau</Pill></p>}
      {!local.length && !(rows ?? []).filter((r) => r.category === 'brut').length && <Empty>Rien encore.</Empty>}
      {local.filter((q) => !(rows ?? []).some((r) => r.id === q.serverId)).reverse().map((q) => (
        <div key={q.opId} className="entry">
          <p><b>{QUEUE_ICON[q.status]} {QUEUE_LABEL[q.status]}</b></p>
          <p>{methodLabel(q.payload.method)} · {new Date(q.createdAt).toLocaleString('fr-FR')}</p>
          {Object.keys(q.payload.vals).length > 0 && <p className="vals">{fmtVals(q.payload.vals)}</p>}
          {urls[q.opId] && <img src={urls[q.opId]} alt="Dessin enregistré sur le téléphone" className="survey-thumb" />}
        </div>
      ))}
      {(rows ?? []).filter((r) => r.category === 'brut').map((r) => (
        <div key={r.id} className="entry">
          <p><b>✅ Envoyé au bureau</b> · version {r.version}</p>
          <p>{methodLabel(r.method)} · {r.author_label ?? ''} · {new Date(r.created_at).toLocaleString('fr-FR')}</p>
          {r.position && <p>Position : {POSITION_LABEL[r.position as Position]}</p>}
          {Object.keys(r.vals ?? {}).length > 0 && <p className="vals">{fmtVals(r.vals)}</p>}
          {r.photo_path && <SurveyImage path={r.photo_path} />}
        </div>
      ))}
      {!navigator.onLine && <p className="hint">Sans réseau, seuls les relevés de ce téléphone sont affichés.</p>}
      {canOffice ? null : <p className="hint">Les paramètres de fabrication sont gérés par le bureau.</p>}
      <ErrorBox error={err} />
    </Card>
  );
}
const methodLabel = (m: string) => ({ cotes: '🔢 Cotes', photo: '📷 Photo du dessin', dessin: '✏️ Dessin', bureau: '🗂️ Bureau' } as Record<string, string>)[m] ?? m;
const fmtVals = (v: Values) => Object.entries(v).map(([k, n]) => `${FIELD_LABEL[k] ?? k} ${String(n).replace('.', ',')}`).join(' · ');

function SurveyImage({ path }: { path: string }) {
  const [u, setU] = useState<string | null>(null);
  useEffect(() => { void supabase.storage.from('survey-media').createSignedUrl(path, 900).then(({ data }) => setU(data?.signedUrl ?? null)); }, [path]);
  return u ? <a href={u} target="_blank" rel="noreferrer"><img src={u} alt="Dessin du technicien" className="survey-thumb" /></a> : null;
}

function NumRow({ k, form, set, placeholder }: { k: string; form: Record<string, string>; set: (f: Record<string, string>) => void; placeholder?: string }) {
  return (
    <label className="num-row"><span>{FIELD_LABEL[k] ?? k}</span>
      <input inputMode="decimal" value={form[k] ?? ''} placeholder={placeholder} onChange={(e) => set({ ...form, [k]: e.target.value })} /></label>
  );
}

// ---------- 🗂️ Bureau (dirigeant / chargé d'affaires attribué) ----------
function OfficePanel({ ctx, accessId, onBack }: { ctx: Ctx; accessId: string; onBack: () => void }) {
  const { rows, err, reload } = useEntries(accessId);
  const merged = useMemo(() => mergeLatest(rows ?? []), [rows]);
  const prepared = useMemo(() => prepare(merged.brut, merged.client, merged.interne, merged.valide, merged.position, HCREATION_DEFAULTS), [merged]);
  const flags = useMemo(() => check(merged.brut, merged.client, merged.position, HCREATION_DEFAULTS), [merged]);
  const [client, setClient] = useState<Record<string, string>>({});
  const [internal, setInternal] = useState<Record<string, string>>({});
  const [valid, setValid] = useState<Record<string, string>>({});
  const [e2, setE2] = useState<string | null>(null);
  const acc = ctx.accesses.find((a) => a.id === accessId)!;
  const save = async (category: 'client' | 'interne' | 'valide', form: Record<string, string>, reset: (v: Record<string, string>) => void) => {
    const vals: Record<string, number> = {};
    for (const [k, t] of Object.entries(form)) {
      if (!t.trim()) continue;
      const n = parseTyped(t);
      if (n == null) { setE2(`${k} : nombre non reconnu`); return; }
      vals[k] = n;
    }
    if (!Object.keys(vals).length) { setE2('Aucune valeur saisie'); return; }
    try { await rpc('record_survey', { p_access: accessId, p_category: category, p_vals: vals, p_client_op: crypto.randomUUID() }); reset({}); setE2(null); toast('Enregistré (nouvelle version)'); await reload(); }
    catch (x) { setE2(humanError(x)); }
  };
  const exportCsv = async () => {
    try {
      const sameStructure = ctx.accesses.filter((a) => a.structure_id === acc.structure_id);
      const all = await must(supabase.from('survey_entries').select('access_id, category, version, vals, position').in('access_id', sameStructure.map((a) => a.id))) as (EntryLike & { access_id: string })[];
      const ref = ctx.structures.find((x) => x.id === acc.structure_id)!.label;
      const sheets = sameStructure
        .map((a) => ({ a, l: ctx.levels.find((l) => l.id === a.level_id)! }))
        .sort((x, y) => x.l.sort_order - y.l.sort_order || x.a.face.localeCompare(y.a.face))
        .map(({ a, l }) => {
          const m = mergeLatest(all.filter((e) => e.access_id === a.id));
          return profirstSheet(ref, l.label, prepare(m.brut, m.client, m.interne, m.valide, m.position));
        });
      const blob = new Blob(['﻿' + toCsvMany(sheets)], { type: 'text/csv;charset=utf-8' });
      const link = document.createElement('a');
      link.href = URL.createObjectURL(blob); link.download = `profirst-${ref}.csv`; link.click();
      const missing = sheets.reduce((n, sh) => n + sh.missing.length, 0);
      toast(missing ? `Fichier créé. ${missing} valeur(s) non validée(s) laissée(s) vide(s).` : 'Fichier créé.');
    } catch (x) { setE2(humanError(x)); }
  };
  if (!rows) return <Card><Loading /></Card>;
  return (
    <>
      <Card>
        <h3>🗂️ Préparation</h3>
        <p>Position : <b>{merged.position ? POSITION_LABEL[merged.position] : 'non renseignée'}</b> · corrections de H-Creation : saillie +25, à ras 0, retrait −10 (A et B seulement).</p>
        {flags.length > 0 && <ul className="flags">{flags.map((f, n) => (
          <li key={n}>{f.level === 'manquant' ? '○ Manquant' : f.level === 'vigilance' ? '⚠️ Vigilance' : '❓ À vérifier'} — {f.message}</li>
        ))}</ul>}
        <table className="prep">
          <thead><tr><th>Cote</th><th>Brute</th><th>Corr.</th><th>Proposée</th><th>Validée</th></tr></thead>
          <tbody>{prepared.filter((p) => !(INTERNAL_FIELDS as readonly string[]).includes(p.param) && (p.raw != null || p.computed != null || p.validated != null)).map((p) => (
            <tr key={p.param}><td>{FIELD_LABEL[p.param] ?? p.param}</td><td>{p.raw ?? '—'}</td><td>{p.correction != null ? (p.correction > 0 ? '+' : '') + p.correction : ''}</td>
              <td>{p.computed ?? '—'}</td><td>{p.validated != null ? `✔ ${p.validated}` : '—'}</td></tr>
          ))}</tbody>
        </table>
        <p className="hint">La valeur brute n’est jamais modifiée. Seules les valeurs validées partent dans le fichier Profirst.</p>
      </Card>
      <Card>
        <h3>Choix du client</h3>
        {CLIENT_FIELDS.map((k) => <NumRow key={k} k={k} form={client} set={setClient} placeholder={merged.client[k] != null ? String(merged.client[k]) : ''} />)}
        <Btn kind="secondary" onClick={() => save('client', client, setClient)}>Enregistrer les choix client</Btn>
      </Card>
      <Card>
        <h3>Validation</h3>
        <Btn kind="ghost" small onClick={() => {
          const f: Record<string, string> = {};
          for (const p of prepared) if (p.computed != null && p.validated == null) f[p.param] = String(p.computed).replace('.', ',');
          setValid(f);
        }}>Reprendre les valeurs proposées (à relire)</Btn>
        {prepared.filter((p) => p.computed != null || p.validated != null || valid[p.param]).filter((p) => !(INTERNAL_FIELDS as readonly string[]).includes(p.param)).map((p) => (
          <NumRow key={p.param} k={p.param} form={valid} set={setValid} placeholder={p.validated != null ? String(p.validated) : ''} />
        ))}
        <Btn kind="ok" onClick={() => save('valide', valid, setValid)}>✔ Valider ces valeurs</Btn>
      </Card>
      <Card>
        <h3>Paramètres internes</h3>
        <p className="hint">Jamais visibles des techniciens.</p>
        {INTERNAL_FIELDS.map((k) => <NumRow key={k} k={k} form={internal} set={setInternal} placeholder={merged.interne[k] != null ? String(merged.interne[k]) : ''} />)}
        <Btn kind="secondary" onClick={() => save('interne', internal, setInternal)}>Enregistrer</Btn>
      </Card>
      <Card>
        <h3>Fichier Profirst</h3>
        <p className="hint">Tableau dans l’ordre des 32 paramètres (REF puis ETAGE). Format d’import Profirst à confirmer avec H-Creation : c’est une aide à la saisie, pas un import direct.</p>
        <Btn kind="secondary" onClick={exportCsv}>⬇️ Télécharger le tableau de cet ascenseur</Btn>
      </Card>
      <ErrorBox error={err ?? e2} />
      <Btn kind="ghost" onClick={onBack}>← Retour</Btn>
    </>
  );
}

export function SurveyLink({ interventionId }: { interventionId: string }) {
  return <Btn kind="primary" onClick={() => go(`/releve/${interventionId}`)}>📐 Faire le relevé</Btn>;
}
