import { useState } from 'react';
import { type Intervention, INT_SELECT, loadMembers, loadParticipants, type Member } from '../lib/data';
import {
  frDate, frDateTime, frTime, GO_LABEL, GO_TONE, isoDay, KIND_LABEL, STATUS_LABEL, STATUS_TONE,
} from '../lib/format';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, Empty, ErrorBox, Field, Loading, Pill, TopBar, toast, useLoad } from '../ui';
import { PhotoCapture, PhotoGrid } from './Sites';
import { SurveyLink } from './Survey';

const EVENT_LABEL: Record<string, string> = {
  created: 'Création', updated: 'Modification', status: 'Statut', progress: 'Avancement', assigned: 'Affectation',
  unassigned: 'Retrait', go_requested: 'GO demandé', go_granted: 'GO accordé', go_refused: 'GO refusé', photo: 'Photo',
};

export function InterventionDetail({ id }: { id: string }) {
  const s = useSession();
  const it = useLoad(async () => must(supabase.from('interventions').select(INT_SELECT).eq('id', id).single()) as Promise<Intervention>, [id]);
  const events = useLoad(async () => must(supabase.from('intervention_events').select('*').eq('intervention_id', id).order('at', { ascending: false })) as Promise<{
    id: number; kind: string; note: string | null; actor_label: string | null; at: string; payload: Record<string, unknown>;
  }[]>, [id]);
  const assigns = useLoad(async () => must(supabase.from('assignments').select('membership_id').eq('intervention_id', id)) as Promise<{ membership_id: string }[]>, [id]);
  const media = useLoad(async () => must(supabase.from('media').select('*').eq('intervention_id', id).order('created_at', { ascending: false })) as Promise<{
    id: string; storage_path: string; category: string; caption: string | null; author_label: string | null; created_at: string; intervention_id: string | null;
  }[]>, [id]);
  const i = it.data;
  const isExecManager = !!i && s.managerOrgIds.includes(i.organization_id);
  const members = useLoad(async () => (i && isExecManager ? loadMembers(i.organization_id) : ([] as Member[])), [i?.organization_id, isExecManager]);
  const [note, setNote] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [edit, setEdit] = useState(false);
  const [finishing, setFinishing] = useState(false);

  if (!i) return <div className="page"><TopBar title="Intervention" backTo="/" />{it.error ? <ErrorBox error={it.error} /> : <Loading />}</div>;

  const myMembership = s.memberships.find((m) => m.organization_id === i.organization_id);
  const isAssigned = !!myMembership && (assigns.data ?? []).some((a) => a.membership_id === myMembership.id);
  const canDecide = s.managerOrgIds.includes(i.go_decider_org_id);
  const canAct = isExecManager || isAssigned;
  const reloadAll = async () => { await Promise.all([it.reload(), events.reload(), assigns.reload(), media.reload()]); };
  const run = async (fn: string, args: Record<string, unknown>, msg: string) => {
    try {
      await rpc(fn, args);
      setNote('');
      setError(null);
      toast(msg);
      await reloadAll();
    } catch (x) {
      setError(humanError(x));
    }
  };
  const goBlocks = i.go_required && i.go_status !== 'granted';

  return (
    <div className="page">
      <TopBar title={KIND_LABEL[i.kind] ?? 'Intervention'} backTo={`/chantier/${i.site_id}`} />
      <Card>
        <h2>{i.title}</h2>
        <p>
          <Pill tone={STATUS_TONE[i.status]}>{STATUS_LABEL[i.status]}</Pill>{' '}
          {i.go_required ? <Pill tone={GO_TONE[i.go_status]}>{GO_LABEL[i.go_status]}</Pill> : <Pill>Sans GO</Pill>}
          {!i.shared && <> <Pill>Interne</Pill></>}
        </p>
        <p className="muted small">
          <a className="link" href={`#/chantier/${i.site_id}`}>{i.sites?.name}</a>
          {i.exec ? ` · ${i.exec.legal_name}` : ''}{i.zone ? ` · ${i.zone}` : ''}{i.equipment ? ` · ${i.equipment}` : ''}
        </p>
        <div className="dates">
          <div><span>Demandée</span><b>{frDate(i.date_requested)}</b></div>
          <div><span>Prévisionnelle</span><b>{frDate(i.date_planned)}{i.start_time ? ` ${frTime(i.start_time)}` : ''}</b></div>
          <div><span>Confirmée</span><b>{frDate(i.date_confirmed)}</b></div>
          <div><span>Réelle</span><b>{frDate(i.date_actual)}</b></div>
        </div>
        <div className="progress"><div style={{ width: `${i.progress}%` }} /><span>{i.progress} %</span></div>
        {i.notes && <p className="pre small">{i.notes}</p>}
        {goBlocks && <p className="small warn">Une date prévisionnelle ne vaut pas autorisation : le démarrage exige le GO de {i.decider?.legal_name ?? 'l’entreprise désignée'}.</p>}
      </Card>

      <ErrorBox error={error} />

      {(canAct || canDecide) && (
        <Card>
          <h3>Actions</h3>
          <Field label="Note (facultatif)">
            <input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Commentaire joint à l’action" />
          </Field>
          <div className="btn-grid">
            {canAct && i.go_required && ['none', 'refused'].includes(i.go_status) && (
              <Btn onClick={() => run('request_go', { p_int: id, p_note: note || null }, 'GO demandé')}>Demander le GO</Btn>
            )}
            {canDecide && i.go_status === 'requested' && (
              <>
                <Btn kind="ok" onClick={() => run('decide_go', { p_int: id, p_grant: true, p_note: note || null }, 'GO accordé')}>Accorder le GO</Btn>
                <Btn kind="danger" onClick={() => run('decide_go', { p_int: id, p_grant: false, p_note: note || null }, 'GO refusé')}>Refuser (motif)</Btn>
              </>
            )}
            {canAct && ['autorise', 'planifie', 'a_preparer', 'en_attente'].includes(i.status) && !(goBlocks) && (
              <Btn kind="ok" onClick={() => run('set_intervention_status', { p_int: id, p_status: 'en_cours', p_note: note || null }, 'Intervention démarrée')}>Démarrer</Btn>
            )}
            {canAct && i.status === 'en_cours' && (
              <Btn kind="ok" onClick={() => setFinishing(true)}>J’ai terminé</Btn>
            )}
            {isExecManager && i.status === 'bloque' && (
              <Btn onClick={() => run('set_intervention_status', { p_int: id, p_status: i.go_required && i.go_status !== 'granted' ? 'planifie' : 'en_cours', p_note: note || 'Blocage levé' }, 'Blocage levé')}>Lever le blocage</Btn>
            )}
            {isExecManager && ['a_verifier', 'en_cours'].includes(i.status) && (
              <Btn kind="ok" onClick={() => run('set_intervention_status', { p_int: id, p_status: 'termine', p_note: note || null }, 'Validée terminée')}>Valider terminé</Btn>
            )}
            {isExecManager && i.status === 'termine' && (
              <Btn onClick={() => run('set_intervention_status', { p_int: id, p_status: 'receptionne', p_note: note || null }, 'Réceptionnée')}>Réceptionner</Btn>
            )}
            <Btn kind="ghost" onClick={() => go(`/chantier/${i.site_id}?t=documents`)}>📐 Plans du chantier</Btn>
            {canAct && i.kind === 'releve' && <SurveyLink interventionId={id} />}
            {canAct && <Btn kind="secondary" onClick={() => go(`/materiel/nouveau?int=${id}`)}>Demander du matériel</Btn>}
            {canAct && <Btn kind="danger" onClick={() => go(`/signaler?site=${i.site_id}&int=${id}`)}>Signaler un blocage</Btn>}
          </div>
          {canAct && !['termine', 'receptionne'].includes(i.status) && (
            <div className="progress-edit">
              <span>Avancement</span>
              {[0, 25, 50, 75, 100].map((p) => (
                <button key={p} className={`chip ${i.progress === p ? 'on' : ''}`} onClick={() => run('set_intervention_progress', { p_int: id, p_progress: p, p_note: note || null }, `Avancement ${p} %`)}>{p} %</button>
              ))}
            </div>
          )}
        </Card>
      )}

      {finishing && myMembership && (
        <Card className="banner-ok">
          <h3>Fin des travaux : le reportage photo</h3>
          <p className="small">
            Prenez une ou plusieurs photos <b>Après</b>. Dès que vous validez, votre responsable et le <b>client du chantier</b> sont prévenus
            automatiquement, avec les photos.
          </p>
          <PhotoCapture siteId={i.site_id} orgId={myMembership.organization_id} interventionId={id} defaultCat="apres" onDone={() => void reloadAll()} />
          <p className="small">{(media.data ?? []).filter((m) => m.category === 'apres').length} photo(s) « Après » enregistrée(s).</p>
          <div className="btn-row">
            <Btn kind="ghost" onClick={() => setFinishing(false)}>Annuler</Btn>
            <Btn kind="ok" onClick={async () => {
              const n = (media.data ?? []).filter((m) => m.category === 'apres').length;
              if (n === 0 && !window.confirm('Aucune photo « Après ». Valider quand même la fin des travaux ?')) return;
              await run('set_intervention_status', { p_int: id, p_status: 'a_verifier', p_note: note || null }, 'Fin de travaux envoyée au client');
              setFinishing(false);
            }}>Valider la fin des travaux</Btn>
          </div>
        </Card>
      )}

      {!canAct && !canDecide && !isExecManager && ['a_verifier', 'termine', 'receptionne'].includes(i.status) && (
        <Card className="banner-ok">
          <h3>Travaux terminés</h3>
          <p className="small">Consultez les photos ci-dessous. Un défaut ? Émettez une réserve, l’entreprise est prévenue.</p>
          <Btn kind="secondary" onClick={() => go(`/signaler?site=${i.site_id}&int=${id}`)}>Émettre une réserve</Btn>
        </Card>
      )}

      {isExecManager && (
        <Card>
          <h3>Équipe affectée</h3>
          {(members.data ?? []).map((m) => {
            const on = (assigns.data ?? []).some((a) => a.membership_id === m.id);
            return (
              <label key={m.id} className="check">
                <input type="checkbox" checked={on} onChange={() => run(on ? 'unassign_technician' : 'assign_technician', { p_int: id, p_membership: m.id }, on ? 'Retiré' : 'Affecté et prévenu')} />
                {m.name} <span className="muted">· {m.job_title ?? m.role}</span>
              </label>
            );
          })}
          <Btn kind="secondary" small onClick={() => setEdit(!edit)}>{edit ? 'Fermer' : 'Modifier dates et détails'}</Btn>
          {edit && <InterventionEdit i={i} onDone={async () => { setEdit(false); await reloadAll(); }} />}
        </Card>
      )}
      {!isExecManager && (assigns.data?.length ?? 0) > 0 && <p className="muted small center">{assigns.data!.length} technicien(s) affecté(s)</p>}

      <Card>
        <h3>Photos</h3>
        {canAct && myMembership && <PhotoCapture siteId={i.site_id} orgId={myMembership.organization_id} interventionId={id} onDone={() => void reloadAll()} />}
        {(media.data ?? []).length ? <PhotoGrid media={media.data!} /> : <Empty>Aucune photo.</Empty>}
      </Card>

      <Card>
        <h3>Historique</h3>
        {(events.data ?? []).map((e) => (
          <div key={e.id} className="event">
            <b>{EVENT_LABEL[e.kind] ?? e.kind}</b>
            {e.kind === 'status' && e.payload?.to ? ` → ${STATUS_LABEL[String(e.payload.to)] ?? e.payload.to}` : ''}
            {e.kind === 'progress' && e.payload?.progress !== undefined ? ` ${String(e.payload.progress)} %` : ''}
            {e.note ? <span> — {e.note}</span> : null}
            <span className="muted small"> · {e.actor_label} · {frDateTime(e.at)}</span>
          </div>
        ))}
      </Card>
    </div>
  );
}

function InterventionEdit({ i, onDone }: { i: Intervention; onDone: () => void }) {
  const [f, setF] = useState({
    title: i.title, zone: i.zone ?? '', equipment: i.equipment ?? '', notes: i.notes ?? '',
    date_requested: i.date_requested ?? '', date_planned: i.date_planned ?? '', date_confirmed: i.date_confirmed ?? '',
    date_actual: i.date_actual ?? '', start_time: i.start_time?.slice(0, 5) ?? '', shared: i.shared,
  });
  const [error, setError] = useState<string | null>(null);
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) => setF({ ...f, [k]: e.target.value });
  return (
    <div className="subform">
      <Field label="Titre"><input value={f.title} onChange={set('title')} /></Field>
      <div className="row2">
        <Field label="Date demandée"><input type="date" value={f.date_requested} onChange={set('date_requested')} /></Field>
        <Field label="Date prévisionnelle"><input type="date" value={f.date_planned} onChange={set('date_planned')} /></Field>
      </div>
      <div className="row2">
        <Field label="Date confirmée"><input type="date" value={f.date_confirmed} onChange={set('date_confirmed')} /></Field>
        <Field label="Date réelle"><input type="date" value={f.date_actual} onChange={set('date_actual')} /></Field>
      </div>
      <Field label="Heure de début"><input type="time" value={f.start_time} onChange={set('start_time')} /></Field>
      <div className="row2">
        <Field label="Zone"><input value={f.zone} onChange={set('zone')} /></Field>
        <Field label="Équipement"><input value={f.equipment} onChange={set('equipment')} /></Field>
      </div>
      <Field label="Notes"><textarea rows={3} value={f.notes} onChange={set('notes')} /></Field>
      <label className="check"><input type="checkbox" checked={f.shared} onChange={(e) => setF({ ...f, shared: e.target.checked })} /> Visible des responsables des autres entreprises du chantier</label>
      <ErrorBox error={error} />
      <Btn onClick={async () => {
        try {
          await rpc('update_intervention', { p_int: i.id, p_fields: { ...f, shared: f.shared } });
          toast('Intervention mise à jour');
          onDone();
        } catch (x) {
          setError(humanError(x));
        }
      }}>Enregistrer</Btn>
    </div>
  );
}

export function InterventionNew({ siteId }: { siteId: string }) {
  const s = useSession();
  const parts = useLoad(() => loadParticipants(siteId), [siteId]);
  const myOrgs = s.memberships.filter((m) => ['owner', 'admin', 'manager'].includes(m.role) && m.organizations.verification === 'verified'
    && (parts.data ?? []).some((p) => p.organization_id === m.organization_id));
  const [org, setOrg] = useState('');
  const orgId = org || myOrgs[0]?.organization_id || '';
  const jobs = useLoad(async () => (orgId ? must(supabase.from('jobs').select('id, reference, title').eq('site_id', siteId).eq('organization_id', orgId)) : []) as Promise<{ id: string; reference: string; title: string }[]>, [siteId, orgId]);
  const site = useLoad(async () => must(supabase.from('sites').select('owner_org_id, name').eq('id', siteId).single()) as Promise<{ owner_org_id: string; name: string }>, [siteId]);
  const [f, setF] = useState({
    title: '', kind: 'pose', date_planned: isoDay(), start_time: '08:00', zone: '', equipment: '', notes: '',
    go_required: true, decider: '', shared: true, job: '', new_ref: '', new_job_title: '',
  });
  const [error, setError] = useState<string | null>(null);
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>) => setF({ ...f, [k]: e.target.value });

  return (
    <div className="page">
      <TopBar title="Nouvelle intervention" backTo={`/chantier/${siteId}`} />
      <Card>
        <p className="muted small">{site.data?.name}</p>
        {myOrgs.length > 1 && (
          <Field label="Entreprise qui intervient">
            <select value={orgId} onChange={(e) => setOrg(e.target.value)}>
              {myOrgs.map((m) => <option key={m.organization_id} value={m.organization_id}>{m.organizations.legal_name}</option>)}
            </select>
          </Field>
        )}
        <Field label="Intitulé *"><input value={f.title} onChange={set('title')} placeholder="Ex. Pose portes palières niveaux 1 à 4" /></Field>
        <Field label="Type">
          <select value={f.kind} onChange={set('kind')}>{Object.entries(KIND_LABEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
        </Field>
        <div className="row2">
          <Field label="Date prévisionnelle"><input type="date" value={f.date_planned} onChange={set('date_planned')} /></Field>
          <Field label="Heure"><input type="time" value={f.start_time} onChange={set('start_time')} /></Field>
        </div>
        <div className="row2">
          <Field label="Zone / niveau"><input value={f.zone} onChange={set('zone')} /></Field>
          <Field label="Équipement"><input value={f.equipment} onChange={set('equipment')} placeholder="Ex. Ascenseur A" /></Field>
        </div>
        <Field label="Affaire interne (confidentielle)">
          <select value={f.job} onChange={set('job')}>
            <option value="">— Aucune —</option>
            {(jobs.data ?? []).map((j) => <option key={j.id} value={j.id}>{j.reference} · {j.title}</option>)}
            <option value="__new">+ Nouvelle affaire…</option>
          </select>
        </Field>
        {f.job === '__new' && (
          <div className="row2">
            <Field label="Référence"><input value={f.new_ref} onChange={set('new_ref')} placeholder="MET-2026-120" /></Field>
            <Field label="Libellé"><input value={f.new_job_title} onChange={set('new_job_title')} /></Field>
          </div>
        )}
        <label className="check"><input type="checkbox" checked={f.go_required} onChange={(e) => setF({ ...f, go_required: e.target.checked })} /> GO requis avant de démarrer</label>
        {f.go_required && (
          <Field label="Qui donne le GO ?">
            <select value={f.decider || site.data?.owner_org_id || ''} onChange={set('decider')}>
              {(parts.data ?? []).map((p) => <option key={p.organization_id} value={p.organization_id}>{p.organizations?.legal_name} ({p.role_label})</option>)}
            </select>
          </Field>
        )}
        <label className="check"><input type="checkbox" checked={f.shared} onChange={(e) => setF({ ...f, shared: e.target.checked })} /> Visible des responsables des autres entreprises du chantier</label>
        <Field label="Notes"><textarea rows={3} value={f.notes} onChange={set('notes')} /></Field>
        <ErrorBox error={error} />
        <Btn disabled={!orgId} onClick={async () => {
          try {
            if (!f.title.trim()) throw new Error('Intitulé obligatoire.');
            let job: string | null = f.job && f.job !== '__new' ? f.job : null;
            if (f.job === '__new') {
              if (!f.new_ref.trim()) throw new Error('Référence de l’affaire obligatoire.');
              job = await rpc<string>('create_job', { p_org: orgId, p_site: siteId, p_reference: f.new_ref.trim(), p_title: f.new_job_title.trim() || f.title.trim() });
            }
            const id = await rpc<string>('create_intervention', {
              p_org: orgId, p_site: siteId, p_title: f.title.trim(), p_kind: f.kind, p_date_planned: f.date_planned || null,
              p_start_time: f.start_time || null, p_zone: f.zone || null, p_equipment: f.equipment || null, p_job: job,
              p_go_required: f.go_required, p_go_decider_org: f.go_required ? (f.decider || site.data?.owner_org_id || null) : null,
              p_shared: f.shared, p_notes: f.notes || null,
            });
            toast('Intervention créée : affectez les techniciens');
            go(`/intervention/${id}`);
          } catch (x) {
            setError(humanError(x));
          }
        }}>Créer l’intervention</Btn>
      </Card>
    </div>
  );
}
