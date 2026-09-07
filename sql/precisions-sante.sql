-- ═══════════════════════════════════════════════════════════════════════
--  NutriDoc — Précisions de santé du patient
--  À exécuter une fois dans Supabase → SQL Editor.
-- ═══════════════════════════════════════════════════════════════════════
--
--  Le bilan ne proposait que des cases à cocher (« TDAH », « diabète »,
--  « grossesse »…) dans la colonne alertes_sante. Une case cochée dit qu'il
--  y a une situation particulière, mais rien de ce qu'elle implique : un
--  TDAH traité depuis dix ans avec des repas sautés le matin et un TDAH
--  diagnostiqué la semaine dernière n'appellent pas le même plan.
--
--  Faute d'endroit où l'écrire, le patient n'avait aucun moyen d'expliquer
--  sa situation, et le diététicien recevait une étiquette sans contexte.
--  Cette colonne recueille ce texte libre, saisi par le patient depuis son
--  espace et relu par le diététicien dans le dossier.
--
--  Donnée de santé : elle est protégée par les mêmes politiques RLS que le
--  reste de la table bilans (le patient voit et modifie le sien, le
--  diététicien affecté le lit). Aucune politique nouvelle n'est requise.

ALTER TABLE public.bilans
  ADD COLUMN IF NOT EXISTS precisions_sante text;

COMMENT ON COLUMN public.bilans.precisions_sante IS
  'Texte libre du patient sur sa situation de santé : traitements, suivi '
  'médical en cours, contraintes alimentaires liées. Complète alertes_sante, '
  'qui ne contient que des cases cochées.';

-- Vérification : la colonne doit apparaître.
SELECT column_name, data_type
  FROM information_schema.columns
 WHERE table_schema = 'public'
   AND table_name   = 'bilans'
   AND column_name  = 'precisions_sante';
