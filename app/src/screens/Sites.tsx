import { SiteDocuments } from './Documents';
import { SiteWeather, WeatherStops } from './Weather';
import { useEffect, useRef, useState } from 'react';
import {
  type Intervention, INT_SELECT, loadParticipants, type Participant, type Site, SITE_SELECT, signedUrls, uploadPhoto,
} from '../lib/data';
import {
  BROADCAST_KIND, frDateTime, mapLinks, PARTICIPANT_KIND_LABEL, parseGps, PHOTO_CATEGORY, type ProfileKey, PROFILE_LABEL,
  REPORT_CATEGORY, REPORT_STATUS, URGENCY_LABEL,
} from '../lib/format';
import { useSiteProfile } from '../lib/profile';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, Empty, ErrorBox, Field, Loading, Pill, shareLink, Tabs, TopBar, toast, useLoad } from '../ui';
import { InterventionRow } from './Home';

export function SitesList() {
  const s = useSession();
  const sites = useLoad(async () => must(supabase.from('sites').select(SITE_SELECT).is('archived_at', null).order('created_at', { ascending: false })) as Promise<Site[]>, [s.current?.organization_id]);
  const canCreate = s.isManager && s.current?.organizations.verification === 'verified';
  return (
    <div className="page">
      <TopBar title="Chantiers" right={canCreate ? <button className="icon-btn" aria-label="Nouveau chantier" onClick={() => go('/chantier/nouveau')}>＋</button> : null} />
      <ErrorBox error={sites.error} />
      {sites.loading && <Loading />}
      {(sites.data ?? []).map((x) => (
        <Card key={x.id} onClick={() => go(`/chantier/${x.id}`)}>
          <h3>{x.name}</h3>
          <p className="muted small">
            {[x.address, x.postal_code, x.city].filter(Boolean).join(' ') || (x.latitude != null ? `📍 ${x.latitude}, ${x.longitude}` : 'Adresse à venir')}
            {x.owner ? ` · ${x.owner.legal_name}` : ''}
          </p>
        </Card>
      ))}
      {sites.data && sites.data.length === 0 && (
        <Empty>
          {s.isManager ? 'Aucun chantier. Créez-en un, ou acceptez l’invitation d’un partenaire.' : 'Aucun chantier : votre responsable vous affectera à une intervention.'}
        </Empty>
      )}
      {canCreate && <Btn onClick={() => go('/chantier/nouveau')}>Nouveau chantier</Btn>}
    </div>
  );
}

const SITE_FIELDS: [keyof Site, string, boolean][] = [
  ['name', 'Nom du chantier', true],
  ['reference', 'Référence', false],
  ['address', 'Adresse', false],
  ['postal_code', 'Code postal', false],
  ['city', 'Ville', false],
  ['client_name', 'Client / maître d’ouvrage', false],
  ['access_notes', 'Accès (entrée, véhicules, hauteur max)', false],
  ['parking_notes', 'Stationnement', false],
  ['delivery_notes', 'Livraisons et stockage', false],
  ['hours', 'Horaires', false],
  ['amenities', 'Base vie, toilettes, eau', false],
  ['safety_notes', 'Consignes de sécurité, point de rassemblement', false],
  ['contacts', 'Contacts utiles', false],
];

export function SiteForm({ site }: { site?: Site }) {
  const s = useSession();
  const [f, setF] = useState<Record<string, string>>(() => {
    const o: Record<string, string> = { role_label: '' };
    SITE_FIELDS.forEach(([k]) => (o[k as string] = (site?.[k] as string | null) ?? ''));
    return o;
  });
  const [codes, setCodes] = useState('');
  const [gps, setGps] = useState(site?.latitude != null ? `${site.latitude}, ${site.longitude}` : '');
  const [locating, setLocating] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const point = gps.trim() ? parseGps(gps) : null;
  const set = (k: string) => (e: React.ChangeEvent<HTMLInputElement | HTMLTextAreaElement>) => setF({ ...f, [k]: e.target.value });

  async function save() {
    try {
      if (!f.name?.trim()) throw new Error('Le nom du chantier est obligatoire.');
      if (gps.trim() && !point) throw new Error('Point GPS illisible. Exemple : 48.8566, 2.3522');
      if (site) {
        const fields: Record<string, string> = {};
        SITE_FIELDS.forEach(([k]) => (fields[k as string] = f[k as string]));
        if (point || site.latitude != null) {
          fields.latitude = point ? String(point[0]) : '';
          fields.longitude = point ? String(point[1]) : '';
        }
        await rpc('update_site', { p_site: site.id, p_fields: fields });
        if (codes.trim()) await rpc('set_site_secret', { p_site: site.id, p_codes: codes.trim() });
        toast('Chantier mis à jour');
        go(`/chantier/${site.id}`);
      } else {
        const args: Record<string, string | number | null> = { p_org: s.current!.organization_id, p_role_label: f.role_label || null };
        SITE_FIELDS.forEach(([k]) => (args[`p_${k as string}`] = f[k as string] || null));
        if (point) { args.p_latitude = point[0]; args.p_longitude = point[1]; }
        const id = await rpc<string>('create_site', args);
        if (codes.trim()) await rpc('set_site_secret', { p_site: id, p_codes: codes.trim() });
        toast('Chantier créé');
        go(`/chantier/${id}`);
      }
    } catch (e) {
      setError(humanError(e));
    }
  }

  return (
    <div className="page">
      <TopBar title={site ? 'Modifier le chantier' : 'Nouveau chantier'} backTo="/chantiers" />
      <Card>
        {!site && (
          <Field label="Rôle de votre entreprise sur ce chantier" hint="Ex. Ascensoriste, Métallier, Entreprise générale">
            <input value={f.role_label} onChange={set('role_label')} />
          </Field>
        )}
        {SITE_FIELDS.slice(0, 2).map(([k, label, req]) => (
          <Field key={k as string} label={label + (req ? ' *' : '')}>
            <input value={f[k as string]} onChange={set(k as string)} required={req} />
          </Field>
        ))}
        <fieldset className="gps-box">
          <legend>📍 Localisation</legend>
          <p className="small muted">Chantier neuf sans adresse ? Indiquez un point GPS : il suffit pour l’itinéraire.</p>
          <Field label="Point GPS" hint="Exemple : 48.8566, 2.3522 — ou collez un lien Google Maps / Plans.">
            <input inputMode="decimal" value={gps} onChange={(e) => setGps(e.target.value)} placeholder="Latitude, longitude" />
          </Field>
          {gps.trim() && !point && <p className="error">Point GPS illisible.</p>}
          {point && (
            <p className="small">
              ✔ Point lu : {point[0]}, {point[1]} ·{' '}
              <a className="link" href={mapLinks(point[0], point[1], '')!.apple} target="_blank" rel="noreferrer">vérifier sur la carte</a>
            </p>
          )}
          <button type="button" className="btn btn-ghost" disabled={locating} onClick={() => {
            if (!navigator.geolocation) { setError('La localisation n’est pas disponible sur cet appareil.'); return; }
            setLocating(true);
            navigator.geolocation.getCurrentPosition(
              (pos) => { setGps(`${pos.coords.latitude.toFixed(6)}, ${pos.coords.longitude.toFixed(6)}`); setLocating(false); },
              () => { setError('Position refusée ou indisponible. Saisissez le point à la main.'); setLocating(false); },
              { enableHighAccuracy: true, timeout: 15000 },
            );
          }}>{locating ? 'Localisation…' : 'Je suis sur le chantier : utiliser ma position'}</button>
          <p className="small muted">Votre position n’est lue qu’à cet instant, pour placer le chantier. Elle n’est jamais suivie ni enregistrée ailleurs.</p>
        </fieldset>
        {SITE_FIELDS.slice(2).map(([k, label, req]) => (
          <Field key={k as string} label={label + (req ? ' *' : '')}>
            {(k as string).endsWith('notes') || k === 'amenities' || k === 'contacts' ? (
              <textarea rows={2} value={f[k as string]} onChange={set(k as string)} />
            ) : (
              <input value={f[k as string]} onChange={set(k as string)} required={req} />
            )}
          </Field>
        ))}
        <Field label="Codes d’accès (protégés)" hint="Lisibles uniquement par les responsables et, le jour J, par les techniciens affectés. Chaque lecture est tracée.">
          <textarea rows={2} value={codes} onChange={(e) => setCodes(e.target.value)} placeholder={site ? 'Laisser vide pour ne pas modifier' : ''} />
        </Field>
        <ErrorBox error={error} />
        <Btn onClick={save}>{site ? 'Enregistrer' : 'Créer le chantier'}</Btn>
      </Card>
    </div>
  );
}

export function SiteEdit({ id }: { id: string }) {
  const site = useLoad(async () => must(supabase.from('sites').select(SITE_SELECT).eq('id', id).single()) as Promise<Site>, [id]);
  if (!site.data) return <div className="page"><TopBar title="Chantier" backTo="/chantiers" />{site.error ? <ErrorBox error={site.error} /> : <Loading />}</div>;
  return <SiteForm site={site.data} />;
}

type TabKey = 'infos' | 'interventions' | 'documents' | 'signalements' | 'photos' | 'messages' | 'diffusion' | 'entreprises';

export function SiteDetail({ id, tab: initialTab }: { id: string; tab?: string }) {
  const s = useSession();
  const [tabState, setTab] = useState<TabKey | null>((initialTab as TabKey) || null);
  const site = useLoad(async () => must(supabase.from('sites').select(SITE_SELECT).eq('id', id).single()) as Promise<Site>, [id]);
  const parts = useLoad(() => loadParticipants(id), [id]);
  const myOrgOnSite = (parts.data ?? []).find((p) => s.memberships.some((m) => m.organization_id === p.organization_id))?.organization_id
    ?? s.current?.organization_id ?? '';
  const isOwnerManager = !!site.data && s.managerOrgIds.includes(site.data.owner_org_id);
  const fallback: ProfileKey = s.isManager ? 'chef' : 'technicien';
  const rawProfile = useSiteProfile(id, fallback) ?? fallback;
  const myRole = s.memberships.find((m) => m.organization_id === myOrgOnSite)?.role;
  const profile: ProfileKey = rawProfile === 'chef' && myRole === 'manager' ? 'charge_affaires' : rawProfile;
  const chefLike = profile === 'chef' || profile === 'charge_affaires';
  const partner = profile === 'client' || profile === 'fournisseur';
  const tabsFor: Record<ProfileKey, [TabKey, string][]> = {
    chef: [['infos', 'Infos'], ['interventions', 'Interventions'], ['documents', 'Plans'], ['signalements', 'Signalements'], ['photos', 'Photos'], ['messages', 'Messages'], ['diffusion', 'Diffusion'], ['entreprises', 'Participants']],
    charge_affaires: [['infos', 'Infos'], ['interventions', 'Interventions'], ['documents', 'Plans'], ['signalements', 'Signalements'], ['photos', 'Photos'], ['messages', 'Messages'], ['diffusion', 'Diffusion'], ['entreprises', 'Participants']],
    secretaire: [['infos', 'Infos'], ['interventions', 'Interventions'], ['documents', 'Plans'], ['photos', 'Photos'], ['messages', 'Messages']],
    admin: [['infos', 'Infos'], ['interventions', 'Interventions'], ['documents', 'Plans'], ['signalements', 'Signalements'], ['photos', 'Photos'], ['messages', 'Messages'], ['diffusion', 'Diffusion'], ['entreprises', 'Participants']],
    technicien: [['infos', 'Accès'], ['interventions', 'Interventions'], ['documents', 'Plans'], ['photos', 'Photos'], ['messages', 'Messages'], ['signalements', 'Signalements'], ['diffusion', 'Consignes']],
    client: [['interventions', 'Avancement'], ['photos', 'Photos'], ['documents', 'Plans'], ['signalements', 'Réserves'], ['messages', 'Messages'], ['diffusion', 'Informations'], ['infos', 'Chantier'], ['entreprises', 'Intervenants']],
    fournisseur: [['infos', 'Accès & livraison'], ['messages', 'Messages'], ['diffusion', 'Informations'], ['signalements', 'Signaler']],
  };
  const tabs = tabsFor[profile];

  if (!site.data) {
    return <div className="page"><TopBar title="Chantier" backTo="/chantiers" />{site.error ? <ErrorBox error={site.error} /> : <Loading />}</div>;
  }
  const x = site.data;
  const tab: TabKey = tabState && tabs.some(([k]) => k === tabState) ? tabState : tabs[0][0];
  return (
    <div className="page">
      <TopBar title={x.name} backTo="/chantiers" right={isOwnerManager ? <button className="icon-btn" aria-label="Modifier" onClick={() => go(`/chantier/${id}/modifier`)}>✎</button> : null} />
      <p className="site-role"><span className={`role-badge role-${profile}`}>{PROFILE_LABEL[profile]}</span></p>
      <Tabs<TabKey>
        tabs={tabs}
        value={tab}
        onChange={(t) => { setTab(t); window.history.replaceState(null, '', `#/chantier/${id}?t=${t}`); }}
      />
      {tab === 'infos' && <SiteInfos site={x} showCodes={!partner} />}
      {tab === 'infos' && <SiteWeather siteId={id} lat={x.latitude} lng={x.longitude} />}
      {tab === 'infos' && !partner && <SiteWeatherStops siteId={id} orgId={myOrgOnSite} canManage={chefLike && s.managerOrgIds.includes(myOrgOnSite)} />}
      {tab === 'interventions' && <SiteInterventions siteId={id} parts={parts.data ?? []} />}
      {tab === 'signalements' && <SiteReports siteId={id} isOwnerManager={isOwnerManager} profile={profile} />}
      {tab === 'documents' && <SiteDocuments siteId={id} myOrgId={myOrgOnSite} canManage={chefLike && s.managerOrgIds.includes(myOrgOnSite)} />}
      {tab === 'photos' && <SitePhotos siteId={id} orgId={myOrgOnSite} canAdd={profile !== 'admin'} defaultCat={profile === 'client' ? 'reserve' : 'pendant'} />}
      {tab === 'messages' && <SiteMessages siteId={id} orgId={myOrgOnSite} partner={partner} />}
      {tab === 'diffusion' && <SiteBroadcasts siteId={id} orgId={myOrgOnSite} parts={parts.data ?? []} />}
      {tab === 'entreprises' && <SiteCompanies site={x} parts={parts.data ?? []} isOwnerManager={isOwnerManager} />}
    </div>
  );
}

function Info({ label, value }: { label: string; value: string | null }) {
  if (!value) return null;
  return (
    <div className="info">
      <span>{label}</span>
      <p>{value}</p>
    </div>
  );
}

function SiteInfos({ site, showCodes }: { site: Site; showCodes: boolean }) {
  const [codes, setCodes] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const addr = [site.address, site.postal_code, site.city].filter(Boolean).join(' ');
  const links = mapLinks(site.latitude, site.longitude, addr);
  useEffect(() => {
    if (!codes) return;
    const t = window.setTimeout(() => setCodes(null), 60000);
    return () => window.clearTimeout(t);
  }, [codes]);
  return (
    <>
      <Card>
        <Info label="Adresse" value={addr || (site.latitude == null ? 'Adresse à venir' : null)} />
        {site.latitude != null && <Info label="Point GPS" value={`${site.latitude}, ${site.longitude}`} />}
        {links && (
          <div className="btn-row">
            <a className="btn btn-primary btn-small" href={links.apple} target="_blank" rel="noreferrer">🧭 Itinéraire</a>
            <a className="btn btn-ghost btn-small" href={links.google} target="_blank" rel="noreferrer">Google Maps</a>
            <a className="btn btn-ghost btn-small" href={links.waze} target="_blank" rel="noreferrer">Waze</a>
          </div>
        )}
        <Info label="Référence" value={site.reference} />
        <Info label="Client" value={site.client_name} />
        <Info label="Entreprise propriétaire" value={site.owner?.legal_name ?? null} />
      </Card>
      <Card>
        <h3>Sur place</h3>
        <Info label="Accès" value={site.access_notes} />
        <Info label="Stationnement" value={site.parking_notes} />
        <Info label="Livraisons et stockage" value={site.delivery_notes} />
        <Info label="Horaires" value={site.hours} />
        <Info label="Base vie" value={site.amenities} />
        <Info label="Contacts" value={site.contacts} />
      </Card>
      {site.safety_notes && (
        <Card className="banner-safety">
          <h3>Sécurité</h3>
          <p>{site.safety_notes}</p>
        </Card>
      )}
      {showCodes && <Card>
        <h3>Codes d’accès</h3>
        {codes !== null ? (
          <p className="codes">{codes || 'Aucun code enregistré.'}<br /><small className="muted">Masqué automatiquement dans 1 minute.</small></p>
        ) : (
          <Btn kind="secondary" onClick={async () => {
            try { setCodes(await rpc<string>('get_site_secret', { p_site: site.id })); setError(null); } catch (e) { setError(humanError(e)); }
          }}>Afficher les codes</Btn>
        )}
        <ErrorBox error={error} />
      </Card>}
    </>
  );
}

function SiteInterventions({ siteId, parts }: { siteId: string; parts: Participant[] }) {
  const s = useSession();
  const ints = useLoad(async () => must(supabase.from('interventions').select(INT_SELECT).eq('site_id', siteId).order('date_planned', { ascending: true, nullsFirst: false })) as Promise<Intervention[]>, [siteId]);
  const canCreate = s.memberships.some((m) => ['owner', 'admin', 'manager'].includes(m.role) && m.organizations.verification === 'verified' && parts.some((p) => p.organization_id === m.organization_id));
  return (
    <Card>
      {canCreate && <Btn onClick={() => go(`/intervention/nouvelle?site=${siteId}`)}>Nouvelle intervention</Btn>}
      <ErrorBox error={ints.error} />
      {ints.loading && <Loading />}
      {(ints.data ?? []).map((i) => <InterventionRow key={i.id} i={i} showSite={false} />)}
      {ints.data?.length === 0 && <Empty>Aucune intervention visible.</Empty>}
    </Card>
  );
}

interface Report {
  id: string; category: string; urgency: string; description: string; zone: string | null; status: string;
  author_label: string | null; created_at: string; organization_id: string; resolution_note: string | null; intervention_id: string | null;
}

function SiteReports({ siteId, isOwnerManager, profile }: { siteId: string; isOwnerManager: boolean; profile: ProfileKey }) {
  const s = useSession();
  const reps = useLoad(async () => must(supabase.from('reports').select('*').eq('site_id', siteId).order('created_at', { ascending: false })) as Promise<Report[]>, [siteId]);
  const [note, setNote] = useState<Record<string, string>>({});
  return (
    <Card>
      {profile !== 'admin' && (
        <Btn kind="danger" onClick={() => go(`/signaler?site=${siteId}`)}>
          {profile === 'client' ? 'Émettre une réserve' : profile === 'fournisseur' ? 'Signaler un problème de livraison' : 'SIGNALER'}
        </Btn>
      )}
      <ErrorBox error={reps.error} />
      {(reps.data ?? []).map((r) => {
        const canResolve = s.managerOrgIds.includes(r.organization_id) || isOwnerManager;
        return (
          <div key={r.id} className={`report report-${r.urgency}`}>
            <div className="report-head">
              <strong>{REPORT_CATEGORY[r.category] ?? r.category}</strong>
              <Pill tone={r.status === 'leve' ? 'green' : r.status === 'ouvert' ? 'red' : 'yellow'}>{REPORT_STATUS[r.status]}</Pill>
            </div>
            <p>{r.description}</p>
            <p className="muted small">
              Urgence {URGENCY_LABEL[r.urgency].toLowerCase()}{r.zone ? ` · ${r.zone}` : ''} · {r.author_label} · {frDateTime(r.created_at)}
            </p>
            {r.resolution_note && <p className="small">Réponse : {r.resolution_note}</p>}
            {r.intervention_id && <a className="link small" href={`#/intervention/${r.intervention_id}`}>Voir l’intervention</a>}
            {canResolve && r.status !== 'leve' && (
              <div className="inline-form">
                <input placeholder="Réponse (facultatif)" value={note[r.id] ?? ''} onChange={(e) => setNote({ ...note, [r.id]: e.target.value })} />
                <div className="btn-row">
                  {r.status === 'ouvert' && <Btn small kind="secondary" onClick={async () => { await rpc('resolve_report', { p_report: r.id, p_status: 'pris_en_compte', p_note: note[r.id] || null }); await reps.reload(); }}>Pris en compte</Btn>}
                  <Btn small kind="ok" onClick={async () => { await rpc('resolve_report', { p_report: r.id, p_status: 'leve', p_note: note[r.id] || null }); await reps.reload(); }}>Lever</Btn>
                </div>
              </div>
            )}
          </div>
        );
      })}
      {reps.data?.length === 0 && <Empty>Aucun signalement.</Empty>}
    </Card>
  );
}

interface Media { id: string; storage_path: string; category: string; caption: string | null; author_label: string | null; created_at: string; intervention_id: string | null }

export function PhotoGrid({ media }: { media: Media[] }) {
  const urls = useLoad(() => signedUrls(media.map((m) => m.storage_path)), [media.map((m) => m.id).join()]);
  const [open, setOpen] = useState<Media | null>(null);
  return (
    <>
      <div className="grid">
        {media.map((m) => (
          <button key={m.id} className="thumb" onClick={() => setOpen(m)}>
            {urls.data?.[m.storage_path] ? <img src={urls.data[m.storage_path]} alt={m.caption ?? ''} loading="lazy" /> : <span>…</span>}
            <span className="thumb-tag">{PHOTO_CATEGORY[m.category]}</span>
          </button>
        ))}
      </div>
      {open && (
        <div className="viewer" onClick={() => setOpen(null)} role="dialog">
          {urls.data?.[open.storage_path] && <img src={urls.data[open.storage_path]} alt={open.caption ?? ''} />}
          <p>{PHOTO_CATEGORY[open.category]}{open.caption ? ` · ${open.caption}` : ''}<br /><small>{open.author_label} · {frDateTime(open.created_at)}</small></p>
        </div>
      )}
    </>
  );
}

export function PhotoCapture({ siteId, orgId, interventionId, onDone, defaultCat = 'pendant', materialRequestId }: { siteId: string; orgId: string; interventionId?: string | null; onDone: () => void; defaultCat?: string; materialRequestId?: string }) {
  const [cat, setCat] = useState(defaultCat);
  const [caption, setCaption] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const ref = useRef<HTMLInputElement>(null);
  return (
    <div className="capture">
      <div className="row2">
        <select value={cat} onChange={(e) => setCat(e.target.value)} aria-label="Catégorie">
          {Object.entries(PHOTO_CATEGORY).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </select>
        <input placeholder="Légende" value={caption} onChange={(e) => setCaption(e.target.value)} />
      </div>
      <input ref={ref} type="file" accept="image/*" capture="environment" hidden onChange={async (e) => {
        const file = e.target.files?.[0];
        e.target.value = '';
        if (!file) return;
        setBusy(true);
        setError(null);
        try {
          await uploadPhoto({ siteId, orgId, file, category: cat, caption, interventionId, materialRequestId, shared: materialRequestId ? false : undefined });
          setCaption('');
          toast('Photo enregistrée');
          onDone();
        } catch (x) {
          setError(humanError(x));
        } finally {
          setBusy(false);
        }
      }} />
      <button className="btn btn-primary" disabled={busy || !orgId} onClick={() => ref.current?.click()}>{busy ? 'Envoi…' : '📷 Prendre une photo'}</button>
      <ErrorBox error={error} />
    </div>
  );
}

function SitePhotos({ siteId, orgId, canAdd, defaultCat }: { siteId: string; orgId: string; canAdd: boolean; defaultCat: string }) {
  const [cat, setCat] = useState('');
  const media = useLoad(async () => must(supabase.from('media').select('*').eq('site_id', siteId).order('created_at', { ascending: false })) as Promise<Media[]>, [siteId]);
  const list = (media.data ?? []).filter((m) => !cat || m.category === cat);
  return (
    <Card>
      {canAdd && <PhotoCapture siteId={siteId} orgId={orgId} defaultCat={defaultCat} onDone={() => void media.reload()} />}
      <div className="chips">
        <button className={`chip ${!cat ? 'on' : ''}`} onClick={() => setCat('')}>Toutes</button>
        {Object.entries(PHOTO_CATEGORY).map(([k, l]) => <button key={k} className={`chip ${cat === k ? 'on' : ''}`} onClick={() => setCat(k)}>{l}</button>)}
      </div>
      <ErrorBox error={media.error} />
      {list.length ? <PhotoGrid media={list} /> : <Empty>Aucune photo.</Empty>}
    </Card>
  );
}

interface Msg { id: string; channel: string; body: string; author: string; author_label: string | null; created_at: string; organization_id: string }

function SiteMessages({ siteId, orgId, partner }: { siteId: string; orgId: string; partner: boolean }) {
  const s = useSession();
  const [channel, setChannel] = useState<'shared' | 'internal'>('shared');
  const [body, setBody] = useState('');
  const [error, setError] = useState<string | null>(null);
  const msgs = useLoad(async () => {
    let q = supabase.from('messages').select('*').eq('site_id', siteId).eq('channel', channel).order('created_at', { ascending: true }).limit(300);
    if (channel === 'internal') q = q.eq('organization_id', orgId);
    return must(q) as Promise<Msg[]>;
  }, [siteId, channel, orgId], 10000);
  const end = useRef<HTMLDivElement>(null);
  useEffect(() => { end.current?.scrollIntoView({ block: 'end' }); }, [msgs.data?.length]);
  return (
    <Card>
      {!partner && <Tabs<'shared' | 'internal'> tabs={[['shared', 'Tout le chantier'], ['internal', 'Mon entreprise']]} value={channel} onChange={setChannel} />}
      <p className="small muted">
        {channel === 'shared'
          ? 'Visible de tous les participants du chantier : entreprises, techniciens affectés, client et fournisseurs.'
          : 'Visible uniquement de votre entreprise.'}
      </p>
      <div className="chat">
        {(msgs.data ?? []).map((m) => (
          <div key={m.id} className={`bubble ${m.author === s.userId ? 'me' : ''}`}>
            <span className="who">{m.author_label}</span>
            <p>{m.body}</p>
            <span className="when">{frDateTime(m.created_at)}</span>
          </div>
        ))}
        {msgs.data?.length === 0 && <Empty>Aucun message.</Empty>}
        <div ref={end} />
      </div>
      <form className="composer" onSubmit={async (e) => {
        e.preventDefault();
        if (!body.trim()) return;
        try {
          await rpc('post_message', { p_site: siteId, p_org: orgId, p_channel: channel, p_body: body.trim() });
          setBody('');
          setError(null);
          await msgs.reload();
        } catch (x) {
          setError(humanError(x));
        }
      }}>
        <textarea rows={2} placeholder="Votre message (dictée possible avec le micro du clavier)" value={body} onChange={(e) => setBody(e.target.value)} />
        <button className="btn btn-primary" type="submit">Envoyer</button>
      </form>
      <ErrorBox error={error} />
    </Card>
  );
}

interface Broadcast { id: string; kind: string; title: string; body: string | null; author_label: string | null; created_at: string; organization_id: string; requires_ack: boolean }

function SiteBroadcasts({ siteId, orgId, parts }: { siteId: string; orgId: string; parts: Participant[] }) {
  const s = useSession();
  const list = useLoad(async () => must(supabase.from('broadcasts').select('*').eq('site_id', siteId).order('created_at', { ascending: false })) as Promise<Broadcast[]>, [siteId]);
  const [open, setOpen] = useState(false);
  const canSend = s.managerOrgIds.includes(orgId);
  return (
    <Card>
      {canSend && !open && <Btn onClick={() => setOpen(true)}>Nouvelle diffusion</Btn>}
      {open && <BroadcastForm siteId={siteId} orgId={orgId} parts={parts} onDone={() => { setOpen(false); void list.reload(); }} />}
      <ErrorBox error={list.error} />
      {(list.data ?? []).map((b) => (
        <div key={b.id} className="row-item" role="button" onClick={() => go(`/diffusion/${b.id}`)}>
          <div className="row-main">
            <strong>{b.title}</strong>
            <span className="muted small">{BROADCAST_KIND[b.kind]} · {b.author_label} · {frDateTime(b.created_at)}</span>
          </div>
        </div>
      ))}
      {list.data?.length === 0 && <Empty>Aucune diffusion.</Empty>}
    </Card>
  );
}

function BroadcastForm({ siteId, orgId, parts, onDone }: { siteId: string; orgId: string; parts: Participant[]; onDone: () => void }) {
  const [f, setF] = useState({ kind: 'information', title: '', body: '', ack: true, techs: false });
  const [targets, setTargets] = useState<string[]>(parts.filter((p) => p.organization_id !== orgId).map((p) => p.organization_id));
  const [error, setError] = useState<string | null>(null);
  return (
    <div className="subform">
      <Field label="Type">
        <select value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value })}>
          {Object.entries(BROADCAST_KIND).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </select>
      </Field>
      <Field label="Titre"><input value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} /></Field>
      <Field label="Message"><textarea rows={3} value={f.body} onChange={(e) => setF({ ...f, body: e.target.value })} /></Field>
      <fieldset>
        <legend>Destinataires (responsables des entreprises choisies)</legend>
        {parts.map((p) => (
          <label key={p.organization_id} className="check">
            <input type="checkbox" checked={targets.includes(p.organization_id)} onChange={(e) =>
              setTargets(e.target.checked ? [...targets, p.organization_id] : targets.filter((x) => x !== p.organization_id))} />
            {p.organizations?.legal_name ?? 'Entreprise'} <span className="muted">({p.role_label})</span>
          </label>
        ))}
        {targets.includes(orgId) && (
          <label className="check"><input type="checkbox" checked={f.techs} onChange={(e) => setF({ ...f, techs: e.target.checked })} /> Inclure les techniciens de mon entreprise</label>
        )}
      </fieldset>
      <label className="check"><input type="checkbox" checked={f.ack} onChange={(e) => setF({ ...f, ack: e.target.checked })} /> Demander un accusé de réception</label>
      <ErrorBox error={error} />
      <div className="btn-row">
        <Btn kind="ghost" onClick={onDone}>Annuler</Btn>
        <Btn onClick={async () => {
          try {
            if (!f.title.trim()) throw new Error('Titre obligatoire.');
            await rpc('create_broadcast', {
              p_site: siteId, p_org: orgId, p_kind: f.kind, p_title: f.title.trim(), p_body: f.body.trim() || null,
              p_target_orgs: targets, p_requires_ack: f.ack, p_include_technicians: f.techs,
            });
            toast('Diffusion envoyée');
            onDone();
          } catch (x) {
            setError(humanError(x));
          }
        }}>Diffuser</Btn>
      </div>
    </div>
  );
}

export function BroadcastDetail({ id }: { id: string }) {
  const s = useSession();
  const b = useLoad(async () => must(supabase.from('broadcasts').select('*, sites(name)').eq('id', id).single()) as Promise<Broadcast & { site_id: string; sites: { name: string } | null }>, [id]);
  const recips = useLoad(async () => must(supabase.from('broadcast_recipients').select('*').eq('broadcast_id', id)) as Promise<{
    user_id: string; recipient_label: string | null; read_at: string | null; acked_at: string | null; decision: string | null;
  }[]>, [id]);
  const mine = (recips.data ?? []).find((r) => r.user_id === s.userId);
  useEffect(() => {
    if (mine && !mine.read_at) void rpc('broadcast_mark', { p_broadcast: id, p_action: 'read' }).then(() => recips.reload());
  }, [mine?.read_at]); // eslint-disable-line react-hooks/exhaustive-deps
  const isSender = !!b.data && s.managerOrgIds.includes(b.data.organization_id);
  if (!b.data) return <div className="page"><TopBar title="Diffusion" backTo="/" />{b.error ? <ErrorBox error={b.error} /> : <Loading />}</div>;
  const act = async (a: string) => { await rpc('broadcast_mark', { p_broadcast: id, p_action: a }); toast('Réponse enregistrée'); await recips.reload(); };
  return (
    <div className="page">
      <TopBar title="Diffusion" backTo="/" />
      <Card>
        <Pill>{BROADCAST_KIND[b.data.kind]}</Pill>
        <h2>{b.data.title}</h2>
        {b.data.body && <p className="pre">{b.data.body}</p>}
        <p className="muted small">{b.data.author_label} · {frDateTime(b.data.created_at)} · <a className="link" href={`#/chantier/${b.data.site_id}`}>{b.data.sites?.name}</a></p>
      </Card>
      {mine && (
        <Card>
          <h3>Votre réponse</h3>
          {mine.decision ? <p><Pill tone={mine.decision === 'validated' ? 'green' : 'red'}>{mine.decision === 'validated' ? 'Validé' : 'Refusé'}</Pill></p>
            : mine.acked_at ? <p><Pill tone="green">Accusé de réception envoyé</Pill></p> : null}
          {!mine.decision && (
            <div className="btn-row">
              {!mine.acked_at && <Btn kind="secondary" onClick={() => act('ack')}>Accuser réception</Btn>}
              <Btn kind="ok" onClick={() => act('validate')}>Valider</Btn>
              <Btn kind="danger" onClick={() => act('refuse')}>Refuser</Btn>
            </div>
          )}
        </Card>
      )}
      {isSender && (
        <Card>
          <h3>Suivi des destinataires</h3>
          {(recips.data ?? []).map((r) => (
            <div key={r.user_id} className="row-item">
              <div className="row-main"><strong>{r.recipient_label}</strong></div>
              <div className="row-side">
                {r.decision ? <Pill tone={r.decision === 'validated' ? 'green' : 'red'}>{r.decision === 'validated' ? 'Validé' : 'Refusé'}</Pill>
                  : r.acked_at ? <Pill tone="green">Accusé</Pill> : r.read_at ? <Pill tone="blue">Lu</Pill> : <Pill>Distribué</Pill>}
              </div>
            </div>
          ))}
          {recips.data?.length === 0 && <Empty>Aucun destinataire.</Empty>}
        </Card>
      )}
    </div>
  );
}

function SiteCompanies({ site, parts, isOwnerManager }: { site: Site; parts: Participant[]; isOwnerManager: boolean }) {
  const [role, setRole] = useState('');
  const [kind, setKind] = useState<'entreprise' | 'client' | 'fournisseur'>('entreprise');
  const [error, setError] = useState<string | null>(null);
  return (
    <Card>
      {parts.map((p) => (
        <div key={p.organization_id} className="row-item">
          <div className="row-main">
            <strong>{p.organizations?.legal_name ?? 'Entreprise'}</strong>
            <span className="muted small">{p.role_label}{p.organization_id === site.owner_org_id ? ' · propriétaire du chantier' : ''}</span>
          </div>
          <div className="row-side"><Pill tone={p.kind === 'client' ? 'blue' : p.kind === 'fournisseur' ? 'yellow' : 'grey'}>{PARTICIPANT_KIND_LABEL[p.kind ?? 'entreprise']}</Pill></div>
        </div>
      ))}
      {isOwnerManager && (
        <div className="subform">
          <h3>Inviter sur ce chantier</h3>
          <div className="kind-pick">
            {([['entreprise', '🛠️', 'Entreprise', 'planifie et intervient'], ['client', '🏢', 'Client', 'suit l’avancement et les photos'], ['fournisseur', '🚚', 'Fournisseur', 'voit l’accès et les livraisons']] as const).map(([k, ico, l, d]) => (
              <button key={k} type="button" className={`kind ${kind === k ? 'on' : ''}`} onClick={() => setKind(k)}>
                <span aria-hidden>{ico}</span><b>{l}</b><small>{d}</small>
              </button>
            ))}
          </div>
          <p className="small muted">Le lien est valable 14 jours et ne sert qu’une fois. Les codes d’accès ne sont jamais montrés aux clients ni aux fournisseurs.</p>
          <Field label="Libellé sur le chantier (facultatif)"><input value={role} onChange={(e) => setRole(e.target.value)} placeholder={kind === 'client' ? 'Ex. Maître d’ouvrage, Bailleur' : kind === 'fournisseur' ? 'Ex. Négoce acier, Location nacelle' : 'Ex. Métallier, Plombier, SPS'} /></Field>
          <ErrorBox error={error} />
          <Btn onClick={async () => {
            try {
              const args: Record<string, string | null> = { p_site: site.id, p_role_label: role || null };
              if (kind !== 'entreprise') args.p_kind = kind;
              const token = await rpc<string>('create_site_invitation', args);
              const url = `${window.location.origin}/app/#/chantier-invitation?t=${token}`;
              await shareLink(url, `Invitation au chantier « ${site.name} » sur WESHA CONNECT`);
            } catch (x) {
              setError(humanError(x));
            }
          }}>Créer et partager le lien</Btn>
        </div>
      )}
    </Card>
  );
}

function SiteWeatherStops({ siteId, orgId, canManage }: { siteId: string; orgId: string | null; canManage: boolean }) {
  const ints = useLoad(async () => (canManage && orgId
    ? must(supabase.from('interventions').select('id, title').eq('site_id', siteId).eq('organization_id', orgId).not('status', 'in', '(termine,receptionne)'))
    : []) as Promise<{ id: string; title: string }[]>, [siteId, orgId, canManage]);
  return <WeatherStops siteId={siteId} orgId={orgId} canManage={canManage} interventions={ints.data ?? []} />;
}
