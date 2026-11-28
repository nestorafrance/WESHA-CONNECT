# Journal des décisions techniques

| N° | Date | Décision | Raison | Validée par |
| --- | --- | --- | --- | --- |
| D1 | 27/11/2026 | Nouveau projet Supabase en région Europe ; l'ancien reste intact | Pas de modification des données existantes ; RLS existantes non vérifiées | Fondateur (« GO ») |
| D2 | 27/11/2026 | PWA d'abord (React + TypeScript), apps natives au stade MVP | Une seule base de code, test sur iPhone sans App Store | Fondateur (« GO ») |
| D3 | 27/11/2026 | Connexion par code e-mail, mot de passe en option | Simplicité terrain ; règle le problème de récupération | Fondateur (« GO ») |
| D4 | 27/11/2026 | Vérification manuelle du gérant (Kbis) par l'administrateur WESHA | Connaître un SIRET ne doit donner aucun droit | Fondateur (« GO ») |
| D5 | 27/11/2026 | 5 rôles fixes + fonctions libres ; délégations datées de 90 jours max | Simple en V1, extensible sans refonte | Fondateur (« GO ») |
| D6 | 27/11/2026 | Aucune donnée financière en V1 | Ce qui n'est pas stocké ne peut pas fuir | Fondateur (« GO ») |
| T1 | 27/11/2026 | Aucune écriture directe dans les tables sensibles : uniquement via fonctions serveur (RPC) qui vérifient les droits et journalisent | Empêche toute élévation de privilèges depuis l'application | Technique |
| T2 | 27/11/2026 | Jetons d'invitation stockés hachés (SHA-256), valables 7 jours, usage unique, liés à l'e-mail invité | Une invitation interceptée ne sert à rien | Technique |
| T3 | 27/11/2026 | Tests d'isolation A/B obligatoires sur GitHub avant toute mise en production | Le risque n° 1 est une fuite entre entreprises | Technique |
| T4 | 27/11/2026 | Codes APE : simple suggestion de métiers, toujours confirmée par l'utilisateur ; table compatible avec la future NAF 2025 | Le code APE ne prouve pas une qualification | Technique |
| T5 | 27/11/2026 | Pas d'extension pgcrypto ; jetons générés avec `gen_random_uuid()` (244 bits d'aléa) | Moins de dépendances | Technique |
| T6 | 27/11/2026 | Code et comptes au nom de WESHA (adresse dédiée), pas de l'entreprise actuelle | Transfert futur à la SAS | Fondateur (plan V1) |
