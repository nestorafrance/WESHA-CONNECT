import { useState } from 'react';
import { type Intervention, INT_SELECT } from '../lib/data';
import { addDays, dayLabel, isoDay, REPORT_CATEGORY, URGENCY_LABEL } from '../lib/format';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, Empty, ErrorBox, Field, Loading, Tabs, TopBar, toast, useLoad } from '../ui';
import { InterventionRow } from './Home';
import { PhotoCapture } from './Sites';

type View = 'liste' | 'semaine';

export function Planning({ filter }: { filter?: string }) {
  const s = useSession();
  const [view, setView] = useState<View>('liste');
  const [weekStart, setWeekStart] = useState(() => {
    const d = new Date();
    const day = (d.getDay() + 6) % 7; // lundi = 0
    return addDays(isoDay(d), -day);
  });
  const [onlyMine, setOnlyMine] = useState(!s.isManager);
  const data = useLoad(async () => must(supabase.from('interventions').select(INT_SELECT).order('date_planned', { ascending: true, nullsFirst: false }).limit(500)) as Promise<Intervention[]>, [s.current?.organization_id], 30000);

  let list = data.data ?? [];
  if (filter === 'go') list = list.filter((i) => i.go_status === 'requested' && s.managerOrgIds.includes(i.go_decider_org_id));
  else if (filter === 'bloque') list = list.filter((i) => i.status === 'bloque');
  else if (onlyMine && s.current) list = list.filter((i) => i.organization_id === s.current!.organization_id);

  const dated = list.filter((i) => i.date_confirmed ?? i.date_planned);
  const undated = list.filter((i) => !(i.date_confirmed ?? i.date_planned) && !['termine', 'receptionne'].includes(i.status));
  const groups = new Map<string, Intervention[]>();
  dated.forEach((i) => {
    const d = (i.date_confirmed ?? i.date_planned)!;
    if (!filter && d < addDays(isoDay(), -7)) return;
    groups.set(d, [...(groups.get(d) ?? []), i]);
  });
  const days = Array.from({ length: 7 }, (_, k) => addDays(weekStart, k));

  return (
    <div className="page">
      <TopBar title={filter === 'go' ? 'GO à décider' : filter === 'bloque' ? 'Interventions bloquées' : 'Planning'} backTo={filter ? '/' : undefined} />
      {!filter && (
        <>
          <Tabs<View> tabs={[['liste', 'Liste'], ['semaine', 'Semaine']]} value={view} onChange={setView} />
          {s.isManager && (
            <label className="check small"><input type="checkbox" checked={onlyMine} onChange={(e) => setOnlyMine(e.target.checked)} /> Seulement mon entreprise</label>
          )}
        </>
      )}
      <ErrorBox error={data.error} />
      {data.loading && !data.data && <Loading />}
      {view === 'liste' || filter ? (
        <>
          {[...groups.entries()].map(([d, items]) => (
            <Card key={d} className={d === isoDay() ? 'today' : ''}>
              <h3>{dayLabel(d)}</h3>
              {items.map((i) => <InterventionRow key={i.id} i={i} />)}
            </Card>
          ))}
          {!filter && undated.length > 0 && (
            <Card>
              <h3>À planifier</h3>
              {undated.map((i) => <InterventionRow key={i.id} i={i} />)}
            </Card>
          )}
          {data.data && groups.size === 0 && undated.length === 0 && <Empty>Rien à afficher.</Empty>}
        </>
      ) : (
        <>
          <div className="week-nav">
            <button className="btn btn-ghost btn-small" onClick={() => setWeekStart(addDays(weekStart, -7))}>‹ Semaine préc.</button>
            <button className="btn btn-ghost btn-small" onClick={() => setWeekStart(addDays(weekStart, 7))}>Semaine suiv. ›</button>
          </div>
          {days.map((d) => {
            const items = list.filter((i) => (i.date_confirmed ?? i.date_planned) === d);
            return (
              <Card key={d} className={d === isoDay() ? 'today' : ''}>
                <h3>{dayLabel(d)}</h3>
                {items.length ? items.map((i) => <InterventionRow key={i.id} i={i} />) : <p className="muted small">—</p>}
              </Card>
            );
          })}
        </>
      )}
    </div>
  );
}

export function ReportNew({ siteId: presetSite, interventionId }: { siteId?: string; interventionId?: string }) {
  const s = useSession();
  const sites = useLoad(async () => must(supabase.from('sites').select('id, name').is('archived_at', null)) as Promise<{ id: string; name: string }[]>, []);
  const [siteId, setSiteId] = useState(presetSite ?? '');
  const site = siteId || sites.data?.[0]?.id || '';
  const ints = useLoad(async () => (site ? must(supabase.from('interventions').select('id, title').eq('site_id', site)) : []) as Promise<{ id: string; title: string }[]>, [site]);
  const parts = useLoad(async () => (site ? must(supabase.from('site_participants').select('organization_id').eq('site_id', site)) : []) as Promise<{ organization_id: string }[]>, [site]);
  const orgId = s.memberships.find((m) => (parts.data ?? []).some((p) => p.organization_id === m.organization_id))?.organization_id ?? '';
  const [f, setF] = useState({ category: 'chantier_non_pret', urgency: 'normale', description: '', zone: '', intervention: interventionId ?? '', shared: true });
  const [created, setCreated] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>) => setF({ ...f, [k]: e.target.value });

  if (created) {
    return (
      <div className="page">
        <TopBar title="Signalement envoyé" backTo="/" />
        <Card>
          <p>Les responsables concernés sont prévenus. Ajoutez une photo si utile.</p>
          <PhotoCapture siteId={site} orgId={orgId} interventionId={f.intervention || null} onDone={() => toast('Photo jointe')} />
          <Btn kind="secondary" onClick={() => go(`/chantier/${site}?t=signalements`)}>Voir les signalements du chantier</Btn>
        </Card>
      </div>
    );
  }
  return (
    <div className="page">
      <TopBar title="SIGNALER" backTo="/" />
      <Card>
        <p className="small muted">Le signalement prévient les bonnes personnes. Il n’attribue aucune faute.</p>
        {!presetSite && (
          <Field label="Chantier">
            <select value={site} onChange={(e) => setSiteId(e.target.value)}>
              {(sites.data ?? []).map((x) => <option key={x.id} value={x.id}>{x.name}</option>)}
            </select>
          </Field>
        )}
        {sites.data?.length === 0 && <Empty>Aucun chantier accessible.</Empty>}
        <Field label="Type">
          <select value={f.category} onChange={set('category')}>{Object.entries(REPORT_CATEGORY).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
        </Field>
        <Field label="Urgence">
          <div className="chips">
            {Object.entries(URGENCY_LABEL).map(([k, l]) => <button key={k} className={`chip ${f.urgency === k ? 'on' : ''} ${k === 'critique' ? 'chip-red' : ''}`} onClick={() => setF({ ...f, urgency: k })}>{l}</button>)}
          </div>
        </Field>
        <Field label="Description *" hint="Astuce : touchez le micro du clavier pour dicter.">
          <textarea rows={4} value={f.description} onChange={set('description')} />
        </Field>
        <Field label="Zone / niveau"><input value={f.zone} onChange={set('zone')} /></Field>
        <Field label="Intervention concernée" hint="Un blocage signalé sur une intervention la passe en « bloqué ».">
          <select value={f.intervention} onChange={set('intervention')}>
            <option value="">— Aucune —</option>
            {(ints.data ?? []).map((i) => <option key={i.id} value={i.id}>{i.title}</option>)}
          </select>
        </Field>
        <label className="check"><input type="checkbox" checked={f.shared} onChange={(e) => setF({ ...f, shared: e.target.checked })} /> Partager avec les entreprises du chantier</label>
        <ErrorBox error={error} />
        <Btn kind="danger" disabled={!site || !orgId} onClick={async () => {
          try {
            if (!f.description.trim()) throw new Error('Décrivez le problème.');
            await rpc('create_report', {
              p_site: site, p_org: orgId, p_category: f.category, p_description: f.description.trim(), p_urgency: f.urgency,
              p_int: f.intervention || null, p_zone: f.zone || null, p_shared: f.shared,
            });
            setCreated(site);
          } catch (x) {
            setError(humanError(x));
          }
        }}>Envoyer le signalement</Btn>
      </Card>
    </div>
  );
}
