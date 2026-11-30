-- ============================================================
-- NutriDoc — Schéma v31 FINAL
-- Les DROP POLICY sont dans des blocs DO pour éviter l'erreur
-- si la table n'existe pas encore
-- ============================================================

-- Suppression sécurisée des policies existantes
DO $$ BEGIN
  -- profiles
  DROP POLICY IF EXISTS "user voit son profil" ON profiles;
  DROP POLICY IF EXISTS "diet voit tous les profils patients" ON profiles;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "patient voit son bilan" ON bilans;
  DROP POLICY IF EXISTS "diet voit tous les bilans" ON bilans;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "patient voit son plan" ON plans;
  DROP POLICY IF EXISTS "diet gère ses plans" ON plans;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "patient voit ses visios" ON visios;
  DROP POLICY IF EXISTS "diet gère ses visios" ON visios;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "diet voit les alertes" ON alertes;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "patient voit sa demande" ON queue_plans;
  DROP POLICY IF EXISTS "patient crée une demande" ON queue_plans;
  DROP POLICY IF EXISTS "diet voit les demandes" ON queue_plans;
  DROP POLICY IF EXISTS "diet accepte une demande" ON queue_plans;
  DROP POLICY IF EXISTS "diet met à jour demande" ON queue_plans;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "prescripteur voit ses clients" ON clients_prescripteur;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "prescripteur voit ses demandes" ON demandes_plans;
  DROP POLICY IF EXISTS "diet voit les demandes pro" ON demandes_plans;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "prescripteur voit ses factures" ON factures_prescripteur;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "user voit ses tickets" ON support_tickets;
  DROP POLICY IF EXISTS "user crée un ticket" ON support_tickets;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

DO $$ BEGIN
  DROP POLICY IF EXISTS "user gère son consentement" ON cookie_consents;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

-- ── 1. PROFILES ──────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS profiles (
  id                  uuid REFERENCES auth.users ON DELETE CASCADE PRIMARY KEY,
  role                text NOT NULL CHECK (role IN ('patient','dietitian','prescriber','admin')),
  prenom              text,
  nom                 text,
  email               text,
  tel                 text,
  ville               text,
  -- Secteur d'exercice. La colonne derivee `departement` et l'affectation
  -- des demandes sont ajoutees par sql/affectation-dieteticien.sql, a jouer
  -- APRES ce fichier : `departement` est une colonne generee, elle ne peut
  -- pas etre declaree ici en texte simple sans casser la migration.
  code_postal         text,
  site_web            text,
  cabinet             text,
  rpps                text,
  specialite          text,
  adeli               text,
  iban                text,
  bic                 text,
  titulaire_compte    text,
  formule             text DEFAULT 'essentiel',
  statut_rpps         text DEFAULT 'en_attente',
  -- Aucune commission NutriDoc : le diététicien encaisse 100 % via Stripe Connect
  profession          text,
  siret               text,
  credits             int  DEFAULT 0,
  credits_parrainage  int  DEFAULT 0,
  code_parrainage     text UNIQUE,
  parrain_id          uuid REFERENCES auth.users,
  pack                text,
  mode_pilote         boolean DEFAULT false,
  objectifs_autorises text[],
  statut              text DEFAULT 'actif',
  avatar_url          text,
  notes               text,
  created_at          timestamptz DEFAULT now(),
  updated_at          timestamptz DEFAULT now()
);
ALTER TABLE profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user voit son profil" ON profiles
  FOR ALL USING (auth.uid() = id);
-- Les colonnes sensibles (role, credits, formule, statut_rpps...) sont
-- protégées par le déclencheur profiles_verrou_privileges, en fin de fichier.

-- Fonctions de contrôle utilisées par les politiques RLS. SECURITY DEFINER :
-- une politique sur une table ne peut pas relire profiles elle-même sans
-- récursion. search_path fixé : sans lui, une fonction SECURITY DEFINER peut
-- être détournée par un objet homonyme placé dans un autre schéma.
-- Telles qu'en base au 01/10/2026 (elles n'étaient décrites nulle part dans
-- le dépôt).
CREATE OR REPLACE FUNCTION public.est_admin()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
  select exists (select 1 from public.profiles where id = auth.uid() and role = 'admin');
$fn$;

-- Diététicien dont le RPPS a été validé. Depuis le 01/10/2026, seule
-- l'administratrice (ou un traitement serveur) peut poser ce statut.
CREATE OR REPLACE FUNCTION public.est_diet_verifie()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
  select exists (
    select 1 from public.profiles
    where id = auth.uid()
      and role = 'dietitian'
      and coalesce(statut_rpps, '') in ('verifie_auto', 'verifie_manuel')
  );
$fn$;

-- ── 2. BILANS ────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS bilans (
  id             uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  patient_id     uuid REFERENCES auth.users ON DELETE CASCADE,
  prenom         text, nom text, age int, sexe text, ville text,
  -- code_postal : secteur du patient, base de l'affectation automatique.
  -- dietitian_id / assigned_at : praticien affecte et depart du delai de
  -- 24 h avant bascule nationale. Voir sql/affectation-dieteticien.sql.
  code_postal    text,
  dietitian_id   uuid REFERENCES auth.users,
  assigned_at    timestamptz,
  -- date_naissance : source de verite de l’age. `age` reste l’age au moment
  -- du bilan. Voir sql/date-naissance.sql et la vue v_bilans_age.
  date_naissance date,
  poids          numeric, taille numeric, poids_objectif numeric,
  objectif       text, activite text, regime text,
  allergies      text, aversions text, budget text,
  alertes_sante  text[] DEFAULT '{}',
  travail        text, sport text, sport_freq int, sport_duree int,
  sommeil        text, tabagisme text, hydratation text,
  fringales      text, temps_repas text,
  repas_matin    text, repas_midi text, repas_soir text,
  statut         text DEFAULT 'en_attente',
  paiement       text DEFAULT 'gratuit',
  paid_at        timestamptz, stripe_id text, montant int,
  created_at     timestamptz DEFAULT now()
);
ALTER TABLE bilans ENABLE ROW LEVEL SECURITY;
CREATE POLICY "patient voit son bilan" ON bilans
  FOR ALL USING (auth.uid() = patient_id);
CREATE POLICY "diet voit tous les bilans" ON bilans
  FOR SELECT USING (auth.uid() = patient_id
    OR EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'dietitian'));

-- ── 3. PLANS ─────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS plans (
  id            uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  patient_id    uuid REFERENCES auth.users,
  dietitian_id  uuid REFERENCES auth.users,
  bilan_id      uuid REFERENCES bilans(id),
  contenu       jsonb DEFAULT '{}',
  statut        text DEFAULT 'en_attente'
                CHECK (statut IN ('en_attente','paid','in_progress','valide','livre','expire')),
  paid_at       timestamptz, valide_at timestamptz, livre_at timestamptz,
  stripe_id     text, montant int DEFAULT 2990, pdf_url text, -- 29,90€ public · 24,90€ (2490) si code partenaire
  created_at    timestamptz DEFAULT now()
);
ALTER TABLE plans ENABLE ROW LEVEL SECURITY;
CREATE POLICY "patient voit son plan" ON plans
  FOR SELECT USING (auth.uid() = patient_id);
CREATE POLICY "diet gère ses plans" ON plans
  FOR ALL USING (auth.uid() = dietitian_id);

-- ── 4. VISIOS ────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS visios (
  id              uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  patient_id      uuid REFERENCES auth.users,
  dietitian_id    uuid REFERENCES auth.users,
  slot_key        text,
  statut          text DEFAULT 'en_attente'
                  CHECK (statut IN ('en_attente','confirmee','annulee','terminee')),
  montant         int DEFAULT 5500,
  reversement     int DEFAULT 4700,
  stripe_id       text, confirmed_at timestamptz,
  lien_visio      text, attestation_url text,
  created_at      timestamptz DEFAULT now()
);
ALTER TABLE visios ENABLE ROW LEVEL SECURITY;
CREATE POLICY "patient voit ses visios" ON visios
  FOR SELECT USING (auth.uid() = patient_id);
CREATE POLICY "diet gère ses visios" ON visios
  FOR ALL USING (auth.uid() = dietitian_id);

-- ── 5. ALERTES SANTÉ (ex red flags) ─────────────────────────
CREATE TABLE IF NOT EXISTS alertes (
  id              uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  type            text DEFAULT 'alerte_sante',
  patient_id      uuid REFERENCES auth.users,
  patient_prenom  text,
  flags           text[],
  lu              boolean DEFAULT false,
  created_at      timestamptz DEFAULT now()
);
ALTER TABLE alertes ENABLE ROW LEVEL SECURITY;
CREATE POLICY "diet voit les alertes" ON alertes
  FOR ALL USING (
    EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'dietitian')
  );

-- ── 6. FILE D'ATTENTE ────────────────────────────────────────
CREATE TABLE IF NOT EXISTS queue_plans (
  id                  uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  -- Patient
  patient_id          uuid REFERENCES auth.users,
  patient_prenom      text, ville text, objectif text,
  bilan_id            uuid REFERENCES bilans(id),
  -- Source de la commande
  source              text DEFAULT 'patient'
                      CHECK (source IN ('patient','prescripteur','partenaire')),
  prescripteur_id     uuid REFERENCES auth.users,  -- null si source=patient
  partenaire_id       uuid REFERENCES auth.users,  -- null si source!=partenaire
  batch_id            uuid,                         -- groupe de commandes B2B
  -- Type et statut
  type                text DEFAULT 'plan',
  statut              text DEFAULT 'pending'
                      CHECK (statut IN ('pending','accepted','in_progress','delivered','expired','cancelled')),
  -- Priorité file d'attente
  -- 0=standard patient | 1=prescripteur | 2=partenaire Pro | 3=partenaire urgence
  priorite            int DEFAULT 0,
  tentatives          int DEFAULT 0,
  -- Diét. assigné
  dietitian_id        uuid REFERENCES auth.users,
  accepted_at         timestamptz,
  delivered_at        timestamptz,
  expires_at          timestamptz DEFAULT (now() + INTERVAL '48 hours'),
  -- Financier — NutriDoc 0% marge sur les plans
  -- Le tarif plan est négocié directement entre le partenaire/prescripteur et le diét.
  -- NutriDoc se rémunère uniquement sur l'abonnement mensuel du partenaire
  tarif_plan_convenu  numeric(8,2) DEFAULT 18.00,   -- tarif convenu avec le diét. (à titre informatif)
  abonnement_mensuel  numeric(8,2) DEFAULT 0.00,    -- ce que paie le partenaire à NutriDoc/mois
  -- Méta
  notes_medicales     text,
  created_at          timestamptz DEFAULT now(),
  updated_at          timestamptz DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_queue_statut  ON queue_plans(statut);
CREATE INDEX IF NOT EXISTS idx_queue_ville   ON queue_plans(ville);
CREATE INDEX IF NOT EXISTS idx_queue_created ON queue_plans(created_at);
ALTER TABLE queue_plans ENABLE ROW LEVEL SECURITY;
CREATE POLICY "patient voit sa demande"  ON queue_plans
  FOR SELECT USING (auth.uid() = patient_id);
CREATE POLICY "patient crée une demande" ON queue_plans
  FOR INSERT WITH CHECK (auth.uid() = patient_id);
-- Diététiciens vérifiés seulement. Avant le 01/10/2026, ces deux règles
-- s'appliquaient à tous (visiteurs anonymes compris) avec « dietitian_id IS
-- NULL » : toute demande libre était lisible et modifiable par n'importe qui.
-- Voir sql/2026-10-01-securite-lot1-profils-file.sql.
CREATE POLICY "diet voit les demandes"   ON queue_plans
  FOR SELECT TO authenticated
  USING (public.est_diet_verifie()
         AND (dietitian_id = (SELECT auth.uid()) OR dietitian_id IS NULL));
CREATE POLICY "diet met à jour demande"  ON queue_plans
  FOR UPDATE TO authenticated
  USING (public.est_diet_verifie()
         AND (dietitian_id = (SELECT auth.uid()) OR dietitian_id IS NULL))
  -- On ne peut s'attribuer une demande qu'à soi-même.
  WITH CHECK (public.est_diet_verifie() AND dietitian_id = (SELECT auth.uid()));

-- security_invoker : la vue applique la RLS de l'appelant au lieu des droits
-- de son propriétaire. Sans cette option, elle contourne la RLS de queue_plans.
-- À garder dans le CREATE : un CREATE OR REPLACE sans WITH efface l'option.
-- Voir sql/2026-10-01-vues-security-invoker.sql.
CREATE OR REPLACE VIEW queue_metrics WITH (security_invoker = true) AS
SELECT
  count(*) FILTER (WHERE statut = 'pending')   AS pending_count,
  count(*) FILTER (WHERE statut = 'accepted')  AS accepted_count,
  count(*) FILTER (WHERE statut = 'delivered') AS delivered_count,
  count(*) FILTER (WHERE statut = 'expired')   AS expired_count,
  round(avg(EXTRACT(EPOCH FROM (delivered_at - created_at))/3600)
    FILTER (WHERE statut = 'delivered'), 1)    AS avg_delay_hours,
  count(*) FILTER (WHERE statut = 'pending'
    AND created_at < now() - INTERVAL '4 hours') AS overdue_count
FROM queue_plans
WHERE created_at > now() - INTERVAL '7 days';

REVOKE ALL ON queue_metrics FROM anon, authenticated;
GRANT SELECT ON queue_metrics TO authenticated;

-- ── 7. CRM PRESCRIPTEURS (sans photos) ──────────────────────
CREATE TABLE IF NOT EXISTS clients_prescripteur (
  id                uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  prescripteur_id   uuid REFERENCES auth.users ON DELETE CASCADE,
  prenom text, nom text, age int,
  poids_initial numeric, taille numeric, objectif text,
  statut text DEFAULT 'en_cours', notes text,
  mesures jsonb DEFAULT '[]', plans jsonb DEFAULT '[]',
  rappel_date timestamptz,
  created_at timestamptz DEFAULT now()
);
ALTER TABLE clients_prescripteur ENABLE ROW LEVEL SECURITY;
CREATE POLICY "prescripteur voit ses clients" ON clients_prescripteur
  FOR ALL USING (auth.uid() = prescripteur_id);

-- ── 8. DEMANDES PLANS ────────────────────────────────────────
CREATE TABLE IF NOT EXISTS demandes_plans (
  id                uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  client_id         uuid REFERENCES clients_prescripteur,
  prescripteur_id   uuid REFERENCES auth.users,
  objectif text, notes text, credits_utilises int DEFAULT 1,
  statut text DEFAULT 'en_attente',
  created_at timestamptz DEFAULT now()
);
ALTER TABLE demandes_plans ENABLE ROW LEVEL SECURITY;
CREATE POLICY "prescripteur voit ses demandes" ON demandes_plans
  FOR ALL USING (auth.uid() = prescripteur_id);
CREATE POLICY "diet voit les demandes pro" ON demandes_plans
  FOR SELECT USING (
    EXISTS (SELECT 1 FROM profiles WHERE id = auth.uid() AND role = 'dietitian')
  );

-- ── 9. FACTURES PRESCRIPTEUR ─────────────────────────────────
CREATE TABLE IF NOT EXISTS factures_prescripteur (
  id              uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  prescriber_id   uuid REFERENCES auth.users,
  numero text UNIQUE, pack text, credits int,
  montant_ht int, montant_ttc int, stripe_id text,
  created_at timestamptz DEFAULT now()
);
ALTER TABLE factures_prescripteur ENABLE ROW LEVEL SECURITY;
CREATE POLICY "prescripteur voit ses factures" ON factures_prescripteur
  FOR SELECT USING (auth.uid() = prescriber_id);

-- ── 10. TICKETS SUPPORT ──────────────────────────────────────
CREATE TABLE IF NOT EXISTS support_tickets (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id uuid REFERENCES auth.users,
  user_role text, user_nom text, user_email text,
  categorie text NOT NULL, titre text NOT NULL, description text NOT NULL,
  priorite text DEFAULT 'normale' CHECK (priorite IN ('basse','normale','haute','urgente')),
  statut   text DEFAULT 'ouvert'  CHECK (statut  IN ('ouvert','en_cours','resolu','ferme')),
  reponse text, repondu_at timestamptz,
  created_at timestamptz DEFAULT now()
);
ALTER TABLE support_tickets ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user voit ses tickets" ON support_tickets
  FOR ALL USING (auth.uid() = user_id);

-- ── 11. COOKIE CONSENTS ──────────────────────────────────────
CREATE TABLE IF NOT EXISTS cookie_consents (
  id uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id uuid REFERENCES auth.users,
  essential boolean DEFAULT true, analytics boolean DEFAULT false,
  version text DEFAULT '1.0',
  created_at timestamptz DEFAULT now()
);
ALTER TABLE cookie_consents ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user gère son consentement" ON cookie_consents
  FOR ALL USING (auth.uid() = user_id);

-- ── 12. PARRAINAGES ──────────────────────────────────────────
DO $$ BEGIN
  DROP POLICY IF EXISTS "user voit ses parrainages" ON parrainages;
EXCEPTION WHEN undefined_table THEN NULL; END $$;

CREATE TABLE IF NOT EXISTS parrainages (
  id              uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  parrain_id      uuid REFERENCES auth.users,
  filleul_id      uuid REFERENCES auth.users,
  type_filleul    text CHECK (type_filleul IN ('patient','dietitian','prescriber')),
  credits_offerts int DEFAULT 5,
  statut          text DEFAULT 'en_attente' CHECK (statut IN ('en_attente','valide','expire')),
  valide_at       timestamptz,
  created_at      timestamptz DEFAULT now()
);
ALTER TABLE parrainages ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user voit ses parrainages" ON parrainages
  FOR SELECT USING (auth.uid() = parrain_id OR auth.uid() = filleul_id);

-- ── 13. EMAIL TEMPLATES (admin) ──────────────────────────────
CREATE TABLE IF NOT EXISTS email_templates (
  id          uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  slug        text UNIQUE NOT NULL,
  nom         text NOT NULL,
  sujet       text NOT NULL,
  corps_html  text NOT NULL,
  actif       boolean DEFAULT true,
  created_at  timestamptz DEFAULT now(),
  updated_at  timestamptz DEFAULT now()
);

-- ── 14. TRIGGERS ─────────────────────────────────────────────
-- Création du profil à l'inscription. Les métadonnées viennent du navigateur
-- (options.data de auth.signUp) : on ne leur fait pas confiance pour ce qui
-- donne des droits. Le rôle est borné à trois valeurs ('admin' s'accorde à la
-- main, voir sql/acces-admin.sql) ; la formule démarre à 'essentiel' et les
-- crédits à 0, l'inscription étant gratuite.
-- Voir sql/2026-10-01-securite-lot1-profils-file.sql.
CREATE OR REPLACE FUNCTION handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_code text;
  v_role text;
BEGIN
  -- Générer un code parrainage unique
  v_code := UPPER(SUBSTRING(MD5(NEW.id::text || NOW()::text), 1, 8));

  v_role := lower(COALESCE(NEW.raw_user_meta_data->>'role', 'patient'));
  IF v_role NOT IN ('patient', 'dietitian', 'prescriber') THEN
    v_role := 'patient';
  END IF;

  INSERT INTO public.profiles (
    id, role, prenom, nom, email, tel,
    rpps, specialite, cabinet, profession, siret,
    formule, pack, credits, credits_total,
    code_parrainage, statut, created_at
  )
  VALUES (
    NEW.id,
    v_role,
    COALESCE(NEW.raw_user_meta_data->>'prenom', ''),
    COALESCE(NEW.raw_user_meta_data->>'nom', ''),
    NEW.email,
    NEW.raw_user_meta_data->>'tel',
    NEW.raw_user_meta_data->>'rpps',
    NEW.raw_user_meta_data->>'specialite',
    NEW.raw_user_meta_data->>'cabinet',
    NEW.raw_user_meta_data->>'profession',
    NEW.raw_user_meta_data->>'siret',
    'essentiel',
    NULLIF(NEW.raw_user_meta_data->>'pack', ''),
    0, 0,
    v_code,
    'actif',
    NOW()
  )
  ON CONFLICT (id) DO UPDATE SET
    prenom     = COALESCE(EXCLUDED.prenom,     profiles.prenom),
    nom        = COALESCE(EXCLUDED.nom,        profiles.nom),
    tel        = COALESCE(EXCLUDED.tel,        profiles.tel),
    rpps       = COALESCE(EXCLUDED.rpps,       profiles.rpps),
    specialite = COALESCE(EXCLUDED.specialite, profiles.specialite),
    cabinet    = COALESCE(EXCLUDED.cabinet,    profiles.cabinet),
    profession = COALESCE(EXCLUDED.profession, profiles.profession),
    siret      = COALESCE(EXCLUDED.siret,      profiles.siret),
    pack       = COALESCE(EXCLUDED.pack,       profiles.pack);
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  -- Ne jamais bloquer la création du compte Auth en cas d'erreur profil
  RAISE WARNING 'handle_new_user error: %', SQLERRM;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE PROCEDURE handle_new_user();

CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN NEW.updated_at = now(); RETURN NEW; END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS profiles_updated_at ON profiles;
CREATE TRIGGER profiles_updated_at
  BEFORE UPDATE ON profiles
  FOR EACH ROW EXECUTE PROCEDURE update_updated_at();

-- ============================================================
-- FIN — 13 tables · 1 vue · 2 triggers · RLS partout
-- ============================================================

-- ── Colonnes abonnement patient (à ajouter si schéma déjà déployé) ──
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS niveau_abo  text DEFAULT 'gratuit';
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS abo_debut   timestamptz;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS abo_fin     timestamptz;

-- ── PARTENAIRES B2B ──────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS partenaires_b2b (
  id                  uuid DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id             uuid REFERENCES auth.users ON DELETE CASCADE,
  -- Identité
  raison_sociale      text NOT NULL,
  type_structure      text CHECK (type_structure IN (
                        'salle_sport','club_sport','clinique','mutuelle',
                        'entreprise','reseau','autre')),
  siret               text,
  -- Contact
  nom_contact         text,
  email               text,
  tel                 text,
  -- Contrat
  offre               text DEFAULT 'decouverte'
                      CHECK (offre IN ('decouverte','pro','volume','grand_compte')),
  credits_total       int DEFAULT 0,
  credits_utilises    int DEFAULT 0,
  -- Modèle SaaS : NutriDoc se rémunère sur l'abonnement, 0% sur les plans
  abonnement_mensuel_ht numeric(8,2) DEFAULT 99.00, -- abonnement mensuel NutriDoc
  tarif_plan_dieteticien numeric(6,2) DEFAULT 18.00, -- tarif plan négocié avec le diét. (info seulement)
  -- File d'attente
  priorite_queue      int DEFAULT 2,    -- 2=partenaire standard, 3=partenaire urgent
  quota_mensuel_max   int DEFAULT NULL, -- plafond mensuel (null=illimité)
  plans_ce_mois       int DEFAULT 0,    -- compteur auto-réinitialisé
  -- Facturation
  facturation_mode    text DEFAULT 'prepaye'
                      CHECK (facturation_mode IN ('prepaye','mensuel','annuel')),
  date_debut          date DEFAULT current_date,
  date_fin            date,
  -- Marque blanche
  logo_url            text,
  marque_blanche      boolean DEFAULT false,
  -- Statut
  statut              text DEFAULT 'prospect'
                      CHECK (statut IN ('prospect','actif','suspendu','resilié')),
  notes               text,
  created_at          timestamptz DEFAULT now(),
  updated_at          timestamptz DEFAULT now()
);

-- Index performance pour la file d'attente B2B
CREATE INDEX IF NOT EXISTS idx_partenaires_statut ON partenaires_b2b(statut);
CREATE INDEX IF NOT EXISTS idx_queue_priorite ON queue_plans(priorite DESC, created_at ASC);
CREATE INDEX IF NOT EXISTS idx_queue_partenaire ON queue_plans(partenaire_id, statut);
CREATE INDEX IF NOT EXISTS idx_queue_batch ON queue_plans(batch_id);

-- Vue pour le dashboard diét. : file d'attente priorisée
-- security_invoker : même raison que queue_metrics, la RLS de queue_plans s'applique.
CREATE OR REPLACE VIEW v_queue_prioritaire WITH (security_invoker = true) AS
SELECT
  q.*,
  CASE
    WHEN q.priorite = 3 THEN '🔴 Urgent partenaire'
    WHEN q.priorite = 2 THEN '🟠 Partenaire'
    WHEN q.priorite = 1 THEN '🔵 Prescripteur'
    ELSE '⚪ Patient direct'
  END AS priorite_label,
  EXTRACT(EPOCH FROM (q.expires_at - now())) / 3600 AS heures_restantes
FROM queue_plans q
WHERE q.statut IN ('pending', 'accepted', 'in_progress')
ORDER BY q.priorite DESC, q.created_at ASC;

REVOKE ALL ON v_queue_prioritaire FROM anon, authenticated;
GRANT SELECT ON v_queue_prioritaire TO authenticated;

-- RLS partenaires_b2b
ALTER TABLE partenaires_b2b ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN
  DROP POLICY IF EXISTS "partenaire voit son profil" ON partenaires_b2b;
EXCEPTION WHEN undefined_object THEN NULL; END $$;
CREATE POLICY "partenaire voit son profil" ON partenaires_b2b
  FOR ALL USING (auth.uid() = user_id);
-- Trigger sur confirmation email (Supabase active email_confirmed_at sur UPDATE)
DROP TRIGGER IF EXISTS on_auth_user_confirmed ON auth.users;
CREATE TRIGGER on_auth_user_confirmed
  AFTER UPDATE OF email_confirmed_at ON auth.users
  FOR EACH ROW
  WHEN (OLD.email_confirmed_at IS NULL AND NEW.email_confirmed_at IS NOT NULL)
  EXECUTE PROCEDURE handle_new_user();

-- ── VERROU DES COLONNES SENSIBLES DE PROFILES ───────────────────────────────
-- Sans lui, la règle « user voit son profil » (FOR ALL, sans restriction de
-- colonnes) laisse chacun se donner role='admin', des crédits, une formule ou
-- un statut RPPS vérifié. Pour les requêtes venant du site (anon /
-- authenticated), les colonnes sensibles reprennent silencieusement leur
-- ancienne valeur ; l'administratrice, le SQL Editor, les fonctions serveur
-- (service_role) et Supabase Auth gardent la main.
-- Voir sql/2026-10-01-securite-lot1-profils-file.sql.

-- Colonnes protégées par le verrou, présentes en base mais pas toujours
-- déclarées plus haut (certaines viennent de sql/verification-comptes.sql).
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS credits_total     int DEFAULT 0;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS email_verified_at timestamptz;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS siret_verifie     boolean DEFAULT false;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS stripe_account_id text;
ALTER TABLE profiles ADD COLUMN IF NOT EXISTS stripe_nom_match  boolean;

-- SECURITY INVOKER (par défaut) : c'est ce qui permet de lire dans
-- current_user le rôle réel de l'appelant.
CREATE OR REPLACE FUNCTION public.verrou_privileges_profil()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $fn$
BEGIN
  IF current_user NOT IN ('anon', 'authenticated') OR public.est_admin() THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    NEW.role                := OLD.role;
    NEW.statut              := OLD.statut;
    NEW.formule             := OLD.formule;
    NEW.niveau_abo          := OLD.niveau_abo;
    NEW.abo_debut           := OLD.abo_debut;
    NEW.abo_fin             := OLD.abo_fin;
    NEW.mode_pilote         := OLD.mode_pilote;
    NEW.objectifs_autorises := OLD.objectifs_autorises;
    NEW.credits             := OLD.credits;
    NEW.credits_total       := OLD.credits_total;
    NEW.credits_parrainage  := OLD.credits_parrainage;
    NEW.parrain_id          := OLD.parrain_id;
    NEW.code_parrainage     := OLD.code_parrainage;
    NEW.siret_verifie       := OLD.siret_verifie;
    NEW.stripe_account_id   := OLD.stripe_account_id;
    NEW.stripe_nom_match    := OLD.stripe_nom_match;
    NEW.email_verified_at   := OLD.email_verified_at;
    -- Le statut RPPS ne monte jamais à l'initiative de l'utilisateur ;
    -- changer de numéro RPPS le remet en attente de validation.
    IF NEW.rpps IS DISTINCT FROM OLD.rpps THEN
      NEW.statut_rpps := 'en_attente';
    ELSE
      NEW.statut_rpps := OLD.statut_rpps;
    END IF;

  ELSE  -- INSERT direct depuis le site (profil manquant)
    IF NEW.role IS NULL OR NEW.role NOT IN ('patient', 'dietitian', 'prescriber') THEN
      NEW.role := 'patient';
    END IF;
    NEW.statut              := 'actif';
    NEW.formule             := 'essentiel';
    NEW.niveau_abo          := 'gratuit';
    NEW.abo_debut           := NULL;
    NEW.abo_fin             := NULL;
    NEW.mode_pilote         := false;
    NEW.objectifs_autorises := NULL;
    NEW.credits             := 0;
    NEW.credits_total       := 0;
    NEW.credits_parrainage  := 0;
    NEW.parrain_id          := NULL;
    NEW.statut_rpps         := 'en_attente';
    NEW.siret_verifie       := false;
    NEW.stripe_account_id   := NULL;
    NEW.stripe_nom_match    := NULL;
    NEW.email_verified_at   := NULL;
  END IF;

  RETURN NEW;
END;
$fn$;

REVOKE ALL ON FUNCTION public.verrou_privileges_profil() FROM public, anon, authenticated;

DROP TRIGGER IF EXISTS profiles_verrou_privileges ON profiles;
CREATE TRIGGER profiles_verrou_privileges
  BEFORE INSERT OR UPDATE ON profiles
  FOR EACH ROW EXECUTE FUNCTION public.verrou_privileges_profil();
