-- Cuizinote - schéma PostgreSQL (Neon)
-- Idempotent : peut être exécuté plusieurs fois.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS utilisateurs (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  courriel      text NOT NULL UNIQUE,
  nom           text NOT NULL,
  mot_de_passe  text NOT NULL,
  objectif_kcal integer,
  cree_le       timestamptz NOT NULL DEFAULT now()
);

-- Le jeton de session n'est jamais stocké en clair : seulement son empreinte SHA-256.
CREATE TABLE IF NOT EXISTS sessions (
  empreinte      text PRIMARY KEY,
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  expire_le      timestamptz NOT NULL,
  cree_le        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS sessions_utilisateur_idx ON sessions(utilisateur_id);

CREATE TABLE IF NOT EXISTS limites_requetes (
  id      bigserial PRIMARY KEY,
  cle     text NOT NULL,
  cree_le timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS limites_requetes_cle_idx ON limites_requetes(cle, cree_le);

CREATE TABLE IF NOT EXISTS images (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  type_mime      text NOT NULL,
  donnees        text NOT NULL, -- base64
  cree_le        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS images_utilisateur_idx ON images(utilisateur_id);

CREATE TABLE IF NOT EXISTS etiquettes (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  nom            text NOT NULL,
  UNIQUE (utilisateur_id, nom)
);

CREATE TABLE IF NOT EXISTS aliments (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  nom            text NOT NULL,
  marque         text,
  code_barre     text,
  kcal_100g      numeric(8,2),
  proteines_100g numeric(8,2),
  glucides_100g  numeric(8,2),
  lipides_100g   numeric(8,2),
  fibres_100g    numeric(8,2),
  sucres_100g    numeric(8,2),
  sel_100g       numeric(8,2),
  portion_g      numeric(8,2),
  image_url      text,
  cree_le        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (utilisateur_id, code_barre)
);
CREATE INDEX IF NOT EXISTS aliments_utilisateur_idx ON aliments(utilisateur_id, nom);

CREATE TABLE IF NOT EXISTS recettes (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id     uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  titre              text NOT NULL,
  description        text,
  portions           numeric(6,2) NOT NULL DEFAULT 1,
  temps_preparation  integer,
  temps_cuisson      integer,
  etapes             jsonb NOT NULL DEFAULT '[]'::jsonb,
  source_url         text,
  image_id           uuid REFERENCES images(id) ON DELETE SET NULL,
  note               smallint CHECK (note BETWEEN 0 AND 5),
  commentaires       text,
  -- Valeurs nutritives par portion (saisies ou importées)
  kcal_portion       numeric(8,2),
  proteines_portion  numeric(8,2),
  glucides_portion   numeric(8,2),
  lipides_portion    numeric(8,2),
  cree_le            timestamptz NOT NULL DEFAULT now(),
  modifie_le         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS recettes_utilisateur_idx ON recettes(utilisateur_id, titre);

CREATE TABLE IF NOT EXISTS recette_ingredients (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  recette_id uuid NOT NULL REFERENCES recettes(id) ON DELETE CASCADE,
  position   integer NOT NULL,
  texte      text NOT NULL,
  aliment_id uuid REFERENCES aliments(id) ON DELETE SET NULL,
  grammes    numeric(8,2)
);
CREATE INDEX IF NOT EXISTS recette_ingredients_recette_idx ON recette_ingredients(recette_id, position);

CREATE TABLE IF NOT EXISTS recette_etiquettes (
  recette_id   uuid NOT NULL REFERENCES recettes(id) ON DELETE CASCADE,
  etiquette_id uuid NOT NULL REFERENCES etiquettes(id) ON DELETE CASCADE,
  PRIMARY KEY (recette_id, etiquette_id)
);

CREATE TABLE IF NOT EXISTS inventaire (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  emplacement    text NOT NULL CHECK (emplacement IN ('frigo', 'congelateur', 'garde-manger')),
  nom            text NOT NULL,
  aliment_id     uuid REFERENCES aliments(id) ON DELETE SET NULL,
  quantite       numeric(10,2),
  unite          text,
  expire_le      date,
  ajoute_le      date NOT NULL DEFAULT current_date
);
CREATE INDEX IF NOT EXISTS inventaire_utilisateur_idx ON inventaire(utilisateur_id, emplacement);

CREATE TABLE IF NOT EXISTS planification (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  jour           date NOT NULL,
  moment         text NOT NULL CHECK (moment IN ('dejeuner', 'diner', 'souper', 'collation')),
  recette_id     uuid REFERENCES recettes(id) ON DELETE CASCADE,
  aliment_id     uuid REFERENCES aliments(id) ON DELETE CASCADE,
  libelle        text,
  portions       numeric(6,2) NOT NULL DEFAULT 1,
  grammes        numeric(8,2),
  mange          boolean NOT NULL DEFAULT false,
  cree_le        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS planification_utilisateur_idx ON planification(utilisateur_id, jour);

CREATE TABLE IF NOT EXISTS epicerie (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  nom            text NOT NULL,
  quantite       text,
  rayon          text,
  coche          boolean NOT NULL DEFAULT false,
  cree_le        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS epicerie_utilisateur_idx ON epicerie(utilisateur_id);

CREATE TABLE IF NOT EXISTS poids (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  mesure_le      timestamptz NOT NULL,
  poids_kg       numeric(6,2) NOT NULL,
  gras_pct       numeric(5,2),
  source         text NOT NULL DEFAULT 'manuel',
  UNIQUE (utilisateur_id, mesure_le)
);

CREATE TABLE IF NOT EXISTS pas (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  jour           date NOT NULL,
  nombre         integer NOT NULL CHECK (nombre >= 0),
  source         text NOT NULL DEFAULT 'manuel',
  UNIQUE (utilisateur_id, jour)
);

-- Synchronisation automatique (application passerelle Android -> Cuizinote).
-- Seule l'empreinte SHA-256 de la clé personnelle est conservée.
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS jeton_sante text UNIQUE;
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS jeton_sante_cree_le timestamptz;
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS synchro_sante_le timestamptz;

-- Intervalles de pas bruts (HC Webhook) : dédoublonnés, puis additionnés par jour.
CREATE TABLE IF NOT EXISTS pas_intervalles (
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  debut          timestamptz NOT NULL,
  fin            timestamptz NOT NULL,
  jour           date NOT NULL,
  nombre         integer NOT NULL CHECK (nombre >= 0),
  PRIMARY KEY (utilisateur_id, debut, fin)
);

-- Six moments de repas (ajout de dessert et autre)
ALTER TABLE planification DROP CONSTRAINT IF EXISTS planification_moment_check;
ALTER TABLE planification ADD CONSTRAINT planification_moment_check
  CHECK (moment IN ('dejeuner', 'diner', 'souper', 'dessert', 'collation', 'autre'));

-- Journal : ce qui a réellement été mangé (calories figées au moment de l'ajout, modifiables)
CREATE TABLE IF NOT EXISTS journal (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id   uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  jour             date NOT NULL,
  moment           text NOT NULL CHECK (moment IN ('dejeuner', 'diner', 'souper', 'dessert', 'collation', 'autre')),
  libelle          text NOT NULL,
  recette_id       uuid REFERENCES recettes(id) ON DELETE SET NULL,
  aliment_id       uuid REFERENCES aliments(id) ON DELETE SET NULL,
  planification_id uuid REFERENCES planification(id) ON DELETE SET NULL,
  portions         numeric(6,2) NOT NULL DEFAULT 1,
  grammes          numeric(8,2),
  kcal             numeric(8,2),
  cree_le          timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS journal_utilisateur_idx ON journal(utilisateur_id, jour);

-- Unité de base d'un aliment : valeurs pour 100 g ou pour 100 ml, portion dans la même unité
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS unite text NOT NULL DEFAULT 'g';
ALTER TABLE aliments DROP CONSTRAINT IF EXISTS aliments_unite_check;
ALTER TABLE aliments ADD CONSTRAINT aliments_unite_check CHECK (unite IN ('g', 'ml'));

-- Widget Android : clé à lecture seule (calories du jour), empreinte SHA-256 seulement
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS jeton_widget text UNIQUE;
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS jeton_widget_cree_le timestamptz;
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS widget_vu_le timestamptz;

-- Portion telle qu'écrite sur l'étiquette (ex. : « 2 c. à soupe », « 15 croustilles ») ; portion_g = son poids
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS portion_texte text;

-- Valeurs nutritives d'une recette : calcul automatique (défaut) ou saisie manuelle prioritaire
ALTER TABLE recettes ADD COLUMN IF NOT EXISTS nutrition_manuelle boolean NOT NULL DEFAULT false;

-- Calories d'un ingrédient libre (non lié à un produit), pour la quantité de la recette
ALTER TABLE recette_ingredients ADD COLUMN IF NOT EXISTS kcal numeric(8,2);

-- Sodium (comme sur les étiquettes canadiennes), en grammes pour 100 g ; affiché en mg
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS sodium_100g numeric(10,4);

-- Mot de passe oublié : liens à usage unique (empreinte SHA-256 du jeton seulement), valides 1 heure
CREATE TABLE IF NOT EXISTS reinitialisations (
  empreinte      text PRIMARY KEY,
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  expire_le      timestamptz NOT NULL,
  cree_le        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS reinitialisations_utilisateur_idx ON reinitialisations(utilisateur_id);

-- Objectif calorique : calcul automatique (profil + dernier poids) ou saisie manuelle
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS objectif_mode text NOT NULL DEFAULT 'manuel';
ALTER TABLE utilisateurs DROP CONSTRAINT IF EXISTS utilisateurs_objectif_mode_check;
ALTER TABLE utilisateurs ADD CONSTRAINT utilisateurs_objectif_mode_check CHECK (objectif_mode IN ('auto', 'manuel'));
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS sexe text CHECK (sexe IN ('femme', 'homme'));
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS date_naissance date;
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS taille_cm numeric(5,1);
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS activite text CHECK (activite IN ('sedentaire', 'leger', 'modere', 'actif', 'tres-actif'));
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS but text CHECK (but IN ('perte', 'perte-douce', 'maintien', 'prise'));

-- Communauté : les recettes sont publiées par défaut (les recettes existantes deviennent publiées)
ALTER TABLE recettes ADD COLUMN IF NOT EXISTS publiee boolean NOT NULL DEFAULT true;
CREATE INDEX IF NOT EXISTS recettes_publiees_idx ON recettes(publiee, modifie_le DESC);

-- Banque d'aliments commune à tous les utilisateurs.
-- utilisateur_id = personne qui l'a ajouté ; si son compte est supprimé, l'aliment reste dans la banque.
ALTER TABLE aliments ALTER COLUMN utilisateur_id DROP NOT NULL;
ALTER TABLE aliments DROP CONSTRAINT IF EXISTS aliments_utilisateur_id_fkey;
ALTER TABLE aliments ADD CONSTRAINT aliments_utilisateur_id_fkey
  FOREIGN KEY (utilisateur_id) REFERENCES utilisateurs(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX IF NOT EXISTS aliments_code_barre_unique ON aliments(code_barre);
CREATE INDEX IF NOT EXISTS aliments_nom_idx ON aliments(nom);

-- Photo d'un aliment téléversée par un utilisateur (prioritaire sur l'image Open Food Facts)
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS image_id uuid REFERENCES images(id) ON DELETE SET NULL;

-- Traduction automatique des noms en français : date du dernier passage (null = à vérifier)
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS traduit_le timestamptz;

-- Format du contenant complet (ex. : 893 ml, 400 g), différent de la portion pour les calories.
-- Sert de quantité par défaut dans l'inventaire (1 × 893 ml).
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS contenant_qte numeric(10,2);
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS contenant_unite text;
ALTER TABLE aliments DROP CONSTRAINT IF EXISTS aliments_contenant_unite_check;
ALTER TABLE aliments ADD CONSTRAINT aliments_contenant_unite_check CHECK (contenant_unite IN ('g', 'kg', 'ml', 'L', 'lb'));

-- Format du contenant cherché automatiquement dans Open Food Facts (null = pas encore cherché)
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS contenant_verifie_le timestamptz;

-- Format estimé par l'IA quand Open Food Facts ne le donne pas (null = pas encore estimé)
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS contenant_estime_le timestamptz;
ALTER TABLE inventaire ADD COLUMN IF NOT EXISTS format_estime_le timestamptz;

-- Passage unique : chaque article de l'inventaire lié à un produit de format connu devient « 1 × format »
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS formats_inventaire_le timestamptz;

-- Format cherché sur Google (par code-barres) quand Open Food Facts ne le donne pas (null = pas encore cherché)
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS contenant_web_le timestamptz;

-- Format cherché dans UPCitemdb (base de codes-barres) quand Open Food Facts ne le donne pas (null = pas encore cherché).
-- contenant_web_le (ancienne recherche par l'IA) n'est plus utilisé : ses formats sont retirés.
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS contenant_upc_le timestamptz;

-- Calories du journal corrigées à la main : jamais recalculées.
-- Les autres (recette ou aliment liés) suivent les changements des valeurs nutritives.
ALTER TABLE journal ADD COLUMN IF NOT EXISTS kcal_manuel boolean NOT NULL DEFAULT false;

-- Verres et tasses de chaque personne (contenance en ml) : proposés quand on ajoute une boisson
CREATE TABLE IF NOT EXISTS verres (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  nom            text NOT NULL,
  ml             numeric(7,2) NOT NULL CHECK (ml > 0 AND ml <= 5000),
  cree_le        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS verres_utilisateur_idx ON verres(utilisateur_id);

-- Diagnostic : résumé du dernier envoi reçu de la passerelle santé (clés, extraits, totaux retenus).
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS dernier_envoi_sante jsonb;

-- Étiquettes : première lettre en majuscule (« haut en calories » -> « Haut en calories »).
-- Doublons éventuels (même nom, casse différente) : fusionnés dans l'étiquette déjà bien écrite.
INSERT INTO recette_etiquettes (recette_id, etiquette_id)
SELECT re.recette_id, bonne.id
  FROM etiquettes e
  JOIN etiquettes bonne ON bonne.utilisateur_id = e.utilisateur_id AND bonne.id <> e.id
   AND bonne.nom = upper(left(lower(e.nom), 1)) || substr(lower(e.nom), 2)
  JOIN recette_etiquettes re ON re.etiquette_id = e.id
ON CONFLICT DO NOTHING;
DELETE FROM etiquettes e USING etiquettes bonne
 WHERE bonne.utilisateur_id = e.utilisateur_id AND bonne.id <> e.id
   AND bonne.nom = upper(left(lower(e.nom), 1)) || substr(lower(e.nom), 2);
UPDATE etiquettes SET nom = upper(left(lower(nom), 1)) || substr(lower(nom), 2)
 WHERE nom <> upper(left(lower(nom), 1)) || substr(lower(nom), 2);

-- Étiquetage automatique : liens ajoutés par l'IA (remplacés quand les ingrédients changent)
-- et empreinte du titre + ingrédients au moment du dernier étiquetage (null = à étiqueter).
ALTER TABLE recette_etiquettes ADD COLUMN IF NOT EXISTS auto boolean NOT NULL DEFAULT false;
ALTER TABLE recettes ADD COLUMN IF NOT EXISTS etiquettes_auto_empreinte text;

-- Étiquettes refusées : jamais remises par l'étiquetage automatique.
-- recette_id null = supprimée ou renommée dans Paramètres (toutes les recettes) ; sinon retirée d'une seule recette.
CREATE TABLE IF NOT EXISTS etiquettes_refusees (
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  recette_id     uuid REFERENCES recettes(id) ON DELETE CASCADE,
  nom            text NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS etiquettes_refusees_idx
  ON etiquettes_refusees (utilisateur_id, coalesce(recette_id, '00000000-0000-0000-0000-000000000000'::uuid), nom);

-- Appels à Google Gemini (toute l'application) : jauge du quota gratuit quotidien dans Paramètres.
-- statut : code HTTP de la réponse (200 = demande comptée par Google, 429 = quota épuisé).
CREATE TABLE IF NOT EXISTS ia_appels (
  id      bigserial PRIMARY KEY,
  cree_le timestamptz NOT NULL DEFAULT now(),
  modele  text,
  statut  smallint NOT NULL
);
CREATE INDEX IF NOT EXISTS ia_appels_cree_le_idx ON ia_appels(cree_le);

-- Jauge de l'IA : d'où vient chaque appel (assistant, etiquetage, traduction).
ALTER TABLE ia_appels ADD COLUMN IF NOT EXISTS source text;

-- Traduction des noms d'aliments : dernier essai raté (on ne réessaie qu'après 24 h, pour ménager le quota de l'IA).
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS traduction_essai_le timestamptz;

-- Versions de la banque d'aliments : quand quelqu'un modifie une fiche commune, chaque autre personne qui
-- l'utilise garde sa version (copie privée liée par version_de) et reçoit une proposition à accepter ou refuser.
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS prive boolean NOT NULL DEFAULT false;
ALTER TABLE aliments ADD COLUMN IF NOT EXISTS version_de uuid REFERENCES aliments(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS aliments_version_de_idx ON aliments(version_de, utilisateur_id);
CREATE TABLE IF NOT EXISTS aliments_propositions (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  aliment_id      uuid NOT NULL REFERENCES aliments(id) ON DELETE CASCADE,
  copie_id        uuid REFERENCES aliments(id) ON DELETE SET NULL,
  destinataire_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  auteur_id       uuid REFERENCES utilisateurs(id) ON DELETE SET NULL,
  avant           jsonb NOT NULL,
  apres           jsonb NOT NULL,
  cree_le         timestamptz NOT NULL DEFAULT now(),
  traitee_le      timestamptz,
  acceptee        boolean
);
CREATE INDEX IF NOT EXISTS aliments_propositions_dest_idx ON aliments_propositions(destinataire_id, traitee_le);

-- Rangement par défaut de chaque produit, par personne (frigo, congélateur, garde-manger).
-- cle : « a:<aliment_id> » pour un produit de la banque, « n:<nom en minuscules> » sinon.
CREATE TABLE IF NOT EXISTS rangements (
  utilisateur_id uuid NOT NULL REFERENCES utilisateurs(id) ON DELETE CASCADE,
  cle            text NOT NULL,
  emplacement    text NOT NULL CHECK (emplacement IN ('frigo', 'congelateur', 'garde-manger')),
  modifie_le     timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (utilisateur_id, cle)
);
-- Point de départ : l'emplacement actuel des articles de l'inventaire (le plus récent l'emporte).
INSERT INTO rangements (utilisateur_id, cle, emplacement)
SELECT DISTINCT ON (utilisateur_id, cle) utilisateur_id, cle, emplacement FROM (
  SELECT utilisateur_id, 'a:' || aliment_id AS cle, emplacement, ajoute_le FROM inventaire WHERE aliment_id IS NOT NULL
  UNION ALL
  SELECT utilisateur_id, 'n:' || lower(trim(nom)), emplacement, ajoute_le FROM inventaire
) t ORDER BY utilisateur_id, cle, ajoute_le DESC
ON CONFLICT DO NOTHING;

-- Recherche sans accents ni liaisons : « oeufs » trouve « Œufs », « creme » trouve « Crème ».
CREATE OR REPLACE FUNCTION cz_norm(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT replace(replace(translate(lower(coalesce(t, '')), 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿ', 'aaaaaaceeeeiiiinooooouuuuyy'), 'œ', 'oe'), 'æ', 'ae') $$;

-- Mesure de cuisine d'un ingrédient lié (« tasse:1/3 », « the:1 1/2 ») : grammes calculés d'après la portion de l'étiquette.
ALTER TABLE recette_ingredients ADD COLUMN IF NOT EXISTS mesure text;
-- Section de la recette (ex. : Gâteau, Ganache) ; null = sans section
ALTER TABLE recette_ingredients ADD COLUMN IF NOT EXISTS section text;
-- Conversion unique des recettes existantes (texte « 1 tasse de farine » -> mesure) : date du passage.
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS mesures_converties_le timestamptz;

-- Serveur MCP personnel (Claude) : clé secrète dans l'URL du connecteur, empreinte SHA-256 seulement
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS jeton_mcp text UNIQUE;
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS jeton_mcp_cree_le timestamptz;
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS mcp_vu_le timestamptz;

-- Récapitulatif des calories : jour où commence la semaine de la personne (0 = dimanche … 6 = samedi ; 1 = lundi par défaut)
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS recap_debut_semaine smallint NOT NULL DEFAULT 1;
ALTER TABLE utilisateurs DROP CONSTRAINT IF EXISTS utilisateurs_recap_debut_semaine_check;
ALTER TABLE utilisateurs ADD CONSTRAINT utilisateurs_recap_debut_semaine_check CHECK (recap_debut_semaine BETWEEN 0 AND 6);

-- Ce qu'un repas mangé a retiré de l'inventaire (null = rien retiré encore) : remis si le repas est annulé.
ALTER TABLE journal ADD COLUMN IF NOT EXISTS retraits_inventaire jsonb;

-- Protéines : objectif quotidien (auto = poids x coefficient selon l'âge, ou saisi) et protéines du journal (figées comme les calories).
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS proteines_mode text NOT NULL DEFAULT 'auto';
ALTER TABLE utilisateurs DROP CONSTRAINT IF EXISTS utilisateurs_proteines_mode_check;
ALTER TABLE utilisateurs ADD CONSTRAINT utilisateurs_proteines_mode_check CHECK (proteines_mode IN ('auto', 'manuel'));
ALTER TABLE utilisateurs ADD COLUMN IF NOT EXISTS objectif_proteines integer;
ALTER TABLE journal ADD COLUMN IF NOT EXISTS proteines numeric(8,2);
-- Remplissage des protéines du journal déjà saisi (une seule fois : seulement les entrées encore vides).
UPDATE journal j
   SET proteines = a.proteines_100g * coalesce(j.grammes, a.portion_g, 100) / 100 * j.portions
  FROM aliments a
 WHERE a.id = j.aliment_id AND j.recette_id IS NULL AND j.proteines IS NULL AND a.proteines_100g IS NOT NULL;
UPDATE journal j
   SET proteines = j.portions * (CASE WHEN r.nutrition_manuelle THEN r.proteines_portion ELSE coalesce(
         (SELECT sum(CASE WHEN a.id IS NOT NULL AND ri.grammes IS NOT NULL THEN a.proteines_100g * ri.grammes / 100 END)
            FROM recette_ingredients ri LEFT JOIN aliments a ON a.id = ri.aliment_id
           WHERE ri.recette_id = r.id) / nullif(r.portions, 0),
         r.proteines_portion) END)
  FROM recettes r
 WHERE r.id = j.recette_id AND j.proteines IS NULL;
