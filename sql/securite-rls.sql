-- ═══════════════════════════════════════════════════════════════════════════
--  NutriDoc — Durcissement de sécurité (RLS + élévation de privilèges)
--  Script idempotent : relançable sans risque.
--
--  ⚠ ÉTAT AU 01/10/2026 : ce script n'avait jamais été appliqué en base.
--    L'audit de sécurité du 01/10/2026 le reprend par lots (fichiers
--    sql/2026-10-01-*) : les sections 1 et 3 sont remplacées, la section 5
--    est traitée par sql/2026-10-01-vues-security-invoker.sql, les autres
--    seront revues par les lots suivants. Ne pas l'exécuter en entier.
--
--  ⚠ À exécuter dans le SQL Editor Supabase du projet phgjpwaptrrjonoimmne.
--    Lire chaque section avant de lancer : les blocs 3 et 4 resserrent des
--    accès dont dépend peut-être l'espace diététicien.
--
--  ─────────────────────────────────────────────────────────────────────────
--  POURQUOI
--  Le site est 100 % statique : aucun serveur applicatif ne s'interpose entre
--  le navigateur et la base. Tout ce que fait le JavaScript, un visiteur peut
--  le refaire à la main depuis la console de son navigateur, avec la clé anon
--  publiée dans js/core/auth.js. La sécurité ne repose donc PAS sur le code
--  des pages : elle repose entièrement sur les règles ci-dessous.
--
--  Corollaire : masquer un bouton, rediriger vers login.html ou vérifier un
--  rôle en JavaScript ne protège rien. Ce sont des choix d'affichage.
--  ═══════════════════════════════════════════════════════════════════════════


-- ═══════════════════════════════════════════════════════════════════════════
--  1. FAILLE CRITIQUE — N'IMPORTE QUI POUVAIT DEVENIR ADMINISTRATEUR
-- ═══════════════════════════════════════════════════════════════════════════
--
--  Deux chemins, indépendants l'un de l'autre :
--
--  (a) À l'inscription. handle_new_user() recopie sans filtre
--      raw_user_meta_data->>'role' dans profiles.role. Or ces métadonnées
--      viennent du client, dans options.data de auth.signUp(). Il suffisait
--      d'une ligne dans la console d'un navigateur :
--
--        await sb.auth.signUp({ email, password,
--                               options:{ data:{ role:'admin' } } })
--
--      Le compte créé arrivait directement avec role='admin', et
--      admin-auth.js — qui teste exactement profil.role === 'admin' —
--      ouvrait le back-office.
--
--  (b) Après coup. La politique « user voit son profil » est en FOR ALL
--      USING (auth.uid() = id), sans WITH CHECK restreignant les colonnes.
--      Elle autorise donc l'UPDATE de sa PROPRE ligne, colonne role incluse :
--
--        await sb.from('profiles').update({ role:'admin' }).eq('id', monId)
--
--      Le même mécanisme permettait de s'attribuer des crédits
--      (credits = 99999), de faire passer statut_rpps à 'valide' — ce qui
--      contourne la validation manuelle RPPS mise en place au commit
--      308d5b1 — ou de changer de formule sans payer.
--
--  Correctif : les colonnes de privilège deviennent non modifiables par leur
--  propriétaire. Seul un administrateur, ou un traitement hors session
--  (service_role / SQL Editor, où auth.uid() est NULL), peut les écrire.

-- ▶ REMPLACÉ le 01/10/2026 par sql/2026-10-01-securite-lot1-profils-file.sql
--   (verrou des colonnes sensibles + handle_new_user borné), appliqué en base.
--   L'ancien code de cette section a été retiré : relancé, il aurait remplacé
--   le verrou par une version moins stricte (contournable avec la clé anon,
--   statut SIRET et compte Stripe non protégés). est_admin() est décrite dans
--   supabase-schema.sql ; a_le_role() n'est plus utilisée (remplacée par
--   est_diet_verifie(), qui exige un RPPS validé).


-- ═══════════════════════════════════════════════════════════════════════════
--  2. TABLE email_templates — AUCUNE RLS
-- ═══════════════════════════════════════════════════════════════════════════
--  Seule table du schéma sans ENABLE ROW LEVEL SECURITY (les 13 autres l'ont).
--  Dans Supabase, une table du schéma public sans RLS est exposée en lecture
--  ET en écriture à travers PostgREST, y compris au rôle anon.
--  corps_html est le contenu des e-mails transactionnels envoyés à vos
--  utilisateurs : un tiers pouvait le réécrire et faire partir depuis votre
--  domaine des e-mails de hameçonnage vers vos diététiciens et vos patients.
ALTER TABLE public.email_templates ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "admin gere les modeles email" ON public.email_templates;
CREATE POLICY "admin gere les modeles email" ON public.email_templates
  FOR ALL USING (public.est_admin()) WITH CHECK (public.est_admin());


-- ═══════════════════════════════════════════════════════════════════════════
--  3. queue_plans — FILE D'ATTENTE LISIBLE ET MODIFIABLE PAR TOUS
-- ═══════════════════════════════════════════════════════════════════════════
--  Les politiques d'origine :
--     FOR SELECT USING (auth.uid() = dietitian_id OR dietitian_id IS NULL)
--     FOR UPDATE USING (auth.uid() = dietitian_id OR dietitian_id IS NULL)
--  ne vérifient aucun rôle. « dietitian_id IS NULL » est vrai pour toute
--  demande non encore attribuée — c'est-à-dire toute la file d'attente.
--  N'importe quel compte, y compris un patient inscrit en trente secondes,
--  pouvait donc lire notes_medicales, patient_prenom, ville et objectif de
--  tous les patients en attente ; et, par l'UPDATE, s'attribuer les demandes,
--  changer leur statut ou leur tarif.

-- ▶ REMPLACÉ le 01/10/2026 par sql/2026-10-01-securite-lot1-profils-file.sql,
--   appliqué en base : mêmes règles, mais réservées aux diététiciens dont le
--   RPPS est validé (est_diet_verifie()) et limitées aux comptes connectés.


-- ═══════════════════════════════════════════════════════════════════════════
--  4. alertes — FOR ALL AU LIEU DE SELECT
-- ═══════════════════════════════════════════════════════════════════════════
--  « diet voit les alertes » est en FOR ALL : le nom dit SELECT, la politique
--  autorise aussi DELETE. Un compte diététicien pouvait effacer toutes les
--  alertes santé de la plateforme. Ces alertes signalent des situations à
--  risque : leur suppression n'est pas un incident de données, c'est un
--  incident clinique.
DROP POLICY IF EXISTS "diet voit les alertes"  ON public.alertes;
DROP POLICY IF EXISTS "diet lit les alertes"   ON public.alertes;
DROP POLICY IF EXISTS "diet marque alerte lue" ON public.alertes;

CREATE POLICY "diet lit les alertes" ON public.alertes
  FOR SELECT USING (public.a_le_role('dietitian'));

-- Marquer « lu » reste nécessaire ; supprimer ne l'est pas.
CREATE POLICY "diet marque alerte lue" ON public.alertes
  FOR UPDATE USING (public.a_le_role('dietitian'))
  WITH CHECK (public.a_le_role('dietitian'));


-- ═══════════════════════════════════════════════════════════════════════════
--  5. Vue queue_metrics — CONTOURNEMENT DE RLS
-- ═══════════════════════════════════════════════════════════════════════════
--  Une vue s'exécute avec les droits de son propriétaire, pas de l'appelant :
--  elle traverse la RLS de queue_plans. Ici l'exposition se limite à des
--  agrégats, mais la règle vaut pour toute vue ajoutée plus tard.
--  security_invoker (PostgreSQL 15+, ce qui est le cas sur Supabase) rétablit
--  l'application de la RLS de l'appelant.
--  Ce réglage s'était perdu (un CREATE OR REPLACE VIEW sans WITH l'efface) et
--  trois autres vues avaient le même défaut : voir
--  sql/2026-10-01-vues-security-invoker.sql.
DO $blk$
BEGIN
  IF to_regclass('public.queue_metrics') IS NOT NULL THEN
    EXECUTE 'ALTER VIEW public.queue_metrics SET (security_invoker = true)';
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'queue_metrics : security_invoker non appliqué (%)', SQLERRM;
END $blk$;


-- ═══════════════════════════════════════════════════════════════════════════
--  6. WITH CHECK explicites
-- ═══════════════════════════════════════════════════════════════════════════
--  Politiques en FOR ALL USING (auth.uid() = colonne_proprietaire) sans
--  WITH CHECK. PostgreSQL réutilise alors l'expression USING, ce qui couvre
--  l'essentiel — mais l'expliciter documente l'intention et protège des
--  variantes futures (ajout d'un FOR UPDATE séparé, par exemple).
DROP POLICY IF EXISTS "prescripteur voit ses clients" ON public.clients_prescripteur;
CREATE POLICY "prescripteur voit ses clients" ON public.clients_prescripteur
  FOR ALL USING (auth.uid() = prescripteur_id)
  WITH CHECK (auth.uid() = prescripteur_id);

DROP POLICY IF EXISTS "prescripteur voit ses demandes" ON public.demandes_plans;
CREATE POLICY "prescripteur voit ses demandes" ON public.demandes_plans
  FOR ALL USING (auth.uid() = prescripteur_id)
  WITH CHECK (auth.uid() = prescripteur_id);

DROP POLICY IF EXISTS "user voit ses tickets" ON public.support_tickets;
CREATE POLICY "user voit ses tickets" ON public.support_tickets
  FOR ALL USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "user gère son consentement" ON public.cookie_consents;
CREATE POLICY "user gère son consentement" ON public.cookie_consents
  FOR ALL USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "diet gère ses plans" ON public.plans;
CREATE POLICY "diet gère ses plans" ON public.plans
  FOR ALL USING (auth.uid() = dietitian_id)
  WITH CHECK (auth.uid() = dietitian_id);

DROP POLICY IF EXISTS "diet gère ses visios" ON public.visios;
CREATE POLICY "diet gère ses visios" ON public.visios
  FOR ALL USING (auth.uid() = dietitian_id)
  WITH CHECK (auth.uid() = dietitian_id);


-- ═══════════════════════════════════════════════════════════════════════════
--  7. À DÉCIDER — bilans : tout diététicien lit TOUS les bilans
-- ═══════════════════════════════════════════════════════════════════════════
--  Politique actuelle, volontairement NON modifiée par ce script :
--
--    CREATE POLICY "diet voit tous les bilans" ON bilans
--      FOR SELECT USING (auth.uid() = patient_id
--        OR EXISTS (SELECT 1 FROM profiles
--                   WHERE id = auth.uid() AND role = 'dietitian'));
--
--  Un compte diététicien lit l'intégralité des bilans de la plateforme :
--  poids, pathologies, alertes_sante, habitudes. Ce sont des données de santé
--  au sens de l'article 9 du RGPD. Le principe de minimisation (art. 5.1.c)
--  veut qu'un praticien n'accède qu'aux dossiers dont il a la charge, et
--  l'article L1110-4 du code de la santé publique — que vos CGU citent déjà —
--  réserve le partage à l'équipe de soins du patient.
--
--  Je ne l'applique pas à votre place : si l'espace diététicien affiche la
--  file d'attente en lisant bilans directement, restreindre ici viderait
--  l'écran. Vérifiez d'abord js/features/dietitian.js, puis décommentez si le
--  parcours passe bien par queue_plans.
--
-- DROP POLICY IF EXISTS "diet voit tous les bilans" ON public.bilans;
-- CREATE POLICY "diet voit les bilans qui lui sont confies" ON public.bilans
--   FOR SELECT USING (
--     auth.uid() = patient_id
--     OR EXISTS (SELECT 1 FROM public.plans p
--                WHERE p.bilan_id = bilans.id AND p.dietitian_id = auth.uid())
--     OR EXISTS (SELECT 1 FROM public.queue_plans q
--                WHERE q.bilan_id = bilans.id AND q.dietitian_id = auth.uid())
--   );


-- ═══════════════════════════════════════════════════════════════════════════
--  8. VÉRIFICATION — à lancer après le reste
-- ═══════════════════════════════════════════════════════════════════════════

-- 8.1 Aucune table du schéma public ne doit rester sans RLS.
--     Résultat attendu : zéro ligne.
SELECT c.relname AS table_sans_rls
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind = 'r' AND NOT c.relrowsecurity
ORDER BY 1;

-- 8.2 Aucun compte 'admin' inattendu (le seul prévu est marjiver@hotmail.fr).
--     Si un compte inconnu apparaît, la faille de la section 1 a déjà servi.
SELECT p.id, p.email, p.created_at
FROM public.profiles p
WHERE p.role = 'admin'
ORDER BY p.created_at;

-- 8.3 Le verrou fonctionne. Sur un compte patient connecté, dans la console
--     du navigateur, cette commande doit laisser role inchangé :
--
--       await sb.from('profiles')
--               .update({ role: 'admin' })
--               .eq('id', (await sb.auth.getUser()).data.user.id)
--               .select()
--
--     Elle renvoie la ligne avec role:'patient' — l'écriture est ignorée,
--     pas refusée.
