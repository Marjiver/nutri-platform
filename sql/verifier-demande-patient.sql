-- ═══════════════════════════════════════════════════════════════════════
--  NutriDoc — Une demande de mise en relation a-t-elle bien été faite ?
--  À coller dans Supabase → SQL Editor. Remplacez l'adresse ci-dessous.
-- ═══════════════════════════════════════════════════════════════════════
--
--  Le parcours patient écrit à trois endroits quand le bilan est validé :
--    1. auth.users   — le compte ;
--    2. bilans       — le dossier, avec dietitian_id renseigné par le
--                      déclencheur d'affectation par secteur ;
--    3. queue_plans  — la file d'attente que voit l'administration.
--
--  Si la ligne 2 existe mais pas la ligne 3, la demande est enregistrée mais
--  invisible côté pilotage. Si dietitian_id est NULL, aucun diététicien
--  n'était disponible dans le département : le dossier bascule au national
--  après le délai prévu (voir sql/affectation-dieteticien.sql).

\set adresse 'adresse@dupatient.fr'

-- ── 1. Le compte existe-t-il ? ────────────────────────────────────────
SELECT id, email, created_at, email_confirmed_at
  FROM auth.users
 WHERE email = :'adresse';

-- ── 2. Le bilan et son affectation ────────────────────────────────────
SELECT b.id                AS bilan_id,
       b.created_at        AS depose_le,
       b.prenom, b.nom, b.ville, b.code_postal, b.departement,
       b.objectif,
       b.alertes_sante,
       b.statut,
       b.dietitian_id,
       b.assigned_at       AS affecte_le,
       COALESCE(p.prenom || ' ' || p.nom, '— aucun diététicien affecté —')
                           AS dieteticien
  FROM public.bilans b
  LEFT JOIN public.profiles p ON p.id = b.dietitian_id
 WHERE b.patient_id = (SELECT id FROM auth.users WHERE email = :'adresse')
 ORDER BY b.created_at DESC;

-- ── 3. La file d'attente ──────────────────────────────────────────────
SELECT q.id, q.created_at, q.statut, q.type, q.source,
       q.dietitian_id, q.notes_medicales, q.bilan_id
  FROM public.queue_plans q
 WHERE q.patient_id = (SELECT id FROM auth.users WHERE email = :'adresse')
 ORDER BY q.created_at DESC;

-- ── 4. Y a-t-il des diététiciens vérifiés dans ce département ? ────────
--     Un secteur sans praticien vérifié explique un dietitian_id à NULL.
SELECT p.prenom, p.nom, p.code_postal, p.statut_rpps
  FROM public.profiles p
 WHERE p.role = 'dietitian'
   AND left(p.code_postal, 2) = (
        SELECT left(b.code_postal, 2)
          FROM public.bilans b
         WHERE b.patient_id = (SELECT id FROM auth.users WHERE email = :'adresse')
         ORDER BY b.created_at DESC
         LIMIT 1);
