import { useState } from 'react';
import { signedUrls } from '../lib/data';
import { frDate, frDateTime } from '../lib/format';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, Empty, ErrorBox, Field, Loading, Pill, TopBar, toast, useLoad } from '../ui';
import { PhotoCapture } from './Sites';

/**
 * Demandes de matériel — V1 (étapes 1 et 2 de la feuille de route « Smart Sourcing ») :
 * le technicien exprime un besoin, le chef d'entreprise valide ou refuse.
 * Aucun prix, aucun fournisseur contacté, aucune dépense engagée par WESHA.
 */

export const MR_STATUS: Record<string, string> = {
  brouillon: 'Brouillon', soumise: 'À valider', validee: 'Validée', refusee: 'Refusée',
  commandee: 'Commandée', recue: 'Reçue', annulee: 'Annulée',
};
const MR_TONE: Record<string, string> = {
  soumise: 'yellow', validee: 'green', refusee: 'red', commandee: 'blue', recue: 'green', annulee: 'grey', brouillon: 'grey',
};
const UNITS = ['u', 'm', 'ml', 'm²', 'kg', 'barre', 'boîte', 'lot'];
const DELIVERY: Record<string, string> = {
  a_definir: 'À définir', retrait: 'Retrait au comptoir', livraison_chantier: 'Livraison sur le chantier', livraison_depot: 'Livraison au dépôt',
};

interface Item { designation: string; reference: string; quantity: string; unit: string; material: string; dimensions: string; finish: string }
interface MR {
  id: string; organization_id: string; site_id: string | null; intervention_id: string | null; requested_by: string;
  requested_label: string | null; title: string; need_kind: string; urgency: string; date_needed: string | null;
  delivery_mode: string | null; blocks_intervention: boolean; notes: string | null; status: string;
  decision_note: string | null; decided_at: string | null; created_at: string;
  sites?: { name: string } | null; interventions?: { title: string } | null;
}

const emptyItem = (): Item => ({ designation: '', reference: '', quantity: '1', unit: 'u', material: '', dimensions: '', finish: '' });

export function MaterialList() {
  const s = useSession();
  const [filter, setFilter] = useState<'todo' | 'all'>(s.isManager ? 'todo' : 'all');
  const list = useLoad(async () => must(supabase.from('material_requests')
    .select('*, sites(name), interventions(title)').eq('organization_id', s.current!.organization_id)
    .order('created_at', { ascending: false }).limit(200)) as Promise<MR[]>, [s.current?.organization_id], 30000);
  const rows = (list.data ?? []).filter((r) => filter === 'all' || ['soumise', 'validee', 'commandee'].includes(r.status));
  return (
    <div className="page">
      <TopBar title="Matériel" backTo="/" right={<button className="icon-btn" aria-label="Nouvelle demande" onClick={() => go('/materiel/nouveau')}>＋</button>} />
      <p className="small muted">
        {s.isManager ? 'Les besoins exprimés par vos équipes. Vous seul pouvez les valider.' : 'Vos demandes de matériel et leur suivi.'}
        {' '}Ces demandes restent internes à votre entreprise.
      </p>
      <div className="chips">
        <button className={`chip ${filter === 'todo' ? 'on' : ''}`} onClick={() => setFilter('todo')}>En cours</button>
        <button className={`chip ${filter === 'all' ? 'on' : ''}`} onClick={() => setFilter('all')}>Toutes</button>
      </div>
      <ErrorBox error={list.error} />
      {list.loading && !list.data && <Loading />}
      <Card>
        {rows.map((r) => (
          <div key={r.id} className="row-item" role="button" onClick={() => go(`/materiel/${r.id}`)}>
            <div className="row-main">
              <strong>{r.title}</strong>
              <span className="muted small">
                {r.sites?.name ?? 'Sans chantier'}{r.interventions ? ` · ${r.interventions.title}` : ''}
                {r.date_needed ? ` · pour le ${frDate(r.date_needed)}` : ''} · {r.requested_label}
              </span>
            </div>
            <div className="row-side">
              <Pill tone={MR_TONE[r.status]}>{MR_STATUS[r.status]}</Pill>
              {r.urgency !== 'normale' && <Pill tone="red">{r.urgency === 'critique' ? 'Critique' : 'Urgent'}</Pill>}
            </div>
          </div>
        ))}
        {list.data && rows.length === 0 && <Empty>Aucune demande {filter === 'todo' ? 'en cours' : ''}.</Empty>}
      </Card>
      <Btn onClick={() => go('/materiel/nouveau')}>Nouvelle demande de matériel</Btn>
    </div>
  );
}

export function MaterialNew({ interventionId, siteId }: { interventionId?: string; siteId?: string }) {
  const s = useSession();
  const ctx = useLoad(async () => (interventionId
    ? (await must(supabase.from('interventions').select('id, title, site_id, organization_id, sites(name)').eq('id', interventionId).single())) as unknown as
      { id: string; title: string; site_id: string; organization_id: string; sites: { name: string } | null }
    : null), [interventionId]);
  const [f, setF] = useState({ title: '', need_kind: 'stock', urgency: 'normale', date_needed: '', delivery_mode: 'a_definir', blocks: false, notes: '' });
  const [items, setItems] = useState<Item[]>([emptyItem()]);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const orgId = ctx.data?.organization_id ?? s.current?.organization_id ?? '';
  const setItem = (i: number, k: keyof Item, v: string) => setItems(items.map((x, j) => (j === i ? { ...x, [k]: v } : x)));

  return (
    <div className="page">
      <TopBar title="Demander du matériel" backTo={interventionId ? `/intervention/${interventionId}` : '/materiel'} />
      <Card className="banner-ok">
        <p className="small">
          Vous exprimez un <b>besoin</b> : rien n’est commandé ni payé. Votre chef d’entreprise valide ou refuse, puis vous êtes prévenu.
        </p>
        {ctx.data && <p className="small">Pour : <b>{ctx.data.title}</b> · {ctx.data.sites?.name}</p>}
      </Card>
      <Card>
        <Field label="Objet de la demande *"><input value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} placeholder="Ex. Chevilles et platines pour la pose" /></Field>
        <div className="chips">
          <button className={`chip ${f.need_kind === 'stock' ? 'on' : ''}`} onClick={() => setF({ ...f, need_kind: 'stock' })}>Produit du commerce</button>
          <button className={`chip ${f.need_kind === 'sur_mesure' ? 'on' : ''}`} onClick={() => setF({ ...f, need_kind: 'sur_mesure' })}>Pièce sur mesure</button>
        </div>
        <h3>Articles</h3>
        {items.map((it, i) => (
          <div key={i} className="subform">
            <Field label={`Article ${i + 1} — désignation *`}><input value={it.designation} onChange={(e) => setItem(i, 'designation', e.target.value)} placeholder="Ex. Cheville à frapper M8" /></Field>
            <div className="row2">
              <Field label="Quantité"><input inputMode="decimal" value={it.quantity} onChange={(e) => setItem(i, 'quantity', e.target.value)} /></Field>
              <Field label="Unité">
                <select value={it.unit} onChange={(e) => setItem(i, 'unit', e.target.value)}>{UNITS.map((u) => <option key={u}>{u}</option>)}</select>
              </Field>
            </div>
            <div className="row2">
              <Field label="Référence"><input value={it.reference} onChange={(e) => setItem(i, 'reference', e.target.value)} /></Field>
              <Field label="Dimensions"><input value={it.dimensions} onChange={(e) => setItem(i, 'dimensions', e.target.value)} placeholder="Ex. 200x200x10" /></Field>
            </div>
            {f.need_kind === 'sur_mesure' && (
              <div className="row2">
                <Field label="Matière"><input value={it.material} onChange={(e) => setItem(i, 'material', e.target.value)} placeholder="Ex. acier S235" /></Field>
                <Field label="Finition"><input value={it.finish} onChange={(e) => setItem(i, 'finish', e.target.value)} placeholder="Ex. galvanisé" /></Field>
              </div>
            )}
            {items.length > 1 && <Btn small kind="ghost" onClick={() => setItems(items.filter((_, j) => j !== i))}>Retirer cet article</Btn>}
          </div>
        ))}
        <Btn kind="secondary" small onClick={() => setItems([...items, emptyItem()])}>＋ Ajouter un article</Btn>
        <div className="row2">
          <Field label="Pour quand ?"><input type="date" value={f.date_needed} onChange={(e) => setF({ ...f, date_needed: e.target.value })} /></Field>
          <Field label="Réception souhaitée">
            <select value={f.delivery_mode} onChange={(e) => setF({ ...f, delivery_mode: e.target.value })}>
              {Object.entries(DELIVERY).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
            </select>
          </Field>
        </div>
        <Field label="Urgence">
          <div className="chips">
            {[['normale', 'Normale'], ['haute', 'Urgente'], ['critique', 'Critique']].map(([k, l]) => (
              <button key={k} className={`chip ${f.urgency === k ? 'on' : ''} ${k === 'critique' ? 'chip-red' : ''}`} onClick={() => setF({ ...f, urgency: k })}>{l}</button>
            ))}
          </div>
        </Field>
        {interventionId && (
          <label className="check"><input type="checkbox" checked={f.blocks} onChange={(e) => setF({ ...f, blocks: e.target.checked })} /> Sans ce matériel, l’intervention ne peut pas avancer</label>
        )}
        <Field label="Précisions" hint="Astuce : touchez le micro du clavier pour dicter. Vous pourrez ajouter une photo ou un croquis juste après.">
          <textarea rows={3} value={f.notes} onChange={(e) => setF({ ...f, notes: e.target.value })} />
        </Field>
        <ErrorBox error={error} />
        <Btn disabled={busy || !orgId} onClick={async () => {
          try {
            if (!f.title.trim()) throw new Error('Indiquez l’objet de la demande.');
            const clean = items.filter((x) => x.designation.trim());
            if (!clean.length) throw new Error('Ajoutez au moins un article avec sa désignation.');
            setBusy(true);
            const id = await rpc<string>('create_material_request', {
              p_org: orgId, p_title: f.title.trim(),
              p_items: clean.map((x) => ({ ...x, quantity: x.quantity.replace(',', '.') })),
              p_int: interventionId || null, p_site: interventionId ? null : siteId || null,
              p_need_kind: f.need_kind, p_urgency: f.urgency, p_date_needed: f.date_needed || null,
              p_delivery_mode: f.delivery_mode, p_blocks: f.blocks, p_notes: f.notes.trim() || null,
            });
            toast('Demande envoyée à votre chef d’entreprise');
            go(`/materiel/${id}`);
          } catch (x) {
            setError(humanError(x));
          } finally {
            setBusy(false);
          }
        }}>Envoyer la demande</Btn>
      </Card>
    </div>
  );
}

export function MaterialDetail({ id }: { id: string }) {
  const s = useSession();
  const r = useLoad(async () => must(supabase.from('material_requests').select('*, sites(name), interventions(title)').eq('id', id).single()) as Promise<MR>, [id]);
  const items = useLoad(async () => must(supabase.from('material_request_items').select('*').eq('request_id', id).order('position')) as Promise<
    { id: string; designation: string; reference: string | null; quantity: number; unit: string; material: string | null; dimensions: string | null; finish: string | null }[]>, [id]);
  const events = useLoad(async () => must(supabase.from('material_request_events').select('*').eq('request_id', id).order('at', { ascending: false })) as Promise<
    { id: number; kind: string; note: string | null; actor_label: string | null; at: string }[]>, [id]);
  const media = useLoad(async () => {
    const rows = (await must(supabase.from('media').select('id, storage_path, caption').eq('material_request_id', id))) as { id: string; storage_path: string; caption: string | null }[];
    const urls = await signedUrls(rows.map((m) => m.storage_path));
    return rows.map((m) => ({ ...m, url: urls[m.storage_path] }));
  }, [id]);
  const [note, setNote] = useState('');
  const [error, setError] = useState<string | null>(null);
  if (!r.data) return <div className="page"><TopBar title="Matériel" backTo="/materiel" />{r.error ? <ErrorBox error={r.error} /> : <Loading />}</div>;
  const x = r.data;
  const isChef = s.managerOrgIds.includes(x.organization_id);
  const mine = x.requested_by === s.userId;
  const reload = async () => { await Promise.all([r.reload(), events.reload(), media.reload()]); };
  const act = async (fn: string, args: Record<string, unknown>, msg: string) => {
    try { await rpc(fn, args); setNote(''); setError(null); toast(msg); await reload(); } catch (e) { setError(humanError(e)); }
  };
  return (
    <div className="page">
      <TopBar title="Demande de matériel" backTo="/materiel" />
      <Card>
        <h2>{x.title}</h2>
        <p>
          <Pill tone={MR_TONE[x.status]}>{MR_STATUS[x.status]}</Pill>{' '}
          <Pill>{x.need_kind === 'sur_mesure' ? 'Sur mesure' : 'Produit du commerce'}</Pill>{' '}
          {x.urgency !== 'normale' && <Pill tone="red">{x.urgency === 'critique' ? 'Critique' : 'Urgent'}</Pill>}
        </p>
        <p className="muted small">
          {x.requested_label} · {frDateTime(x.created_at)}
          {x.sites ? <> · <a className="link" href={`#/chantier/${x.site_id}`}>{x.sites.name}</a></> : ''}
          {x.interventions ? <> · <a className="link" href={`#/intervention/${x.intervention_id}`}>{x.interventions.title}</a></> : ''}
        </p>
        <div className="dates">
          <div><span>Pour le</span><b>{frDate(x.date_needed)}</b></div>
          <div><span>Réception</span><b>{DELIVERY[x.delivery_mode ?? 'a_definir']}</b></div>
        </div>
        {x.blocks_intervention && <p className="small warn">Déclaré bloquant pour l’intervention. À réception, vérifiez les autres conditions avant de reprendre.</p>}
        {x.notes && <p className="pre small">{x.notes}</p>}
        {x.decision_note && <p className="small"><b>Réponse :</b> {x.decision_note}</p>}
      </Card>
      <Card>
        <h3>Articles</h3>
        {(items.data ?? []).map((it) => (
          <div key={it.id} className="row-item">
            <div className="row-main">
              <strong>{it.designation}</strong>
              <span className="muted small">{[it.reference, it.dimensions, it.material, it.finish].filter(Boolean).join(' · ') || '—'}</span>
            </div>
            <div className="row-side"><b>{Number(it.quantity)} {it.unit}</b></div>
          </div>
        ))}
      </Card>
      <Card>
        <h3>Photos et croquis</h3>
        {x.site_id && (mine || isChef) && !['recue', 'annulee', 'refusee'].includes(x.status) && (
          <PhotoCapture siteId={x.site_id} orgId={x.organization_id} defaultCat="anomalie" materialRequestId={id} onDone={() => void media.reload()} />
        )}
        <div className="grid">
          {(media.data ?? []).map((m) => (
            <a key={m.id} className="thumb" href={m.url} target="_blank" rel="noreferrer">{m.url ? <img src={m.url} alt={m.caption ?? ''} /> : '…'}</a>
          ))}
        </div>
        {media.data?.length === 0 && <Empty>Aucune photo.</Empty>}
      </Card>
      <ErrorBox error={error} />
      {(isChef || mine) && !['recue', 'annulee', 'refusee'].includes(x.status) && (
        <Card>
          <h3>Actions</h3>
          <Field label="Commentaire" hint={isChef && x.status === 'soumise' ? 'Obligatoire en cas de refus.' : undefined}>
            <input value={note} onChange={(e) => setNote(e.target.value)} />
          </Field>
          <div className="btn-grid">
            {isChef && x.status === 'soumise' && (
              <>
                <Btn kind="ok" onClick={() => act('decide_material_request', { p_req: id, p_approve: true, p_note: note || null }, 'Demande validée')}>Valider</Btn>
                <Btn kind="danger" onClick={() => act('decide_material_request', { p_req: id, p_approve: false, p_note: note || null }, 'Demande refusée')}>Refuser (motif)</Btn>
              </>
            )}
            {isChef && x.status === 'validee' && (
              <Btn onClick={() => act('set_material_request_status', { p_req: id, p_status: 'commandee', p_note: note || null }, 'Marquée commandée')}>Marquer commandée</Btn>
            )}
            {['validee', 'commandee'].includes(x.status) && (
              <Btn kind="ok" onClick={() => act('set_material_request_status', { p_req: id, p_status: 'recue', p_note: note || null }, 'Réception enregistrée')}>Matériel reçu</Btn>
            )}
            <Btn kind="ghost" onClick={() => act('set_material_request_status', { p_req: id, p_status: 'annulee', p_note: note || null }, 'Demande annulée')}>Annuler la demande</Btn>
          </div>
          <p className="small muted">La commande se passe encore hors de WESHA : la recherche de fournisseurs et les demandes de prix arriveront dans les prochaines versions.</p>
        </Card>
      )}
      <Card>
        <h3>Historique</h3>
        {(events.data ?? []).map((e) => (
          <div key={e.id} className="event">
            <b>{MR_STATUS[e.kind] ?? e.kind}</b>{e.note ? <span> — {e.note}</span> : null}
            <span className="muted small"> · {e.actor_label} · {frDateTime(e.at)}</span>
          </div>
        ))}
      </Card>
    </div>
  );
}
