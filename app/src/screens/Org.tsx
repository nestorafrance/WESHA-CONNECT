import { useState } from 'react';
import { Avatar, cropToSquareJpeg, useAvatars } from '../lib/avatar';
import { loadMembers } from '../lib/data';
import { frDateTime, FUNCTION_LABEL, FUNCTION_TEMPLATE, PERMISSION_LABEL, ROLE_LABEL, type FunctionCode } from '../lib/format';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { environment, humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, Empty, ErrorBox, Field, Loading, Pill, shareLink, Tabs, TopBar, toast, useLoad } from '../ui';

export function Team() {
  const s = useSession();
  const org = s.current!;
  const canAdmin = s.isOwnerAdmin;
  const [tab, setTab] = useState<'membres' | 'inviter' | 'chantiers' | 'cartes' | 'demandes' | 'delegations'>('membres');
  const members = useLoad(() => loadMembers(org.organization_id), [org.organization_id]);
  const avatars = useAvatars((members.data ?? []).map((m) => m.user_id));
  const requests = useLoad(async () => (canAdmin ? must(supabase.from('join_requests').select('id, user_id, created_at, message').eq('organization_id', org.organization_id).eq('kind', 'join').eq('status', 'pending')) : []) as Promise<{ id: string; user_id: string; created_at: string; message: string | null }[]>, [org.organization_id]);
  const delegations = useLoad(async () => (canAdmin ? must(supabase.from('delegations').select('*').eq('organization_id', org.organization_id).order('created_at', { ascending: false })) : []) as Promise<{
    id: string; grantee_membership_id: string; permission: string; expires_at: string; revoked_at: string | null;
  }[]>, [org.organization_id]);
  const sites = useLoad(async () => (canAdmin
    ? must(supabase.from('site_participants').select('site_id, sites(id, name, city)').eq('organization_id', org.organization_id).eq('kind', 'entreprise'))
    : []) as unknown as Promise<{ site_id: string; sites: { id: string; name: string; city: string | null } | null }[]>, [org.organization_id]);
  const staff = useLoad(async () => {
    if (!canAdmin) return [] as { site_id: string; membership_id: string }[];
    try {
      return (await must(supabase.from('site_staff').select('site_id, membership_id').eq('organization_id', org.organization_id).is('revoked_at', null))) as { site_id: string; membership_id: string }[];
    } catch { return []; } // base pas encore à jour
  }, [org.organization_id]);
  const trades = useLoad(async () => must(supabase.from('trades').select('code, label_fr').order('label_fr')) as Promise<{ code: string; label_fr: string }[]>, []);
  const [error, setError] = useState<string | null>(null);
  const [inv, setInv] = useState({ email: '', role: 'technician', job_title: '', first_name: '', last_name: '', fn: 'technicien' as FunctionCode, trade: '' });
  const [del, setDel] = useState({ membership: '', permission: 'invite_members', days: '30' });
  const verified = org.organizations.verification === 'verified';

  const act = async (fn: string, args: Record<string, unknown>, msg: string) => {
    try {
      await rpc(fn, args);
      toast(msg);
      setError(null);
      await Promise.all([members.reload(), requests.reload(), delegations.reload(), staff.reload()]);
    } catch (x) {
      setError(humanError(x));
    }
  };

  return (
    <div className="page">
      <TopBar title="Équipe" backTo="/profil" />
      <p className="muted small center">{org.organizations.legal_name}</p>
      {canAdmin && (
        <Tabs tabs={[['membres', 'Membres'], ['inviter', 'Inviter'], ['chantiers', 'Chantiers attribués'], ['cartes', 'Cartes BTP'], ['demandes', `Demandes${requests.data?.length ? ` (${requests.data.length})` : ''}`], ['delegations', 'Délégations']]} value={tab} onChange={setTab} />
      )}
      <ErrorBox error={error} />
      {tab === 'membres' && (
        <Card>
          {members.loading && <Loading />}
          {(members.data ?? []).map((m) => (
            <div key={m.id} className="member">
              <Avatar name={m.name} url={avatars[m.user_id]} />
              <div className="row-main">
                <strong>{m.name}{m.user_id === s.userId ? ' (vous)' : ''}</strong>
                <span className="muted small">{m.function_code ? FUNCTION_LABEL[m.function_code as FunctionCode] : ''}{m.job_title ? ` · ${m.job_title}` : ''}{m.phone ? ` · ${m.phone}` : ''}</span>
              </div>
              {canAdmin && m.user_id !== s.userId ? (
                <div className="member-actions">
                  <select aria-label="Fonction" value={m.function_code ?? ''} onChange={(e) => act('set_member_function', { p_membership: m.id, p_function: e.target.value || null, p_trade: m.trade_code ?? null }, 'Fonction modifiée')}>
                    <option value="">Fonction…</option>
                    {(Object.keys(FUNCTION_LABEL) as FunctionCode[]).map((k) => <option key={k} value={k}>{FUNCTION_LABEL[k]}</option>)}
                  </select>
                  <select value={m.role} onChange={(e) => act('update_membership', { p_membership: m.id, p_role: e.target.value, p_job_title: m.job_title }, 'Rôle modifié')}>
                    {Object.entries(ROLE_LABEL).filter(([k]) => k !== 'owner' || m.role === 'owner' || s.current?.role === 'owner').map(([k, l]) => <option key={k} value={k}>{l}</option>)}
                  </select>
                  <Btn small kind="danger" onClick={() => { if (window.confirm(`Révoquer immédiatement l’accès de ${m.name} ?`)) return act('revoke_membership', { p_membership: m.id }, 'Accès révoqué'); }}>Révoquer</Btn>
                </div>
              ) : (
                <Pill>{ROLE_LABEL[m.role]}</Pill>
              )}
            </div>
          ))}
        </Card>
      )}
      {tab === 'inviter' && canAdmin && (
        <Card>
          {!verified && <p className="warn">Les invitations s’ouvrent après la vérification de l’entreprise.</p>}
          <div className="row2">
            <Field label="Prénom"><input value={inv.first_name} onChange={(e) => setInv({ ...inv, first_name: e.target.value })} /></Field>
            <Field label="Nom"><input value={inv.last_name} onChange={(e) => setInv({ ...inv, last_name: e.target.value })} /></Field>
          </div>
          <Field label="E-mail du collaborateur"><input type="email" value={inv.email} onChange={(e) => setInv({ ...inv, email: e.target.value })} /></Field>
          <Field label="Fonction" hint={FUNCTION_TEMPLATE[inv.fn].hint}>
            <select value={inv.fn} onChange={(e) => { const fn = e.target.value as FunctionCode; setInv({ ...inv, fn, role: FUNCTION_TEMPLATE[fn].role }); }}>
              {(Object.keys(FUNCTION_LABEL) as FunctionCode[]).map((k) => <option key={k} value={k}>{FUNCTION_LABEL[k]}</option>)}
            </select>
          </Field>
          <Field label="Métier">
            <select value={inv.trade} onChange={(e) => setInv({ ...inv, trade: e.target.value })}>
              <option value="">— Non précisé —</option>
              {(trades.data ?? []).map((t) => <option key={t.code} value={t.code}>{t.label_fr}</option>)}
            </select>
          </Field>
          <Field label="Droits" hint="Proposés au minimum selon la fonction. Vous confirmez ou ajustez.">
            <select value={inv.role} onChange={(e) => setInv({ ...inv, role: e.target.value })}>
              {['admin', 'manager', 'technician', 'guest'].map((k) => <option key={k} value={k}>{ROLE_LABEL[k]}</option>)}
            </select>
          </Field>
          <Field label="Intitulé du poste" hint="Libre : Poseur, Soudeur, Chef d’équipe…"><input value={inv.job_title} onChange={(e) => setInv({ ...inv, job_title: e.target.value })} /></Field>
          <Btn disabled={!verified || !inv.email} onClick={async () => {
            try {
              const token = await rpc<string>('invite_member', {
                p_org: org.organization_id, p_email: inv.email.trim(), p_role: inv.role, p_job_title: inv.job_title || null,
                p_first_name: inv.first_name || null, p_last_name: inv.last_name || null, p_function: inv.fn, p_trade: inv.trade || null,
              });
              const url = `${window.location.origin}/app/#/invitation?t=${token}&e=${encodeURIComponent(inv.email.trim().toLowerCase())}`;
              await shareLink(url, `Invitation à rejoindre ${org.organizations.legal_name} sur WESHA CONNECT`);
              setInv({ email: '', role: 'technician', job_title: '', first_name: '', last_name: '', fn: 'technicien', trade: '' });
            } catch (x) {
              setError(humanError(x));
            }
          }}>Créer et partager le lien</Btn>
          <p className="small muted">Envoyez le lien par SMS, WhatsApp ou e-mail. Valable 7 jours, une seule fois, uniquement pour cette adresse e-mail.</p>
        </Card>
      )}
      {tab === 'chantiers' && canAdmin && (
        <Card>
          <p className="small muted">Un chargé d’affaires ou une secrétaire ne voit que les chantiers cochés ici. Vous (dirigeant) voyez tout. Les techniciens voient leurs interventions affectées.</p>
          {(members.data ?? []).filter((m) => ['manager', 'guest'].includes(m.role)).map((m) => (
            <div key={m.id} className="member-block">
              <strong>{m.name}</strong> <span className="muted small">{ROLE_LABEL[m.role]}</span>
              {(sites.data ?? []).map((sp) => {
                const on = (staff.data ?? []).some((x) => x.site_id === sp.site_id && x.membership_id === m.id);
                return (
                  <label key={sp.site_id} className="check">
                    <input type="checkbox" checked={on} onChange={() => act(on ? 'remove_site_staff' : 'assign_site_staff', { p_site: sp.site_id, p_membership: m.id }, on ? 'Chantier retiré' : 'Chantier attribué')} />
                    {sp.sites?.name ?? 'Chantier'}{sp.sites?.city ? ` · ${sp.sites.city}` : ''}
                  </label>
                );
              })}
              {sites.data?.length === 0 && <Empty>Aucun chantier.</Empty>}
            </div>
          ))}
          {(members.data ?? []).every((m) => !['manager', 'guest'].includes(m.role)) && <Empty>Aucun chargé d’affaires ni secrétaire dans l’équipe.</Empty>}
        </Card>
      )}
      {tab === 'cartes' && canAdmin && <BtpCards orgId={org.organization_id} members={members.data ?? []} onChange={members.reload} />}
      {tab === 'demandes' && canAdmin && (
        <Card>
          {(requests.data ?? []).map((r) => (
            <div key={r.id} className="member">
              <div className="row-main"><strong>Demande de rattachement</strong><span className="muted small">{frDateTime(r.created_at)}</span></div>
              <div className="member-actions">
                <Btn small kind="ok" onClick={() => act('decide_join', { p_request: r.id, p_approve: true, p_role: 'technician' }, 'Accepté comme technicien')}>Accepter</Btn>
                <Btn small kind="danger" onClick={() => act('decide_join', { p_request: r.id, p_approve: false }, 'Refusé')}>Refuser</Btn>
              </div>
            </div>
          ))}
          {requests.data?.length === 0 && <Empty>Aucune demande en attente.</Empty>}
        </Card>
      )}
      {tab === 'delegations' && canAdmin && (
        <Card>
          <p className="small muted">Délégations temporaires, 90 jours maximum, révocables à tout moment. Alertes prévues à 60, 83 et 89 jours.</p>
          <Field label="Collaborateur">
            <select value={del.membership} onChange={(e) => setDel({ ...del, membership: e.target.value })}>
              <option value="">— Choisir —</option>
              {(members.data ?? []).filter((m) => m.user_id !== s.userId).map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
            </select>
          </Field>
          <Field label="Droit délégué">
            <select value={del.permission} onChange={(e) => setDel({ ...del, permission: e.target.value })}>
              {Object.entries(PERMISSION_LABEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
            </select>
          </Field>
          <Field label="Durée">
            <select value={del.days} onChange={(e) => setDel({ ...del, days: e.target.value })}>
              {['7', '30', '60', '89'].map((d) => <option key={d} value={d}>{d} jours</option>)}
            </select>
          </Field>
          <Btn disabled={!del.membership || !verified} onClick={() => act('grant_delegation', {
            p_membership: del.membership, p_permission: del.permission, p_expires_at: new Date(Date.now() + Number(del.days) * 86400000).toISOString(),
          }, 'Délégation accordée')}>Déléguer</Btn>
          {(delegations.data ?? []).map((d) => {
            const m = members.data?.find((x) => x.id === d.grantee_membership_id);
            const active = !d.revoked_at && new Date(d.expires_at) > new Date();
            return (
              <div key={d.id} className="member">
                <div className="row-main">
                  <strong>{PERMISSION_LABEL[d.permission]}</strong>
                  <span className="muted small">{m?.name ?? 'Collaborateur'} · jusqu’au {new Date(d.expires_at).toLocaleDateString('fr-FR')}</span>
                </div>
                {active ? <Btn small kind="danger" onClick={() => act('revoke_delegation', { p_delegation: d.id }, 'Délégation révoquée')}>Révoquer</Btn>
                  : <Pill>{d.revoked_at ? 'Révoquée' : 'Expirée'}</Pill>}
              </div>
            );
          })}
        </Card>
      )}
    </div>
  );
}

interface Notif { id: string; level: string; title: string; body: string | null; link: string | null; read_at: string | null; created_at: string }

export function Notifications() {
  const n = useLoad(async () => must(supabase.from('notifications').select('*').order('created_at', { ascending: false }).limit(100)) as Promise<Notif[]>, [], 20000);
  const s = useSession();
  const pend = useLoad(async () => must(supabase.from('broadcast_recipients').select('broadcast_id, broadcasts(title, kind, author_label, created_at)').eq('user_id', s.userId!).is('acked_at', null)) as unknown as Promise<{
    broadcast_id: string; broadcasts: { title: string; kind: string; author_label: string | null; created_at: string } | null;
  }[]>, []);
  return (
    <div className="page">
      <TopBar title="Alertes" right={<button className="icon-btn" aria-label="Tout marquer lu" onClick={async () => { await rpc('mark_notifications_read', { p_ids: null }); await n.reload(); }}>✓</button>} />
      {(pend.data ?? []).length > 0 && (
        <Card className="banner-warn">
          <h3>Diffusions à traiter</h3>
          {pend.data!.map((p) => (
            <div key={p.broadcast_id} className="row-item" role="button" onClick={() => go(`/diffusion/${p.broadcast_id}`)}>
              <div className="row-main"><strong>{p.broadcasts?.title}</strong><span className="muted small">{p.broadcasts?.author_label}</span></div>
            </div>
          ))}
        </Card>
      )}
      <Card>
        {n.loading && !n.data && <Loading />}
        {(n.data ?? []).map((x) => (
          <div key={x.id} className={`notif notif-${x.level} ${x.read_at ? 'read' : ''}`} role="button" onClick={async () => {
            if (!x.read_at) await rpc('mark_notifications_read', { p_ids: [x.id] });
            if (x.link) go(x.link.replace(/^#/, ''));
            else await n.reload();
          }}>
            <span className="dot-level" />
            <div>
              <strong>{x.title}</strong>
              {x.body && <p className="small">{x.body}</p>}
              <span className="muted small">{frDateTime(x.created_at)}</span>
            </div>
          </div>
        ))}
        {n.data?.length === 0 && <Empty>Aucune alerte.</Empty>}
      </Card>
      <p className="small muted center">Rouge : sécurité · Jaune : action nécessaire · Vert : confirmation · Gris : information</p>
    </div>
  );
}

type AdminReq = {
  id: string; organization_id: string; user_id: string; document_path: string | null; delegation_document_path: string | null;
  status: string; created_at: string; decision_note: string | null; document_date: string | null;
  representative_name: string | null; representative_quality: string | null;
  review_started_at: string | null; info_requested_at: string | null; info_request_note: string | null;
  organizations: { legal_name: string; siren: string | null; naf_code: string | null; legal_form: string | null; verification: string; suspended_reason: string | null } | null;
};
const CHECKS: [string, string][] = [
  ['identity_matches_registry', 'Raison sociale, SIREN et adresse concordent avec SIRENE / RNE'],
  ['company_active', 'Entreprise active (non radiée, non cessée)'],
  ['document_recent', 'Justificatif officiel lisible, de moins de 3 mois'],
  ['representative_has_power', 'Le représentant est dirigeant inscrit, ou le mandat est signé par un dirigeant inscrit'],
];

async function openVerifDoc(path: string, setError: (e: string) => void) {
  const { data, error } = await supabase.storage.from('verification-docs').createSignedUrl(path, 300);
  if (error || !data) setError(humanError(error));
  else window.open(data.signedUrl, '_blank', 'noopener');
}

export function Admin() {
  const s = useSession();
  const reqs = useLoad(async () => must(supabase.from('join_requests')
    .select('id, organization_id, user_id, document_path, delegation_document_path, status, created_at, decision_note, document_date, representative_name, representative_quality, review_started_at, info_requested_at, info_request_note, organizations(legal_name, siren, naf_code, legal_form, verification, suspended_reason)')
    .eq('kind', 'verification').order('created_at', { ascending: false }).limit(100)) as unknown as Promise<AdminReq[]>, []);
  const profiles = useLoad(async () => {
    const ids = (reqs.data ?? []).map((r) => r.user_id);
    return ids.length ? (must(supabase.from('profiles').select('id, first_name, last_name, phone').in('id', ids)) as Promise<{ id: string; first_name: string; last_name: string; phone: string | null }[]>) : [];
  }, [reqs.data?.length]);
  const [note, setNote] = useState<Record<string, string>>({});
  const [checks, setChecks] = useState<Record<string, Record<string, boolean>>>({});
  const [error, setError] = useState<string | null>(null);
  if (!s.isAdmin) return <div className="page"><TopBar title="Administration" backTo="/" /><Empty>Réservé à l’administrateur WESHA.</Empty></div>;
  const act = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setError(null);
    try { await rpc(fn, args); toast(ok); await reqs.reload(); } catch (x) { setError(humanError(x)); }
  };
  return (
    <div className="page">
      <TopBar title="Vérifications WESHA" backTo="/profil" />
      <p className="small muted">Chaque décision est prise par une personne, après contrôle des pièces. Vous ne pouvez pas traiter une entreprise dont vous êtes membre.</p>
      <ErrorBox error={error} />
      {(reqs.data ?? []).map((r) => {
        const p = profiles.data?.find((x) => x.id === r.user_id);
        const o = r.organizations;
        const c = checks[r.id] ?? {};
        const allChecked = CHECKS.every(([k]) => c[k]);
        const n = note[r.id] ?? '';
        return (
          <Card key={r.id}>
            <h3>{o?.legal_name}</h3>
            <p className="small">SIREN {o?.siren ?? '—'} · APE {o?.naf_code ?? '—'} · {o?.legal_form ?? ''}</p>
            <p className="small">Déclarant : {p ? `${p.first_name} ${p.last_name}` : '…'}{p?.phone ? ` · ${p.phone}` : ''}</p>
            <p className="small">Représentant : {r.representative_name ?? <em>non renseigné</em>}
              {r.representative_quality ? ` · ${r.representative_quality === 'dirigeant' ? 'dirigeant inscrit' : 'salarié mandaté'}` : ''}
              {r.document_date ? ` · justificatif du ${new Date(r.document_date).toLocaleDateString('fr-FR')}` : ''}</p>
            <p className="small muted">Reçu le {frDateTime(r.created_at)}</p>
            {o?.siren && (
              <p><a className="link" target="_blank" rel="noreferrer" href={`https://annuaire-entreprises.data.gouv.fr/entreprise/${o.siren}`}>Fiche publique (Annuaire des entreprises)</a></p>
            )}
            <div className="btn-row">
              {r.document_path && <Btn small kind="secondary" onClick={() => openVerifDoc(r.document_path!, setError)}>Justificatif</Btn>}
              {r.delegation_document_path && <Btn small kind="secondary" onClick={() => openVerifDoc(r.delegation_document_path!, setError)}>Mandat</Btn>}
            </div>
            {r.status === 'pending' ? (
              <>
                {r.info_requested_at ? (
                  <p className="warn">Complément demandé le {frDateTime(r.info_requested_at)} : {r.info_request_note}. En attente de l’entreprise.</p>
                ) : !r.review_started_at ? (
                  <Btn small onClick={() => act('start_verification_review', { p_request: r.id }, 'Demande prise en charge')}>Prendre en charge</Btn>
                ) : (
                  <>
                    <h4>Points de contrôle</h4>
                    {CHECKS.map(([k, label]) => (
                      <label key={k} className="check">
                        <input type="checkbox" checked={!!c[k]} onChange={(e) => setChecks({ ...checks, [r.id]: { ...c, [k]: e.target.checked } })} /> {label}
                      </label>
                    ))}
                    <input placeholder="Note (obligatoire pour refuser ou demander un complément)" value={n} onChange={(e) => setNote({ ...note, [r.id]: e.target.value })} />
                    <div className="btn-row">
                      <Btn kind="ok" disabled={!allChecked} onClick={() => act('decide_verification', { p_request: r.id, p_approve: true, p_note: n || null, p_checklist: c }, 'Entreprise vérifiée')}>Valider</Btn>
                      <Btn kind="secondary" disabled={n.trim().length < 5} onClick={() => act('request_verification_info', { p_request: r.id, p_note: n }, 'Complément demandé')}>Demander un complément</Btn>
                      <Btn kind="danger" disabled={n.trim().length < 5} onClick={() => act('decide_verification', { p_request: r.id, p_approve: false, p_note: n }, 'Refusé')}>Refuser</Btn>
                    </div>
                  </>
                )}
              </>
            ) : (
              <Pill tone={r.status === 'approved' ? 'green' : 'red'}>{r.status === 'approved' ? 'Validée' : 'Refusée'}{r.decision_note ? ` · ${r.decision_note}` : ''}</Pill>
            )}
            {r.status !== 'pending' && o && (
              o.verification === 'suspended' ? (
                <>
                  <p className="warn">Compte suspendu : {o.suspended_reason}</p>
                  <input placeholder="Motif du rétablissement" value={n} onChange={(e) => setNote({ ...note, [r.id]: e.target.value })} />
                  <Btn small kind="ok" disabled={n.trim().length < 5} onClick={() => act('reinstate_organization', { p_org: r.organization_id, p_note: n }, 'Compte rétabli')}>Rétablir</Btn>
                </>
              ) : o.verification === 'verified' && r.status === 'approved' ? (
                <details>
                  <summary className="small">Suspendre ce compte</summary>
                  <input placeholder="Motif de la suspension (obligatoire)" value={n} onChange={(e) => setNote({ ...note, [r.id]: e.target.value })} />
                  <Btn small kind="danger" disabled={n.trim().length < 5} onClick={() => act('suspend_organization', { p_org: r.organization_id, p_reason: n }, 'Compte suspendu')}>Suspendre</Btn>
                </details>
              ) : null
            )}
          </Card>
        );
      })}
      {reqs.data?.length === 0 && <Empty>Aucune demande de vérification.</Empty>}
    </div>
  );
}

export function Profile() {
  const s = useSession();
  const [f, setF] = useState({
    first_name: s.profile?.first_name ?? '', last_name: s.profile?.last_name ?? '', phone: s.profile?.phone ?? '',
    avail_from: s.profile?.avail_from?.slice(0, 5) ?? '07:00', avail_to: s.profile?.avail_to?.slice(0, 5) ?? '19:00',
  });
  const [error, setError] = useState<string | null>(null);
  const [tab, setTab] = useState<'profil' | 'entreprise'>('profil');
  return (
    <div className="page">
      <TopBar title="Profil" />
      <Tabs tabs={[['profil', 'Mon profil'], ['entreprise', 'Mon entreprise']]} value={tab} onChange={setTab} />
      {tab === 'profil' && <PhotoCard />}
      {tab === 'profil' && <MyBtpCard />}
      {tab === 'profil' && (
        <Card>
          <p className="muted small">{s.email}</p>
          <div className="row2">
            <Field label="Prénom"><input value={f.first_name} onChange={(e) => setF({ ...f, first_name: e.target.value })} /></Field>
            <Field label="Nom"><input value={f.last_name} onChange={(e) => setF({ ...f, last_name: e.target.value })} /></Field>
          </div>
          <Field label="Téléphone"><input type="tel" value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} /></Field>
          <h3>Droit à la déconnexion</h3>
          <p className="small muted">Hors de ces horaires, les alertes ordinaires restent silencieuses. Les alertes de sécurité d’une mission active restent prioritaires.</p>
          <div className="row2">
            <Field label="Disponible de"><input type="time" value={f.avail_from} onChange={(e) => setF({ ...f, avail_from: e.target.value })} /></Field>
            <Field label="à"><input type="time" value={f.avail_to} onChange={(e) => setF({ ...f, avail_to: e.target.value })} /></Field>
          </div>
          <ErrorBox error={error} />
          <Btn onClick={async () => {
            const { error: e } = await supabase.from('profiles').update({ ...f, phone: f.phone || null }).eq('id', s.userId!);
            if (e) setError(humanError(e));
            else { toast('Profil enregistré'); await s.reload(); }
          }}>Enregistrer</Btn>
        </Card>
      )}
      {tab === 'entreprise' && s.current && (
        <>
          <Card>
            {s.memberships.length > 1 && (
              <Field label="Entreprise active">
                <select value={s.current.organization_id} onChange={(e) => s.setCurrentOrg(e.target.value)}>
                  {s.memberships.map((m) => <option key={m.organization_id} value={m.organization_id}>{m.organizations.legal_name}</option>)}
                </select>
              </Field>
            )}
            <h3>{s.current.organizations.legal_name}</h3>
            <p>
              <Pill>{ROLE_LABEL[s.current.role]}</Pill>{' '}
              {s.current.organizations.verification === 'verified' ? <Pill tone="green">Vérifiée</Pill> : <Pill tone="yellow">En attente</Pill>}
              {s.current.organizations.is_demo && <> <Pill>Démo</Pill></>}
            </p>
            {s.current.job_title && <p className="small">Fonction : {s.current.job_title}</p>}
          </Card>
          <Card onClick={() => go('/equipe')}><h3>Équipe</h3><p className="small muted">Membres, invitations, rôles, délégations</p></Card>
          {s.current.organizations.verification !== 'verified' && <Card onClick={() => go('/entreprise/verification')}><h3>Vérification</h3><p className="small muted">Déposer le Kbis</p></Card>}
          <Card onClick={() => go('/entreprise/nouvelle')}><h3>Ajouter une autre entreprise</h3><p className="small muted">Un compte peut appartenir à plusieurs entreprises</p></Card>
        </>
      )}
      {s.isAdmin && <Card onClick={() => go('/admin')}><h3>Administration WESHA</h3><p className="small muted">Vérification des entreprises</p></Card>}
      <Btn kind="ghost" onClick={() => s.signOut()}>Se déconnecter</Btn>
      <p className="small muted center">WESHA CONNECT · pilote · {environment}</p>
    </div>
  );
}

export function Sos() {
  return (
    <div className="page">
      <TopBar title="SOS" backTo="/" />
      <div className="sos-grid">
        <a className="sos-btn" href="tel:112"><b>112</b><span>Urgences (Europe)</span></a>
        <a className="sos-btn" href="tel:15"><b>15</b><span>SAMU</span></a>
        <a className="sos-btn" href="tel:18"><b>18</b><span>Pompiers</span></a>
        <a className="sos-btn" href="tel:17"><b>17</b><span>Police</span></a>
        <a className="sos-btn sos-wide" href="sms:114"><b>114</b><span>Urgence par SMS (personnes sourdes, malentendantes ou ne pouvant pas parler)</span></a>
      </div>
      <Card>
        <p className="small">
          Ces boutons appellent directement les secours depuis votre téléphone. WESHA n’est <strong>pas</strong> un dispositif de
          protection du travailleur isolé (PTI/DATI) et ne transmet aucune position. Prévenez ensuite votre responsable.
        </p>
        <Btn kind="danger" onClick={() => go('/signaler')}>Signaler un danger sur le chantier</Btn>
      </Card>
    </div>
  );
}

type PhotoState = { photo_path: string | null; photo_consent_at: string | null; photo_visibility: string; photo_external_consent: boolean };
const VISIBILITY_LABEL: Record<string, string> = {
  moi: 'Moi seulement',
  entreprise: 'Mon entreprise',
  chantiers: 'Mon entreprise et les entreprises de mes chantiers',
};

/** Photo de profil facultative (§127) : accord explicite, visibilité choisie, retrait à tout moment. */
function PhotoCard() {
  const s = useSession();
  const name = `${s.profile?.first_name ?? ''} ${s.profile?.last_name ?? ''}`.trim() || (s.email ?? '?');
  const st = useLoad(async () => {
    try {
      return (await must(supabase.from('profiles').select('photo_path, photo_consent_at, photo_visibility, photo_external_consent').eq('id', s.userId!).single())) as PhotoState;
    } catch { return null; } // base pas encore à jour
  }, [s.userId]);
  const mine = useAvatars(st.data?.photo_path && s.userId ? [s.userId] : []);
  const [file, setFile] = useState<File | null>(null);
  const [preview, setPreview] = useState<string | null>(null);
  const [zoom, setZoom] = useState(1);
  const [consent, setConsent] = useState(false);
  const [visibility, setVisibility] = useState('entreprise');
  const [external, setExternal] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const pick = async (f: File | null) => {
    setFile(f); setError(null);
    if (!f) { setPreview(null); return; }
    try { setPreview(URL.createObjectURL(await cropToSquareJpeg(f, zoom, 256))); } catch (x) { setError(humanError(x)); }
  };
  const rezoom = async (z: number) => {
    setZoom(z);
    if (file) try { setPreview(URL.createObjectURL(await cropToSquareJpeg(file, z, 256))); } catch { /* aperçu seulement */ }
  };
  if (st.data === null) return null; // fonctionnalité pas encore active sur le serveur
  const has = !!st.data?.photo_path;

  return (
    <Card>
      <h3>Photo de profil <span className="muted small">(facultative)</span></h3>
      <div className="photo-row">
        <Avatar name={name} url={preview ?? (s.userId ? mine[s.userId] : null)} size={88} />
        <p className="small muted">Sans photo, vos collègues voient vos initiales. La photo sert seulement à vous reconnaître dans l’application :
          pas de reconnaissance faciale, pas de publicité, pas de surveillance. Elle ne remplace pas la vérification d’identité.</p>
      </div>
      {has && !file && (
        <>
          <Field label="Qui peut voir ma photo ?">
            <select value={st.data!.photo_visibility} onChange={async (e) => {
              try { await rpc('set_photo_privacy', { p_visibility: e.target.value, p_external: st.data!.photo_external_consent }); toast('Préférence enregistrée'); await st.reload(); }
              catch (x) { setError(humanError(x)); }
            }}>
              {Object.entries(VISIBILITY_LABEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
            </select>
          </Field>
          <label className="check">
            <input type="checkbox" checked={st.data!.photo_external_consent} onChange={async (e) => {
              try { await rpc('set_photo_privacy', { p_visibility: st.data!.photo_visibility, p_external: e.target.checked }); await st.reload(); }
              catch (x) { setError(humanError(x)); }
            }} /> J’accepte aussi son usage sur des badges ou documents remis à l’extérieur
          </label>
          <p className="small muted">Accord donné le {new Date(st.data!.photo_consent_at!).toLocaleDateString('fr-FR')}.</p>
        </>
      )}
      <div className="btn-row">
        <label className="btn btn-secondary btn-small">📷 Prendre une photo
          <input hidden type="file" accept="image/*" capture="user" onChange={(e) => pick(e.target.files?.[0] ?? null)} />
        </label>
        <label className="btn btn-secondary btn-small">🖼️ Importer
          <input hidden type="file" accept="image/*" onChange={(e) => pick(e.target.files?.[0] ?? null)} />
        </label>
        {has && !file && (
          <Btn small kind="danger" onClick={async () => {
            if (!window.confirm('Retirer votre photo ? Elle ne sera plus visible de personne.')) return;
            try {
              await rpc('remove_profile_photo');
              await supabase.storage.from('profile-photos').remove([st.data!.photo_path!]);
              toast('Photo retirée'); await st.reload();
            } catch (x) { setError(humanError(x)); }
          }}>Retirer ma photo</Btn>
        )}
      </div>
      {file && (
        <>
          <Field label="Recadrage (zoom)"><input type="range" min={1} max={3} step={0.1} value={zoom} onChange={(e) => rezoom(Number(e.target.value))} /></Field>
          <Field label="Qui pourra voir ma photo ?">
            <select value={visibility} onChange={(e) => setVisibility(e.target.value)}>
              {Object.entries(VISIBILITY_LABEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
            </select>
          </Field>
          <label className="check"><input type="checkbox" checked={external} onChange={(e) => setExternal(e.target.checked)} />
            J’accepte aussi son usage sur des badges ou documents remis à l’extérieur (facultatif)</label>
          <label className="check"><input type="checkbox" checked={consent} onChange={(e) => setConsent(e.target.checked)} />
            J’accepte que ma photo soit affichée dans WESHA CONNECT aux personnes choisies ci-dessus. Je peux retirer cet accord à tout moment.</label>
          <ErrorBox error={error} />
          <div className="btn-row">
            <Btn disabled={!consent || busy} onClick={async () => {
              setBusy(true); setError(null);
              try {
                const blob = await cropToSquareJpeg(file, zoom, 512);
                const path = `${s.userId}/photo-${Date.now()}.jpg`;
                const up = await supabase.storage.from('profile-photos').upload(path, blob, { contentType: 'image/jpeg' });
                if (up.error) throw up.error;
                const old = st.data?.photo_path;
                await rpc('set_profile_photo', { p_path: path, p_consent: true, p_visibility: visibility, p_external: external });
                if (old) await supabase.storage.from('profile-photos').remove([old]);
                toast('Photo enregistrée'); setFile(null); setPreview(null); setConsent(false); await st.reload();
              } catch (x) { setError(humanError(x)); } finally { setBusy(false); }
            }}>Enregistrer la photo</Btn>
            <Btn kind="secondary" onClick={() => { setFile(null); setPreview(null); setConsent(false); }}>Annuler</Btn>
          </div>
        </>
      )}
      {!file && <ErrorBox error={error} />}
    </Card>
  );
}

type BtpCard = { id: string; membership_id: string; holder_id: string; card_number: string; expires_on: string | null; document_path: string | null; status: string; verified_at: string | null };
const BTP_STATUS: Record<string, [string, string]> = { deposee: ['Déposée, à vérifier', 'yellow'], verifiee: ['Vérifiée', 'green'], remplacee: ['Remplacée', 'grey'] };

async function openBtpFile(cardId: string, setError: (e: string) => void) {
  try {
    const path = await rpc<string>('open_btp_card', { p_card: cardId });
    const { data, error } = await supabase.storage.from('pro-docs').createSignedUrl(path, 120);
    if (error || !data) throw error;
    window.open(data.signedUrl, '_blank', 'noopener');
  } catch (x) { setError(humanError(x)); }
}

/** Cartes BTP des salariés (§128) : dirigeant et administrateur uniquement. */
function BtpCards({ orgId, members, onChange }: { orgId: string; members: { id: string; name: string; role: string; user_id: string; btp_card_required?: boolean }[]; onChange: () => Promise<void> }) {
  const sess = useSession();
  const cards = useLoad(async () => {
    try { return (await must(supabase.from('btp_cards').select('*').eq('organization_id', orgId).neq('status', 'remplacee'))) as BtpCard[]; }
    catch { return null; } // base pas encore à jour
  }, [orgId]);
  const [form, setForm] = useState<Record<string, { number: string; expires: string; file: File | null }>>({});
  const [error, setError] = useState<string | null>(null);
  if (cards.data === null) return <Card><Empty>Fonction bientôt disponible.</Empty></Card>;
  return (
    <Card>
      <p className="small muted">À renseigner seulement pour les salariés soumis à la carte BTP selon leur activité réelle. Elle n’est ni une pièce d’identité,
        ni une autorisation d’accès aux chantiers. Seuls vous et le salarié la voyez ; chaque ouverture du fichier est enregistrée.</p>
      <ErrorBox error={error} />
      {members.map((m) => {
        const c = (cards.data ?? []).find((x) => x.membership_id === m.id);
        const f = form[m.id] ?? { number: '', expires: '', file: null };
        return (
          <div key={m.id} className="member-block">
            <strong>{m.name}</strong>
            <label className="check">
              <input type="checkbox" checked={!!m.btp_card_required} onChange={async (e) => {
                try { await rpc('set_btp_card_required', { p_membership: m.id, p_required: e.target.checked }); await onChange(); } catch (x) { setError(humanError(x)); }
              }} /> Soumis à la carte BTP
            </label>
            {c && (
              <p className="small">
                N° {c.card_number}{c.expires_on ? ` · valable jusqu’au ${new Date(c.expires_on).toLocaleDateString('fr-FR')}` : ''}{' '}
                <Pill tone={BTP_STATUS[c.status][1]}>{BTP_STATUS[c.status][0]}</Pill>
              </p>
            )}
            {c && (
              <div className="btn-row">
                {c.document_path && <Btn small kind="secondary" onClick={() => openBtpFile(c.id, setError)}>Voir la carte</Btn>}
                {c.status === 'deposee' && m.user_id !== sess.userId && (
                  <Btn small kind="ok" onClick={async () => {
                    const note = window.prompt('Comment avez-vous vérifié la carte ? (ex. QR code contrôlé sur le site officiel)') ?? '';
                    try { await rpc('verify_btp_card', { p_card: c.id, p_note: note }); toast('Carte vérifiée'); await cards.reload(); } catch (x) { setError(humanError(x)); }
                  }}>Marquer vérifiée</Btn>
                )}
              </div>
            )}
            {m.btp_card_required && (
              <details>
                <summary className="small">{c ? 'Remplacer la carte' : 'Enregistrer la carte'}</summary>
                <Field label="Numéro de carte"><input value={f.number} onChange={(e) => setForm({ ...form, [m.id]: { ...f, number: e.target.value } })} /></Field>
                <Field label="Date de fin de validité"><input type="date" value={f.expires} onChange={(e) => setForm({ ...form, [m.id]: { ...f, expires: e.target.value } })} /></Field>
                <Field label="Photo ou PDF de la carte (facultatif)">
                  <input type="file" accept="application/pdf,image/*" onChange={(e) => setForm({ ...form, [m.id]: { ...f, file: e.target.files?.[0] ?? null } })} />
                </Field>
                <Btn small disabled={f.number.trim().length < 4} onClick={async () => {
                  try {
                    let path: string | null = null;
                    if (f.file) {
                      const ext = (f.file.name.split('.').pop() ?? 'jpg').toLowerCase().replace(/[^a-z0-9]/g, '');
                      path = `${orgId}/${m.id}/carte-${Date.now()}.${ext}`;
                      const up = await supabase.storage.from('pro-docs').upload(path, f.file, { contentType: f.file.type || 'image/jpeg' });
                      if (up.error) throw up.error;
                    }
                    await rpc('add_btp_card', { p_membership: m.id, p_number: f.number, p_expires_on: f.expires || null, p_document_path: path });
                    toast('Carte enregistrée'); setForm({ ...form, [m.id]: { number: '', expires: '', file: null } }); await cards.reload();
                  } catch (x) { setError(humanError(x)); }
                }}>Enregistrer</Btn>
              </details>
            )}
          </div>
        );
      })}
    </Card>
  );
}

/** Le salarié consulte sa carte BTP (§128). */
function MyBtpCard() {
  const s = useSession();
  const cards = useLoad(async () => {
    try { return (await must(supabase.from('btp_cards').select('*').eq('holder_id', s.userId!).neq('status', 'remplacee'))) as BtpCard[]; }
    catch { return []; }
  }, [s.userId]);
  const [error, setError] = useState<string | null>(null);
  if (!cards.data?.length) return null;
  return (
    <Card>
      <h3>Ma carte BTP</h3>
      <ErrorBox error={error} />
      {cards.data.map((c) => (
        <div key={c.id}>
          <p>N° {c.card_number}{c.expires_on ? ` · valable jusqu’au ${new Date(c.expires_on).toLocaleDateString('fr-FR')}` : ''}{' '}
            <Pill tone={BTP_STATUS[c.status][1]}>{BTP_STATUS[c.status][0]}</Pill></p>
          {c.document_path && <Btn small kind="secondary" onClick={() => openBtpFile(c.id, setError)}>Voir ma carte</Btn>}
        </div>
      ))}
      <p className="small muted">Enregistrée par votre employeur. Visible uniquement par vous et la direction de votre entreprise.</p>
    </Card>
  );
}
