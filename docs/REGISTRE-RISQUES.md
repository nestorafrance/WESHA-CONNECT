# Registre des risques et des mesures de sécurité — WESHA CONNECT

Version : 2026-11-29 (v1). Exigé par §119 (WESHA TRUST & SECURITY), point 18.

Règle de lecture : **en place** veut dire « développé, testé automatiquement et appliqué sur la base en ligne ». Tout le reste est indiqué tel quel. Aucun système n'est inviolable ; ce registre décrit ce qui réduit le risque, pas une garantie.

Échelle : gravité et probabilité **F** (faible), **M** (moyenne), **É** (élevée), **C** (critique).

## 1. Risques suivis

| Réf. | Risque | Grav. | Prob. | Mesures en place | Reste à faire | Bloquant avant données réelles ? |
|---|---|---|---|---|---|---|
| R1 | Fuite des données d'une entreprise vers une autre (concurrent, fournisseur) | C | M | Refus par défaut (RLS sur toutes les tables), écriture uniquement par fonctions serveur, cloisonnement des éléments partagés (§118), test de balayage à 5 entreprises en local et en ligne | Revue indépendante ; tests des futurs exports, de la recherche et de l'IA | Non (corrigé), sauf revue indépendante |
| R2 | Accès par URL directe, identifiant modifié (BOLA / IDOR) | C | M | Chaque fonction vérifie les droits côté serveur ; 24 tentatives d'accès direct testées et refusées | Tests à étendre à chaque nouvelle fonction | Non |
| R3 | Entreprise fictive ou usurpation d'identité | É | M | SIRET + SIRENE, Kbis < 3 mois, représentant et mandat, contrôle humain avec liste de points obligatoire, doublons SIREN refusés, aucun accès avant vérification (§121) | OCR, RNE automatique, contrôles périodiques automatiques (V2) | Non |
| R4 | Administrateur WESHA qui abuse de ses droits (fondateur compris) | É | F | Un administrateur ne peut pas valider, suspendre ni rétablir une entreprise dont il est membre ; décisions motivées et journalisées | **Double authentification obligatoire pour les administrateurs** ; accès temporaires ; second regard sur les suspensions | **Oui (MFA administrateur)** |
| R5 | Ancien salarié qui garde l'accès | É | M | Révocation immédiate en ligne : plus de chantiers, missions, diffusions ni notifications (masquées, conservées) | Révocation des sessions ouvertes et des appareils ; suppression du cache hors ligne au retour du réseau | Non (en ligne) ; à traiter avec le hors ligne |
| R6 | Vol de compte (mot de passe faible ou réutilisé) | É | M | Mots de passe gérés par Supabase Auth (hachés), limitation native des tentatives | **Activer la protection contre les mots de passe fuités** (réglage du tableau de bord) ; MFA ; passkeys ; alerte de connexion inhabituelle | **Oui (réglage à activer)** |
| R7 | Clé secrète exposée dans l'application ou sur GitHub | C | F | Seule la clé publique est dans l'application, l'application refuse de démarrer avec une clé secrète, aucun secret dans le dépôt | Analyse automatique des secrets dans GitHub ; dépôt privé | Non (dépôt privé conseillé) |
| R8 | Justificatifs (Kbis, mandats) consultés par des tiers | É | F | Espace privé distinct ; lecture limitée au propriétaire de l'entreprise et à l'administrateur WESHA ; testé | Journal des consultations par l'administrateur ; durée de conservation ; suppression après délai | Non |
| R9 | Perte de données (erreur, panne, rançongiciel) | C | M | Aucune suppression automatique dans l'application | **Aucune sauvegarde** sur l'offre gratuite Supabase : passer à l'offre Pro (25 $/mois, sauvegardes quotidiennes 7 jours) ; tester une restauration | **Oui** |
| R10 | Données sur un téléphone perdu (mode hors ligne) | É | M | Rien n'est encore stocké hors ligne | Chiffrement local, durée de conservation, verrouillage, vérification des droits à la synchronisation (§115, §119.10) | À traiter avant le hors ligne |
| R11 | Injection SQL, XSS | É | F | Requêtes paramétrées (fonctions serveur), `search_path` vide, React échappe les textes | Tests automatiques XSS ; en-têtes de sécurité (CSP) sur Netlify | Non |
| R12 | Intelligence artificielle qui révèle des données d'autres entreprises | É | — | Aucune IA en service | Index séparés par entreprise, minimisation, validation humaine (§119.11) | À traiter avant toute IA |
| R13 | Dépendance logicielle compromise | M | F | Dépendances limitées (React, Supabase) | Alertes Dependabot sur GitHub | Non |
| R14 | Mise en pause de la base (offre gratuite, 7 jours sans activité) | M | M | — | Offre Pro | Oui pour un pilote réel |
| R15 | Comptes et dépôt n'appartenant pas à la société WESHA | É | M | — | Transférer GitHub, Supabase, Netlify au nom de la SASU ; comptes individuels nominatifs | Oui |
| R16 | Comptes de démonstration aux mots de passe connus | É | É | Entreprises de démo marquées, sans données réelles | Changer ou désactiver ces comptes avant l'arrivée de données réelles | **Oui** |
| R18 | Site publié sur deux projets Netlify de deux comptes différents (« wesha-connect », ancienne version ; « euphonious-biscuit-81eff9 », compte personnel, privé) | M | É | Dernière version vérifiée sur euphonious-biscuit ; base unique | Choisir un seul projet, au nom de la SASU, public, relié à GitHub ; désactiver l'autre | Oui |
| R19 | Mots de passe des comptes de démonstration écrits dans la conversation du 29/11 | É | É | Comptes de démo sans données réelles | Les changer avant toute donnée réelle (voir R16) | Oui |
| R17 | Surveillance abusive des salariés | M | F | Aucun suivi de position, position GPS uniquement ponctuelle et volontaire | Garder cette règle pour la détection de fuites (DLP) | Non |

## 2. Mesures §119 : état réel

| §119 | Mesure | État |
|---|---|---|
| 3 | Refus par défaut, moindre privilège, contrôle à chaque requête, isolation, révocation | **En place** (base) |
| 3 | Séparation des environnements (test / production) | Partiel : tests locaux sur base jetable ; pas encore de projet Supabase de préproduction |
| 4 | Isolation entreprise, chantier, document, utilisateur | **En place** ; lot, sous-lot, ouvrage : pas encore modélisés |
| 5 | TLS, chiffrement au repos | Fourni par Supabase et Netlify (non vérifié par nous au-delà de leur documentation) |
| 5 | Gestionnaire de secrets, rotation | Non |
| 6 | MFA, passkeys, sessions, détection d'anomalies | Non (mot de passe seul) |
| 7 | Détection de fuites (DLP) | Non |
| 8 | WAF, anti-DDoS | Ce que fournissent Netlify et Supabase par défaut ; rien de spécifique |
| 9 | Développeurs sur données fictives | **En place** (tests jetables, démo fictive) ; accès production temporaires et MFA : non |
| 10 | Sécurité hors connexion | Non (pas encore de hors ligne) |
| 11 | IA sécurisée | Sans objet pour l'instant |
| 12 | Sauvegardes, restauration testée | **Non** |
| 13 | Procédure d'incident (RGPD 72 h) | Non écrite |
| 14 | Trust Center | Non |
| 15 | Hébergement européen | **En place** : base Supabase à Paris (eu-west-3) ; Netlify : réseau mondial |
| 16 | Tests de sécurité obligatoires | Partiel : fuites, IDOR, usurpation, doublons, invitations expirées ou interceptées, élévation de privilèges, révocation, suspension : **testés** ; XSS, vol de session, hors ligne, IA, restauration : non |
| 16 | Revue indépendante | Non |

## 3. Ordre proposé (budget 10 000 €)

1. Sans coût : protection des mots de passe fuités, Dependabot, comptes de démo, dépôt privé, procédure d'incident écrite.
2. Supabase Pro (sauvegardes) et premier test de restauration.
3. Double authentification pour les administrateurs WESHA, puis pour les dirigeants.
4. Fondations hors ligne sécurisées (§115 + §119.10).
5. Revue de sécurité indépendante avant les données réelles d'un client.
