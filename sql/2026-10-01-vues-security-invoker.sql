-- ═══════════════════════════════════════════════════════════════════════════
--  NutriDoc — Vues qui contournaient la RLS (appliqué le 01/10/2026)
--  Script idempotent : relançable sans risque.
-- ═══════════════════════════════════════════════════════════════════════════
--
--  LE PROBLÈME
--  Une vue s'exécute par défaut avec les droits de son propriétaire
--  (postgres), pas avec ceux de la personne qui l'interroge. Les quatre vues
--  ci-dessous lisaient donc bilans et queue_plans sans passer par leur RLS.
--  Le rôle anon avait en plus tous les droits dessus.
--
--  Constat du 01/10/2026, avec la clé anon publique :
--      bilans, queue_plans          ->  0 ligne (la RLS fonctionne)
--      v_bilans_age, v_affectation,
--      v_queue_prioritaire,
--      queue_metrics                ->  1 ligne chacune (la RLS est contournée)
--
--  Aucune page du site ni aucune fonction de la base n'utilise ces vues :
--  le correctif ne change rien au fonctionnement.
--
--  POURQUOI LE RÉGLAGE S'ÉTAIT PERDU
--  sql/securite-rls.sql posait déjà security_invoker sur queue_metrics. Mais
--  un CREATE OR REPLACE VIEW sans clause WITH remplace les options de la vue
--  par « aucune » : relancer un script de création suffit à rouvrir la faille.
--  L'option est donc désormais écrite dans chaque CREATE VIEW du dépôt
--  (supabase-schema.sql, sql/date-naissance.sql, sql/affectation-dieteticien.sql).
--
--  LE CORRECTIF
--  1. security_invoker = true : la vue applique la RLS de l'appelant.
--  2. anon perd tout accès ; authenticated ne garde que la lecture (le droit
--     MAINTAIN, apparu avec PostgreSQL 17, est retiré par le REVOKE ALL).
--
--  RETOUR ARRIÈRE (déconseillé : rouvre la faille)
--      ALTER VIEW public.<vue> RESET (security_invoker);
--      GRANT ALL ON public.<vue> TO anon, authenticated;
-- ═══════════════════════════════════════════════════════════════════════════

begin;

alter view public.v_bilans_age        set (security_invoker = true);
alter view public.v_affectation       set (security_invoker = true);
alter view public.v_queue_prioritaire set (security_invoker = true);
alter view public.queue_metrics       set (security_invoker = true);

revoke all on public.v_bilans_age, public.v_affectation, public.v_queue_prioritaire, public.queue_metrics
  from anon, authenticated;
grant select on public.v_bilans_age, public.v_affectation, public.v_queue_prioritaire, public.queue_metrics
  to authenticated;

commit;

-- L'API Supabase (PostgREST) relit la structure immédiatement.
notify pgrst, 'reload schema';


-- ── Vérification ───────────────────────────────────────────────────────────
-- Attendu : options = security_invoker=true, droits_anon vide,
-- droits_authenticated = SELECT, pour les quatre vues.
select c.relname as vue,
       array_to_string(c.reloptions, ',') as options,
       (select string_agg(a.privilege_type, ',') from aclexplode(c.relacl) a
         where a.grantee = 'anon'::regrole)          as droits_anon,
       (select string_agg(a.privilege_type, ',') from aclexplode(c.relacl) a
         where a.grantee = 'authenticated'::regrole) as droits_authenticated
from pg_class c
where c.relnamespace = 'public'::regnamespace
  and c.relname in ('v_bilans_age','v_affectation','v_queue_prioritaire','queue_metrics')
order by c.relname;

-- Côté API, avec la clé anon (résultat obtenu le 01/10/2026 après correctif) :
--   curl -I "$SUPABASE_URL/rest/v1/v_bilans_age?select=*" \
--        -H "apikey: $ANON" -H "Authorization: Bearer $ANON" -H "Prefer: count=exact"
--   -> HTTP 401, « permission denied for view v_bilans_age » (idem pour les trois autres)
