import { useEffect, useMemo, useRef, useState } from 'react';
import {
  check, CLIENT_FIELDS, COLUMN_SHORT, rowsToSend, TABLE_COLUMNS, type RowEdits, conflicts, DOOR_STATE_LABEL, doorState, HCREATION_DEFAULTS, FIELD_LABEL, INTERNAL_FIELDS, mergeLatest, nextField, parseSpokenNumber, parseTyped,
  POSITION_LABEL, prepare, profirstSheet, RAW_FIELDS, toCsvMany, type EntryLike, type Position, type Values,
} from '../lib/ebrasementCore';
import { loadSurveyContext as loadCtx, type SurveyCtx as Ctx } from '../lib/surveyData';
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

type Entry = EntryLike & { id: string; access_id: string; author: string | null; method: string; photo_path: string | null; author_label: string | null; created_at: string };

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
        <SurveyTable ctx={ctx} uid={uid} queue={queue} onDetail={(id) => { setAccessId(id); setMode('choix'); }} />
      )}
      {!access && (
        <details className="more">
          <summary>Ajouter un niveau ou un ascenseur, photo ou dessin d'une porte</summary>
          <AccessPicker ctx={ctx} canOffice={canOffice} queue={queue} onPick={(id) => { setAccessId(id); setMode('choix'); }} onChanged={reload} />
        </details>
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
            <Btn kind="secondary" onClick={() => setAccessId(null)}>📋 Retour au tableau</Btn>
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

function AccessPicker({ ctx, canOffice, queue, onPick, onChanged }: { ctx: Ctx; canOffice: boolean; queue: QueueItem[]; onPick: (id: string) => void; onChanged: () => Promise<void> }) {
  // État de chaque porte (vue verticale §9) : serveur si réseau, téléphone sinon
  const [cats, setCats] = useState<Record<string, string[]> | null>(null);
  useEffect(() => {
    if (!navigator.onLine || !ctx.accesses.length) return;
    void supabase.from('survey_entries').select('access_id, category').in('access_id', ctx.accesses.map((a) => a.id)).then(({ data }) => {
      const m: Record<string, string[]> = {};
      for (const r of (data ?? []) as { access_id: string; category: string }[]) (m[r.access_id] ??= []).push(r.category);
      setCats(m);
    });
  }, [ctx.accesses]);
  const stateOf = (id: string) => doorState(cats?.[id] ?? [], queue.some((q) => q.payload.access === id && q.status !== 'envoye'));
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
            {ctx.levels.filter((l) => l.structure_id === st.id).slice().reverse().map((l) => (
              ctx.accesses.filter((a) => a.level_id === l.id).sort((a, b) => a.face.localeCompare(b.face)).map((a) => (
                <button key={a.id} className="door" onClick={() => onPick(a.id)}>
                  <b>{l.label}</b><span>Face {a.face}</span>
                  <small>{a.access_type === 'a_renseigner' ? '❓ ' : ''}{TYPE_LABEL[a.access_type]}</small>
                  <small className={`door-state ${stateOf(a.id)}`}>{DOOR_STATE_LABEL[stateOf(a.id)]}</small>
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

// ---------- 📋 Tableau : une ligne par porte, comme la fiche papier ----------
function SurveyTable({ ctx, uid, queue, onDetail }: { ctx: Ctx; uid: string; queue: QueueItem[]; onDetail: (id: string) => void }) {
  const draftKey = `draft:${ctx.intervention.id}`;
  const [server, setServer] = useState<Record<string, Values>>({});
  const [positions, setPositions] = useState<Record<string, Position | null>>({});
  const [edits, setEdits] = useState<RowEdits>({});
  const [pos, setPos] = useState<Record<string, Position | ''>>({});
  const [msg, setMsg] = useState<string | null>(null);
  // Valeurs déjà envoyées (serveur) + brouillon gardé sur le téléphone (§137)
  useEffect(() => {
    void vault.load<{ edits: RowEdits; pos: Record<string, Position | ''> }>(draftKey, uid).then((d) => { if (d) { setEdits(d.data.edits); setPos(d.data.pos); } }).catch(() => {});
    if (!navigator.onLine || !ctx.accesses.length) return;
    void supabase.from('survey_entries').select('access_id, category, version, vals, position').eq('category', 'brut')
      .in('access_id', ctx.accesses.map((a) => a.id)).then(({ data }) => {
        const by: Record<string, EntryLike[]> = {};
        for (const r of (data ?? []) as (EntryLike & { access_id: string })[]) (by[r.access_id] ??= []).push(r);
        const v: Record<string, Values> = {}, p: Record<string, Position | null> = {};
        for (const [a, list] of Object.entries(by)) { const m = mergeLatest(list); v[a] = m.brut; p[a] = m.position; }
        setServer(v); setPositions(p);
      });
  }, [ctx, uid, draftKey]);
  const saveDraft = (e: RowEdits, p: Record<string, Position | ''>) => { void vault.save(draftKey, uid, { edits: e, pos: p }, 7).catch(() => {}); };
  const setCell = (a: string, k: string, v: string) => {
    if (!/^-?\d*[.,]?\d*$/.test(v)) return;           // chiffres, virgule, signe moins
    const e = { ...edits, [a]: { ...(edits[a] ?? {}), [k]: v } };
    setEdits(e); saveDraft(e, pos);
  };
  // Valeurs encore sur le téléphone (pas encore envoyées) : affichées comme telles
  const local: Record<string, Values> = {};
  for (const q of queue) if (q.status !== 'envoye' && q.payload.method === 'cotes') Object.assign(local[q.payload.access] ??= {}, q.payload.vals);

  const rows = [...ctx.accesses].map((a) => ({ a, l: ctx.levels.find((l) => l.id === a.level_id)!, st: ctx.structures.find((x) => x.id === a.structure_id)! }))
    .sort((x, y) => x.st.label.localeCompare(y.st.label) || x.l.sort_order - y.l.sort_order || x.a.face.localeCompare(y.a.face));
  const multi = ctx.structures.length > 1;

  const send = async () => {
    const todo = rowsToSend({ ...server }, edits);
    const bad = todo.filter((t) => t.invalid.length);
    if (bad.length) { setMsg(`Case illisible : ${bad.map((b) => b.invalid.map((k) => COLUMN_SHORT[k]).join(', ')).join(' ; ')}. Corrigez-la, rien n'a été envoyé.`); return; }
    const withPos = new Set(Object.keys(pos).filter((a) => pos[a] && pos[a] !== positions[a]));
    for (const a of withPos) if (!todo.some((t) => t.access === a)) todo.push({ access: a, vals: {}, invalid: [] });
    if (!todo.length) { setMsg('Rien de nouveau à enregistrer.'); return; }
    for (const t of todo) {
      await enqueueSurvey(uid, { access: t.access, org: ctx.intervention.organization_id, site: ctx.intervention.site_id, intervention: ctx.intervention.id,
        category: 'brut', method: 'cotes', vals: t.vals, position: (pos[t.access] || null) as Position | null, note: null });
    }
    setEdits({}); setPos({}); saveDraft({}, {});
    setMsg(null);
    toast(`${todo.length} ligne${todo.length > 1 ? 's' : ''} enregistrée${todo.length > 1 ? 's' : ''} sur le téléphone`);
  };
  const dirty = Object.values(edits).some((c) => Object.values(c).some((v) => v.trim())) || Object.values(pos).some(Boolean);

  return (
    <Card className="sheet-card">
      <h3>📋 Fiche de relevé <small>(mm)</small></h3>
      <p className="hint">Une ligne par porte : touchez une case, tapez la cote. En gris : déjà envoyé.</p>
      <div className="sheet-wrap">
        <table className="sheet">
          <thead><tr>
            <th className="sticky">Niveau</th>
            {TABLE_COLUMNS.map((k) => <th key={k}>{COLUMN_SHORT[k]}</th>)}
            <th>Position</th><th>Plus</th>
          </tr></thead>
          <tbody>{rows.map(({ a, l, st }) => (
            <tr key={a.id}>
              <th className="sticky" scope="row">{multi ? `${st.label} ` : ''}{l.label}{a.face === 'B' ? ' B' : ''}</th>
              {TABLE_COLUMNS.map((k) => {
                const sent = server[a.id]?.[k], onPhone = local[a.id]?.[k];
                const ph = onPhone != null ? `📱${String(onPhone).replace('.', ',')}` : sent != null ? String(sent).replace('.', ',') : '';
                return (
                  <td key={k}><input inputMode="decimal" enterKeyHint="next" aria-label={`${l.label} ${COLUMN_SHORT[k]}`} value={edits[a.id]?.[k] ?? ''} placeholder={ph}
                    onChange={(e) => setCell(a.id, k, e.target.value)} /></td>
                );
              })}
              <td>
                <select aria-label={`${l.label} position`} value={pos[a.id] ?? ''} onChange={(e) => { const p = { ...pos, [a.id]: e.target.value as Position | '' }; setPos(p); saveDraft(edits, p); }}>
                  <option value="">{positions[a.id] ? POSITION_LABEL[positions[a.id]!] : '—'}</option>
                  <option value="saillie">Saillie</option><option value="ras">À ras</option><option value="retrait">Retrait</option>
                </select>
              </td>
              <td><button className="row-more" onClick={() => onDetail(a.id)} aria-label={`Photo, dessin ou détail ${l.label}`}>📷 ✏️</button></td>
            </tr>
          ))}</tbody>
        </table>
      </div>
      {msg && <p className="warn">{msg}</p>}
      <Btn kind="ok" disabled={!dirty} onClick={send}>💾 Enregistrer la fiche</Btn>
      {dirty && <p className="hint">Brouillon gardé sur le téléphone même si l'application se ferme.</p>}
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
      <p className="hint">Vue de dessus</p>
      <PlanSchema vals={vals} current={cur} onPick={(k) => { setCur(k); setTyped(vals[k] != null ? String(vals[k]).replace('.', ',') : ''); }} />
      <p className="hint">Vue de face</p>
      <FaceSchema vals={vals} current={cur} onPick={(k) => { setCur(k); setTyped(vals[k] != null ? String(vals[k]).replace('.', ',') : ''); }} />
      <p className="hint">Touchez une zone du schéma, ou une case ci-dessous.</p>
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
/**
 * Schéma vu de dessus, d'après la fiche de relevé de H-Creation (29/11) :
 * montant A à gauche avec son retour C, montant B à droite avec son retour Y,
 * PL entre les deux, zone de fixation de 30 mm (15 + 15) sur chaque montant.
 */
function PlanSchema({ vals, current, onPick }: { vals: Values; current: string | null; onPick: (k: string) => void }) {
  const v = (k: string) => (vals[k] != null ? String(vals[k]).replace('.', ',') : '—');
  const zone = (k: string, x: number, y: number, w: number, h: number, label: string) => {
    const on = current === k || current === k.replace('_HAUT', '_BAS');
    return (
      <g role="button" tabIndex={0} aria-label={`${label} : ${v(k)}`} onClick={() => onPick(k)} onKeyDown={(e) => e.key === 'Enter' && onPick(k)} style={{ cursor: 'pointer' }}>
        <rect x={x} y={y} width={w} height={h} rx={8} fill={on ? '#FFC400' : '#fff'} stroke="#171717" strokeWidth={on ? 3 : 1.5} strokeDasharray={vals[k] == null ? '5 4' : undefined} />
        <text x={x + w / 2} y={y + h / 2 - 2} textAnchor="middle" fontSize="18" fontWeight="700" fill="#171717">{label}</text>
        <text x={x + w / 2} y={y + h / 2 + 16} textAnchor="middle" fontSize="13" fill="#171717">{k.endsWith('_HAUT') ? `${v(k)} / ${v(k.replace('_HAUT', '_BAS'))}` : v(k)}</text>
      </g>
    );
  };
  return (
    <svg viewBox="0 0 360 200" className="plan-schema" role="group" aria-label="Schéma de l'ébrasement vu de dessus">
      {/* montant A (gauche) et son retour C */}
      <path d="M 40 150 L 110 150 L 110 70 L 80 70" fill="none" stroke="#171717" strokeWidth="4" />
      <path d="M 40 120 L 40 150" fill="none" stroke="#171717" strokeWidth="4" />
      {/* montant B (droite) et son retour Y */}
      <path d="M 320 150 L 250 150 L 250 70 L 280 70" fill="none" stroke="#171717" strokeWidth="4" />
      <path d="M 320 120 L 320 150" fill="none" stroke="#171717" strokeWidth="4" />
      <line x1="110" y1="30" x2="250" y2="30" stroke="#171717" strokeWidth="1.5" markerStart="url(#fl)" markerEnd="url(#fl)" />
      <defs><marker id="fl" viewBox="0 0 10 10" refX="5" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M 0 0 L 10 5 L 0 10 z" fill="#171717" /></marker></defs>
      <text x="44" y="185" fontSize="13" fill="#555">C (client)</text>
      <text x="262" y="185" fontSize="13" fill="#555">Y (client)</text>
      {zone('A_HAUT', 44, 78, 62, 58, 'A')}
      {zone('B_HAUT', 254, 78, 62, 58, 'B')}
      {zone('PL_LARG', 140, 8, 80, 44, 'PL')}
    </svg>
  );
}

/** Vue de face, d'après la seconde fiche de H-Creation : PL = hauteur libre sous le linteau, depuis le sol fini ; G au-dessus (choix du client). */
function FaceSchema({ vals, current, onPick }: { vals: Values; current: string | null; onPick: (k: string) => void }) {
  const on = current === 'PL_HAUT';
  const v = vals.PL_HAUT != null ? String(vals.PL_HAUT).replace('.', ',') : '—';
  return (
    <svg viewBox="0 0 360 170" className="plan-schema" role="group" aria-label="Schéma vu de face : passage libre en hauteur">
      <rect x="40" y="148" width="280" height="12" fill="#d6d3cd" />
      <text x="44" y="143" fontSize="12" fill="#555">Sol fini</text>
      <path d="M 120 40 L 240 40 L 240 62 L 120 62 Z" fill="none" stroke="#171717" strokeWidth="3" />
      <text x="250" y="56" fontSize="13" fill="#555">G (client)</text>
      <g role="button" tabIndex={0} aria-label={`Passage libre hauteur : ${v}`} onClick={() => onPick('PL_HAUT')} onKeyDown={(e) => e.key === 'Enter' && onPick('PL_HAUT')} style={{ cursor: 'pointer' }}>
        <rect x="130" y="68" width="100" height="60" rx={8} fill={on ? '#FFC400' : '#fff'} stroke="#171717" strokeWidth={on ? 3 : 1.5} strokeDasharray={vals.PL_HAUT == null ? '5 4' : undefined} />
        <text x="180" y="94" textAnchor="middle" fontSize="16" fontWeight="700" fill="#171717">PL hauteur</text>
        <text x="180" y="114" textAnchor="middle" fontSize="14" fill="#171717">{v}</text>
      </g>
    </svg>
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
      setRows(await must(supabase.from('survey_entries').select('id, access_id, category, version, vals, position, method, photo_path, author, author_label, created_at')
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
  const clashes = useMemo(() => conflicts((rows ?? []).map((r) => ({ ...r, author: r.author_label ?? r.author }))), [rows]);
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
        {clashes.length > 0 && <ul className="flags">{clashes.map((c) => (
          <li key={c.param}>⚖️ Deux mesures différentes pour {FIELD_LABEL[c.param] ?? c.param} : {c.values.map((v) => `${String(v.value).replace('.', ',')} (${v.author})`).join(' / ')}. Les deux sont gardées : à trancher en validant.</li>
        ))}</ul>}
        {flags.length > 0 && <ul className="flags">{flags.map((f, n) => (
          <li key={n}>{f.level === 'manquant' ? '○ Manquant' : f.level === 'vigilance' ? '⚠️ Vigilance' : '❓ À vérifier'} — {f.message}</li>
        ))}</ul>}
        <table className="prep">
          <thead><tr><th>Cote</th><th>Brute</th><th>Corr.</th><th>Proposée</th><th>Validée</th></tr></thead>
          <tbody>{prepared.filter((p) => !(INTERNAL_FIELDS as readonly string[]).includes(p.param) && (p.raw != null || p.computed != null || p.validated != null)).map((p) => (
            <tr key={p.param}><td>{FIELD_LABEL[p.param] ?? p.param}</td><td>{p.raw ?? '—'}{clashes.some((c) => c.param === p.param) ? ' ⚖️ en conflit' : ''}</td><td>{p.correction != null ? (p.correction > 0 ? '+' : '') + p.correction : ''}</td>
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
