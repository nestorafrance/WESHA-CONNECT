# WESHA CONNECT — Étape 0 : fondations

*Tout commence sur le terrain.*

## Ce que contient ce paquet

| Dossier | Contenu | État réel |
| --- | --- | --- |
| `supabase/migrations/` | 3 migrations : identité, entreprises, rôles, délégations, invitations, vérification Kbis, journal d'audit, référentiel de 51 métiers, stockage privé des Kbis | **Testé** sur PostgreSQL 16 avec une imitation de Supabase : 54 vérifications réussies. **Pas encore appliqué** sur un vrai projet Supabase |
| `supabase/tests/` | Tests d'isolation A/B (entreprise A contre entreprise B, technicien, invité, révoqué, délégation) | **Exécutés** : tous passent ; une règle cassée exprès est bien détectée |
| `app/` | Application PWA (React + TypeScript) : écran de contrôle de l'installation | Syntaxe vérifiée ; **pas encore compilée** (se fera chez Netlify / GitHub) |
| `.github/workflows/ci.yml` | Contrôles automatiques à chaque envoi de code : tests A/B, compilation, recherche de clés secrètes | Écrit, **pas encore exécuté** sur GitHub |
| `docs/` | Audit de la V0.5, journal des décisions | — |

Les fonctions métier (connexion par code, SIRET, invitations à l'écran…) arrivent aux étapes 1 à 3. La base de données les prévoit déjà, et ses règles sont testées.

---

## Installation pas à pas

Durée : environ une demi-journée. 📱 = faisable sur iPhone, 💻 = ordinateur nécessaire.

### 1. Adresse et comptes au nom de WESHA 📱

1. Créez une adresse e-mail dédiée (ex. `tech@votre-domaine`). Elle sera propriétaire de tous les comptes.
2. Avec cette adresse, créez un compte sur **github.com**, **supabase.com** et **netlify.com**.
3. Activez la double authentification sur les trois.
4. Gardez les mots de passe dans un gestionnaire (trousseau iCloud par exemple). **Ne me les envoyez jamais.**

### 2. Nouveau projet Supabase 📱

1. Sur supabase.com : **New project**.
2. Nom : `wesha-connect-test`. Région : **une région de l'Union européenne** (Paris ou Francfort).
3. Le mot de passe de la base est généré : enregistrez-le dans votre gestionnaire.
4. Ne touchez pas à l'ancien projet : il reste tel quel.

### 3. Installer la base de données

**Option A — sur ordinateur (recommandée) 💻**

```bash
cd wesha-connect
npx supabase login
npx supabase init          # répondre « N » aux questions facultatives
npx supabase link --project-ref VOTRE_REFERENCE_PROJET
npx supabase db push       # applique les 3 migrations dans l'ordre
```

La référence du projet est la suite de lettres dans l'adresse du tableau de bord Supabase.

**Option B — depuis le navigateur (iPad, ou iPhone avec patience) 📱**

1. Supabase → **SQL Editor** → **New query**.
2. Ouvrez `supabase/migrations/20261128000001_foundations.sql`, copiez **tout** le texte, collez-le, puis **Run**.
3. Recommencez avec `…000002…`, puis `…000003…`, **dans cet ordre**.
4. Un message « Success » doit apparaître à chaque fois. En cas d'erreur, arrêtez et envoyez-moi le message (jamais un mot de passe).

**Contrôle :** Supabase → **Advisors** → **Security Advisor** ne doit signaler aucune table sans RLS.

### 4. Mettre le code sur GitHub 💻

```bash
cd wesha-connect
git init && git add . && git commit -m "Étape 0 : fondations"
git branch -M main
git remote add origin https://github.com/VOTRE-ORGANISATION/wesha-connect.git
git push -u origin main
```

Créez le dépôt en **privé**. Sur GitHub, l'onglet **Actions** doit afficher trois coches vertes : tests A/B, compilation, absence de clé secrète.

### 5. Publier sur Netlify 📱

1. Netlify → **Add new site** → **Import an existing project** → GitHub → `wesha-connect`.
2. Les réglages sont lus automatiquement dans `netlify.toml`.
3. **Site configuration → Environment variables** :
   - `VITE_SUPABASE_URL` = l'adresse du projet (Supabase → Project Settings → Data API).
   - `VITE_SUPABASE_PUBLISHABLE_KEY` = la clé **publishable** (Supabase → Project Settings → API Keys). Ne jamais mettre la clé **secret**.
   - `VITE_WESHA_ENV` = `test`.
4. **Deploys → Trigger deploy**.

### 6. Tester sur votre iPhone 📱

1. Ouvrez l'adresse Netlify dans **Safari**.
2. Bouton **Partager** → **Sur l'écran d'accueil**.
3. Ouvrez WESHA depuis l'écran d'accueil.

**L'étape 0 est validée quand l'écran affiche :**

- ✅ Connexion à la base de données : **OK**
- ✅ Application ajoutée à l'écran d'accueil : **OK**

### 7. Préparer l'étape 1 (e-mails) 📱

L'envoi d'e-mails intégré à Supabase est réservé aux essais : c'était la cause de votre problème de récupération de mot de passe.

1. Créez un compte Brevo (ou équivalent) avec l'adresse WESHA.
2. Authentifiez votre nom de domaine dans Brevo (enregistrements SPF et DKIM).
3. Supabase → **Authentication → Emails → SMTP Settings** : saisissez directement les identifiants SMTP Brevo. Ne me les envoyez pas.

---

## Pour un développeur

```bash
# Tests de la base sur un PostgreSQL local VIDE (jamais la production)
DB_URL=postgresql://postgres:postgres@localhost:5432/postgres ./scripts/test-db.sh

# Application
cd app && cp .env.example .env.local && npm install && npm run dev
```

Règles du projet :

- Aucune écriture directe sur les tables sensibles : uniquement via les fonctions `public.*` (RPC), qui vérifient les droits et écrivent dans `audit_log`.
- Toute nouvelle table : RLS activée, `revoke all` pour `anon` et `authenticated`, règles de lecture explicites, et cas ajoutés à `supabase/tests/rls_isolation.sql`.
- `supabase/tests/local/supabase_stub.sql` imite Supabase pour les tests. Ne jamais l'exécuter sur un vrai projet.
- Aucune clé secrète dans le dépôt ni dans l'application.

## Fonctions serveur disponibles (base de données)

| Fonction | Qui peut l'utiliser |
| --- | --- |
| `create_organization` | Tout compte connecté (entreprise créée « en attente ») |
| `find_organization_by_siren` | Tout compte connecté (anti-doublon : identifiant + raison sociale seulement) |
| `submit_verification` | Propriétaire d'une entreprise non vérifiée |
| `decide_verification` | Administrateur WESHA uniquement |
| `request_join` / `decide_join` | Demandeur / propriétaire ou administrateur |
| `invite_member` / `accept_invitation` / `revoke_invitation` | Propriétaire, administrateur ou délégataire / invité avec le même e-mail |
| `update_membership` / `revoke_membership` / `leave_organization` | Propriétaire ou administrateur / soi-même |
| `grant_delegation` / `revoke_delegation` | Propriétaire ou administrateur (90 jours max) |
| `has_permission`, `my_role`, `suggest_trades`, `ping` | Lecture |

Pour vous déclarer administrateur WESHA (à faire à l'étape 2, une fois votre compte créé) : Supabase → SQL Editor :

```sql
insert into public.platform_admins (user_id)
select id from auth.users where email = 'votre-adresse@wesha…';
```

## Données de démonstration (pilote)

`supabase/seed/demo.sql` crée deux entreprises fictives marquées « démo » (Métallerie Démo, Ascenseurs Démo),
leurs équipes, le chantier « Résidence Les Tilleuls (démo) », 5 interventions, des affectations, un GO accordé,
un GO en attente, des messages, un signalement et deux diffusions. Il passe par les mêmes fonctions que l'application.

- Prérequis : les 6 comptes de démonstration existent (créés via la fonction `signup`).
- Il n'efface rien : il ajoute seulement des lignes. À lancer une seule fois (Supabase → SQL Editor).
- Testé sur une base locale vide avec `scripts/test-db.sh` puis `psql -f supabase/seed/demo.sql`.
