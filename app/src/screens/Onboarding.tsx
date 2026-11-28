import { useEffect, useState } from 'react';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { humanError, must, rpc, supabase } from '../lib/supabase';
import { Btn, Card, ErrorBox, Field, Pill, TopBar, toast, useLoad } from '../ui';
import { takePendingLink } from './Auth';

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

export function Verification() {
  const s = useSession();
  const org = s.current;
  const [file, setFile] = useState<File | null>(null);
  const [error, setError] = useState<string | null>(null);
  const reqs = useLoad(
    async () =>
      org
        ? (must(supabase.from('join_requests').select('id, status, created_at, decision_note').eq('organization_id', org.organization_id)
            .eq('kind', 'verification').order('created_at', { ascending: false })) as Promise<{ id: string; status: string; created_at: string; decision_note: string | null }[]>)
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
  const v = org.organizations.verification;
  const pending = (reqs.data ?? []).find((r) => r.status === 'pending');
  const last = (reqs.data ?? [])[0];

  return (
    <div className="page">
      <TopBar title="Vérification" backTo="/" />
      <Card>
        <h2>{org.organizations.legal_name}</h2>
        {v === 'verified' && <p><Pill tone="green">Entreprise vérifiée</Pill></p>}
        {v === 'pending' && (
          <p>
            <Pill tone="yellow">En attente de vérification</Pill> Vous pouvez préparer votre espace. Les invitations, chantiers
            partagés et diffusions s’ouvrent après vérification.
          </p>
        )}
        {v === 'rejected' && <p><Pill tone="red">Vérification refusée</Pill> {last?.decision_note}</p>}
      </Card>
      {v !== 'verified' && org.role === 'owner' && (
        <Card>
          <h3>Justificatif</h3>
          {pending ? (
            <p>Votre Kbis a été transmis le {new Date(pending.created_at).toLocaleDateString('fr-FR')}. L’équipe WESHA le vérifie.</p>
          ) : (
            <>
              <p className="small">
                Déposez un extrait Kbis de moins de 3 mois (ou l’avis de situation INSEE pour un entrepreneur individuel). Si vous
                n’êtes pas dirigeant, joignez aussi un mandat signé. PDF ou photo.
              </p>
              <input type="file" accept="application/pdf,image/*" onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
              <ErrorBox error={error} />
              <Btn
                disabled={!file}
                onClick={async () => {
                  if (!file) return;
                  try {
                    const ext = (file.name.split('.').pop() ?? 'pdf').toLowerCase().replace(/[^a-z0-9]/g, '');
                    const path = `${org.organization_id}/kbis-${Date.now()}.${ext}`;
                    const up = await supabase.storage.from('verification-docs').upload(path, file, { contentType: file.type || 'application/pdf' });
                    if (up.error) throw up.error;
                    await rpc('submit_verification', { p_org: org.organization_id, p_document_path: path });
                    toast('Justificatif envoyé');
                    await reqs.reload();
                  } catch (x) {
                    setError(humanError(x));
                  }
                }}
              >
                Envoyer pour vérification
              </Btn>
            </>
          )}
        </Card>
      )}
    </div>
  );
}
