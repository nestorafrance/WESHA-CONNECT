import { createClient } from '@supabase/supabase-js';

// Valeurs PUBLIQUES (clé « publishable »). La sécurité repose sur les règles
// de la base (RLS + fonctions serveur), jamais sur cette clé.
const url = import.meta.env.VITE_SUPABASE_URL as string | undefined;
const key = import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY as string | undefined;

export const configError =
  !url || !key
    ? 'Configuration manquante : VITE_SUPABASE_URL et VITE_SUPABASE_PUBLISHABLE_KEY.'
    : key.startsWith('sb_secret_') || key.includes('service_role')
      ? 'Clé secrète détectée dans l’application : refus de démarrer.'
      : null;

export const supabase = createClient(url ?? 'https://invalid.supabase.co', key ?? 'missing', {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: false, storageKey: 'wesha-auth' },
});

export const environment = (import.meta.env.VITE_WESHA_ENV as string | undefined) ?? 'local';

const MESSAGES: Record<string, string> = {
  EMPTY_SURVEY: 'Rien à enregistrer : saisissez au moins une cote, une photo ou un dessin.',
  INVALID_FIELD: 'Cette cote n’est pas autorisée à cet endroit.',
  INVALID_VALUE: 'Une cote doit être un nombre.',
  'duplicate key': 'Cet élément existe déjà.',
  FORBIDDEN: 'Action non autorisée pour votre rôle.',
  NOT_AUTHENTICATED: 'Session expirée : reconnectez-vous.',
  ORG_EXISTS: 'Cette entreprise est déjà inscrite sur WESHA.',
  ORG_CEASED: 'Cette entreprise est indiquée comme cessée dans le répertoire officiel.',
  TOO_MANY_PENDING: 'Trop d’entreprises en attente créées aujourd’hui.',
  ALREADY_VERIFIED: 'Cette entreprise est déjà vérifiée.',
  INVALID_DOCUMENT_PATH: 'Document invalide.',
  INVALID_REQUEST: 'Cette demande n’est plus en attente.',
  ALREADY_MEMBER: 'Vous faites déjà partie de cette entreprise.',
  ROLE_NOT_ALLOWED: 'Vous ne pouvez pas attribuer ce rôle.',
  INVALID_INVITATION: 'Invitation invalide, expirée ou déjà utilisée.',
  EMAIL_MISMATCH: 'Cette invitation a été envoyée à une autre adresse e-mail.',
  CANNOT_CHANGE_OWN_ROLE: 'Vous ne pouvez pas modifier votre propre rôle.',
  LAST_OWNER: 'L’entreprise doit garder au moins un propriétaire.',
  INVALID_MEMBERSHIP: 'Collaborateur introuvable ou déjà révoqué.',
  INVALID_MANAGER: 'Responsable invalide.',
  CANNOT_DELEGATE_TO_SELF: 'Vous ne pouvez pas vous déléguer un droit.',
  MAX_90_DAYS: 'Une délégation ne peut pas dépasser 90 jours.',
  NOT_MEMBER: 'Vous ne faites pas partie de cette entreprise.',
  NOT_ALLOWED_TODAY: 'Codes accessibles uniquement le jour de votre intervention.',
  INVALID_GO_DECIDER: 'L’entreprise qui donne le GO doit participer au chantier.',
  INVALID_JOB: 'Affaire invalide.',
  NOT_FOUND: 'Élément introuvable.',
  NO_ITEM: 'Ajoutez au moins un article à la demande.',
  GPS_INCOMPLETE: 'Le point GPS doit contenir une latitude et une longitude.',
  BLOCKED_NEEDS_MANAGER: 'Intervention bloquée : seul un responsable peut lever le blocage.',
  GO_REQUIRED: 'Le GO n’a pas été accordé : impossible de démarrer.',
  GO_NOT_REQUIRED: 'Cette intervention ne demande pas de GO.',
  GO_ALREADY_REQUESTED: 'Le GO a déjà été demandé.',
  GO_ALREADY_GRANTED: 'Le GO est déjà accordé.',
  NO_PENDING_GO: 'Aucune demande de GO en attente.',
  REASON_REQUIRED: 'Indiquez le motif du refus.',
  INVALID_INTERVENTION: 'Intervention invalide pour ce chantier.',
  INVALID_STATUS: 'Cette action n’est plus possible à ce stade.',
  INVALID_PROGRESS: 'Avancement invalide.',
  FILE_NOT_FOUND: 'La photo n’a pas été reçue. Réessayez.',
  NO_RECIPIENT: 'Choisissez au moins un destinataire.',
  RECIPIENT_NOT_ON_SITE: 'Un destinataire ne participe pas au chantier.',
  DOCUMENT_DATE_REQUIRED: 'Indiquez la date du justificatif.',
  DOCUMENT_TOO_OLD: 'Le justificatif a plus de 3 mois : demandez un extrait récent.',
  INVALID_DATE: 'Date invalide.',
  REPRESENTATIVE_REQUIRED: 'Indiquez qui représente l’entreprise et à quel titre.',
  DELEGATION_REQUIRED: 'Si vous n’êtes pas dirigeant, joignez le mandat signé par le dirigeant.',
  ALREADY_PENDING: 'Une demande est déjà en cours d’examen.',
  ORG_SUSPENDED: 'Compte suspendu : contactez WESHA.',
  CONFLICT_OF_INTEREST: 'Vous êtes membre de cette entreprise : un autre administrateur WESHA doit la traiter.',
  CHECKLIST_INCOMPLETE: 'Cochez tous les points de contrôle avant de valider.',
  INFO_PENDING: 'Un complément a été demandé : attendez la réponse de l’entreprise.',
  SELF_ASSIGN_FORBIDDEN: 'Vous ne pouvez pas vous attribuer vous-même une fonction ou un chantier.',
  INVALID_FUNCTION: 'Fonction inconnue.',
  CONSENT_REQUIRED: 'Cochez la case d’accord pour afficher votre photo.',
  INVALID_VISIBILITY: 'Choix de visibilité invalide.',
  CARD_NUMBER_REQUIRED: 'Indiquez le numéro de la carte BTP.',
  CARD_EXPIRED: 'Cette carte BTP est expirée.',
  INFO_MISSING: 'Demande incomplète (ancienne version) : demandez un complément.',
};

export function humanError(e: unknown): string {
  const raw =
    typeof e === 'string' ? e : e && typeof e === 'object' && 'message' in e ? String((e as { message: unknown }).message) : '';
  for (const code of Object.keys(MESSAGES)) if (raw.includes(code)) return MESSAGES[code];
  if (/invalid login credentials/i.test(raw)) return 'E-mail ou mot de passe incorrect.';
  if (/failed to fetch|network/i.test(raw)) return 'Pas de connexion au serveur. Vérifiez le réseau.';
  if (/row-level security/i.test(raw)) return 'Accès refusé.';
  return raw || 'Une erreur est survenue.';
}

/** Appel d'une fonction serveur ; lève une erreur lisible en français. */
export async function rpc<T = unknown>(fn: string, args: Record<string, unknown> = {}): Promise<T> {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw new Error(humanError(error));
  return data as T;
}

/** Lecture d'une table ; lève une erreur lisible. */
export async function must<T>(p: PromiseLike<{ data: T | null; error: unknown }>): Promise<T> {
  const { data, error } = await p;
  if (error) throw new Error(humanError(error));
  return data as T;
}
