import { useState } from 'react';
import { frDateTime } from '../lib/format';
import { humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, Empty, ErrorBox, Field, Loading, Pill, toast, useLoad } from '../ui';

/**
 * Plans et documents versionnés (PLAN CONTROL minimal).
 * « Dernière version publiée » ≠ « bon pour exécution » : le terrain travaille
 * uniquement d'après la version marquée bon pour exécution.
 */

const KINDS: Record<string, string> = {
  plan: 'Plan', cctp: 'CCTP', fiche_technique: 'Fiche technique', note_calcul: 'Note de calcul',
  pv: 'PV', securite: 'Sécurité', autre: 'Autre',
};

interface Doc {
  id: string; site_id: string; organization_id: string; title: string; kind: string; zone: string | null;
  equipment: string | null; shared: boolean; created_at: string; organizations?: { legal_name: string } | null;
}
interface Version {
  id: string; document_id: string; version_no: number; index_label: string | null; storage_path: string; file_name: string;
  note: string | null; status: 'publiee' | 'bon_pour_execution' | 'remplacee'; uploaded_label: string | null; uploaded_at: string;
  bpe_label: string | null; bpe_at: string | null;
}

const label = (v: Version) => (v.index_label ? `indice ${v.index_label}` : `version ${v.version_no}`);

async function openFile(path: string) {
  const { data, error } = await supabase.storage.from('site-docs').createSignedUrl(path, 600);
  if (error || !data) throw error ?? new Error('Lien indisponible');
  window.open(data.signedUrl, '_blank', 'noopener');
}

async function uploadVersion(doc: { id: string; site_id: string }, file: File, index: string, note: string) {
  const ext = (file.name.split('.').pop() || 'bin').toLowerCase().replace(/[^a-z0-9]/g, '');
  const path = `${doc.site_id}/${doc.id}/${crypto.randomUUID()}.${ext}`;
  const up = await supabase.storage.from('site-docs').upload(path, file, { contentType: file.type || 'application/octet-stream' });
  if (up.error) throw up.error;
  return rpc<string>('add_document_version', {
    p_doc: doc.id, p_path: path, p_file_name: file.name, p_index: index || null, p_note: note || null,
    p_mime: file.type || null, p_size: file.size,
  });
}

export function SiteDocuments({ siteId, myOrgId, canManage }: { siteId: string; myOrgId: string; canManage: boolean }) {
  const data = useLoad(async () => {
    const docs = (await must(supabase.from('site_documents').select('*, organizations(legal_name)').eq('site_id', siteId)
      .is('archived_at', null).order('created_at', { ascending: false }))) as Doc[];
    const versions = docs.length
      ? ((await must(supabase.from('document_versions').select('*').in('document_id', docs.map((d) => d.id))
          .order('version_no', { ascending: false }))) as Version[])
      : [];
    return { docs, versions };
  }, [siteId], 60000);
  const [adding, setAdding] = useState(false);
  const [error, setError] = useState<string | null>(null);

  return (
    <>
      <Card className="banner-ok">
        <p className="small">
          Travaillez uniquement d’après la version marquée <b>✅ Bon pour exécution</b>. Une nouvelle version ne remplace jamais
          l’ancienne en silence : elle doit être validée à son tour.
        </p>
      </Card>
      <ErrorBox error={data.error ?? error} />
      {data.loading && !data.data && <Loading />}
      {(data.data?.docs ?? []).map((d) => (
        <DocCard key={d.id} doc={d} versions={(data.data?.versions ?? []).filter((v) => v.document_id === d.id)}
          mine={canManage && d.organization_id === myOrgId} onChange={() => void data.reload()} onError={setError} />
      ))}
      {data.data && data.data.docs.length === 0 && <Empty>Aucun plan ni document sur ce chantier.</Empty>}
      {canManage && (adding
        ? <NewDocument siteId={siteId} orgId={myOrgId} onDone={() => { setAdding(false); void data.reload(); }} onCancel={() => setAdding(false)} />
        : <Btn onClick={() => setAdding(true)}>＋ Ajouter un plan ou un document</Btn>)}
    </>
  );
}

function DocCard({ doc, versions, mine, onChange, onError }: {
  doc: Doc; versions: Version[]; mine: boolean; onChange: () => void; onError: (e: string | null) => void;
}) {
  const [open, setOpen] = useState(false);
  const [file, setFile] = useState<File | null>(null);
  const [index, setIndex] = useState('');
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const last = versions[0];
  const bpe = versions.find((v) => v.status === 'bon_pour_execution');
  const pendingNew = last && last.status === 'publiee';
  return (
    <Card>
      <div className="row-item">
        <div className="row-main">
          <strong>{doc.title}</strong>
          <span className="muted small">
            {KINDS[doc.kind] ?? doc.kind}{doc.zone ? ` · ${doc.zone}` : ''}{doc.equipment ? ` · ${doc.equipment}` : ''}
            {' · '}{doc.organizations?.legal_name}{doc.shared ? '' : ' · interne'}
          </span>
        </div>
      </div>
      {bpe ? (
        <div className="doc-bpe">
          <Pill tone="green">✅ Bon pour exécution</Pill> <b>{label(bpe)}</b>
          <span className="muted small"> · validé par {bpe.bpe_label} le {frDateTime(bpe.bpe_at)}</span>
          <div><Btn small onClick={() => openFile(bpe.storage_path).catch((e) => onError(humanError(e)))}>Ouvrir la version à utiliser</Btn></div>
        </div>
      ) : (
        <p className="small warn">⚠️ Aucune version bon pour exécution : ne pas fabriquer ni poser d’après ce document.</p>
      )}
      {pendingNew && bpe && (
        <p className="small warn">Une version plus récente ({label(last)}) est publiée mais pas encore validée.</p>
      )}
      {mine && pendingNew && (
        <Btn kind="ok" small disabled={busy} onClick={async () => {
          setBusy(true);
          try { await rpc('mark_document_bpe', { p_version: last.id }); toast('Version validée, équipes prévenues'); onChange(); } catch (e) { onError(humanError(e)); }
          setBusy(false);
        }}>Valider {label(last)} bon pour exécution</Btn>
      )}
      <button className="link small" onClick={() => setOpen(!open)}>{open ? 'Masquer' : 'Voir'} l’historique ({versions.length})</button>
      {open && versions.map((v) => (
        <div key={v.id} className="event">
          <b>{label(v)}</b>{' '}
          <Pill tone={v.status === 'bon_pour_execution' ? 'green' : v.status === 'publiee' ? 'yellow' : 'grey'}>
            {v.status === 'bon_pour_execution' ? 'Bon pour exécution' : v.status === 'publiee' ? 'Publiée, non validée' : 'Remplacée'}
          </Pill>
          <span className="muted small"> · {v.file_name} · {v.uploaded_label} · {frDateTime(v.uploaded_at)}</span>
          {v.note && <div className="small">{v.note}</div>}
          <button className="link small" onClick={() => openFile(v.storage_path).catch((e) => onError(humanError(e)))}>Ouvrir</button>
        </div>
      ))}
      {mine && open && (
        <div className="subform">
          <h4>Déposer une nouvelle version</h4>
          <Field label="Fichier (PDF, image, DWG, DXF — 25 Mo max.)"><input type="file" onChange={(e) => setFile(e.target.files?.[0] ?? null)} /></Field>
          <div className="row2">
            <Field label="Indice"><input value={index} onChange={(e) => setIndex(e.target.value)} placeholder="Ex. C" /></Field>
            <Field label="Ce qui change"><input value={note} onChange={(e) => setNote(e.target.value)} /></Field>
          </div>
          <Btn disabled={!file || busy} onClick={async () => {
            if (!file) return;
            setBusy(true);
            try { await uploadVersion(doc, file, index, note); toast('Nouvelle version publiée (à valider)'); setFile(null); setIndex(''); setNote(''); onChange(); } catch (e) { onError(humanError(e)); }
            setBusy(false);
          }}>Publier la nouvelle version</Btn>
        </div>
      )}
    </Card>
  );
}

function NewDocument({ siteId, orgId, onDone, onCancel }: { siteId: string; orgId: string; onDone: () => void; onCancel: () => void }) {
  const [f, setF] = useState({ title: '', kind: 'plan', zone: '', equipment: '', index: '', note: '', shared: true });
  const [file, setFile] = useState<File | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  return (
    <Card>
      <h3>Nouveau plan ou document</h3>
      <Field label="Titre *"><input value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} placeholder="Ex. Habillage porte palière N3" /></Field>
      <Field label="Type">
        <select value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value })}>
          {Object.entries(KINDS).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </select>
      </Field>
      <div className="row2">
        <Field label="Zone / niveau"><input value={f.zone} onChange={(e) => setF({ ...f, zone: e.target.value })} /></Field>
        <Field label="Équipement"><input value={f.equipment} onChange={(e) => setF({ ...f, equipment: e.target.value })} placeholder="Ex. Ascenseur A" /></Field>
      </div>
      <Field label="Fichier *"><input type="file" onChange={(e) => setFile(e.target.files?.[0] ?? null)} /></Field>
      <div className="row2">
        <Field label="Indice"><input value={f.index} onChange={(e) => setF({ ...f, index: e.target.value })} placeholder="Ex. A" /></Field>
        <Field label="Commentaire"><input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} /></Field>
      </div>
      <label className="check">
        <input type="checkbox" checked={f.shared} onChange={(e) => setF({ ...f, shared: e.target.checked })} />
        Partager avec les entreprises et le client du chantier (jamais les fournisseurs)
      </label>
      <ErrorBox error={error} />
      <div className="btn-row">
        <Btn kind="ghost" onClick={onCancel}>Annuler</Btn>
        <Btn disabled={busy} onClick={async () => {
          try {
            if (!f.title.trim()) throw new Error('Indiquez un titre.');
            if (!file) throw new Error('Choisissez le fichier.');
            setBusy(true);
            const id = await rpc<string>('create_site_document', {
              p_site: siteId, p_org: orgId, p_title: f.title.trim(), p_kind: f.kind,
              p_zone: f.zone || null, p_equipment: f.equipment || null, p_shared: f.shared,
            });
            await uploadVersion({ id, site_id: siteId }, file, f.index, f.note);
            toast('Document publié. Validez-le « bon pour exécution » quand il est prêt.');
            onDone();
          } catch (e) {
            setError(humanError(e));
          } finally {
            setBusy(false);
          }
        }}>Publier</Btn>
      </div>
    </Card>
  );
}
