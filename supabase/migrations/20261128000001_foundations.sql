-- =====================================================================
-- WESHA CONNECT — Migration 1 : fondations
-- Identité, entreprises, établissements, métiers, membres, rôles,
-- délégations, invitations, demandes de vérification, journal d'audit.
--
-- Principe : tout est FERMÉ par défaut.
--  * Lecture : ouverte table par table par des règles RLS.
--  * Écriture : AUCUNE écriture directe sur les tables sensibles.
--    Toute modification passe par des fonctions (RPC) qui vérifient
--    les droits côté serveur et écrivent dans le journal d'audit.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Types
-- ---------------------------------------------------------------------
create type public.org_verification as enum ('pending', 'verified', 'rejected', 'suspended');
create type public.member_role      as enum ('owner', 'admin', 'manager', 'technician', 'guest');
create type public.membership_status as enum ('active', 'revoked');
create type public.request_kind     as enum ('verification', 'join');
create type public.request_status   as enum ('pending', 'approved', 'rejected', 'cancelled');

-- ---------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------

-- Profil personnel : suit la personne, même si elle change d'entreprise.
create table public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  first_name  text not null default '' check (char_length(first_name) <= 100),
  last_name   text not null default '' check (char_length(last_name)  <= 100),
  phone       text check (phone is null or char_length(phone) <= 30),
  locale      text not null default 'fr' check (locale in ('fr', 'en')),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- Administrateurs de la plateforme WESHA (validation des gérants).
-- Alimentée uniquement à la main par le propriétaire du projet.
create table public.platform_admins (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

create table public.organizations (
  id            uuid primary key default gen_random_uuid(),
  country       text not null default 'FR' check (char_length(country) = 2),
  siren         text unique check (siren is null or siren ~ '^[0-9]{9}$'),
  legal_name    text not null check (char_length(legal_name) between 1 and 300),
  legal_form    text,
  naf_code      text,
  admin_state   text,          -- 'A' actif, 'C' cessé (source SIRENE)
  verification  public.org_verification not null default 'pending',
  verified_at   timestamptz,
  created_by    uuid not null references auth.users (id),
  created_at    timestamptz not null default now(),
  archived_at   timestamptz,
  check (country <> 'FR' or siren is not null)
);

create table public.establishments (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete cascade,
  siret           text unique check (siret is null or siret ~ '^[0-9]{14}$'),
  address         text,
  postal_code     text,
  city            text,
  is_head_office  boolean not null default false,
  created_at      timestamptz not null default now()
);
create index on public.establishments (organization_id);

-- Référentiel des métiers (géré par WESHA, lisible par tous les connectés)
create table public.trades (
  code      text primary key,
  label_fr  text not null,
  category  text not null
);
create table public.specialties (
  code       text primary key,
  trade_code text not null references public.trades (code),
  label_fr   text not null
);
-- Correspondance code APE/NAF -> métiers proposés (simple suggestion)
create table public.naf_trade_map (
  naf_code   text not null,
  trade_code text not null references public.trades (code),
  primary key (naf_code, trade_code)
);

create table public.organization_trades (
  organization_id uuid not null references public.organizations (id) on delete cascade,
  trade_code      text not null references public.trades (code),
  is_primary      boolean not null default false,
  primary key (organization_id, trade_code)
);

create table public.organization_specialties (
  organization_id uuid not null references public.organizations (id) on delete cascade,
  specialty_code  text not null references public.specialties (code),
  primary key (organization_id, specialty_code)
);

create table public.memberships (
  id                    uuid primary key default gen_random_uuid(),
  organization_id       uuid not null references public.organizations (id) on delete cascade,
  user_id               uuid not null references auth.users (id) on delete cascade,
  role                  public.member_role not null,
  job_title             text check (job_title is null or char_length(job_title) <= 100),
  manager_membership_id uuid references public.memberships (id),
  status                public.membership_status not null default 'active',
  created_at            timestamptz not null default now(),
  revoked_at            timestamptz,
  revoked_by            uuid references auth.users (id),
  unique (organization_id, user_id)
);
create index on public.memberships (user_id) where status = 'active';

create table public.teams (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete cascade,
  name            text not null check (char_length(name) between 1 and 100),
  created_at      timestamptz not null default now(),
  archived_at     timestamptz
);
create table public.team_members (
  team_id       uuid not null references public.teams (id) on delete cascade,
  membership_id uuid not null references public.memberships (id) on delete cascade,
  is_lead       boolean not null default false,
  primary key (team_id, membership_id)
);

-- Délégations datées : 90 jours maximum, jamais supprimées (historique).
create table public.delegations (
  id                    uuid primary key default gen_random_uuid(),
  organization_id       uuid not null references public.organizations (id) on delete cascade,
  grantee_membership_id uuid not null references public.memberships (id),
  permission            text not null check (permission in (
                          'invite_members', 'manage_sites', 'manage_jobs',
                          'assign_technicians', 'invite_partners', 'broadcast',
                          'validate_reports')),
  granted_by            uuid not null references auth.users (id),
  starts_at             timestamptz not null default now(),
  expires_at            timestamptz not null,
  revoked_at            timestamptz,
  revoked_by            uuid references auth.users (id),
  created_at            timestamptz not null default now(),
  check (expires_at > starts_at),
  check (expires_at <= starts_at + interval '90 days')
);
create index on public.delegations (grantee_membership_id);

create table public.invitations (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete cascade,
  email           text not null check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  role            public.member_role not null check (role <> 'owner'),
  job_title       text,
  token_hash      text not null unique,   -- seul le hachage est stocké
  invited_by      uuid not null references auth.users (id),
  created_at      timestamptz not null default now(),
  expires_at      timestamptz not null default now() + interval '7 days',
  accepted_at     timestamptz,
  accepted_by     uuid references auth.users (id),
  revoked_at      timestamptz
);
create index on public.invitations (organization_id);

create table public.join_requests (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id) on delete cascade,
  user_id         uuid not null references auth.users (id) on delete cascade,
  kind            public.request_kind not null,
  document_path   text,      -- Kbis déposé dans le stockage privé
  message         text check (message is null or char_length(message) <= 1000),
  status          public.request_status not null default 'pending',
  decided_by      uuid references auth.users (id),
  decided_at      timestamptz,
  decision_note   text,
  created_at      timestamptz not null default now()
);
create unique index join_requests_one_pending
  on public.join_requests (organization_id, user_id, kind) where status = 'pending';

create table public.audit_log (
  id              bigint generated always as identity primary key,
  at              timestamptz not null default now(),
  actor           uuid,
  organization_id uuid references public.organizations (id) on delete set null,
  action          text not null,
  target_table    text,
  target_id       uuid,
  details         jsonb not null default '{}'::jsonb
);
create index on public.audit_log (organization_id, at desc);

-- ---------------------------------------------------------------------
-- 2. Fermeture par défaut : RLS partout, aucune écriture directe
-- ---------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array[
    'profiles','platform_admins','organizations','establishments','trades',
    'specialties','naf_trade_map','organization_trades','organization_specialties',
    'memberships','teams','team_members','delegations','invitations',
    'join_requests','audit_log']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;

-- Seule écriture directe autorisée : son propre profil, colonnes limitées.
grant update (first_name, last_name, phone, locale) on public.profiles to authenticated;

-- ---------------------------------------------------------------------
-- 3. Fonctions de contrôle (exécutées côté serveur)
-- ---------------------------------------------------------------------
create or replace function public.is_platform_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.platform_admins where user_id = auth.uid());
$$;

create or replace function public.is_member(p_org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.memberships m
    join public.organizations o on o.id = m.organization_id
    where m.organization_id = p_org and m.user_id = auth.uid()
      and m.status = 'active' and o.archived_at is null);
$$;

create or replace function public.my_role(p_org uuid)
returns public.member_role language sql stable security definer set search_path = '' as $$
  select m.role from public.memberships m
  where m.organization_id = p_org and m.user_id = auth.uid() and m.status = 'active';
$$;

create or replace function public.has_role(p_org uuid, p_roles public.member_role[])
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(public.my_role(p_org) = any (p_roles), false);
$$;

create or replace function public.org_is_verified(p_org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.organizations
                 where id = p_org and verification = 'verified' and archived_at is null);
$$;

-- Droit effectif = rôle de base OU délégation active non expirée.
create or replace function public.has_permission(p_org uuid, p_permission text)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.org_is_verified(p_org) and (
    public.has_role(p_org, array['owner','admin']::public.member_role[])
    or exists (
      select 1 from public.delegations d
      join public.memberships m on m.id = d.grantee_membership_id
      where d.organization_id = p_org and m.user_id = auth.uid()
        and m.status = 'active' and d.permission = p_permission
        and d.revoked_at is null and now() >= d.starts_at and now() < d.expires_at));
$$;

-- Deux personnes partagent-elles une entreprise active ?
create or replace function public.shares_org_with(p_user uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.memberships a
    join public.memberships b on b.organization_id = a.organization_id
    where a.user_id = auth.uid() and a.status = 'active'
      and b.user_id = p_user and b.status = 'active');
$$;

create or replace function public.write_audit(
  p_org uuid, p_action text, p_table text, p_target uuid, p_details jsonb default '{}'::jsonb)
returns void language sql security definer set search_path = '' as $$
  insert into public.audit_log (actor, organization_id, action, target_table, target_id, details)
  values (auth.uid(), p_org, p_action, p_table, p_target, coalesce(p_details, '{}'::jsonb));
$$;

-- ---------------------------------------------------------------------
-- 4. Règles de lecture (RLS)
-- ---------------------------------------------------------------------
create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or public.shares_org_with(id) or public.is_platform_admin());
create policy profiles_update_self on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

create policy platform_admins_self on public.platform_admins for select to authenticated
  using (user_id = auth.uid());

create policy organizations_read on public.organizations for select to authenticated
  using (public.is_member(id) or public.is_platform_admin());

create policy establishments_read on public.establishments for select to authenticated
  using (public.is_member(organization_id) or public.is_platform_admin());

create policy trades_read       on public.trades        for select to authenticated using (true);
create policy specialties_read  on public.specialties   for select to authenticated using (true);
create policy naf_map_read      on public.naf_trade_map for select to authenticated using (true);

create policy org_trades_read on public.organization_trades for select to authenticated
  using (public.is_member(organization_id) or public.is_platform_admin());
create policy org_specialties_read on public.organization_specialties for select to authenticated
  using (public.is_member(organization_id) or public.is_platform_admin());

-- On voit ses propres rattachements (même révoqués) et les collègues actifs.
create policy memberships_read on public.memberships for select to authenticated
  using (user_id = auth.uid() or public.is_member(organization_id) or public.is_platform_admin());

create policy teams_read on public.teams for select to authenticated
  using (public.is_member(organization_id));
create policy team_members_read on public.team_members for select to authenticated
  using (exists (select 1 from public.teams t where t.id = team_id and public.is_member(t.organization_id)));

create policy delegations_read on public.delegations for select to authenticated
  using (public.has_role(organization_id, array['owner','admin']::public.member_role[])
         or exists (select 1 from public.memberships m
                    where m.id = grantee_membership_id and m.user_id = auth.uid()));

create policy invitations_read on public.invitations for select to authenticated
  using (public.has_role(organization_id, array['owner','admin']::public.member_role[]));

create policy join_requests_read on public.join_requests for select to authenticated
  using (user_id = auth.uid()
         or public.has_role(organization_id, array['owner','admin']::public.member_role[])
         or public.is_platform_admin());

create policy audit_read on public.audit_log for select to authenticated
  using (public.has_role(organization_id, array['owner','admin']::public.member_role[])
         or public.is_platform_admin());

-- ---------------------------------------------------------------------
-- 5. Création automatique du profil à l'inscription
-- ---------------------------------------------------------------------
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id) values (new.id) on conflict do nothing;
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at := now(); return new; end $$;

create trigger profiles_touch before update on public.profiles
  for each row execute function public.touch_updated_at();

-- ---------------------------------------------------------------------
-- 6. Actions (RPC) : seules portes d'écriture
-- ---------------------------------------------------------------------

-- 6.1 Recherche d'existence par SIREN (anti-doublon). Ne révèle que
--     l'identifiant interne et la raison sociale (déjà publique).
create or replace function public.find_organization_by_siren(p_siren text)
returns table (organization_id uuid, legal_name text)
language sql stable security definer set search_path = '' as $$
  select o.id, o.legal_name from public.organizations o
  where o.siren = p_siren and o.archived_at is null and auth.uid() is not null;
$$;

-- 6.2 Création d'entreprise : statut 'pending', le déclarant devient
--     propriétaire mais sans pouvoir d'invitation avant vérification.
create or replace function public.create_organization(
  p_siren text, p_legal_name text, p_legal_form text, p_naf_code text,
  p_admin_state text, p_siret text, p_address text, p_postal_code text,
  p_city text, p_trades text[], p_primary_trade text, p_country text default 'FR')
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_org uuid; v_uid uuid := auth.uid(); t text;
begin
  if v_uid is null then raise exception 'NOT_AUTHENTICATED'; end if;
  if p_siren is not null and exists (select 1 from public.organizations where siren = p_siren) then
    raise exception 'ORG_EXISTS' using hint = 'Utiliser request_join';
  end if;
  if p_admin_state = 'C' then raise exception 'ORG_CEASED'; end if;
  if (select count(*) from public.organizations where created_by = v_uid
        and verification = 'pending' and created_at > now() - interval '1 day') >= 3 then
    raise exception 'TOO_MANY_PENDING';
  end if;

  insert into public.organizations (country, siren, legal_name, legal_form, naf_code, admin_state, created_by)
  values (coalesce(p_country, 'FR'), p_siren, p_legal_name, p_legal_form, p_naf_code, p_admin_state, v_uid)
  returning id into v_org;

  insert into public.establishments (organization_id, siret, address, postal_code, city, is_head_office)
  values (v_org, p_siret, p_address, p_postal_code, p_city, true);

  if p_trades is not null then
    foreach t in array p_trades loop
      insert into public.organization_trades (organization_id, trade_code, is_primary)
      values (v_org, t, t = p_primary_trade) on conflict do nothing;
    end loop;
  end if;

  insert into public.memberships (organization_id, user_id, role, job_title)
  values (v_org, v_uid, 'owner', 'Gérant');

  perform public.write_audit(v_org, 'organization.created', 'organizations', v_org,
                             jsonb_build_object('siren', p_siren));
  return v_org;
end $$;

-- 6.3 Dépôt de la demande de vérification (Kbis) par le déclarant.
create or replace function public.submit_verification(p_org uuid, p_document_path text, p_message text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.has_role(p_org, array['owner']::public.member_role[]) then
    raise exception 'FORBIDDEN';
  end if;
  if public.org_is_verified(p_org) then raise exception 'ALREADY_VERIFIED'; end if;
  if p_document_path is null or split_part(p_document_path, '/', 1) <> p_org::text then
    raise exception 'INVALID_DOCUMENT_PATH';
  end if;
  insert into public.join_requests (organization_id, user_id, kind, document_path, message)
  values (p_org, auth.uid(), 'verification', p_document_path, p_message)
  returning id into v_id;
  perform public.write_audit(p_org, 'verification.submitted', 'join_requests', v_id);
  return v_id;
end $$;

-- 6.4 Décision de vérification : administrateur WESHA uniquement.
create or replace function public.decide_verification(p_request uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.join_requests;
begin
  if not public.is_platform_admin() then raise exception 'FORBIDDEN'; end if;
  select * into r from public.join_requests where id = p_request for update;
  if r.id is null or r.kind <> 'verification' or r.status <> 'pending' then
    raise exception 'INVALID_REQUEST';
  end if;
  update public.join_requests
     set status = case when p_approve then 'approved'::public.request_status else 'rejected'::public.request_status end,
         decided_by = auth.uid(), decided_at = now(), decision_note = p_note
   where id = p_request;
  update public.organizations
     set verification = case when p_approve then 'verified'::public.org_verification else 'rejected'::public.org_verification end,
         verified_at  = case when p_approve then now() else null end
   where id = r.organization_id;
  perform public.write_audit(r.organization_id,
    case when p_approve then 'verification.approved' else 'verification.rejected' end,
    'organizations', r.organization_id, jsonb_build_object('note', p_note));
end $$;

-- 6.5 Demande de rattachement à une entreprise existante.
create or replace function public.request_join(p_org uuid, p_message text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  if exists (select 1 from public.memberships where organization_id = p_org
             and user_id = auth.uid() and status = 'active') then
    raise exception 'ALREADY_MEMBER';
  end if;
  insert into public.join_requests (organization_id, user_id, kind, message)
  values (p_org, auth.uid(), 'join', p_message) returning id into v_id;
  perform public.write_audit(p_org, 'join.requested', 'join_requests', v_id);
  return v_id;
end $$;

-- Règle commune : qui peut attribuer quel rôle ?
--  * propriétaire : tout sauf 'owner' via invitation ;
--  * administrateur : manager, technician, guest ;
--  * délégation invite_members : technician, guest.
create or replace function public.can_grant_role(p_org uuid, p_role public.member_role)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.org_is_verified(p_org) and case
    when p_role = 'owner' then false
    when public.has_role(p_org, array['owner']::public.member_role[]) then true
    when public.has_role(p_org, array['admin']::public.member_role[])
      then p_role in ('manager','technician','guest')
    when public.has_permission(p_org, 'invite_members')
      then p_role in ('technician','guest')
    else false end;
$$;

-- 6.6 Décision sur une demande de rattachement.
create or replace function public.decide_join(p_request uuid, p_approve boolean,
  p_role public.member_role default 'technician', p_job_title text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.join_requests;
begin
  select * into r from public.join_requests where id = p_request for update;
  if r.id is null or r.kind <> 'join' or r.status <> 'pending' then raise exception 'INVALID_REQUEST'; end if;
  if not public.has_role(r.organization_id, array['owner','admin']::public.member_role[]) then
    raise exception 'FORBIDDEN';
  end if;
  if p_approve and not public.can_grant_role(r.organization_id, p_role) then raise exception 'ROLE_NOT_ALLOWED'; end if;

  update public.join_requests
     set status = case when p_approve then 'approved'::public.request_status else 'rejected'::public.request_status end,
         decided_by = auth.uid(), decided_at = now()
   where id = p_request;

  if p_approve then
    insert into public.memberships (organization_id, user_id, role, job_title)
    values (r.organization_id, r.user_id, p_role, p_job_title)
    on conflict (organization_id, user_id) do update
      set role = excluded.role, job_title = excluded.job_title,
          status = 'active', revoked_at = null, revoked_by = null;
  end if;
  perform public.write_audit(r.organization_id,
    case when p_approve then 'join.approved' else 'join.rejected' end,
    'join_requests', p_request, jsonb_build_object('role', p_role));
end $$;

-- 6.7 Invitation d'un collaborateur. Renvoie le jeton EN CLAIR une seule
--     fois (pour l'e-mail) ; seul son hachage SHA-256 est conservé.
create or replace function public.invite_member(p_org uuid, p_email text,
  p_role public.member_role, p_job_title text default null)
returns text language plpgsql security definer set search_path = '' as $$
declare v_token text; v_id uuid;
begin
  if not public.can_grant_role(p_org, p_role) then raise exception 'FORBIDDEN'; end if;
  -- 2 UUID v4 aléatoires = 244 bits d'aléa, sans dépendre d'une extension
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  insert into public.invitations (organization_id, email, role, job_title, token_hash, invited_by)
  values (p_org, lower(trim(p_email)), p_role, p_job_title,
          encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), auth.uid())
  returning id into v_id;
  perform public.write_audit(p_org, 'invitation.created', 'invitations', v_id,
                             jsonb_build_object('email', lower(trim(p_email)), 'role', p_role));
  return v_token;
end $$;

-- 6.8 Acceptation : le jeton doit être valide ET l'e-mail du compte
--     connecté doit correspondre à l'e-mail invité.
create or replace function public.accept_invitation(p_token text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare i public.invitations; v_email text;
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  select * into i from public.invitations
   where token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') for update;
  if i.id is null or i.accepted_at is not null or i.revoked_at is not null or i.expires_at < now() then
    raise exception 'INVALID_INVITATION';
  end if;
  select lower(email) into v_email from auth.users where id = auth.uid();
  if v_email is distinct from i.email then raise exception 'EMAIL_MISMATCH'; end if;

  insert into public.memberships (organization_id, user_id, role, job_title)
  values (i.organization_id, auth.uid(), i.role, i.job_title)
  on conflict (organization_id, user_id) do update
    set role = excluded.role, job_title = excluded.job_title,
        status = 'active', revoked_at = null, revoked_by = null;
  update public.invitations set accepted_at = now(), accepted_by = auth.uid() where id = i.id;
  perform public.write_audit(i.organization_id, 'invitation.accepted', 'invitations', i.id);
  return i.organization_id;
end $$;

create or replace function public.revoke_invitation(p_invitation uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_org uuid;
begin
  select organization_id into v_org from public.invitations where id = p_invitation;
  if v_org is null or not public.has_role(v_org, array['owner','admin']::public.member_role[]) then
    raise exception 'FORBIDDEN';
  end if;
  update public.invitations set revoked_at = now() where id = p_invitation and accepted_at is null;
  perform public.write_audit(v_org, 'invitation.revoked', 'invitations', p_invitation);
end $$;

-- 6.9 Changement de rôle / fonction / responsable.
create or replace function public.update_membership(p_membership uuid,
  p_role public.member_role, p_job_title text default null, p_manager uuid default null)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.memberships;
begin
  select * into m from public.memberships where id = p_membership for update;
  if m.id is null or m.status <> 'active' then raise exception 'INVALID_MEMBERSHIP'; end if;
  if m.user_id = auth.uid() and p_role is distinct from m.role then raise exception 'CANNOT_CHANGE_OWN_ROLE'; end if;
  -- toucher un propriétaire ou un administrateur exige d'être propriétaire
  if m.role in ('owner','admin') or p_role in ('owner','admin') then
    if not public.has_role(m.organization_id, array['owner']::public.member_role[])
       or not public.org_is_verified(m.organization_id) then
      raise exception 'FORBIDDEN';
    end if;
  elsif not public.can_grant_role(m.organization_id, p_role)
        or not public.has_role(m.organization_id, array['owner','admin']::public.member_role[]) then
    raise exception 'FORBIDDEN';
  end if;
  if m.role = 'owner' and p_role <> 'owner' and (select count(*) from public.memberships
      where organization_id = m.organization_id and role = 'owner' and status = 'active') <= 1 then
    raise exception 'LAST_OWNER';
  end if;
  if p_manager is not null and not exists (select 1 from public.memberships
      where id = p_manager and organization_id = m.organization_id and status = 'active') then
    raise exception 'INVALID_MANAGER';
  end if;
  update public.memberships set role = p_role, job_title = p_job_title, manager_membership_id = p_manager
   where id = p_membership;
  perform public.write_audit(m.organization_id, 'membership.updated', 'memberships', p_membership,
    jsonb_build_object('from', m.role, 'to', p_role));
end $$;

-- 6.10 Révocation immédiate. Désactive aussi ses délégations.
create or replace function public.revoke_membership(p_membership uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.memberships;
begin
  select * into m from public.memberships where id = p_membership for update;
  if m.id is null or m.status <> 'active' then raise exception 'INVALID_MEMBERSHIP'; end if;
  if m.role in ('owner','admin') then
    if not public.has_role(m.organization_id, array['owner']::public.member_role[]) then raise exception 'FORBIDDEN'; end if;
  elsif not public.has_role(m.organization_id, array['owner','admin']::public.member_role[]) then
    raise exception 'FORBIDDEN';
  end if;
  if m.role = 'owner' and (select count(*) from public.memberships
      where organization_id = m.organization_id and role = 'owner' and status = 'active') <= 1 then
    raise exception 'LAST_OWNER';
  end if;
  update public.memberships set status = 'revoked', revoked_at = now(), revoked_by = auth.uid()
   where id = p_membership;
  update public.delegations set revoked_at = now(), revoked_by = auth.uid()
   where grantee_membership_id = p_membership and revoked_at is null;
  perform public.write_audit(m.organization_id, 'membership.revoked', 'memberships', p_membership);
end $$;

-- 6.11 Quitter une entreprise soi-même.
create or replace function public.leave_organization(p_org uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare m public.memberships;
begin
  select * into m from public.memberships where organization_id = p_org and user_id = auth.uid()
    and status = 'active' for update;
  if m.id is null then raise exception 'NOT_MEMBER'; end if;
  if m.role = 'owner' and (select count(*) from public.memberships
      where organization_id = p_org and role = 'owner' and status = 'active') <= 1 then
    raise exception 'LAST_OWNER';
  end if;
  update public.memberships set status = 'revoked', revoked_at = now(), revoked_by = auth.uid() where id = m.id;
  update public.delegations set revoked_at = now(), revoked_by = auth.uid()
   where grantee_membership_id = m.id and revoked_at is null;
  perform public.write_audit(p_org, 'membership.left', 'memberships', m.id);
end $$;

-- 6.12 Délégations (90 jours max, propriétaire ou administrateur).
create or replace function public.grant_delegation(p_membership uuid, p_permission text, p_expires_at timestamptz)
returns uuid language plpgsql security definer set search_path = '' as $$
declare m public.memberships; v_id uuid;
begin
  select * into m from public.memberships where id = p_membership;
  if m.id is null or m.status <> 'active' then raise exception 'INVALID_MEMBERSHIP'; end if;
  if not public.org_is_verified(m.organization_id)
     or not public.has_role(m.organization_id, array['owner','admin']::public.member_role[]) then
    raise exception 'FORBIDDEN';
  end if;
  if m.user_id = auth.uid() then raise exception 'CANNOT_DELEGATE_TO_SELF'; end if;
  if p_expires_at > now() + interval '90 days' then raise exception 'MAX_90_DAYS'; end if;
  insert into public.delegations (organization_id, grantee_membership_id, permission, granted_by, expires_at)
  values (m.organization_id, p_membership, p_permission, auth.uid(), p_expires_at)
  returning id into v_id;
  perform public.write_audit(m.organization_id, 'delegation.granted', 'delegations', v_id,
    jsonb_build_object('permission', p_permission, 'expires_at', p_expires_at));
  return v_id;
end $$;

create or replace function public.revoke_delegation(p_delegation uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_org uuid;
begin
  select organization_id into v_org from public.delegations where id = p_delegation;
  if v_org is null or not public.has_role(v_org, array['owner','admin']::public.member_role[]) then
    raise exception 'FORBIDDEN';
  end if;
  update public.delegations set revoked_at = now(), revoked_by = auth.uid()
   where id = p_delegation and revoked_at is null;
  perform public.write_audit(v_org, 'delegation.revoked', 'delegations', p_delegation);
end $$;

-- 6.13 Vérification de santé (utilisée par l'écran de l'étape 0).
create or replace function public.ping()
returns text language sql stable as $$ select 'ok'::text $$;

-- ---------------------------------------------------------------------
-- 7. Droits d'exécution : rien pour les visiteurs anonymes, sauf ping
-- ---------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon;
grant  execute on all functions in schema public to authenticated;
grant  execute on function public.ping() to anon;
-- fonctions internes : jamais appelables directement
revoke execute on function public.write_audit(uuid, text, text, uuid, jsonb) from authenticated;
revoke execute on function public.handle_new_user() from authenticated;
revoke execute on function public.touch_updated_at() from authenticated;

-- Les futures fonctions ne seront pas exécutables par défaut
alter default privileges in schema public revoke execute on functions from public, anon;
