import { useEffect, useState } from 'react';
import { go } from '../lib/router';
import { useSession } from '../lib/session';
import { humanError, rpc, supabase } from '../lib/supabase';
import { Btn, Card, ErrorBox, Field, TopBar, toast } from '../ui';

const PENDING_KEY = 'wesha-pending-link';

/** Mémorise un lien d'invitation pour le reprendre après connexion */
export function rememberLink(hash: string) {
  try { localStorage.setItem(PENDING_KEY, hash); } catch { /* ignore */ }
}
export function takePendingLink(): string | null {
  try {
    const v = localStorage.getItem(PENDING_KEY);
    if (v) localStorage.removeItem(PENDING_KEY);
    return v;
  } catch {
    return null;
  }
}

export function Login() {
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    const { error: err } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
    setBusy(false);
    if (err) setError(humanError(err));
    else {
      const pending = takePendingLink();
      go(pending ?? '/');
    }
  }

  return (
    <div className="auth">
      <div className="auth-brand">
        <img src="/icon-180.png" alt="" width={72} height={72} />
        <div className="brand">wesha<span className="dot">.</span></div>
        <div className="sub">CONNECT</div>
        <p className="tagline">Tout commence sur le terrain.</p>
      </div>
      <Card>
        <h2>Connexion</h2>
        <form onSubmit={submit}>
          <Field label="Adresse e-mail">
            <input type="email" autoComplete="username" inputMode="email" required value={email} onChange={(e) => setEmail(e.target.value)} />
          </Field>
          <Field label="Mot de passe">
            <input type="password" autoComplete="current-password" required value={password} onChange={(e) => setPassword(e.target.value)} />
          </Field>
          <ErrorBox error={error} />
          <button className="btn btn-primary" type="submit" disabled={busy}>{busy ? 'Connexion…' : 'Se connecter'}</button>
        </form>
        <button className="btn btn-ghost" onClick={() => go('/inscription')}>Créer un compte</button>
        <p className="small muted">
          Mot de passe oublié ? Pendant le pilote, demandez une réinitialisation à l’administrateur WESHA.
        </p>
      </Card>
      <p className="small muted center">Version pilote · Données de démonstration fictives</p>
    </div>
  );
}

export function Signup({ presetEmail }: { presetEmail?: string }) {
  const [f, setF] = useState({ first_name: '', last_name: '', email: presetEmail ?? '', phone: '', password: '', website: '' });
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const set = (k: keyof typeof f) => (e: React.ChangeEvent<HTMLInputElement>) => setF({ ...f, [k]: e.target.value });

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      const { data, error: err } = await supabase.functions.invoke('signup', { body: f });
      if (err) {
        let msg = 'Création du compte impossible.';
        try {
          const ctx = (err as { context?: Response }).context;
          if (ctx) msg = (await ctx.json()).error ?? msg;
        } catch { /* message par défaut */ }
        throw new Error(msg);
      }
      if (!data?.ok) throw new Error(data?.error ?? 'Création du compte impossible.');
      const { error: e2 } = await supabase.auth.signInWithPassword({ email: f.email.trim().toLowerCase(), password: f.password });
      if (e2) throw e2;
      toast('Compte créé');
      go(takePendingLink() ?? '/');
    } catch (x) {
      setError(humanError(x));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="auth">
      <TopBar title="Créer un compte" backTo="/connexion" />
      <Card>
        <p className="muted">Votre compte est personnel : il vous suit si vous changez d’entreprise.</p>
        <form onSubmit={submit}>
          <div className="row2">
            <Field label="Prénom"><input required autoComplete="given-name" value={f.first_name} onChange={set('first_name')} /></Field>
            <Field label="Nom"><input required autoComplete="family-name" value={f.last_name} onChange={set('last_name')} /></Field>
          </div>
          <Field label="Adresse e-mail"><input type="email" required autoComplete="email" value={f.email} onChange={set('email')} /></Field>
          <Field label="Téléphone (facultatif)"><input type="tel" autoComplete="tel" value={f.phone} onChange={set('phone')} /></Field>
          <Field label="Mot de passe" hint="10 caractères minimum, lettres et chiffres.">
            <input type="password" required minLength={10} autoComplete="new-password" value={f.password} onChange={set('password')} />
          </Field>
          <input className="hp" tabIndex={-1} autoComplete="off" value={f.website} onChange={set('website')} aria-hidden />
          <ErrorBox error={error} />
          <button className="btn btn-primary" type="submit" disabled={busy}>{busy ? 'Création…' : 'Créer mon compte'}</button>
        </form>
        <p className="small muted">
          En créant un compte, vous participez au pilote WESHA CONNECT. N’enregistrez pas de données confidentielles avant la fin des tests.
        </p>
      </Card>
    </div>
  );
}

/** Lien d'invitation d'un collaborateur : #/invitation?t=…&e=… */
export function AcceptMemberInvitation({ token, email }: { token: string; email: string }) {
  const s = useSession();
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    if (!s.session) rememberLink(`/invitation?t=${token}&e=${encodeURIComponent(email)}`);
  }, [s.session, token, email]);

  if (!s.session) {
    return (
      <div className="auth">
        <TopBar title="Invitation" />
        <Card>
          <h2>Vous êtes invité sur WESHA CONNECT</h2>
          <p>Créez votre compte avec l’adresse <strong>{email || 'indiquée dans l’invitation'}</strong>, ou connectez-vous si vous en avez déjà un.</p>
          <Btn onClick={() => go(`/inscription?e=${encodeURIComponent(email)}`)}>Créer mon compte</Btn>
          <Btn kind="ghost" onClick={() => go('/connexion')}>J’ai déjà un compte</Btn>
        </Card>
      </div>
    );
  }
  return (
    <div className="page">
      <TopBar title="Invitation" backTo="/" />
      <Card>
        <h2>Rejoindre l’entreprise</h2>
        <p>Connecté en tant que <strong>{s.email}</strong>.</p>
        <ErrorBox error={error} />
        <Btn
          onClick={async () => {
            try {
              const orgId = await rpc<string>('accept_invitation', { p_token: token });
              await s.reload();
              s.setCurrentOrg(orgId);
              toast('Bienvenue dans l’équipe');
              go('/');
            } catch (e) {
              setError(humanError(e));
            }
          }}
        >
          Accepter l’invitation
        </Btn>
      </Card>
    </div>
  );
}

/** Lien d'invitation d'une entreprise partenaire sur un chantier */
export function AcceptSiteInvitation({ token }: { token: string }) {
  const s = useSession();
  const [peek, setPeek] = useState<{ site_name: string; inviter_org: string; role_label: string; valid: boolean; kind?: string } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const eligible = s.memberships.filter((m) => ['owner', 'admin', 'manager'].includes(m.role) && m.organizations.verification === 'verified');
  const [org, setOrg] = useState<string>('');

  useEffect(() => {
    if (!s.session) {
      rememberLink(`/chantier-invitation?t=${token}`);
      return;
    }
    rpc<{ site_name: string; inviter_org: string; role_label: string; valid: boolean; kind?: string }[]>('peek_site_invitation', { p_token: token })
      .then((r) => setPeek(r[0] ?? null))
      .catch((e) => setError(humanError(e)));
  }, [s.session, token]);

  useEffect(() => {
    if (!org && eligible[0]) setOrg(eligible[0].organization_id);
  }, [eligible, org]);

  if (!s.session) {
    return (
      <div className="auth">
        <TopBar title="Invitation chantier" />
        <Card>
          <h2>Votre entreprise est invitée sur un chantier</h2>
          <p>Connectez-vous ou créez votre compte, puis inscrivez votre entreprise si ce n’est pas déjà fait.</p>
          <Btn onClick={() => go('/inscription')}>Créer mon compte</Btn>
          <Btn kind="ghost" onClick={() => go('/connexion')}>J’ai déjà un compte</Btn>
        </Card>
      </div>
    );
  }
  return (
    <div className="page">
      <TopBar title="Invitation chantier" backTo="/" />
      <Card>
        {peek ? (
          <>
            <h2>{peek.site_name}</h2>
            <p>
              <strong>{peek.inviter_org}</strong> invite votre organisation en tant que <strong>{peek.role_label}</strong>
              {peek.kind === 'client' ? ' (client : vous suivrez l’avancement et recevrez les fins de travaux)'
                : peek.kind === 'fournisseur' ? ' (fournisseur : vous verrez l’accès et les consignes de livraison)' : ''}.
            </p>
            {!peek.valid && <p className="error">Cette invitation a expiré ou a déjà été utilisée.</p>}
          </>
        ) : (
          !error && <p>Vérification de l’invitation…</p>
        )}
        {eligible.length === 0 ? (
          <p className="warn">
            Pour accepter, vous devez être responsable d’une entreprise vérifiée sur WESHA.{' '}
            <a href="#/entreprise/nouvelle" onClick={() => rememberLink(`/chantier-invitation?t=${token}`)}>Inscrire mon entreprise</a>
          </p>
        ) : (
          <>
            {eligible.length > 1 && (
              <Field label="Entreprise">
                <select value={org} onChange={(e) => setOrg(e.target.value)}>
                  {eligible.map((m) => <option key={m.organization_id} value={m.organization_id}>{m.organizations.legal_name}</option>)}
                </select>
              </Field>
            )}
            <ErrorBox error={error} />
            <Btn
              disabled={!peek?.valid}
              onClick={async () => {
                try {
                  const siteId = await rpc<string>('accept_site_invitation', { p_token: token, p_org: org });
                  s.setCurrentOrg(org);
                  toast('Chantier ajouté');
                  go(`/chantier/${siteId}`);
                } catch (e) {
                  setError(humanError(e));
                }
              }}
            >
              Rejoindre le chantier
            </Btn>
          </>
        )}
      </Card>
    </div>
  );
}
