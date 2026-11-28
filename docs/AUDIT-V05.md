# Audit de WESHA-CONNECT-V05-iPhone — 27/11/2026

Contenu analysé : `index.html` (8,6 Ko, HTML + JavaScript dans un seul fichier), `_headers` (Netlify), 3 icônes.
Base de données existante : **non auditée**. Le connecteur Supabase disponible dans cette conversation ne voit aucun projet (il est probablement relié à un autre compte que le projet `uyromqyfmfdzwliucdwu`). Rien n'a été lu ni modifié dans ce projet.

## Ce qui est bon et repris

| Point | Constat | Repris dans la V1 |
| --- | --- | --- |
| Authentification réelle | Connexion Supabase par e-mail + mot de passe, récupération par lien | Oui, remplacée par un code e-mail (étape 1) |
| Clé utilisée | Clé publique `sb_publishable_…` uniquement ; aucune clé secrète dans le code | Oui, avec un garde-fou qui refuse de démarrer si une clé secrète est fournie |
| En-têtes de sécurité | CSP stricte, `X-Frame-Options: DENY`, `no-referrer`, `nosniff` | Oui, durcis (`script-src 'self'` sans `unsafe-inline`) |
| Affichage des données | Texte inséré via `textContent` : pas d'injection HTML possible | Oui (React protège par défaut) |
| Charte | Noir #171717, jaune #FFC400, logo W | Oui, icônes réutilisées telles quelles |

## Ce qui doit changer

| Point | Risque ou limite | Traitement |
| --- | --- | --- |
| Accès aux affaires réservé au rôle `dirigeant` **dans l'écran** | Si les règles RLS du projet existant sont incomplètes, un technicien peut lire les affaires en appelant l'API directement | Nouveau modèle : toute règle est dans la base et testée (54 vérifications A/B) |
| Règles RLS existantes | Non vérifiées (cf. votre cahier des charges, §51) | À auditer si vous reliez le connecteur au bon compte ; sinon le projet reste tel quel |
| Session en mémoire seulement | Reconnexion à chaque ouverture : pénible sur le terrain | Session conservée et renouvelée automatiquement |
| Adresses codées en dur (Supabase, Netlify) | Impossible d'avoir un environnement test et un environnement production | Variables d'environnement Netlify |
| Un seul fichier, aucun test | Chaque évolution risque de casser le reste | Projet structuré + tests automatiques sur GitHub |
| Service worker désinscrit, pas de manifest | Pas d'installation complète, pas de notifications push | Manifest ajouté ; service worker prévu à l'étape 8 |
| Tables `membres`, `entreprises`, `affaires`, rôle `dirigeant` | Pas d'isolation interentreprises, pas d'historique, pas de délégations | Remplacées par le nouveau modèle (projet neuf) |
| Messages d'erreur 400/401 confondus | Diagnostic difficile | Messages distincts dans la V1 |

## Conclusion

La V05 est un client de connexion propre et prudent. Elle sert de référence visuelle et de base pour les en-têtes de sécurité. Le code n'est pas repris tel quel, et le projet Supabase existant n'est ni modifié ni supprimé.
