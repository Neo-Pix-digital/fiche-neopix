# NéoPix · Fiche découverte client

Formulaire en ligne que NéoPix envoie à un client avant un projet de site internet (création, refonte,
complément Squarespace). Le client le remplit à son rythme, sans compte, et y dépose ses documents
(logo, charte, photos, textes). NéoPix complète ses propres notes dans la même fiche.

- Fiche d'un client : `https://neo-pix-digital.github.io/fiche-neopix/?c=<identifiant de la fiche>`
- Espace NéoPix (créer une fiche, copier le lien client, choisir les sections, supprimer) :
  `https://neo-pix-digital.github.io/fiche-neopix/admin.html`

## Architecture

| Élément | Rôle |
| --- | --- |
| `index.html` | La fiche : formulaire, enregistrement automatique, dépôt et ouverture des documents, récapitulatif |
| `admin.html` | L'espace NéoPix, ouvert par la clé d'administration de la fiche |
| `schema.js` | Les 21 sections et leurs questions (la section 10 et les notes internes de la 21 sont réservées à NéoPix) |
| Supabase, projet `neopix-fiche-client` (région Paris) | Base PostgreSQL, stockage des documents, fonction serveur. **Projet partagé avec l'atelier IA** (dépôt `atelier-ia`). |
| `sql/` | Le code de la base, exporté de la production et versionné ici |
| `supabase/functions/fiche-documents/` | La fonction serveur, seul accès aux documents déposés |

Les pages sont statiques (HTML et JavaScript, sans framework ni dépendance), publiées par GitHub Pages.

## Modèle de sécurité

1. **Le lien de la fiche est le droit d'accès du client.** Son identifiant est aléatoire (UUID) : qui
   l'a peut lire et remplir cette fiche, et seulement celle-là. Les champs réservés à NéoPix ne lui
   sont jamais renvoyés, et il ne peut pas les écrire.
2. **Aucune table n'est accessible directement** par l'API publique (RLS active, aucun droit). Tout
   passe par des fonctions SQL qui vérifient le lien ou la clé (`sql/01_schema_fiche.sql`).
3. **La clé d'administration est propre à la fiche.** La clé de l'animateur de l'atelier IA ne
   l'ouvre pas, et inversement. La base ne garde qu'une empreinte salée, jamais la clé
   (`sql/02_cles_admin.sql`). Le navigateur ne la garde que dans l'onglet ouvert : fermer l'onglet
   revient à se déconnecter.
4. **Les documents sont dans un bucket privé** (`fiche-docs`, `sql/03_stockage_documents.sql`) :
   - aucune adresse publique, aucune liste possible ;
   - dépôt seulement dans le dossier d'une fiche qui existe, 20 Mo au plus, formats listés ;
   - ouverture par un **lien signé valable 10 minutes**, délivré par la fonction serveur
     `fiche-documents`, et seulement pour un document enregistré dans la fiche ;
   - retrait d'un document et suppression d'une fiche par cette même fonction, qui efface aussi les
     fichiers stockés.

Ce que ce modèle ne fait pas : il n'y a pas de comptes nominatifs (une seule clé d'administration,
à changer si elle a pu fuiter) ; toutes les applis publiées sur `neo-pix-digital.github.io`
partagent la même origine, donc le même stockage du navigateur (seule une adresse propre, par
exemple un sous-domaine NéoPix, l'isole vraiment).

## Structure du dépôt

```text
.
├── index.html                          fiche client
├── admin.html                          espace NéoPix
├── schema.js                           sections et questions
├── sql/
│   ├── 01_schema_fiche.sql             table des fiches, fonctions, droits
│   ├── 02_cles_admin.sql               clés d'administration séparées (partagé avec atelier-ia)
│   └── 03_stockage_documents.sql       bucket privé, règle de dépôt, droits de retrait
├── supabase/functions/fiche-documents/
│   └── index.ts                        liens signés, retrait, suppression d'une fiche
└── README.md
```

## Procédures

**Mettre en ligne les pages** : un commit sur `main` publie le site (GitHub Pages, une à deux minutes).
Recharger ensuite avec Ctrl + F5.

**Modifier la base** : écrire d'abord le changement dans `sql/` (nouveau fichier numéroté), le
committer, puis l'exécuter dans Supabase (SQL Editor). Jamais de modification directe dans la console
sans trace dans ce dépôt. La base est partagée avec l'atelier : vérifier que le changement ne touche
pas ses fonctions (`atelier_*`).

**Changer la clé d'administration de la fiche** : dans Supabase, SQL Editor :
`select public.definir_cle_admin('fiche', 'NOUVELLE-CLÉ');` (20 caractères au moins, générée par un
gestionnaire de mots de passe). Elle remplace aussitôt l'ancienne.

**Déployer la fonction serveur** après une modification de `index.ts` :
`supabase functions deploy fiche-documents --project-ref kpkvskuxvrscfhlckxls` (vérification du jeton
d'appel active, origine autorisée : `https://neo-pix-digital.github.io`).

**Si la fiche affiche une erreur de connexion** (projet gratuit mis en pause après une semaine sans
activité) : tableau de bord Supabase, projet `neopix-fiche-client`, « Resume project », attendre
quelques minutes.

## Données personnelles

Les fiches et les documents déposés sont des données de clients : ne les ouvrir que pour le projet,
supprimer la fiche (documents compris) quand elle ne sert plus. La durée de conservation reste à
fixer et à annoncer aux clients.
