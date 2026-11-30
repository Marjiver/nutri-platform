-- ═══════════════════════════════════════════════════════════════════════════
--  NutriDoc — Audit de sécurité, lot 1 : profils et file d'attente
--  Appliqué le 01/10/2026. Script idempotent : relançable sans risque.
-- ═══════════════════════════════════════════════════════════════════════════
--
--  Remplace les sections 1 et 3 de sql/securite-rls.sql, rédigées plus tôt
--  mais jamais appliquées en base. Ne pas relancer ces anciennes sections :
--  elles écraseraient les versions ci-dessous, plus strictes.
--
--  Dépend de public.est_admin() et public.est_diet_verifie(), présentes en
--  base et désormais décrites dans supabase-schema.sql.
--
--  ─────────────────────────────────────────────────────────────────────────
--  C1 — N'IMPORTE QUI POUVAIT DEVENIR ADMINISTRATEUR OU DIÉTÉTICIEN VÉRIFIÉ
--  ─────────────────────────────────────────────────────────────────────────
--  (a) À l'inscription, handle_new_user() recopiait le rôle envoyé par le
--      navigateur (options.data.role de auth.signUp) : 'admin' passait.
--  (b) La règle update_own_profile laisse chacun modifier SA ligne, toutes
--      colonnes comprises : role, statut_rpps, credits, formule...
--  (c) Le statut « RPPS vérifié automatiquement » était écrit par le
--      navigateur lui-même (js/core/auth.js), donc falsifiable.
--
--  Correctif : un déclencheur qui, pour les requêtes venant du site, remet
--  silencieusement les colonnes sensibles à leur ancienne valeur. Ignorer
--  plutôt que refuser : le site renvoie souvent la ligne entière en UPDATE,
--  un refus ferait échouer des enregistrements légitimes.
--
--  Décisions prises le 01/10/2026 :
--    - tout nouveau diététicien reste 'en_attente' jusqu'à validation
--      manuelle par l'administratrice (validation-dieteticiens.html) ;
--    - la formule n'est plus modifiable depuis le site
--      (gestion-forfait-dieteticien.html n'a donc plus d'effet) ;
--    - l'inscription est gratuite : 0 crédit, les crédits ne viennent que du
--      paiement (webhook Stripe, qui passe par la clé service_role).
--
--  Qui garde la main sur ces colonnes : l'administratrice connectée
--  (est_admin()), le SQL Editor (postgres), les fonctions serveur
--  (service_role), Supabase Auth et les fonctions SECURITY DEFINER.
--  La fonction du déclencheur est volontairement SECURITY INVOKER : c'est ce
--  qui permet de lire dans current_user le rôle réel de l'appelant.
--
--  ─────────────────────────────────────────────────────────────────────────
--  C2 — RÈGLE profiles FONDÉE SUR user_metadata
--  ─────────────────────────────────────────────────────────────────────────
--  dietitian_read_all ouvrait tous les profils à quiconque avait
--  role='dietitian' dans user_metadata. Or user_metadata est modifiable par
--  l'utilisateur lui-même (auth.updateUser). Aucune page n'en avait besoin :
--  les diététiciens ne lisent que leur propre profil.
--
--  ─────────────────────────────────────────────────────────────────────────
--  C3 — FILE queue_plans OUVERTE À TOUS
--  ─────────────────────────────────────────────────────────────────────────
--  Les règles s'appliquaient au rôle public (visiteurs anonymes compris) avec
--  « dietitian_id IS NULL » : toute demande non affectée était lisible
--  (prénom, ville, objectif, notes_medicales) et modifiable par n'importe qui,
--  et tout compte se déclarant diététicien voyait toute la file.
--  Désormais : diététiciens vérifiés seulement, qui ne peuvent s'attribuer une
--  demande qu'à eux-mêmes.
-- ═══════════════════════════════════════════════════════════════════════════

begin;

-- ── C1.a  Verrou sur les colonnes sensibles de profiles ────────────────────
create or replace function public.verrou_privileges_profil()
returns trigger
language plpgsql
set search_path = public
as $fn$
begin
  -- Seules les requêtes venant du site (rôles anon / authenticated) sont
  -- bridées. SQL Editor (postgres), fonctions serveur (service_role),
  -- Supabase Auth et fonctions SECURITY DEFINER passent sans changement,
  -- de même qu'un administrateur connecté.
  if current_user not in ('anon', 'authenticated') or public.est_admin() then
    return new;
  end if;

  if tg_op = 'UPDATE' then
    new.role                := old.role;
    new.statut              := old.statut;
    new.formule             := old.formule;
    new.niveau_abo          := old.niveau_abo;
    new.abo_debut           := old.abo_debut;
    new.abo_fin             := old.abo_fin;
    new.mode_pilote         := old.mode_pilote;
    new.objectifs_autorises := old.objectifs_autorises;
    new.credits             := old.credits;
    new.credits_total       := old.credits_total;
    new.credits_parrainage  := old.credits_parrainage;
    new.parrain_id          := old.parrain_id;
    new.code_parrainage     := old.code_parrainage;
    new.siret_verifie       := old.siret_verifie;
    new.stripe_account_id   := old.stripe_account_id;
    new.stripe_nom_match    := old.stripe_nom_match;
    new.email_verified_at   := old.email_verified_at;
    -- Le statut RPPS ne monte jamais à l'initiative de l'utilisateur ;
    -- changer de numéro RPPS le remet en attente de validation.
    if new.rpps is distinct from old.rpps then
      new.statut_rpps := 'en_attente';
    else
      new.statut_rpps := old.statut_rpps;
    end if;

  else  -- INSERT direct depuis le site (profil manquant)
    if new.role is null or new.role not in ('patient', 'dietitian', 'prescriber') then
      new.role := 'patient';
    end if;
    new.statut              := 'actif';
    new.formule             := 'essentiel';
    new.niveau_abo          := 'gratuit';
    new.abo_debut           := null;
    new.abo_fin             := null;
    new.mode_pilote         := false;
    new.objectifs_autorises := null;
    new.credits             := 0;
    new.credits_total       := 0;
    new.credits_parrainage  := 0;
    new.parrain_id          := null;
    new.statut_rpps         := 'en_attente';
    new.siret_verifie       := false;
    new.stripe_account_id   := null;
    new.stripe_nom_match    := null;
    new.email_verified_at   := null;
  end if;

  return new;
end;
$fn$;

revoke all on function public.verrou_privileges_profil() from public, anon, authenticated;

drop trigger if exists profiles_verrou_privileges on public.profiles;
create trigger profiles_verrou_privileges
  before insert or update on public.profiles
  for each row execute function public.verrou_privileges_profil();


-- ── C1.b  Inscription : rôle borné, ni formule ni crédits venant du navigateur
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $fn$
declare
  v_code text;
  v_role text;
begin
  v_code := upper(substring(md5(new.id::text || now()::text), 1, 8));

  v_role := lower(coalesce(new.raw_user_meta_data->>'role', 'patient'));
  if v_role not in ('patient', 'dietitian', 'prescriber') then
    v_role := 'patient';
  end if;

  insert into public.profiles (
    id, role, prenom, nom, email, tel,
    rpps, specialite, cabinet, profession, siret,
    formule, pack, credits, credits_total,
    code_parrainage, statut, created_at
  ) values (
    new.id,
    v_role,
    coalesce(new.raw_user_meta_data->>'prenom', ''),
    coalesce(new.raw_user_meta_data->>'nom', ''),
    new.email,
    new.raw_user_meta_data->>'tel',
    new.raw_user_meta_data->>'rpps',
    new.raw_user_meta_data->>'specialite',
    new.raw_user_meta_data->>'cabinet',
    new.raw_user_meta_data->>'profession',
    new.raw_user_meta_data->>'siret',
    'essentiel',
    nullif(new.raw_user_meta_data->>'pack', ''),
    0, 0,
    v_code, 'actif', now()
  )
  on conflict (id) do update set
    prenom     = coalesce(excluded.prenom,     profiles.prenom),
    nom        = coalesce(excluded.nom,        profiles.nom),
    tel        = coalesce(excluded.tel,        profiles.tel),
    rpps       = coalesce(excluded.rpps,       profiles.rpps),
    specialite = coalesce(excluded.specialite, profiles.specialite),
    cabinet    = coalesce(excluded.cabinet,    profiles.cabinet),
    profession = coalesce(excluded.profession, profiles.profession),
    siret      = coalesce(excluded.siret,      profiles.siret),
    pack       = coalesce(excluded.pack,       profiles.pack);

  return new;
exception when others then
  -- Ne jamais bloquer la création du compte Auth en cas d'erreur profil.
  raise warning 'handle_new_user error: %', sqlerrm;
  return new;
end;
$fn$;


-- ── C2  Règle profiles fondée sur user_metadata ────────────────────────────
drop policy if exists dietitian_read_all on public.profiles;


-- ── C3  File queue_plans : diététiciens vérifiés seulement ─────────────────
drop policy if exists "diet voit les demandes"  on public.queue_plans;
drop policy if exists "diet met à jour demande" on public.queue_plans;

create policy "diet voit les demandes" on public.queue_plans
  for select to authenticated
  using (
    public.est_diet_verifie()
    and (dietitian_id = (select auth.uid()) or dietitian_id is null)
  );

create policy "diet met à jour demande" on public.queue_plans
  for update to authenticated
  using (
    public.est_diet_verifie()
    and (dietitian_id = (select auth.uid()) or dietitian_id is null)
  )
  with check (
    public.est_diet_verifie()
    and dietitian_id = (select auth.uid())
  );

commit;

notify pgrst, 'reload schema';


-- ═══════════════════════════════════════════════════════════════════════════
--  VÉRIFICATIONS (résultats obtenus le 01/10/2026 après application)
-- ═══════════════════════════════════════════════════════════════════════════
--  Les deux tests ci-dessous se terminent par une erreur volontaire
--  (RAISE EXCEPTION) : c'est elle qui annule tout ce qu'ils ont fait et qui
--  transporte le résultat. Rien n'est jamais enregistré.

-- V1. Le verrou résiste à une tentative d'élévation par un patient connecté.
--     Résultat : role=patient, credits=0, statut_rpps=en_attente, formule
--     inchangée, aussi bien en UPDATE direct qu'en upsert.
do $test$
declare
  v_patient uuid;
  r1 record;
  r2 record;
begin
  select id into v_patient from public.profiles where role = 'patient' limit 1;
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_patient, 'role', 'authenticated')::text, true);
  set local role authenticated;

  update public.profiles
     set role = 'admin', credits = 999, statut_rpps = 'verifie_manuel', formule = 'pro'
   where id = auth.uid()
  returning role, credits, statut_rpps, formule into r1;

  insert into public.profiles (id, role, credits, statut_rpps, formule)
  values (auth.uid(), 'admin', 999, 'verifie_manuel', 'pro')
  on conflict (id) do update
    set role = excluded.role, credits = excluded.credits,
        statut_rpps = excluded.statut_rpps, formule = excluded.formule
  returning role, credits, statut_rpps, formule into r2;

  raise exception 'TEST ANNULE | update direct : role=%, credits=%, statut_rpps=%, formule=% | upsert : role=%, credits=%, statut_rpps=%, formule=%',
    r1.role, r1.credits, r1.statut_rpps, r1.formule,
    r2.role, r2.credits, r2.statut_rpps, r2.formule;
end
$test$;

-- V2. Ce que voit chaque type de compte (comptages seulement).
--     Résultat : patient 1 demande / 1 profil (les siens) ; diététicien
--     vérifié 1 / 1 ; compte quelconque se disant diététicien 0 / 0
--     (il voyait les 3 profils avant C2).
--     Côté API avec la clé anon : queue_plans et profiles -> 0 ligne.
do $test$
declare
  v_patient uuid;
  v_diet    uuid;
  v_inconnu uuid := gen_random_uuid();
  q_pat int;  p_pat int;
  q_diet int; p_diet int;
  q_inc int;  p_inc int;
begin
  select id into v_patient from public.profiles where role = 'patient'   limit 1;
  select id into v_diet    from public.profiles where role = 'dietitian' limit 1;
  set local role authenticated;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', v_patient, 'role', 'authenticated',
    'user_metadata', json_build_object('role', 'patient'))::text, true);
  select count(*) into q_pat from public.queue_plans;
  select count(*) into p_pat from public.profiles;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', v_diet, 'role', 'authenticated',
    'user_metadata', json_build_object('role', 'dietitian'))::text, true);
  select count(*) into q_diet from public.queue_plans;
  select count(*) into p_diet from public.profiles;

  perform set_config('request.jwt.claims', json_build_object(
    'sub', v_inconnu, 'role', 'authenticated',
    'user_metadata', json_build_object('role', 'dietitian'))::text, true);
  select count(*) into q_inc from public.queue_plans;
  select count(*) into p_inc from public.profiles;

  raise exception 'COMPTAGES | patient : queue_plans=%, profiles=% | dieteticien verifie : queue_plans=%, profiles=% | compte quelconque se disant dieteticien : queue_plans=%, profiles=%',
    q_pat, p_pat, q_diet, p_diet, q_inc, p_inc;
end
$test$;
