export const STATUS_LABEL: Record<string, string> = {
  a_preparer: 'À préparer',
  planifie: 'Planifié',
  en_attente: 'En attente',
  autorise: 'Autorisé',
  en_cours: 'En cours',
  bloque: 'Bloqué',
  termine: 'Terminé',
  a_verifier: 'À vérifier',
  receptionne: 'Réceptionné',
};
export const STATUS_TONE: Record<string, string> = {
  a_preparer: 'grey', planifie: 'grey', en_attente: 'yellow', autorise: 'green', en_cours: 'blue',
  bloque: 'red', termine: 'green', a_verifier: 'yellow', receptionne: 'green',
};
export const GO_LABEL: Record<string, string> = {
  none: 'GO non demandé', requested: 'GO demandé', granted: 'GO accordé', refused: 'GO refusé',
};
export const GO_TONE: Record<string, string> = { none: 'grey', requested: 'yellow', granted: 'green', refused: 'red' };

export const KIND_LABEL: Record<string, string> = {
  releve: 'Relevé de cotes', plans: 'Plans', fabrication: 'Fabrication', livraison: 'Livraison', pose: 'Pose',
  reserve: 'Levée de réserve', maintenance: 'Maintenance', depannage: 'Dépannage', essais: 'Essais', autre: 'Autre',
};

export const ROLE_LABEL: Record<string, string> = {
  owner: 'Chef d’entreprise', admin: 'Chef d’entreprise (associé)', manager: 'Chargé d’affaires (chantiers attribués)', technician: 'Technicien', guest: 'Consultation (chantiers attribués)',
};

export const REPORT_CATEGORY: Record<string, string> = {
  chantier_non_pret: 'Chantier non prêt',
  acces_impossible: 'Accès impossible',
  materiel_manquant: 'Matériel manquant',
  defaut_technique: 'Défaut technique',
  erreur_dimensions: 'Erreur de dimensions',
  retard: 'Retard',
  danger: 'Danger',
  coactivite: 'Coactivité',
  zone_occupee: 'Zone occupée',
  stationnement: 'Stationnement',
  absence_autorisation: 'Absence d’autorisation',
  reserve: 'Réserve',
  conditions_travail: 'Conditions de travail',
  intemperies: 'Intempéries',
  autre: 'Autre',
};
export const URGENCY_LABEL: Record<string, string> = { basse: 'Basse', normale: 'Normale', haute: 'Haute', critique: 'Critique' };
export const REPORT_STATUS: Record<string, string> = { ouvert: 'Ouvert', pris_en_compte: 'Pris en compte', leve: 'Levé' };

export const PHOTO_CATEGORY: Record<string, string> = {
  avant: 'Avant', pendant: 'Pendant', apres: 'Après', anomalie: 'Anomalie', reserve: 'Réserve',
  securite: 'Sécurité', livraison: 'Livraison', reception: 'Réception',
};

export const BROADCAST_KIND: Record<string, string> = {
  information: 'Information', go: 'GO', consigne: 'Consigne', planning: 'Planning', alerte: 'Alerte',
  document: 'Document', compte_rendu: 'Compte rendu', demande: 'Demande',
};

export const PERMISSION_LABEL: Record<string, string> = {
  invite_members: 'Inviter des collaborateurs',
  manage_sites: 'Créer des chantiers',
  manage_jobs: 'Créer des affaires',
  assign_technicians: 'Affecter les techniciens',
  invite_partners: 'Inviter des partenaires',
  broadcast: 'Diffuser',
  validate_reports: 'Valider les rapports',
};

/** Date locale du téléphone au format AAAA-MM-JJ */
export function isoDay(d = new Date()): string {
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}
export function addDays(iso: string, n: number): string {
  const [y, m, d] = iso.split('-').map(Number);
  return isoDay(new Date(y, m - 1, d + n));
}
export function frDate(iso?: string | null): string {
  if (!iso) return '—';
  const [y, m, d] = iso.slice(0, 10).split('-').map(Number);
  return new Date(y, m - 1, d).toLocaleDateString('fr-FR', { weekday: 'short', day: 'numeric', month: 'short' });
}
export function frDateTime(ts?: string | null): string {
  if (!ts) return '—';
  return new Date(ts).toLocaleString('fr-FR', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
}
export function frTime(t?: string | null): string {
  return t ? t.slice(0, 5).replace(':', 'h') : '';
}
export function dayLabel(iso: string): string {
  const today = isoDay();
  if (iso === today) return 'Aujourd’hui';
  if (iso === addDays(today, 1)) return 'Demain';
  return frDate(iso);
}

/** Les 5 profils de l'application */
export type ProfileKey = 'admin' | 'chef' | 'charge_affaires' | 'secretaire' | 'technicien' | 'client' | 'fournisseur';
export const PROFILE_LABEL: Record<ProfileKey, string> = {
  admin: 'Administrateur WESHA',
  chef: 'Chef d’entreprise',
  charge_affaires: 'Chargé d’affaires',
  secretaire: 'Secrétariat',
  technicien: 'Technicien',
  client: 'Client',
  fournisseur: 'Fournisseur',
};
export const PROFILE_HINT: Record<ProfileKey, string> = {
  admin: 'Vous validez les entreprises et suivez toute la plateforme.',
  chef: 'Vous créez les chantiers, planifiez, affectez et accordez les GO.',
  charge_affaires: 'Vos chantiers attribués : planning, GO, matériel, plans et réserves.',
  secretaire: 'Les chantiers qui vous sont confiés, en consultation : planning, plans, documents.',
  technicien: 'Vos interventions du jour, les accès du chantier, vos photos.',
  client: 'Vous suivez l’avancement de vos chantiers et recevez les fins de travaux.',
  fournisseur: 'Vous retrouvez l’adresse, les accès et les consignes de livraison.',
};
export const PARTICIPANT_KIND_LABEL: Record<string, string> = {
  entreprise: 'Entreprise', client: 'Client', fournisseur: 'Fournisseur',
};

/** Liens d'itinéraire à partir d'un point GPS ou d'une adresse */
export function mapLinks(lat: number | null | undefined, lng: number | null | undefined, address: string) {
  if (lat != null && lng != null) {
    const q = `${lat},${lng}`;
    return {
      apple: `https://maps.apple.com/?daddr=${q}&q=${q}`,
      google: `https://www.google.com/maps/dir/?api=1&destination=${q}`,
      waze: `https://waze.com/ul?ll=${q}&navigate=yes`,
    };
  }
  if (!address) return null;
  const a = encodeURIComponent(address);
  return {
    apple: `https://maps.apple.com/?daddr=${a}`,
    google: `https://www.google.com/maps/dir/?api=1&destination=${a}`,
    waze: `https://waze.com/ul?q=${a}&navigate=yes`,
  };
}

/** Lit « 48.8566, 2.3522 » ou un lien Google Maps et renvoie [lat, lng] */
export function parseGps(text: string): [number, number] | null {
  const m = text.replace(/\s+/g, ' ').match(/(-?\d{1,2}(?:[.,]\d+)?)\s*[,; ]\s*(-?\d{1,3}(?:[.,]\d+)?)/);
  if (!m) return null;
  const lat = parseFloat(m[1].replace(',', '.'));
  const lng = parseFloat(m[2].replace(',', '.'));
  if (!(lat >= -90 && lat <= 90 && lng >= -180 && lng <= 180)) return null;
  return [Math.round(lat * 1e6) / 1e6, Math.round(lng * 1e6) / 1e6];
}

/** Statuts de vérification d'une entreprise (§121), calculés par le serveur. */
export type VerifStep = 'incomplete' | 'submitted' | 'in_review' | 'info_requested' | 'verified' | 'renewal_due' | 'rejected' | 'suspended';
export const VERIF_STEP_LABEL: Record<VerifStep, string> = {
  incomplete: 'Inscription incomplète',
  submitted: 'Demande déposée',
  in_review: 'Vérification en cours',
  info_requested: 'Justificatif complémentaire demandé',
  verified: 'Entreprise vérifiée',
  renewal_due: 'Vérification à renouveler',
  rejected: 'Demande refusée',
  suspended: 'Compte suspendu',
};
export const VERIF_STEP_TONE: Record<VerifStep, 'green' | 'yellow' | 'red' | 'grey'> = {
  incomplete: 'grey', submitted: 'yellow', in_review: 'yellow', info_requested: 'red',
  verified: 'green', renewal_due: 'yellow', rejected: 'red', suspended: 'red',
};

/** Fonctions professionnelles (§122). Elles adaptent l'interface et proposent
 *  un rôle minimal : elles ne donnent AUCUN droit par elles-mêmes. */
export type FunctionCode = 'dirigeant' | 'charge_affaires' | 'secretaire' | 'technicien';
export const FUNCTION_LABEL: Record<FunctionCode, string> = {
  dirigeant: 'Dirigeant', charge_affaires: 'Chargé d’affaires', secretaire: 'Secrétaire / assistant(e)', technicien: 'Technicien',
};
export const FUNCTION_TEMPLATE: Record<FunctionCode, { role: string; hint: string }> = {
  dirigeant: { role: 'admin', hint: 'Toute l’entreprise. À réserver aux associés ou cogérants.' },
  charge_affaires: { role: 'manager', hint: 'Uniquement les chantiers que vous lui attribuerez.' },
  secretaire: { role: 'guest', hint: 'Consultation des chantiers attribués. Ni matériel, ni validation, ni codes d’accès.' },
  technicien: { role: 'technician', hint: 'Uniquement ses interventions affectées.' },
};
