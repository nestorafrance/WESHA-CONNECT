# Registre des exigences — WESHA CONNECT

Version du registre : 2026-11-29 (v1). Tenu à jour à chaque livraison.

États : **envisagé** → **validé** (par le fondateur) → **développé** → **testé** (tests automatiques qui passent) → **déployé** (en ligne et utilisable).
Une exigence n'est « déployée » que si elle est réellement en ligne. Rien n'est simulé.

Base : base de données Supabase en ligne · Interface : application publiée sur Netlify.

| Réf. | Exigence (prompt maître) | État base | État interface | Preuve |
|---|---|---|---|---|
| AUTH-1 | Inscription, connexion | déployé | déployé | fonction `signup`, 6 comptes créés |
| AUTH-2 | Mot de passe oublié, e-mail vérifié | envisagé | envisagé | bloqué : aucun envoi d'e-mail configuré |
| AUTH-3 | MFA / passkeys | envisagé | envisagé | — |
| ORG-1 | WESHA SETUP : SIREN/SIRET source officielle, anti-doublon | déployé | déployé | `siret-lookup`, `create_organization` |
| ORG-2 | Vérification de l'entreprise (Kbis) | déployé | déployé | `submit_verification`, `decide_verification` |
| ORG-3 | Rôles, invitations, délégations datées et révocables | déployé | déployé | `rls_isolation.sql` |
| ORG-4 | Rôles cumulables configurables (BE, OPC, SPS…) | envisagé | envisagé | décision n° 4 |
| PROF-1 | Profils chef d'entreprise / technicien / client / fournisseur / administrateur | déployé | testé (non publié) | `rls_profiles.sql` (40 contrôles) + test en ligne |
| SITE-1 | Chantier partagé sans fusion des espaces | déployé | déployé | `rls_field.sql` |
| SITE-2 | Point GPS du chantier | déployé | testé (non publié) | `rls_profiles.sql` |
| SITE-3 | SMART CHANTIER bâtiment › niveau › face › ouvrage | envisagé | envisagé | lot 5 |
| INT-1 | Interventions, 4 dates, statuts, avancement, affectation | déployé | déployé | `rls_field.sql` |
| GO-1 | SMART GO : demande, accord, refus motivé, démarrage bloqué sans GO | déployé | déployé | `rls_field.sql` |
| PHOTO-1 | Photos privées, catégories, liens temporaires | déployé | déployé | 1 photo réelle en base |
| PHOTO-2 | Fin de travaux avec reportage photo, client prévenu | déployé | testé (non publié) | `rls_profiles.sql` + test en ligne |
| RES-1 | Réserves / signalements, blocage | déployé | déployé | `rls_field.sql` |
| MSG-1 | Messages chantier / interne, diffusions avec accusé | déployé | déployé | `rls_field.sql` |
| NOTIF-1 | Notifications dans l'application | déployé | déployé | — |
| NOTIF-2 | Push / e-mail / SMS, respect du repos | envisagé | envisagé | — |
| MAT-1 | Demande de matériel technicien + validation | déployé | testé (non publié) | `rls_material.sql` (21) + test en ligne |
| DOC-1 | PLAN CONTROL : versions archivées, publié ≠ bon pour exécution, alerte ciblée, aucune modification silencieuse | déployé | testé (non publié) | `rls_documents.sql` (29) + test en ligne 29/11 |
| REQ-1 | SMART REQUEST (demande technique structurée) | envisagé | envisagé | lot 4 |
| SPEC-1 | SMART SPEC (identité bâtiment) | envisagé | envisagé | lot 8 |
| GUEST-1 | Invités limités dans le temps | envisagé | envisagé | lot 7 |
| PILOT-1 | Matrice ascenseurs × niveaux | envisagé | envisagé | lot 6 |
| OPS-1 | Sauvegardes + restauration testée | envisagé | — | décision n° 1 (Supabase Pro) |
| OPS-2 | Publication automatique depuis GitHub | envisagé | — | liaison Netlify à faire |
| SEC-1 | Isolation entre entreprises vérifiée par tests | déployé | — | 186 contrôles locaux, scénarios rejoués sur la base en ligne |
| SEC-2 | Revue de sécurité indépendante | envisagé | — | avant données sensibles |
