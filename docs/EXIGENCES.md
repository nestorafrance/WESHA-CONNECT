# Registre des exigences — WESHA CONNECT

Version du registre : 2026-11-29 (v10 — lot L1 relevés, §134 à §137 ; migrations 1 à 14 en ligne). Risques : voir `REGISTRE-RISQUES.md`. Tenu à jour à chaque livraison.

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
| SEC-1 | Isolation entre entreprises vérifiée par tests | déployé | — | 399 contrôles locaux ; chaque lot rejoué sur la base en ligne, scénarios rejoués sur la base en ligne |
| SEC-2 | Revue de sécurité indépendante | envisagé | — | avant données sensibles |
| BP-1 | §118 Refus d'accès par défaut ; un élément « partagé » n'est visible que du donneur d'ordre, du décideur du GO et du client (plus des autres entreprises du chantier) | déployé | — | migration 8 `business_protect`, test `business_protect.sql` |
| BP-2 | §118 Test H-Creation / concurrent / client commun / donneur d'ordre / fournisseur : balayage de toutes les tables, fichiers, URL directe, API, identifiant modifié | déployé | — | 41 contrôles, passés en local et en ligne (transaction annulée, 0 trace) |
| BP-3 | §118 Le fournisseur ne remonte pas aux autres affaires de l'entreprise | déployé | — | test BP-2 |
| BP-4 | §118 Journal d'intervention interne à l'entreprise ; les tiers ne voient que les changements de statut | déployé | à vérifier | fuite corrigée (intitulé de demande de matériel visible du client) |
| BP-5 | §118 Révocation : plus aucun accès, diffusions et notifications masquées (conservées en base) | déployé | — | test BP-2, section 5 |
| BP-6 | §118 Exports, mode hors ligne, notifications push : mêmes règles | envisagé | — | à tester quand ces fonctions existeront |
| OFF-1 | §115 Hors ligne : file d'attente persistante (IndexedDB), identifiants uniques, états visibles, jamais « transmis » si local | envisagé | envisagé | prochain lot |
| GPS-1 | §116 Création de chantier par coordonnées GPS | déployé | développé | migration 5 (interface non publiée) |
| GPS-2 | §116 Liens Google Maps, Waze, Apple Plans | — | développé | `mapLinks` (interface non publiée) |
| GPS-3 | §116 Lien Google/Waze collé, point sur carte | envisagé | envisagé | lot GPS et base vie |
| GPS-4 | §116 Points d'intérêt (entrées, parking, livraison, base vie…) avec photo, consignes, horaires | envisagé | envisagé | lot GPS et base vie |
| BV-1 | §117 Fiche des conditions d'accueil (équipements, statut disponible / indisponible / non renseigné / hors service) | envisagé | envisagé | lot GPS et base vie |
| BV-2 | §117 Signalements d'accueil avec suivi, sans suivi des salariés | envisagé | envisagé | lot GPS et base vie |
| VB-1 | §121 SIRET obligatoire et données officielles SIRENE | déployé | déployé | fonction `siret-lookup` |
| VB-2 | §121 Justificatif de moins de 3 mois, représentant, mandat si délégation | déployé | développé | migration 9, test `verified_business.sql` |
| VB-3 | §121 8 statuts de vérification | déployé | développé | `org_verification_step` |
| VB-4 | §121 Contrôle humain : prise en charge, liste de points obligatoire, complément, refus motivé | déployé | développé | migration 9 |
| VB-5 | §121 Aucun accès aux affaires réelles avant vérification, après suspension ou à l'échéance | déployé | — | test : chef et technicien coupés, donneur d'ordre intact |
| VB-6 | §121 Doublons, usurpation, invitations frauduleuses, élévation de privilèges | déployé | — | 63 contrôles, passés en local et en ligne |
| VB-7 | §121 Administrateur WESHA sans conflit d'intérêt (fondateur compris) | déployé | développé | `CONFLICT_OF_INTEREST` |
| VB-8 | §121 Renouvellement annuel, statut « à renouveler » à 30 jours | déployé | développé | échéance un an |
| VB-9 | §121 Suspension et rétablissement motivés, notifiés, journalisés | déployé | développé | depuis la fiche d'une demande traitée |
| VB-10 | §121 V2 : OCR, RNE automatique, contrôles périodiques, groupes, qualifications et assurances | envisagé | envisagé | V2 |
| VB-11 | §121 V3 : SSO / SAML / SCIM, international | envisagé | envisagé | V3 |
| TS-1 | §119 Registre des risques et des mesures réellement déployées | — | — | `docs/REGISTRE-RISQUES.md` |
| TS-2 | §119 Double authentification (administrateurs d'abord) | envisagé | envisagé | **bloquant avant données réelles** |
| TS-3 | §119 Sauvegardes et restauration testée | envisagé | — | **bloquant** : offre Supabase Pro |
| TS-4 | §119 Procédure d'incident (RGPD 72 h) | envisagé | — | à rédiger |
| TS-5 | §119 Trust Center (sessions, appareils, partages, alertes) | envisagé | envisagé | après V1 |
| ST-1 | §120 Couche terrain complémentaire des ERP (pas d'ERP complet en V1) | validé | — | cadre du backlog |
| ST-2 | §120 Modules activables par entreprise, noyau commun sans migration destructive | envisagé | envisagé | à concevoir avant le 2e module payant |
| ST-3 | §120 WESHA BRIDGE (API, imports/exports, webhooks), source de référence par donnée | envisagé | envisagé | phase 6 |
| SP-1 | §122 Chargé d'affaires limité aux chantiers attribués (affaires, interventions, matériel, plans, alertes) | déployé | développé | migration 10, test `smart_profile.sql` rejoué en ligne |
| SP-2 | §122 Secrétaire : consultation des chantiers attribués, aucune écriture, ni matériel ni codes | déployé | développé | idem |
| SP-3 | §122 Fonction et métier séparés des droits ; changement historisé ; jamais par soi-même | déployé | développé | `set_member_function` |
| SP-4 | §122 Invitation préparée (nom, fonction, métier, droits minimaux proposés) | déployé | développé | `invite_member` v2 |
| SP-5 | §122 Attribution / retrait des chantiers par le dirigeant, historisés | déployé | développé | onglet « Chantiers attribués » |
| SP-6 | §122 V2 : fonctions personnalisées, BE, livreurs, SPS, SSIAP, multi-agences ; V3 : SSO, SCIM | envisagé | envisagé | — |
| SSD-1 | §123 Structure V1 des références produits, documents techniques et bibliothèques privées | envisagé | — | à concevoir avec le module catalogues ; configurateur et IA plus tard |
| TRF-1 | §124 V1 : déclaration interne des restrictions de circulation (GPS, horaires, photos, documents, notifications) | envisagé | envisagé | V2 collectivités, V3 Waze / Google (intégrations officielles uniquement) |
| CF-1 | §125 V1 : fiche base vie (équipements disponible / indisponible / non renseigné), GPS, liens de recherche cartographique | envisagé | envisagé | regroupé avec GPS-4, BV-1, BV-2 |
| SA-1 | §126 V1 : fiche d'accès (entrées, véhicules, hauteurs, parkings, transports, statut autorisé / interdit / recommandé / sur autorisation) | envisagé | envisagé | regroupé avec GPS-4, BV-1 ; aucun suivi des trajets |
| ID-1 | §127 Photo de profil facultative, initiales sinon | déployé | développé | migration 11, test `profile_photo.sql` rejoué en ligne |
| ID-2 | §127 Accord explicite, daté, révocable ; usage extérieur (badges) : accord distinct, refusé par défaut | déployé | développé | `set_profile_photo`, `set_photo_privacy` |
| ID-3 | §127 Visibilité choisie (moi / entreprise / chantiers), jamais publique, sans exception pour dirigeant ni admin | déployé | développé | `can_see_profile_photo` |
| ID-4 | §127 Retrait immédiat ; ancien collègue sans accès ; fichier effaçable par la personne | déployé | développé | test |
| ID-5 | §127 Métadonnées (GPS) retirées | — | développé | réencodage dans le téléphone ; non vérifiable par le serveur |
| ID-6 | §127 Affichage dans plannings, messages, interventions, organigrammes | envisagé | partiel | équipe et profil seulement pour l'instant |
| ID-7 | §128 Inscription des salariés sans pièce d'identité, sécurité sociale, nationalité, domicile, salaire ni santé | testé (local) | déployé | aucune colonne de ce type (contrôlé par test) |
| BTP-1 | §128 Carte BTP seulement si le salarié y est soumis (choix de l'employeur) | déployé | développé | migration 12, test `btp_card.sql` rejoué en ligne |
| BTP-2 | §128 Enregistrée par l'employeur, consultée par le salarié ; « déposée » ≠ « vérifiée » ; remplacement historisé | déployé | développé | `add_btp_card`, `verify_btp_card` |
| BTP-3 | §128 Espace privé ; ni collègues, ni chargés d'affaires, ni autres entreprises ; ancien employeur coupé | déployé | développé | test |
| BTP-4 | §128 Ouverture du fichier par l'employeur journalisée et limitée à 5 minutes (contrôle par la base) | déployé | développé | `open_btp_card` |
| BTP-5 | §128 Vérification officielle automatique ; consultation hors ligne chiffrée | envisagé | envisagé | dépend d'un accès officiel et du lot hors ligne |
| SEC-ACC-1 | §129 V1 : exigences configurables par chantier sensible, demandes de justificatifs, statuts, liens vers les portails externes | envisagé | envisagé | lot à part ; pièces d'identité jamais demandées à l'inscription |
| SEC-ACC-2 | §129 V2 : transmission sécurisée des pièces, après audit | envisagé | — | — |
| OFF-2 | §115/§130 Coffre local chiffré (AES-GCM, clé non exportable), lié au compte, durée limitée, copie modifiée refusée, effacé à la déconnexion | — | testé | `offlineCore.ts`, 14 tests (`npm test`) dont un témoin d'échec |
| OFF-3 | §130 V1 Carte BTP hors ligne : références, état, date du dernier contrôle, date de la copie ; jamais présentée comme officielle ni actuelle | — | testé | test navigateur réseau coupé (`test/e2e_offline.py`), 13 contrôles |
| OFF-4 | §130 V1 Informations d'accès des chantiers des 3 prochains jours hors ligne (adresse, GPS, accès, horaires, sécurité) ; codes d'accès jamais copiés | — | testé | idem ; copie faite au démarrage et au retour du réseau |
| OFF-5 | §115 File d'attente des actions hors ligne (photos, statuts, signalements) avec états visibles | envisagé | envisagé | prochain lot ; aujourd'hui rien n'est envoyé hors ligne et l'écran le dit |
| OFF-6 | §130 V2 Badges signés et lecteurs autonomes ; V3 portiques | envisagé | — | après audit cryptographique |
| DLV-1 | §131 Véhicules motorisés de livraison : âge strictement inférieur à 5 ans, alertes à 6 mois / 3 mois / 30 jours, plus de nouvelle mission à l'échéance (mission en cours non interrompue, compte du livreur jamais désactivé) | envisagé | envisagé | module WESHA DELIVERY (phase 3) ; examen juridique de proportionnalité avant ouverture |
| DLV-2 | §131 Fiche véhicule, justificatifs privés (jamais montrés aux clients), contrôle humain (OCR ≠ validation), multi-véhicules, signalement de panne | envisagé | envisagé | idem |
| DLV-3 | §132 Vélos, VAE, vélos cargo : aucune condition ni question d'âge, aucune expiration ; formulaire adapté à la catégorie | envisagé | envisagé | idem |
| WX-1 | §133 V1 Météo par chantier (GPS), prévisions 4 jours sur les heures de chantier ; source, heure de mise à jour et incertitude affichées ; rien d'inventé | — | développé | `weatherCore.ts`, 11 tests ; interface non publiée |
| WX-2 | §133 Niveaux internes : bleu « information », jaune « à surveiller » (repères généraux affichés comme tels) ; rouge jamais calculé, seulement par décision humaine | — | développé | idem |
| WX-3 | §133 Alertes officielles : liens vers la vigilance Météo-France et Vigicrues | — | développé | intégration automatique : V2, avec la clé de l'API officielle |
| WX-4 | §133 Source : Open-Meteo (modèles Météo-France, CC BY 4.0) — offre gratuite **non commerciale** | — | — | **avant commercialisation** : offre payante Open-Meteo ou API Météo-France (clé du compte WESHA) |
| WX-5 | §133 Signalement « intempéries » par tout intervenant ; arrêt décidé et levé par un responsable ; intervention bloquée, équipes prévenues sans délai ; fin d'arrêt ne débloque jamais seule ; coût interne invisible des techniciens et des autres entreprises | déployé | développé | migration 13, test `weather_stops.sql` rejoué en ligne |
| WX-6 | §133 Météo hors ligne : dernière prévision conservée 2 jours, avec son ancienneté | — | développé | coffre hors ligne |
| WX-7 | §133 V2 : analyse par métier, J-7/J-3/J-1, planning, rapports CIBTP ; V3 : anémomètres, capteurs | envisagé | partiel | fonction `watchMilestone` prête |
| RL-1 | Phase 1 / §135 Relevé : ascenseur → niveau → porte (face A/B) ; contexte prérempli ; 3 grandes actions (photo du dessin, cotes, dessin libre) ; porte suivante | déployé | développé | migration 14 en ligne, test rejoué en ligne ; écran testé dans Chrome avec serveur simulé (`e2e_survey.py`, 21 contrôles) ; écran vérifié sur le vrai site et la vraie base le 29/11 (3 portes chargées, lecture seule) ; démo : intervention « Relevé des ébrasements ASC1 (démo) » pour technicien.karim ; essai sur iPhone réel : à faire |
| RL-2 | Phase 1 Mesure brute jamais écrasée : relevés en ajout seul, versions, auteur, origine ; correction de position A/B seulement (+25 / 0 / −10) | déployé | développé | `surveys.sql` (31 contrôles), `ebrasement.test.ts` |
| RL-3 | Phase 1 4 catégories (brut, client, validé, interne) ; paramètres internes jamais visibles des techniciens ; validation par le responsable seul | déployé | développé | idem |
| RL-4 | Phase 1 §33 Tableau Profirst : 32 paramètres, REF puis ETAGE, seules les valeurs validées, virgule décimale | — | développé | CSV d'aide à la saisie ; **format d'import Profirst à confirmer par H-Creation** |
| RL-5 | Relevés privés de l'entreprise : ni donneur d'ordre, ni client, ni concurrent, ni technicien non affecté, ni chargé d'affaires non attribué | déployé | développé | `surveys.sql` |
| RL-6 | §135 Photo du dessin gardée en original (≤ 10 Mo) ; lecture automatique des cotes (OCR) **non disponible**, annoncée comme telle | — | partiel | OCR : plus tard, facultatif (§137) |
| RL-7 | §136 Grands boutons, pictogramme + texte, jamais la couleur seule, lecture vocale des libellés, clavier numérique géant (décimale, négatif) | — | développé | essai avec de vrais techniciens : **à faire** |
| RL-8 | §136/§137 Dictée vocale facultative : seul un nombre en chiffres est accepté, affiché puis confirmé par OK ; jamais deviné | — | développé | dépend du navigateur (service de reconnaissance de l'appareil) |
| RL-9 | §137 Hors ligne : relevé d'abord enregistré sur le téléphone (chiffré), envoi automatique au retour du réseau, reprise, sans doublon ; un refus n'efface rien ; « envoyé » seulement après réponse du serveur | déployé | développé | `queue.test.ts` (7), `e2e_queue.py` (12, vrai Chrome, mode avion, réouverture, journée de 180 éléments dont 30 photos de 2 Mo) |
| RL-10 | §137 Aucune fonction métier ne dépend de l’IA ; écoute et dictée masquables par chacun sur son téléphone | — | développé | aucune IA dans le lot L1 ; redémarrage réel d’un iPhone et essai sur appareil : à faire |
| RL-12 | §9 Vue verticale : niveaux du haut vers le bas, état de chaque porte en texte (À relever, Sur le téléphone, Relevé, Validé) | — | développé | `e2e_survey.py` |
| RL-13 | §66-67 Conflit : deux personnes, deux valeurs pour la même cote → les deux gardées, signalées au bureau, tranchées à la validation | — | développé | `ebrasement.test.ts`, `e2e_survey.py` |
| RL-14 | §137 Préchargement : contexte des relevés des 3 prochains jours copié (chiffré) sur le téléphone | — | développé | `syncOffline` |
| RL-15 | Saisie en tableau comme la fiche papier / Excel : une ligne par porte, colonnes A haut … Décaissé, position, brouillon gardé sur le téléphone, envoi ligne par ligne (seulement les cases remplies) | — | développé | `e2e_survey.py` (32 contrôles) ; colonnes C, Y, E droit / gauche de la fiche papier à confirmer |
| UX-1 | Accueil technicien réduit : photo, carte BTP, mission du jour (Y aller, Accès sans code, QR du chantier, Relevé), 3 gros boutons ; hors ligne via la copie chiffrée | — | développé | `e2e_home.py` (14 contrôles, QR relu par un décodeur) |
| UX-2 | Accueil chef / chargé d’affaires : une seule liste « À traiter » (lignes affichées seulement s’il y a quelque chose), aujourd’hui, 3 boutons | — | développé | idem |
| RL-11 | Schéma de H-Creation des ébrasements : fiches reçues le 29/11 (vue de dessus A+C gauche, B+Y droite, PL ; vue de face PL hauteur, G) appliquées à l’écran ; restent : point de vue gauche/droite, E droit/gauche vs E haut/bas, cote H, signe du décaissé | — | partiel | **questions ouvertes à H-Creation** ; schéma neutre provisoire affiché comme tel |
