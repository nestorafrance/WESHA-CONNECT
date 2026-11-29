import { type Intervention, INT_SELECT, type Site, SITE_SELECT } from '../lib/data';
import {
  addDays, dayLabel, frDateTime, frTime, GO_LABEL, GO_TONE, isoDay, KIND_LABEL, mapLinks, PROFILE_HINT, PROFILE_LABEL,
  type ProfileKey, STATUS_LABEL, STATUS_TONE,
} from '../lib/format';
import { useHomeProfile } from '../lib/profile';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { must, supabase } from '../lib/supabase';
import { Card, Empty, ErrorBox, Loading, Pill, TopBar, useLoad } from '../ui';

export function InterventionRow({ i, showSite = true }: { i: Intervention; showSite?: boolean }) {
  const d = i.date_confirmed ?? i.date_planned;
  return (
    <div className="row-item" role="button" onClick={() => go(`/intervention/${i.id}`)}>
      <div className="row-main">
        <strong>{i.title}</strong>
        <span className="muted small">
          {showSite && i.sites ? `${i.sites.name} · ` : ''}
          {KIND_LABEL[i.kind] ?? i.kind}
          {d ? ` · ${dayLabel(d)}${i.start_time ? ' ' + frTime(i.start_time) : ''}` : ' · non planifiée'}
          {i.exec ? ` · ${i.exec.legal_name}` : ''}
        </span>
      </div>
      <div className="row-side">
        <Pill tone={STATUS_TONE[i.status]}>{STATUS_LABEL[i.status]}</Pill>
        {i.go_required && i.go_status !== 'granted' && <Pill tone={GO_TONE[i.go_status]}>{GO_LABEL[i.go_status]}</Pill>}
      </div>
    </div>
  );
}

function Hello({ profile }: { profile: ProfileKey }) {
  const s = useSession();
  return (
    <div className="hero">
      <div>
        <p className="hero-hi">Bonjour {s.profile?.first_name || ''} 👋</p>
        <p className="hero-org">{s.current?.organizations.legal_name}</p>
      </div>
      <span className={`role-badge role-${profile}`}>{PROFILE_LABEL[profile]}</span>
      <p className="hero-hint">{PROFILE_HINT[profile]}</p>
    </div>
  );
}

function Tile({ icon, label, onClick, tone = '', count }: { icon: string; label: string; onClick: () => void; tone?: string; count?: number }) {
  return (
    <button className={`tile ${tone}`} onClick={onClick}>
      <span className="tile-ico" aria-hidden>{icon}</span>
      <span className="tile-label">{label}</span>
      {count !== undefined && count > 0 && <span className="tile-count">{count}</span>}
    </button>
  );
}

export function Home() {
  const profile = useHomeProfile();
  if (!profile) return <div className="page"><TopBar title="Accueil" /><Loading /></div>;
  if (profile === 'client' || profile === 'fournisseur') return <PartnerHome profile={profile} />;
  return <WorkHome profile={profile} />;
}

/** Accueil chef d'entreprise / technicien / administrateur */
function WorkHome({ profile }: { profile: ProfileKey }) {
  const s = useSession();
  const org = s.current!;
  const today = isoDay();
  const pending = org.organizations.verification !== 'verified';
  const chef = profile === 'chef' || profile === 'admin' || profile === 'charge_affaires';
  const secretary = profile === 'secretaire';

  const data = useLoad(async () => {
    const ints = (await must(
      supabase.from('interventions').select(INT_SELECT).order('date_planned', { ascending: true, nullsFirst: false }).limit(200),
    )) as Intervention[];
    const acks = (await must(
      supabase.from('broadcast_recipients').select('broadcast_id').eq('user_id', s.userId!).is('acked_at', null),
    )) as { broadcast_id: string }[];
    const reports = s.isManager
      ? ((await must(supabase.from('reports').select('id').neq('status', 'leve'))) as unknown[])
      : [];
    let material = 0;
    try {
      const mr = (await must(supabase.from('material_requests').select('id').eq('organization_id', org.organization_id)
        .in('status', s.isManager ? ['soumise'] : ['soumise', 'validee', 'commandee']))) as unknown[];
      material = mr.length;
    } catch { /* base pas encore à jour */ }
    return { ints, acks: acks.length, reports: reports.length, material };
  }, [s.current?.organization_id], 30000);

  const ints = data.data?.ints ?? [];
  const mine = s.isManager ? ints.filter((i) => i.organization_id === org.organization_id) : ints;
  const open = (i: Intervention) => !['termine', 'receptionne'].includes(i.status);
  const todayList = mine.filter((i) => (i.date_confirmed ?? i.date_planned) === today && open(i));
  const upcoming = mine.filter((i) => {
    const d = i.date_confirmed ?? i.date_planned;
    return d && d > today && d <= addDays(today, 14) && open(i);
  });
  const goToDecide = ints.filter((i) => i.go_status === 'requested' && s.managerOrgIds.includes(i.go_decider_org_id));
  const blocked = mine.filter((i) => i.status === 'bloque');
  const toVerify = s.isManager ? mine.filter((i) => i.status === 'a_verifier') : [];

  return (
    <div className="page">
      <TopBar title="Accueil" right={<a className="sos-mini" href="#/sos">SOS</a>} />
      <Hello profile={profile} />
      {pending && (
        <Card className="banner-warn" onClick={() => go('/entreprise/verification')}>
          <strong>Votre entreprise attend sa vérification</strong>
          <p className="small">Déposez votre Kbis pour ouvrir les chantiers partagés. Touchez ici.</p>
        </Card>
      )}
      <ErrorBox error={data.error} />
      {data.loading && !data.data && <Loading />}

      {chef ? (
        <div className="tiles">
          <Tile icon="✅" label="GO à décider" tone={goToDecide.length ? 't-yellow' : ''} count={goToDecide.length} onClick={() => go('/planning?f=go')} />
          <Tile icon="⛔" label="Bloquées" tone={blocked.length ? 't-red' : ''} count={blocked.length} onClick={() => go('/planning?f=bloque')} />
          <Tile icon="🔎" label="À vérifier" tone={toVerify.length ? 't-yellow' : ''} count={toVerify.length} onClick={() => go('/planning')} />
          <Tile icon="⚠️" label="Signalements" count={data.data?.reports} onClick={() => go('/chantiers')} />
          <Tile icon="📦" label="Matériel à valider" tone={data.data?.material ? 't-yellow' : ''} count={data.data?.material} onClick={() => go('/materiel')} />
          <Tile icon="➕" label="Nouveau chantier" tone="t-dark" onClick={() => go('/chantier/nouveau')} />
        </div>
      ) : secretary ? (
        <div className="tiles">
          <Tile icon="📅" label="Planning" onClick={() => go('/planning')} />
          <Tile icon="🏗️" label="Chantiers confiés" onClick={() => go('/chantiers')} />
          <Tile icon="📣" label="À lire" tone={data.data?.acks ? 't-yellow' : ''} count={data.data?.acks} onClick={() => go('/alertes')} />
        </div>
      ) : (
        <div className="tiles">
          <Tile icon="📅" label="Mon planning" onClick={() => go('/planning')} />
          <Tile icon="🏗️" label="Mes chantiers" onClick={() => go('/chantiers')} />
          <Tile icon="⚠️" label="Signaler" tone="t-red" onClick={() => go('/signaler')} />
          <Tile icon="📣" label="À lire" tone={data.data?.acks ? 't-yellow' : ''} count={data.data?.acks} onClick={() => go('/alertes')} />
          <Tile icon="📦" label="Demander du matériel" onClick={() => go('/materiel/nouveau')} />
          <Tile icon="🧾" label="Mes demandes" count={data.data?.material} onClick={() => go('/materiel')} />
        </div>
      )}

      {goToDecide.length > 0 && (
        <Card className="banner-warn">
          <h3>GO à décider</h3>
          {goToDecide.map((i) => <InterventionRow key={i.id} i={i} />)}
        </Card>
      )}
      {toVerify.length > 0 && (
        <Card>
          <h3>Travaux à vérifier</h3>
          {toVerify.map((i) => <InterventionRow key={i.id} i={i} />)}
        </Card>
      )}
      <Card className={todayList.length ? 'today' : ''}>
        <h3>Aujourd’hui</h3>
        {todayList.length ? todayList.map((i) => <InterventionRow key={i.id} i={i} />) : <Empty>Aucune intervention aujourd’hui.</Empty>}
      </Card>
      <Card>
        <h3>Les 14 prochains jours</h3>
        {upcoming.length ? upcoming.map((i) => <InterventionRow key={i.id} i={i} />) : <Empty>Rien de planifié.</Empty>}
      </Card>
      {blocked.length > 0 && (
        <Card className="banner-safety">
          <h3>Bloquées</h3>
          {blocked.map((i) => <InterventionRow key={i.id} i={i} />)}
        </Card>
      )}
    </div>
  );
}

/** Accueil client / fournisseur : leurs chantiers, simplement */
function PartnerHome({ profile }: { profile: 'client' | 'fournisseur' }) {
  const s = useSession();
  const data = useLoad(async () => {
    const sites = (await must(supabase.from('sites').select(SITE_SELECT).is('archived_at', null).order('created_at', { ascending: false }))) as Site[];
    const ints = profile === 'client'
      ? ((await must(supabase.from('interventions').select('id, site_id, status, progress'))) as { id: string; site_id: string; status: string; progress: number }[])
      : [];
    const notifs = (await must(supabase.from('notifications').select('id, title, body, link, created_at, read_at').order('created_at', { ascending: false }).limit(5))) as {
      id: string; title: string; body: string | null; link: string | null; created_at: string; read_at: string | null;
    }[];
    return { sites, ints, notifs };
  }, [s.current?.organization_id], 30000);

  return (
    <div className="page">
      <TopBar title="Accueil" />
      <Hello profile={profile} />
      <ErrorBox error={data.error} />
      {data.loading && !data.data && <Loading />}

      {(data.data?.notifs ?? []).filter((n) => !n.read_at).length > 0 && (
        <Card className="banner-ok">
          <h3>Nouveautés</h3>
          {(data.data?.notifs ?? []).filter((n) => !n.read_at).map((n) => (
            <div key={n.id} className="row-item" role="button" onClick={() => n.link && (window.location.hash = n.link.replace(/^#/, ''))}>
              <div className="row-main">
                <strong>{n.title}</strong>
                <span className="muted small">{n.body} · {frDateTime(n.created_at)}</span>
              </div>
            </div>
          ))}
        </Card>
      )}

      <h3 className="section-title">{profile === 'client' ? 'Mes chantiers' : 'Chantiers à livrer'}</h3>
      {(data.data?.sites ?? []).map((x) => {
        const its = (data.data?.ints ?? []).filter((i) => i.site_id === x.id);
        const done = its.filter((i) => ['termine', 'receptionne', 'a_verifier'].includes(i.status)).length;
        const pct = its.length ? Math.round(its.reduce((a, i) => a + i.progress, 0) / its.length) : 0;
        const addr = [x.address, x.postal_code, x.city].filter(Boolean).join(' ');
        const links = mapLinks(x.latitude, x.longitude, addr);
        return (
          <Card key={x.id} onClick={() => go(`/chantier/${x.id}`)}>
            <h3>{x.name}</h3>
            <p className="muted small">{addr || (x.latitude != null ? `Point GPS ${x.latitude}, ${x.longitude}` : 'Adresse à venir')}</p>
            {profile === 'client' && (
              <>
                <div className="progress"><div style={{ width: `${pct}%` }} /><span>{pct} %</span></div>
                <p className="small">{done} intervention(s) terminée(s) sur {its.length}</p>
              </>
            )}
            {profile === 'fournisseur' && links && (
              <div className="btn-row" onClick={(e) => e.stopPropagation()}>
                <a className="btn btn-secondary btn-small" href={links.apple} target="_blank" rel="noreferrer">Itinéraire</a>
                <a className="btn btn-ghost btn-small" href={`#/chantier/${x.id}?t=messages`}>Annoncer une livraison</a>
              </div>
            )}
          </Card>
        );
      })}
      {data.data && data.data.sites.length === 0 && (
        <Empty>Aucun chantier pour l’instant. L’entreprise qui vous invite vous enverra un lien.</Empty>
      )}
    </div>
  );
}
