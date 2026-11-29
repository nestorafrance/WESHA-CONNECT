import { useEffect, useState } from 'react';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, ErrorBox, Field, Pill, TopBar, toast, useLoad } from '../ui';
import { takePendingLink } from './Auth';
import { VERIF_STEP_LABEL, VERIF_STEP_TONE, type VerifStep } from '../lib/format';

interface Company {
  siren: string;
  siret: string | null;
  legal_name: string;
  display_name: string;
  legal_form: string;
  naf_code: string | null;
  admin_state: string | null;
  establishment_state: string | null;
  address: string | null;
  postal_code: string | null;
  city: string | null;
  is_head_office: boolean;
  directors_count: number;
  declarant_listed_as_director: boolean;
}
interface Trade { code: string; label_fr: string; category: string }

const CATEGORY_LABEL: Record<string, string> = {
  batiment: 'Bâtiment', conception: 'Conception et coordination', securite: 'Sécurité et prévention',
  commerce: 'Commerce et fabrication', transport: 'Transport', immobilier: 'Immobilier',
};

export function Welcome() {
  const s = useSession();
  return (
    <div className="page">
      <TopBar title="Bienvenue" />
      <Card>
        <h2>Bonjour {s.profile?.first_name || ''}</h2>
        <p>Votre compte est créé. Pour accéder aux chantiers, rattachez-le à une entreprise.</p>
      </Card>
      <Card onClick={() => go('/entreprise/nouvelle')}>
        <h3>Inscrire mon entreprise</h3>
        <p className="muted">Avec votre SIRET : WESHA retrouve vos informations officielles et vous propose votre métier.</p>
      </Card>
      <Card>
        <h3>Rejoindre une entreprise existante</h3>
        <p className="muted">
          Demandez à votre responsable de vous inviter depuis WESHA, puis ouvrez le lien reçu. Vous pouvez aussi faire une demande
          de rattachement après avoir saisi le SIRET de l’entreprise.
        </p>
      </Card>
      <Btn kind="ghost" onClick={() => s.signOut()}>Se déconnecter</Btn>
    </div>
  );
}

export function NewOrganization() {
  const s = useSession();
  const [q, setQ] = useState('');
  const [results, setResults] = useState<Company[] | null>(null);
  const [picked, setPicked] = useState<Company | null>(null);
  const [existing, setExisting] = useState<{ organization_id: string; legal_name: string } | null>(null);
  const [trades, setTrades] = useState<string[]>([]);
  const [primary, setPrimary] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [showAll, setShowAll] = useState(false);
  const allTrades = useLoad(async () => must(supabase.from('trades').select('code, label_fr, category').order('label_fr')) as Promise<Trade[]>, []);

  async function search(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    setResults(null);
    setPicked(null);
    try {
      const { data, error: err } = await supabase.functions.invoke('siret-lookup', { body: { q } });
      if (err) {
        let msg = 'Recherche impossible.';
        try {
          const ctx = (err as { context?: Response }).context;
          if (ctx) msg = (await ctx.json()).error ?? msg;
        } catch { /* défaut */ }
        throw new Error(msg);
      }
      setResults(data.results as Company[]);
      if ((data.results as Company[]).length === 0) setError('Aucune entreprise trouvée dans le répertoire officiel.');
    } catch (x) {
      setError(humanError(x));
    } finally {
      setBusy(false);
    }
  }

  async function pick(c: Company) {
    setPicked(c);
    setError(null);
    const ex = await rpc<{ organization_id: string; legal_name: string }[]>('find_organization_by_siren', { p_siren: c.siren });
    setExisting(ex[0] ?? null);
    const sugg = c.naf_code ? await rpc<{ trade_code: string }[]>('suggest_trades', { p_naf_code: c.naf_code }) : [];
    const codes = sugg.map((x) => x.trade_code);
    setTrades(codes);
    setPrimary(codes[0] ?? '');
  }

  async function create() {
    if (!picked) return;
    if (trades.length === 0) {
      setError('Choisissez au moins un métier.');
      return;
    }
    setBusy(true);
    try {
      const orgId = await rpc<string>('create_organization', {
        p_siren: picked.siren, p_legal_name: picked.legal_name, p_legal_form: picked.legal_form,
        p_naf_code: picked.naf_code, p_admin_state: picked.admin_state, p_siret: picked.siret,
        p_address: picked.address, p_postal_code: picked.postal_code, p_city: picked.city,
        p_trades: trades, p_primary_trade: primary || trades[0],
      });
      await s.reload();
      s.setCurrentOrg(orgId);
      toast('Entreprise créée');
      go('/entreprise/verification');
    } catch (x) {
      setError(humanError(x));
    } finally {
      setBusy(false);
    }
  }

  const tradeList = (allTrades.data ?? []) as Trade[];
  const grouped = Object.entries(CATEGORY_LABEL).map(([cat, label]) => [label, tradeList.filter((t) => t.category === cat)] as const);

  return (
    <div className="page">
      <TopBar title="Mon entreprise" backTo="/" />
      {!picked && (
        <Card>
          <h2>Recherche officielle</h2>
          <form onSubmit={search}>
            <Field label="SIRET, SIREN ou nom de l’entreprise" hint="Source : répertoire public des entreprises (data.gouv.fr).">
              <input inputMode="text" required value={q} onChange={(e) => setQ(e.target.value)} placeholder="Ex. 123 456 789 00012" />
            </Field>
            <button className="btn btn-primary" disabled={busy}>{busy ? 'Recherche…' : 'Rechercher'}</button>
          </form>
          <ErrorBox error={error} />
          {results?.map((c) => (
            <div key={c.siren + (c.siret ?? '')} className="result" role="button" onClick={() => void pick(c)}>
              <strong>{c.display_name}</strong>
              <span className="muted">SIREN {c.siren}{c.siret ? ` · SIRET ${c.siret}` : ''}</span>
              <span className="muted">{[c.address].filter(Boolean).join(' ')}</span>
              <span>
                <Pill>{c.naf_code ?? 'APE ?'}</Pill> <Pill>{c.legal_form}</Pill>{' '}
                {c.admin_state === 'C' && <Pill tone="red">Cessée</Pill>}
              </span>
            </div>
          ))}
        </Card>
      )}

      {picked && (
        <>
          <Card>
            <h2>{picked.display_name}</h2>
            <dl className="facts">
              <dt>SIREN</dt><dd>{picked.siren}</dd>
              <dt>SIRET</dt><dd>{picked.siret ?? '—'}{picked.is_head_office ? ' (siège)' : ''}</dd>
              <dt>Adresse</dt><dd>{picked.address ?? '—'}</dd>
              <dt>Forme</dt><dd>{picked.legal_form}</dd>
              <dt>Code APE</dt><dd>{picked.naf_code ?? '—'}</dd>
              <dt>État</dt><dd>{picked.admin_state === 'A' ? 'Active' : picked.admin_state === 'C' ? 'Cessée' : '—'}</dd>
            </dl>
            <p className="small muted">
              {picked.declarant_listed_as_director
                ? 'Votre nom figure parmi les dirigeants publics : c’est un indice, la vérification se fera sur Kbis.'
                : 'Votre nom n’apparaît pas parmi les dirigeants publics : un Kbis et un mandat du dirigeant seront demandés.'}
            </p>
            <Btn kind="ghost" small onClick={() => { setPicked(null); setExisting(null); }}>Changer d’entreprise</Btn>
          </Card>

          {existing ? (
            <Card>
              <h3>Entreprise déjà inscrite</h3>
              <p>{existing.legal_name} utilise déjà WESHA. Envoyez une demande de rattachement à ses administrateurs.</p>
              <ErrorBox error={error} />
              <Btn
                onClick={async () => {
                  try {
                    await rpc('request_join', { p_org: existing.organization_id });
                    toast('Demande envoyée');
                    go('/');
                  } catch (x) {
                    setError(humanError(x));
                  }
                }}
              >
                Demander à rejoindre
              </Btn>
            </Card>
          ) : (
            <Card>
              <h3>Vos métiers</h3>
              <p className="small muted">Proposés à partir du code APE, qui reste une indication : confirmez, retirez ou ajoutez.</p>
              <div className="chips">
                {trades.map((c) => {
                  const t = tradeList.find((x) => x.code === c);
                  return (
                    <button key={c} className={`chip ${primary === c ? 'on' : ''}`} onClick={() => setPrimary(c)}>
                      {primary === c ? '★ ' : ''}{t?.label_fr ?? c}
                      <span className="x" onClick={(e) => { e.stopPropagation(); setTrades(trades.filter((x) => x !== c)); }}>×</span>
                    </button>
                  );
                })}
              </div>
              <p className="small muted">★ = métier principal (touchez un métier pour le choisir).</p>
              <Btn kind="secondary" small onClick={() => setShowAll(!showAll)}>{showAll ? 'Masquer la liste' : 'Ajouter un métier'}</Btn>
              {showAll && grouped.map(([label, list]) => (
                <div key={label} className="trade-group">
                  <h4>{label}</h4>
                  <div className="chips">
                    {list.map((t) => (
                      <button key={t.code} className={`chip ${trades.includes(t.code) ? 'on' : ''}`}
                        onClick={() => setTrades(trades.includes(t.code) ? trades.filter((x) => x !== t.code) : [...trades, t.code])}>
                        {t.label_fr}
                      </button>
                    ))}
                  </div>
                </div>
              ))}
              <ErrorBox error={error} />
              <Btn disabled={busy || picked.admin_state === 'C'} onClick={create}>Créer l’espace entreprise</Btn>
            </Card>
          )}
        </>
      )}
    </div>
  );
}

type VerifReq = {
  id: string; status: string; created_at: string; decision_note: string | null;
  info_requested_at: string | null; info_request_note: string | null;
  document_date: string | null; representative_name: string | null; representative_quality: string | null;
};

async function uploadVerifDoc(orgId: string, file: File, prefix: string): Promise<string> {
  const ext = (file.name.split('.').pop() ?? 'pdf').toLowerCase().replace(/[^a-z0-9]/g, '');
  const path = `${orgId}/${prefix}-${Date.now()}.${ext}`;
  const up = await supabase.storage.from('verification-docs').upload(path, file, { contentType: file.type || 'application/pdf' });
  if (up.error) throw up.error;
  return path;
}

export function Verification() {
  const s = useSession();
  const org = s.current;
  const today = new Date().toISOString().slice(0, 10);
  const [file, setFile] = useState<File | null>(null);
  const [mandate, setMandate] = useState<File | null>(null);
  const [docDate, setDocDate] = useState('');
  const [repName, setRepName] = useState(`${s.profile?.first_name ?? ''} ${s.profile?.last_name ?? ''}`.trim());
  const [quality, setQuality] = useState<'dirigeant' | 'delegation'>('dirigeant');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const step = useLoad(async () => (org ? rpc<VerifStep | null>('org_verification_step', { p_org: org.organization_id }) : null), [org?.organization_id]);
  const reqs = useLoad(
    async () =>
      org
        ? (must(supabase.from('join_requests')
            .select('id, status, created_at, decision_note, info_requested_at, info_request_note, document_date, representative_name, representative_quality')
            .eq('organization_id', org.organization_id).eq('kind', 'verification').order('created_at', { ascending: false })) as Promise<VerifReq[]>)
        : [],
    [org?.organization_id],
  );
  useEffect(() => {
    if (org?.organizations.verification === 'verified') {
      const p = takePendingLink();
      if (p) go(p);
    }
  }, [org?.organizations.verification]);

  if (!org) return null;
  const st = step.data ?? null;
  const pending = (reqs.data ?? []).find((r) => r.status === 'pending');
  const last = (reqs.data ?? [])[0];
  const canSubmit = org.role === 'owner' && (st === 'incomplete' || st === 'rejected' || st === 'renewal_due') && !pending;
  const mustAnswer = org.role === 'owner' && st === 'info_requested' && pending;
  const reload = async () => { await Promise.all([reqs.reload(), step.reload(), s.reload()]); };

  return (
    <div className="page">
      <TopBar title="Vérification" backTo="/" />
      <Card>
        <h2>{org.organizations.legal_name}</h2>
        {st && <p><Pill tone={VERIF_STEP_TONE[st]}>{VERIF_STEP_LABEL[st]}</Pill></p>}
        {(st === 'incomplete' || st === 'submitted' || st === 'in_review') && (
          <p className="small">Vous pouvez préparer votre espace. Les chantiers, invitations et échanges avec d’autres entreprises
            s’ouvrent après la vérification par l’équipe WESHA.</p>
        )}
        {st === 'rejected' && last?.decision_note && <p className="small">Motif : {last.decision_note}</p>}
        {st === 'suspended' && <p className="small">L’accès aux chantiers est coupé. Contactez WESHA pour régulariser la situation.</p>}
        {st === 'renewal_due' && <p className="small">Votre vérification arrive à échéance : déposez un justificatif récent pour éviter la coupure.</p>}
        {pending && st !== 'info_requested' && (
          <p className="small">Demande transmise le {new Date(pending.created_at).toLocaleDateString('fr-FR')}
            {pending.representative_name ? ` par ${pending.representative_name}` : ''}. Un membre de l’équipe WESHA la vérifie à la main.</p>
        )}
        {org.role !== 'owner' && st !== 'verified' && <p className="small muted">Seul le dirigeant déclarant peut déposer les justificatifs.</p>}
      </Card>

      {mustAnswer && (
        <Card>
          <h3>Complément demandé</h3>
          <p className="warn">{pending!.info_request_note}</p>
          <Field label="Nouveau justificatif (facultatif)">
            <input type="file" accept="application/pdf,image/*" onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
          </Field>
          <Field label="Date du nouveau justificatif">
            <input type="date" max={today} value={docDate} onChange={(e) => setDocDate(e.target.value)} />
          </Field>
          <Field label="Mandat signé (si vous n’êtes pas dirigeant)">
            <input type="file" accept="application/pdf,image/*" onChange={(e) => setMandate(e.target.files?.[0] ?? null)} />
          </Field>
          <ErrorBox error={error} />
          <Btn disabled={busy || (!file && !mandate && !docDate)} onClick={async () => {
            setBusy(true); setError(null);
            try {
              const p = file ? await uploadVerifDoc(org.organization_id, file, 'justificatif') : null;
              const m = mandate ? await uploadVerifDoc(org.organization_id, mandate, 'mandat') : null;
              await rpc('answer_verification_request', {
                p_request: pending!.id, p_document_path: p, p_document_date: docDate || null,
                p_delegation_path: m, p_representative_quality: m ? 'delegation' : null,
              });
              toast('Complément envoyé'); await reload();
            } catch (x) { setError(humanError(x)); } finally { setBusy(false); }
          }}>Envoyer le complément</Btn>
        </Card>
      )}

      {canSubmit && (
        <Card>
          <h3>{st === 'renewal_due' ? 'Renouveler la vérification' : 'Justificatifs'}</h3>
          <p className="small">Extrait Kbis de moins de 3 mois (ou justificatif RNE / avis de situation INSEE si le Kbis ne s’applique pas).
            PDF ou photo. Ces documents restent dans un espace privé : seule l’équipe WESHA les voit, jamais les autres entreprises.</p>
          <Field label="Justificatif officiel">
            <input type="file" accept="application/pdf,image/*" onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
          </Field>
          <Field label="Date indiquée sur le justificatif">
            <input type="date" max={today} value={docDate} onChange={(e) => setDocDate(e.target.value)} />
          </Field>
          <Field label="Nom de la personne qui représente l’entreprise">
            <input value={repName} onChange={(e) => setRepName(e.target.value)} />
          </Field>
          <div className="kind-pick">
            <label><input type="radio" checked={quality === 'dirigeant'} onChange={() => setQuality('dirigeant')} /> Je suis dirigeant inscrit au registre</label>
            <label><input type="radio" checked={quality === 'delegation'} onChange={() => setQuality('delegation')} /> Je suis salarié, mandaté par le dirigeant</label>
          </div>
          {quality === 'delegation' && (
            <Field label="Mandat signé par le dirigeant">
              <input type="file" accept="application/pdf,image/*" onChange={(e) => setMandate(e.target.files?.[0] ?? null)} />
            </Field>
          )}
          <ErrorBox error={error} />
          <Btn disabled={busy || !file || !docDate || repName.trim().length < 3 || (quality === 'delegation' && !mandate)} onClick={async () => {
            if (!file) return;
            setBusy(true); setError(null);
            try {
              const p = await uploadVerifDoc(org.organization_id, file, 'justificatif');
              const m = quality === 'delegation' && mandate ? await uploadVerifDoc(org.organization_id, mandate, 'mandat') : null;
              await rpc('submit_verification', {
                p_org: org.organization_id, p_document_path: p, p_document_date: docDate,
                p_representative_name: repName.trim(), p_representative_quality: quality, p_delegation_path: m,
              });
              toast('Demande envoyée'); await reload();
            } catch (x) { setError(humanError(x)); } finally { setBusy(false); }
          }}>Envoyer pour vérification</Btn>
        </Card>
      )}
    </div>
  );
}
