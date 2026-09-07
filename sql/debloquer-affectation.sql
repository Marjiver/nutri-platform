-- ═══════════════════════════════════════════════════════════════════════
--  NutriDoc — Débloquer l'affectation des demandes de plan
--  Constaté et appliqué en production le 7 septembre 2026.
-- ═══════════════════════════════════════════════════════════════════════
--
--  ÉTAT CONSTATÉ
--
--  Le bilan déposé le 7 septembre à 09 h 00 (Angoulême, 16000, une alerte
--  santé) était bien enregistré et bien inscrit dans queue_plans, mais sa
--  colonne dietitian_id restait NULL : aucun diététicien attribué,
--  assigned_at vide.
--
--  nd_choisir_dieteticien() (sql/affectation-dieteticien.sql, l. 102-106) ne
--  retient un praticien que si :
--      p.departement  = département du patient
--      p.statut_rpps IN ('verifie_auto', 'verifie_manuel')
--      COALESCE(p.statut, 'actif') = 'actif'
--
--  Le seul diététicien enregistré, Grégoire Martin (compte du 28 mars 2026,
--  RPPS 10008019381), avait :
--      code_postal  = NULL          → departement NULL → aucun secteur
--      ville        = NULL
--      statut_rpps  = 'en_attente'
--
--  Les deux premières conditions échouaient. Aucune demande ne pouvait donc
--  être attribuée à personne : la file se remplissait sans destinataire. Le
--  code postal est devenu obligatoire à l'inscription le 4 septembre, mais
--  les comptes créés avant n'ont pas été complétés rétroactivement.

-- ── 1. Rattacher le diététicien à son secteur ──────────────────────────
--     Le code postal détermine la zone de réception des demandes.

UPDATE public.profiles
   SET code_postal = '16000',
       ville       = 'Angoulême'
 WHERE id = '57bbe8ad-10cb-430d-a148-9ee34db8b901'
   AND role = 'dietitian';

-- ── 2. Vérification RPPS ──────────────────────────────────────────────
--
--  La voie automatique a été tentée en premier : l'Edge Function
--  verifier-rpps répond « Clé API ANS non configurée côté serveur ». Le
--  contrôle auprès de l'Annuaire Santé est donc indisponible, et le statut
--  'verifie_auto' hors d'atteinte pour l'instant.
--
--  Bascule en 'verifie_manuel' sur décision explicite de l'exploitante
--  (Marjiver, 7 septembre 2026), le praticien étant présent à ses côtés et
--  son numéro RPPS figurant au dossier.
--
--  ⚠️ À reprendre par la voie normale dès que la clé ANS sera configurée :
--     souscrire sur portal.api.esante.gouv.fr, poser le secret côté
--     Supabase, puis relancer la vérification depuis
--     validation-dieteticiens.html. Le statut repassera en 'verifie_auto',
--     seul état attestant d'un contrôle à la source.

UPDATE public.profiles
   SET statut_rpps = 'verifie_manuel'
 WHERE id = '57bbe8ad-10cb-430d-a148-9ee34db8b901'
   AND role = 'dietitian';

-- ── 3. Rattraper les demandes déjà déposées ───────────────────────────
--     Le déclencheur n'affecte qu'à la création du bilan : sans ce
--     rattrapage, les demandes existantes resteraient orphelines.

UPDATE public.bilans b
   SET dietitian_id = public.nd_choisir_dieteticien(b.departement),
       assigned_at  = now()
 WHERE b.dietitian_id IS NULL
   AND b.statut = 'en_attente'
   AND public.nd_choisir_dieteticien(b.departement) IS NOT NULL;

-- Aligner la file d'attente sur l'affectation ainsi décidée.
UPDATE public.queue_plans q
   SET dietitian_id = b.dietitian_id
  FROM public.bilans b
 WHERE q.bilan_id = b.id
   AND q.dietitian_id IS DISTINCT FROM b.dietitian_id
   AND b.dietitian_id IS NOT NULL;

-- ── 4. Contrôle ───────────────────────────────────────────────────────
SELECT b.created_at, b.prenom, b.ville, b.departement, b.statut,
       (b.dietitian_id IS NOT NULL) AS affecte,
       b.assigned_at,
       COALESCE(p.prenom || ' ' || p.nom, '— aucun —') AS dieteticien
  FROM public.bilans b
  LEFT JOIN public.profiles p ON p.id = b.dietitian_id
 ORDER BY b.created_at DESC
 LIMIT 10;
