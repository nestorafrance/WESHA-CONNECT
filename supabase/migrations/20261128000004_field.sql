-- =====================================================================
-- WESHA CONNECT — Migration 4 : le terrain
-- Chantiers partagés, entreprises participantes, codes d'accès protégés,
-- affaires internes, interventions (4 dates, statuts, GO), affectations,
-- historique, signalements/réserves, photos, messages, diffusion,
-- notifications. Même principe : lecture par RLS, écriture par RPC.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Compléments
-- ---------------------------------------------------------------------
alter table public.organizations add column is_demo boolean not null default false;
alter table public.organizations drop constraint organizations_check;
alter table public.organizations add constraint organizations_siren_required
  check (country <> 'FR' or siren is not null or is_demo);

alter table public.profiles add column avail_from time not null default '07:00';
alter table public.profiles add column avail_to   time not null default '19:00';
grant update (avail_from, avail_to) on public.profiles to authenticated;

create type public.intervention_status as enum (
  'a_preparer','planifie','en_attente','autorise','en_cours','bloque','termine','a_verifier','receptionne');
create type public.go_status as enum ('none','requested','granted','refused');
create type public.notif_level as enum ('red','yellow','green','grey');

-- ---------------------------------------------------------------------
-- 1. Tables
-- ---------------------------------------------------------------------
create table public.sites (
  id             uuid primary key default gen_random_uuid(),
  owner_org_id   uuid not null references public.organizations (id),
  name           text not null check (char_length(name) between 1 and 200),
  reference      text,
  address        text,
  postal_code    text,
  city           text,
  client_name    text,
  access_notes   text,   -- entrée, accès véhicules, hauteur max
  parking_notes  text,
  delivery_notes text,   -- zones de livraison et de stockage
  hours          text,
  amenities      text,   -- base vie, toilettes, eau
  safety_notes   text,   -- consignes, point de rassemblement
  contacts       text,
  archived_at    timestamptz,
  created_by     uuid not null references auth.users (id),
  created_at     timestamptz not null default now()
);

-- Codes d'accès : table séparée, jamais lisible directement.
create table public.site_secrets (
  site_id     uuid primary key references public.sites (id) on delete cascade,
  access_codes text not null default '',
  updated_by  uuid references auth.users (id),
  updated_at  timestamptz not null default now()
);

create table public.site_participants (
  site_id         uuid not null references public.sites (id) on delete cascade,
  organization_id uuid not null references public.organizations (id),
  role_label      text not null check (char_length(role_label) between 1 and 60),
  added_by        uuid references auth.users (id),
  created_at      timestamptz not null default now(),
  primary key (site_id, organization_id)
);
create index on public.site_participants (organization_id);

create table public.site_invitations (
  id          uuid primary key default gen_random_uuid(),
  site_id     uuid not null references public.sites (id) on delete cascade,
  role_label  text not null,
  token_hash  text not null unique,
  invited_by  uuid not null references auth.users (id),
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null default now() + interval '14 days',
  accepted_at timestamptz,
  accepted_org uuid references public.organizations (id)
);

-- Affaire : propre à chaque entreprise, référence confidentielle.
create table public.jobs (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id),
  site_id         uuid not null references public.sites (id),
  reference       text not null,
  title           text not null,
  status          text not null default 'ouverte',
  created_by      uuid not null references auth.users (id),
  created_at      timestamptz not null default now()
);

create table public.interventions (
  id                uuid primary key default gen_random_uuid(),
  organization_id   uuid not null references public.organizations (id),   -- entreprise qui exécute
  site_id           uuid not null references public.sites (id),
  job_id            uuid references public.jobs (id),
  title             text not null check (char_length(title) between 1 and 200),
  kind              text not null default 'autre' check (kind in
                      ('releve','plans','fabrication','livraison','pose','reserve','maintenance','depannage','essais','autre')),
  zone              text,
  equipment         text,
  status            public.intervention_status not null default 'a_preparer',
  go_required       boolean not null default true,
  go_status         public.go_status not null default 'none',
  go_decider_org_id uuid not null references public.organizations (id),
  date_requested    date,
  date_planned      date,
  date_confirmed    date,
  date_actual       date,
  start_time        time,
  progress          int not null default 0 check (progress between 0 and 100),
  shared            boolean not null default true,  -- visible des responsables des entreprises du chantier
  notes             text,
  created_by        uuid not null references auth.users (id),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);
create index on public.interventions (site_id);
create index on public.interventions (organization_id, date_planned);

create table public.assignments (
  intervention_id uuid not null references public.interventions (id) on delete cascade,
  membership_id   uuid not null references public.memberships (id),
  assigned_by     uuid references auth.users (id),
  created_at      timestamptz not null default now(),
  primary key (intervention_id, membership_id)
);
create index on public.assignments (membership_id);

create table public.intervention_events (
  id              bigint generated always as identity primary key,
  intervention_id uuid not null references public.interventions (id) on delete cascade,
  actor           uuid,
  actor_label     text,
  kind            text not null,
  note            text,
  payload         jsonb not null default '{}'::jsonb,
  at              timestamptz not null default now()
);
create index on public.intervention_events (intervention_id, at);

create table public.reports (
  id              uuid primary key default gen_random_uuid(),
  site_id         uuid not null references public.sites (id),
  intervention_id uuid references public.interventions (id),
  organization_id uuid not null references public.organizations (id),
  author          uuid not null references auth.users (id),
  author_label    text,
  category        text not null check (category in (
                    'chantier_non_pret','acces_impossible','materiel_manquant','defaut_technique',
                    'erreur_dimensions','retard','danger','coactivite','zone_occupee','stationnement',
                    'absence_autorisation','reserve','conditions_travail','autre')),
  urgency         text not null default 'normale' check (urgency in ('basse','normale','haute','critique')),
  description     text not null check (char_length(description) between 1 and 4000),
  zone            text,
  shared          boolean not null default true,
  status          text not null default 'ouvert' check (status in ('ouvert','pris_en_compte','leve')),
  resolved_by     uuid references auth.users (id),
  resolved_at     timestamptz,
  resolution_note text,
  created_at      timestamptz not null default now()
);
create index on public.reports (site_id, status);

create table public.media (
  id              uuid primary key default gen_random_uuid(),
  site_id         uuid not null references public.sites (id),
  intervention_id uuid references public.interventions (id),
  report_id       uuid references public.reports (id),
  organization_id uuid not null references public.organizations (id),
  author          uuid not null references auth.users (id),
  author_label    text,
  storage_path    text not null unique,
  category        text not null default 'pendant' check (category in
                    ('avant','pendant','apres','anomalie','reserve','securite','livraison','reception')),
  caption         text,
  shared          boolean not null default true,
  created_at      timestamptz not null default now()
);
create index on public.media (site_id);

create table public.messages (
  id              uuid primary key default gen_random_uuid(),
  site_id         uuid not null references public.sites (id),
  intervention_id uuid references public.interventions (id),
  channel         text not null check (channel in ('internal','shared')),
  organization_id uuid not null references public.organizations (id),
  author          uuid not null references auth.users (id),
  author_label    text,
  body            text not null check (char_length(body) between 1 and 4000),
  media_id        uuid references public.media (id),
  created_at      timestamptz not null default now()
);
create index on public.messages (site_id, created_at);

create table public.broadcasts (
  id              uuid primary key default gen_random_uuid(),
  site_id         uuid not null references public.sites (id),
  intervention_id uuid references public.interventions (id),
  organization_id uuid not null references public.organizations (id),
  author          uuid not null references auth.users (id),
  author_label    text,
  kind            text not null check (kind in ('information','go','consigne','planning','alerte','document','compte_rendu','demande')),
  title           text not null check (char_length(title) between 1 and 200),
  body            text check (body is null or char_length(body) <= 4000),
  requires_ack    boolean not null default true,
  created_at      timestamptz not null default now()
);

create table public.broadcast_recipients (
  broadcast_id    uuid not null references public.broadcasts (id) on delete cascade,
  user_id         uuid not null references auth.users (id),
  organization_id uuid not null references public.organizations (id),
  recipient_label text,
  delivered_at    timestamptz not null default now(),
  read_at         timestamptz,
  acked_at        timestamptz,
  decision        text check (decision in ('validated','refused')),
  decided_at      timestamptz,
  primary key (broadcast_id, user_id)
);
create index on public.broadcast_recipients (user_id);

create table public.notifications (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users (id) on delete cascade,
  level      public.notif_level not null default 'grey',
  title      text not null,
  body       text,
  link       text,
  read_at    timestamptz,
  created_at timestamptz not null default now()
);
create index on public.notifications (user_id, created_at desc);

-- ---------------------------------------------------------------------
-- 2. Fermeture par défaut
-- ---------------------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['sites','site_secrets','site_participants','site_invitations','jobs',
    'interventions','assignments','intervention_events','reports','media','messages',
    'broadcasts','broadcast_recipients','notifications']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    if t <> 'site_secrets' then
      execute format('grant select on public.%I to authenticated', t);
    end if;
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 3. Fonctions de contrôle
-- ---------------------------------------------------------------------
create or replace function public.is_manager_of(p_org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.has_role(p_org, array['owner','admin','manager']::public.member_role[]);
$$;

create or replace function public.can_manage_site(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.site_participants sp
    join public.memberships m on m.organization_id = sp.organization_id
    join public.organizations o on o.id = sp.organization_id
    where sp.site_id = p_site and m.user_id = auth.uid() and m.status = 'active'
      and m.role in ('owner','admin','manager') and o.verification = 'verified');
$$;

create or replace function public.is_site_owner_manager(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.sites s where s.id = p_site
                 and public.is_manager_of(s.owner_org_id) and public.org_is_verified(s.owner_org_id));
$$;

create or replace function public.is_assigned(p_int uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.assignments a
                 join public.memberships m on m.id = a.membership_id
                 where a.intervention_id = p_int and m.user_id = auth.uid() and m.status = 'active');
$$;

create or replace function public.can_see_site(p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.can_manage_site(p_site) or exists (
    select 1 from public.assignments a
    join public.interventions i on i.id = a.intervention_id
    join public.memberships m on m.id = a.membership_id
    where i.site_id = p_site and m.user_id = auth.uid() and m.status = 'active'
      and m.organization_id = i.organization_id);
$$;

create or replace function public.can_see_intervention(p_int uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.interventions i where i.id = p_int and (
    (public.is_manager_of(i.organization_id) and public.can_see_site(i.site_id))
    or public.is_assigned(i.id)
    or (i.shared and public.can_manage_site(i.site_id))));
$$;

create or replace function public.can_decide_go(p_int uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.interventions i where i.id = p_int
                 and public.is_manager_of(i.go_decider_org_id) and public.org_is_verified(i.go_decider_org_id));
$$;

-- Organisation partenaire visible si l'on partage un chantier visible
create or replace function public.shares_site_with_org(p_org uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.site_participants sp
                 where sp.organization_id = p_org and public.can_see_site(sp.site_id));
$$;

-- Libellé d'auteur figé (« Prénom N. · Entreprise »)
create or replace function public.user_label(p_org uuid)
returns text language sql stable security definer set search_path = '' as $$
  select trim(coalesce(p.first_name, '') || ' ' || coalesce(left(p.last_name, 1) || '.', ''))
         || ' · ' || coalesce((select legal_name from public.organizations where id = p_org), '')
  from public.profiles p where p.id = auth.uid();
$$;

create or replace function public.notify(p_users uuid[], p_level public.notif_level,
  p_title text, p_body text, p_link text)
returns void language sql security definer set search_path = '' as $$
  insert into public.notifications (user_id, level, title, body, link)
  select distinct u, p_level, p_title, p_body, p_link from unnest(p_users) u
  where u is not null and u is distinct from auth.uid();
$$;

create or replace function public.org_manager_ids(p_org uuid)
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(user_id), '{}') from public.memberships
  where organization_id = p_org and status = 'active' and role in ('owner','admin','manager');
$$;

create or replace function public.assigned_user_ids(p_int uuid)
returns uuid[] language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(m.user_id), '{}') from public.assignments a
  join public.memberships m on m.id = a.membership_id
  where a.intervention_id = p_int and m.status = 'active';
$$;

create or replace function public.log_event(p_int uuid, p_kind text, p_note text, p_payload jsonb default '{}'::jsonb)
returns void language sql security definer set search_path = '' as $$
  insert into public.intervention_events (intervention_id, actor, actor_label, kind, note, payload)
  select p_int, auth.uid(), public.user_label(i.organization_id), p_kind, p_note, coalesce(p_payload, '{}'::jsonb)
  from public.interventions i where i.id = p_int;
$$;

-- ---------------------------------------------------------------------
-- 4. Lecture (RLS)
-- ---------------------------------------------------------------------
create policy organizations_read_partners on public.organizations for select to authenticated
  using (public.shares_site_with_org(id));

create policy sites_read on public.sites for select to authenticated
  using (public.can_see_site(id));
create policy site_participants_read on public.site_participants for select to authenticated
  using (public.can_see_site(site_id));
create policy site_invitations_read on public.site_invitations for select to authenticated
  using (public.is_site_owner_manager(site_id));
create policy jobs_read on public.jobs for select to authenticated
  using (public.is_manager_of(organization_id));
create policy interventions_read on public.interventions for select to authenticated
  using (public.can_see_intervention(id));
create policy assignments_read on public.assignments for select to authenticated
  using (public.can_see_intervention(intervention_id));
create policy events_read on public.intervention_events for select to authenticated
  using (public.can_see_intervention(intervention_id));
create policy reports_read on public.reports for select to authenticated
  using (author = auth.uid()
         or (public.is_manager_of(organization_id) and public.can_see_site(site_id))
         or (shared and public.can_manage_site(site_id))
         or (intervention_id is not null and public.can_see_intervention(intervention_id)));
create policy media_read on public.media for select to authenticated
  using (author = auth.uid()
         or (public.is_manager_of(organization_id) and public.can_see_site(site_id))
         or (shared and public.can_manage_site(site_id))
         or (intervention_id is not null and public.can_see_intervention(intervention_id)));
create policy messages_read on public.messages for select to authenticated
  using ((channel = 'shared' and public.can_see_site(site_id))
         or (channel = 'internal' and public.is_member(organization_id) and public.can_see_site(site_id)));
create or replace function public.is_broadcast_recipient(p_broadcast uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.broadcast_recipients where broadcast_id = p_broadcast and user_id = auth.uid());
$$;
create or replace function public.is_broadcast_sender(p_broadcast uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.broadcasts where id = p_broadcast and public.is_manager_of(organization_id));
$$;
create policy broadcasts_read on public.broadcasts for select to authenticated
  using (public.is_manager_of(organization_id) or public.is_broadcast_recipient(id));
create policy broadcast_recipients_read on public.broadcast_recipients for select to authenticated
  using (user_id = auth.uid() or public.is_broadcast_sender(broadcast_id));
create policy notifications_read on public.notifications for select to authenticated
  using (user_id = auth.uid());

-- ---------------------------------------------------------------------
-- 5. Actions (RPC)
-- ---------------------------------------------------------------------

-- 5.1 Chantiers ---------------------------------------------------------
create or replace function public.create_site(p_org uuid, p_name text, p_role_label text,
  p_reference text default null, p_address text default null, p_postal_code text default null,
  p_city text default null, p_client_name text default null, p_access_notes text default null,
  p_parking_notes text default null, p_delivery_notes text default null, p_hours text default null,
  p_amenities text default null, p_safety_notes text default null, p_contacts text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.org_is_verified(p_org)
     or not (public.is_manager_of(p_org) or public.has_permission(p_org, 'manage_sites')) then
    raise exception 'FORBIDDEN';
  end if;
  insert into public.sites (owner_org_id, name, reference, address, postal_code, city, client_name,
    access_notes, parking_notes, delivery_notes, hours, amenities, safety_notes, contacts, created_by)
  values (p_org, p_name, p_reference, p_address, p_postal_code, p_city, p_client_name,
    p_access_notes, p_parking_notes, p_delivery_notes, p_hours, p_amenities, p_safety_notes, p_contacts, auth.uid())
  returning id into v_id;
  insert into public.site_participants (site_id, organization_id, role_label, added_by)
  values (v_id, p_org, coalesce(nullif(trim(p_role_label), ''), 'Maître d''ouvrage délégué'), auth.uid());
  insert into public.site_secrets (site_id) values (v_id);
  perform public.write_audit(p_org, 'site.created', 'sites', v_id);
  return v_id;
end $$;

create or replace function public.update_site(p_site uuid, p_fields jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.sites;
begin
  select * into s from public.sites where id = p_site;
  if s.id is null or not public.is_site_owner_manager(p_site) then raise exception 'FORBIDDEN'; end if;
  update public.sites set
    name           = coalesce(nullif(p_fields->>'name', ''), name),
    reference      = case when p_fields ? 'reference'      then p_fields->>'reference'      else reference end,
    address        = case when p_fields ? 'address'        then p_fields->>'address'        else address end,
    postal_code    = case when p_fields ? 'postal_code'    then p_fields->>'postal_code'    else postal_code end,
    city           = case when p_fields ? 'city'           then p_fields->>'city'           else city end,
    client_name    = case when p_fields ? 'client_name'    then p_fields->>'client_name'    else client_name end,
    access_notes   = case when p_fields ? 'access_notes'   then p_fields->>'access_notes'   else access_notes end,
    parking_notes  = case when p_fields ? 'parking_notes'  then p_fields->>'parking_notes'  else parking_notes end,
    delivery_notes = case when p_fields ? 'delivery_notes' then p_fields->>'delivery_notes' else delivery_notes end,
    hours          = case when p_fields ? 'hours'          then p_fields->>'hours'          else hours end,
    amenities      = case when p_fields ? 'amenities'      then p_fields->>'amenities'      else amenities end,
    safety_notes   = case when p_fields ? 'safety_notes'   then p_fields->>'safety_notes'   else safety_notes end,
    contacts       = case when p_fields ? 'contacts'       then p_fields->>'contacts'       else contacts end
  where id = p_site;
  perform public.write_audit(s.owner_org_id, 'site.updated', 'sites', p_site);
end $$;

create or replace function public.set_site_secret(p_site uuid, p_codes text)
returns void language plpgsql security definer set search_path = '' as $$
declare v_org uuid;
begin
  if not public.is_site_owner_manager(p_site) then raise exception 'FORBIDDEN'; end if;
  select owner_org_id into v_org from public.sites where id = p_site;
  insert into public.site_secrets (site_id, access_codes, updated_by, updated_at)
  values (p_site, coalesce(p_codes, ''), auth.uid(), now())
  on conflict (site_id) do update set access_codes = excluded.access_codes,
    updated_by = excluded.updated_by, updated_at = now();
  perform public.write_audit(v_org, 'site_secret.updated', 'sites', p_site);
end $$;

-- Codes lisibles par les responsables du chantier, ou par un technicien
-- affecté à une intervention prévue AUJOURD'HUI. Chaque lecture est tracée.
create or replace function public.get_site_secret(p_site uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare v text; v_org uuid; v_today date := (now() at time zone 'Europe/Paris')::date;
begin
  if not (public.can_manage_site(p_site) or exists (
      select 1 from public.interventions i
      where i.site_id = p_site and public.is_assigned(i.id)
        and coalesce(i.date_confirmed, i.date_planned) = v_today
        and i.status not in ('termine','receptionne','a_verifier'))) then
    raise exception 'NOT_ALLOWED_TODAY';
  end if;
  select access_codes into v from public.site_secrets where site_id = p_site;
  select owner_org_id into v_org from public.sites where id = p_site;
  perform public.write_audit(v_org, 'site_secret.read', 'sites', p_site);
  return coalesce(v, '');
end $$;

create or replace function public.create_site_invitation(p_site uuid, p_role_label text)
returns text language plpgsql security definer set search_path = '' as $$
declare v_token text; v_org uuid;
begin
  if not public.is_site_owner_manager(p_site) then raise exception 'FORBIDDEN'; end if;
  select owner_org_id into v_org from public.sites where id = p_site;
  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  insert into public.site_invitations (site_id, role_label, token_hash, invited_by)
  values (p_site, coalesce(nullif(trim(p_role_label), ''), 'Partenaire'),
          encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), auth.uid());
  perform public.write_audit(v_org, 'site_invitation.created', 'sites', p_site,
                             jsonb_build_object('role_label', p_role_label));
  return v_token;
end $$;

-- Aperçu d'une invitation (nom du chantier) avant acceptation
create or replace function public.peek_site_invitation(p_token text)
returns table (site_name text, inviter_org text, role_label text, valid boolean)
language sql stable security definer set search_path = '' as $$
  select s.name, o.legal_name, i.role_label,
         (i.accepted_at is null and i.expires_at > now())
  from public.site_invitations i
  join public.sites s on s.id = i.site_id
  join public.organizations o on o.id = s.owner_org_id
  where i.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') and auth.uid() is not null;
$$;

create or replace function public.accept_site_invitation(p_token text, p_org uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare i public.site_invitations; v_owner uuid;
begin
  if not public.org_is_verified(p_org) or not public.is_manager_of(p_org) then raise exception 'FORBIDDEN'; end if;
  select * into i from public.site_invitations
   where token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') for update;
  if i.id is null or i.accepted_at is not null or i.expires_at < now() then raise exception 'INVALID_INVITATION'; end if;
  insert into public.site_participants (site_id, organization_id, role_label, added_by)
  values (i.site_id, p_org, i.role_label, auth.uid()) on conflict do nothing;
  update public.site_invitations set accepted_at = now(), accepted_org = p_org where id = i.id;
  select owner_org_id into v_owner from public.sites where id = i.site_id;
  perform public.write_audit(v_owner, 'site.partner_joined', 'sites', i.site_id, jsonb_build_object('org', p_org));
  perform public.notify(public.org_manager_ids(v_owner), 'green', 'Nouveau partenaire sur le chantier',
    (select legal_name from public.organizations where id = p_org) || ' a rejoint le chantier', '#/chantier/' || i.site_id);
  return i.site_id;
end $$;

-- 5.2 Affaires ----------------------------------------------------------
create or replace function public.create_job(p_org uuid, p_site uuid, p_reference text, p_title text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not (public.is_manager_of(p_org) or public.has_permission(p_org, 'manage_jobs'))
     or not exists (select 1 from public.site_participants where site_id = p_site and organization_id = p_org) then
    raise exception 'FORBIDDEN';
  end if;
  insert into public.jobs (organization_id, site_id, reference, title, created_by)
  values (p_org, p_site, p_reference, p_title, auth.uid()) returning id into v_id;
  perform public.write_audit(p_org, 'job.created', 'jobs', v_id);
  return v_id;
end $$;

-- 5.3 Interventions -----------------------------------------------------
create or replace function public.create_intervention(p_org uuid, p_site uuid, p_title text, p_kind text,
  p_date_planned date default null, p_start_time time default null, p_zone text default null,
  p_equipment text default null, p_job uuid default null, p_go_required boolean default true,
  p_go_decider_org uuid default null, p_shared boolean default true, p_notes text default null,
  p_date_requested date default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_decider uuid;
begin
  if not public.org_is_verified(p_org) or not public.is_manager_of(p_org)
     or not exists (select 1 from public.site_participants where site_id = p_site and organization_id = p_org) then
    raise exception 'FORBIDDEN';
  end if;
  v_decider := coalesce(p_go_decider_org, (select owner_org_id from public.sites where id = p_site));
  if not exists (select 1 from public.site_participants where site_id = p_site and organization_id = v_decider) then
    raise exception 'INVALID_GO_DECIDER';
  end if;
  if p_job is not null and not exists (select 1 from public.jobs where id = p_job and organization_id = p_org) then
    raise exception 'INVALID_JOB';
  end if;
  insert into public.interventions (organization_id, site_id, job_id, title, kind, zone, equipment,
    status, go_required, go_decider_org_id, date_requested, date_planned, start_time, shared, notes, created_by)
  values (p_org, p_site, p_job, p_title, coalesce(p_kind, 'autre'), p_zone, p_equipment,
    case when p_date_planned is null then 'a_preparer' else 'planifie' end::public.intervention_status,
    coalesce(p_go_required, true), v_decider, p_date_requested, p_date_planned, p_start_time,
    coalesce(p_shared, true), p_notes, auth.uid())
  returning id into v_id;
  perform public.log_event(v_id, 'created', p_title);
  perform public.write_audit(p_org, 'intervention.created', 'interventions', v_id);
  return v_id;
end $$;

create or replace function public.update_intervention(p_int uuid, p_fields jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null or not public.is_manager_of(i.organization_id) then raise exception 'FORBIDDEN'; end if;
  update public.interventions set
    title          = coalesce(nullif(p_fields->>'title', ''), title),
    zone           = case when p_fields ? 'zone'           then p_fields->>'zone' else zone end,
    equipment      = case when p_fields ? 'equipment'      then p_fields->>'equipment' else equipment end,
    notes          = case when p_fields ? 'notes'          then p_fields->>'notes' else notes end,
    date_requested = case when p_fields ? 'date_requested' then nullif(p_fields->>'date_requested','')::date else date_requested end,
    date_planned   = case when p_fields ? 'date_planned'   then nullif(p_fields->>'date_planned','')::date else date_planned end,
    date_confirmed = case when p_fields ? 'date_confirmed' then nullif(p_fields->>'date_confirmed','')::date else date_confirmed end,
    date_actual    = case when p_fields ? 'date_actual'    then nullif(p_fields->>'date_actual','')::date else date_actual end,
    start_time     = case when p_fields ? 'start_time'     then nullif(p_fields->>'start_time','')::time else start_time end,
    shared         = case when p_fields ? 'shared'         then (p_fields->>'shared')::boolean else shared end,
    status         = case when status = 'a_preparer' and nullif(p_fields->>'date_planned','') is not null
                          then 'planifie'::public.intervention_status else status end,
    updated_at     = now()
  where id = p_int;
  perform public.log_event(p_int, 'updated', null, p_fields);
end $$;

-- Règles de statut :
--  * « en cours » exige un GO accordé quand le GO est requis ;
--  * le technicien affecté peut passer en cours, bloqué, à vérifier ;
--  * seuls les responsables de l'entreprise exécutante passent à terminé
--    ou réceptionné, et lèvent un blocage.
create or replace function public.set_intervention_status(p_int uuid, p_status public.intervention_status, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions; v_manager boolean; v_assigned boolean;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null then raise exception 'NOT_FOUND'; end if;
  v_manager := public.is_manager_of(i.organization_id);
  v_assigned := public.is_assigned(p_int);
  if not (v_manager or v_assigned) then raise exception 'FORBIDDEN'; end if;
  if not v_manager and p_status not in ('en_cours','bloque','a_verifier') then raise exception 'FORBIDDEN'; end if;
  if not v_manager and i.status = 'bloque' then raise exception 'BLOCKED_NEEDS_MANAGER'; end if;
  if p_status in ('en_cours','autorise') and i.go_required and i.go_status <> 'granted' then
    raise exception 'GO_REQUIRED';
  end if;
  update public.interventions set status = p_status, updated_at = now(),
    date_actual = case when p_status = 'en_cours' and date_actual is null
                       then (now() at time zone 'Europe/Paris')::date else date_actual end,
    progress = case when p_status in ('termine','receptionne') then 100 else progress end
  where id = p_int;
  perform public.log_event(p_int, 'status', p_note, jsonb_build_object('from', i.status, 'to', p_status));
  if p_status = 'bloque' then
    perform public.notify(public.org_manager_ids(i.organization_id), 'red', 'Intervention bloquée',
      i.title || coalesce(' — ' || p_note, ''), '#/intervention/' || p_int);
  elsif p_status = 'a_verifier' then
    perform public.notify(public.org_manager_ids(i.organization_id), 'yellow', 'Intervention à vérifier',
      i.title, '#/intervention/' || p_int);
  end if;
end $$;

create or replace function public.set_intervention_progress(p_int uuid, p_progress int, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null or not (public.is_manager_of(i.organization_id) or public.is_assigned(p_int)) then
    raise exception 'FORBIDDEN';
  end if;
  if p_progress < 0 or p_progress > 100 then raise exception 'INVALID_PROGRESS'; end if;
  update public.interventions set progress = p_progress, updated_at = now() where id = p_int;
  perform public.log_event(p_int, 'progress', p_note, jsonb_build_object('progress', p_progress));
end $$;

create or replace function public.assign_technician(p_int uuid, p_membership uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int;
  if i.id is null or not (public.is_manager_of(i.organization_id) or public.has_permission(i.organization_id, 'assign_technicians')) then
    raise exception 'FORBIDDEN';
  end if;
  if not exists (select 1 from public.memberships where id = p_membership
                 and organization_id = i.organization_id and status = 'active') then
    raise exception 'INVALID_MEMBERSHIP';
  end if;
  insert into public.assignments (intervention_id, membership_id, assigned_by)
  values (p_int, p_membership, auth.uid()) on conflict do nothing;
  perform public.log_event(p_int, 'assigned', null, jsonb_build_object('membership', p_membership));
  perform public.notify(array[(select user_id from public.memberships where id = p_membership)], 'yellow',
    'Nouvelle intervention', i.title || coalesce(' — ' || to_char(i.date_planned, 'DD/MM/YYYY'), ''),
    '#/intervention/' || p_int);
end $$;

create or replace function public.unassign_technician(p_int uuid, p_membership uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int;
  if i.id is null or not (public.is_manager_of(i.organization_id) or public.has_permission(i.organization_id, 'assign_technicians')) then
    raise exception 'FORBIDDEN';
  end if;
  delete from public.assignments where intervention_id = p_int and membership_id = p_membership;
  perform public.log_event(p_int, 'unassigned', null, jsonb_build_object('membership', p_membership));
end $$;

-- 5.4 GO ----------------------------------------------------------------
create or replace function public.request_go(p_int uuid, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null or not (public.is_manager_of(i.organization_id) or public.is_assigned(p_int)) then
    raise exception 'FORBIDDEN';
  end if;
  if not i.go_required then raise exception 'GO_NOT_REQUIRED'; end if;
  if i.go_status in ('requested','granted') then raise exception 'GO_ALREADY_%', upper(i.go_status::text); end if;
  update public.interventions set go_status = 'requested',
    status = case when status in ('a_preparer','planifie') then 'en_attente'::public.intervention_status else status end,
    updated_at = now()
  where id = p_int;
  perform public.log_event(p_int, 'go_requested', p_note);
  perform public.notify(public.org_manager_ids(i.go_decider_org_id), 'yellow', 'Demande de GO',
    i.title || ' — ' || (select legal_name from public.organizations where id = i.organization_id),
    '#/intervention/' || p_int);
end $$;

create or replace function public.decide_go(p_int uuid, p_grant boolean, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare i public.interventions;
begin
  select * into i from public.interventions where id = p_int for update;
  if i.id is null or not public.can_decide_go(p_int) then raise exception 'FORBIDDEN'; end if;
  if i.go_status <> 'requested' then raise exception 'NO_PENDING_GO'; end if;
  if not p_grant and coalesce(trim(p_note), '') = '' then raise exception 'REASON_REQUIRED'; end if;
  update public.interventions set
    go_status = case when p_grant then 'granted' else 'refused' end::public.go_status,
    status = case when p_grant and status in ('a_preparer','planifie','en_attente') then 'autorise'::public.intervention_status
                  else status end,
    updated_at = now()
  where id = p_int;
  perform public.log_event(p_int, case when p_grant then 'go_granted' else 'go_refused' end, p_note);
  perform public.notify(public.org_manager_ids(i.organization_id) || public.assigned_user_ids(p_int),
    case when p_grant then 'green' else 'yellow' end::public.notif_level,
    case when p_grant then 'GO accordé' else 'GO refusé' end,
    i.title || coalesce(' — ' || p_note, ''), '#/intervention/' || p_int);
end $$;

-- 5.5 Signalements ------------------------------------------------------
create or replace function public.create_report(p_site uuid, p_org uuid, p_category text, p_description text,
  p_urgency text default 'normale', p_int uuid default null, p_zone text default null, p_shared boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; i public.interventions; v_owner uuid; v_level public.notif_level;
begin
  if not public.can_see_site(p_site) or not public.is_member(p_org)
     or not exists (select 1 from public.site_participants where site_id = p_site and organization_id = p_org) then
    raise exception 'FORBIDDEN';
  end if;
  if p_int is not null then
    select * into i from public.interventions where id = p_int;
    if i.id is null or i.site_id <> p_site or not public.can_see_intervention(p_int) then raise exception 'INVALID_INTERVENTION'; end if;
  end if;
  insert into public.reports (site_id, intervention_id, organization_id, author, author_label, category,
    urgency, description, zone, shared)
  values (p_site, p_int, p_org, auth.uid(), public.user_label(p_org), p_category,
    coalesce(p_urgency, 'normale'), p_description, p_zone, coalesce(p_shared, true))
  returning id into v_id;
  -- un blocage signalé sur une intervention la passe en « bloqué »
  if p_int is not null and p_category in ('chantier_non_pret','acces_impossible','materiel_manquant',
       'defaut_technique','erreur_dimensions','danger','coactivite','zone_occupee','absence_autorisation')
     and i.status not in ('termine','receptionne') then
    update public.interventions set status = 'bloque', updated_at = now() where id = p_int;
    perform public.log_event(p_int, 'status', p_description,
      jsonb_build_object('from', i.status, 'to', 'bloque', 'report', v_id));
  end if;
  select owner_org_id into v_owner from public.sites where id = p_site;
  v_level := case when p_urgency = 'critique' or p_category = 'danger' then 'red' else 'yellow' end;
  perform public.notify(public.org_manager_ids(p_org)
      || case when coalesce(p_shared, true) then public.org_manager_ids(v_owner) else '{}'::uuid[] end
      || case when p_int is not null and coalesce(p_shared, true) then public.org_manager_ids(i.go_decider_org_id) else '{}'::uuid[] end,
    v_level, 'Signalement : ' || replace(p_category, '_', ' '), left(p_description, 140), '#/chantier/' || p_site);
  return v_id;
end $$;

create or replace function public.resolve_report(p_report uuid, p_status text, p_note text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.reports;
begin
  select * into r from public.reports where id = p_report for update;
  if r.id is null or not (public.is_manager_of(r.organization_id) or public.is_site_owner_manager(r.site_id)) then
    raise exception 'FORBIDDEN';
  end if;
  if p_status not in ('pris_en_compte','leve') then raise exception 'INVALID_STATUS'; end if;
  update public.reports set status = p_status,
    resolved_by = case when p_status = 'leve' then auth.uid() else resolved_by end,
    resolved_at = case when p_status = 'leve' then now() else resolved_at end,
    resolution_note = coalesce(p_note, resolution_note)
  where id = p_report;
  perform public.notify(array[r.author], 'green',
    case when p_status = 'leve' then 'Signalement levé' else 'Signalement pris en compte' end,
    coalesce(p_note, left(r.description, 140)), '#/chantier/' || r.site_id);
end $$;

-- 5.6 Photos ------------------------------------------------------------
create or replace function public.register_media(p_site uuid, p_org uuid, p_path text, p_category text,
  p_caption text default null, p_int uuid default null, p_report uuid default null, p_shared boolean default true)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.can_see_site(p_site) or not public.is_member(p_org)
     or split_part(p_path, '/', 1) <> p_site::text then
    raise exception 'FORBIDDEN';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'site-media' and name = p_path
                 and owner_id = auth.uid()::text) then
    raise exception 'FILE_NOT_FOUND';
  end if;
  if p_int is not null and not exists (select 1 from public.interventions where id = p_int and site_id = p_site) then
    raise exception 'INVALID_INTERVENTION';
  end if;
  insert into public.media (site_id, intervention_id, report_id, organization_id, author, author_label,
    storage_path, category, caption, shared)
  values (p_site, p_int, p_report, p_org, auth.uid(), public.user_label(p_org), p_path,
    coalesce(p_category, 'pendant'), p_caption, coalesce(p_shared, true))
  returning id into v_id;
  if p_int is not null then perform public.log_event(p_int, 'photo', p_caption, jsonb_build_object('media', v_id)); end if;
  return v_id;
end $$;

-- 5.7 Messages ----------------------------------------------------------
create or replace function public.post_message(p_site uuid, p_org uuid, p_channel text, p_body text,
  p_int uuid default null, p_media uuid default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.can_see_site(p_site) or not public.is_member(p_org) or p_channel not in ('internal','shared')
     or not exists (select 1 from public.site_participants where site_id = p_site and organization_id = p_org) then
    raise exception 'FORBIDDEN';
  end if;
  insert into public.messages (site_id, intervention_id, channel, organization_id, author, author_label, body, media_id)
  values (p_site, p_int, p_channel, p_org, auth.uid(), public.user_label(p_org), p_body, p_media)
  returning id into v_id;
  return v_id;
end $$;

-- 5.8 Diffusion ---------------------------------------------------------
create or replace function public.create_broadcast(p_site uuid, p_org uuid, p_kind text, p_title text,
  p_body text, p_target_orgs uuid[], p_requires_ack boolean default true, p_int uuid default null,
  p_include_technicians boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_users uuid[];
begin
  if not public.org_is_verified(p_org)
     or not (public.is_manager_of(p_org) or public.has_permission(p_org, 'broadcast'))
     or not exists (select 1 from public.site_participants where site_id = p_site and organization_id = p_org) then
    raise exception 'FORBIDDEN';
  end if;
  if p_target_orgs is null or cardinality(p_target_orgs) = 0 then raise exception 'NO_RECIPIENT'; end if;
  if exists (select 1 from unnest(p_target_orgs) t where not exists (
       select 1 from public.site_participants where site_id = p_site and organization_id = t)) then
    raise exception 'RECIPIENT_NOT_ON_SITE';
  end if;
  insert into public.broadcasts (site_id, intervention_id, organization_id, author, author_label, kind, title, body, requires_ack)
  values (p_site, p_int, p_org, auth.uid(), public.user_label(p_org), p_kind, p_title, p_body, coalesce(p_requires_ack, true))
  returning id into v_id;

  insert into public.broadcast_recipients (broadcast_id, user_id, organization_id, recipient_label)
  select distinct on (m.user_id) v_id, m.user_id, m.organization_id,
         trim(coalesce(p.first_name,'') || ' ' || coalesce(p.last_name,'')) || ' · ' || o.legal_name
  from public.memberships m
  join public.organizations o on o.id = m.organization_id
  left join public.profiles p on p.id = m.user_id
  where m.organization_id = any (p_target_orgs) and m.status = 'active' and m.user_id <> auth.uid()
    and (m.role in ('owner','admin','manager')
         or (p_include_technicians and m.organization_id = p_org)
         or (p_int is not null and exists (select 1 from public.assignments a
               where a.intervention_id = p_int and a.membership_id = m.id)));

  select coalesce(array_agg(user_id), '{}') into v_users from public.broadcast_recipients where broadcast_id = v_id;
  perform public.notify(v_users, case when p_kind = 'alerte' then 'red' else 'yellow' end::public.notif_level,
    p_title, left(coalesce(p_body, ''), 140), '#/diffusion/' || v_id);
  return v_id;
end $$;

create or replace function public.broadcast_mark(p_broadcast uuid, p_action text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.broadcast_recipients where broadcast_id = p_broadcast and user_id = auth.uid()) then
    raise exception 'FORBIDDEN';
  end if;
  update public.broadcast_recipients set
    read_at    = coalesce(read_at, now()),
    acked_at   = case when p_action in ('ack','validate','refuse') then coalesce(acked_at, now()) else acked_at end,
    decision   = case when p_action = 'validate' then 'validated' when p_action = 'refuse' then 'refused' else decision end,
    decided_at = case when p_action in ('validate','refuse') then now() else decided_at end
  where broadcast_id = p_broadcast and user_id = auth.uid();
end $$;

-- 5.9 Notifications -----------------------------------------------------
create or replace function public.mark_notifications_read(p_ids uuid[] default null)
returns void language sql security definer set search_path = '' as $$
  update public.notifications set read_at = now()
  where user_id = auth.uid() and read_at is null and (p_ids is null or id = any (p_ids));
$$;

-- ---------------------------------------------------------------------
-- 6. Stockage des photos : <site_id>/<fichier>
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('site-media', 'site-media', false, 15728640,
        array['image/jpeg','image/png','image/heic','image/webp'])
on conflict (id) do nothing;

create policy site_media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'site-media' and public.can_see_site(public.storage_org_of(name)));

create policy site_media_read on storage.objects for select to authenticated
  using (bucket_id = 'site-media' and (
    owner_id = auth.uid()::text
    or exists (select 1 from public.media m where m.storage_path = objects.name
               and (m.author = auth.uid()
                    or (public.is_manager_of(m.organization_id) and public.can_see_site(m.site_id))
                    or (m.shared and public.can_manage_site(m.site_id))
                    or (m.intervention_id is not null and public.can_see_intervention(m.intervention_id))))));

-- ---------------------------------------------------------------------
-- 7. Droits d'exécution
-- ---------------------------------------------------------------------
revoke execute on all functions in schema public from public, anon;
grant  execute on all functions in schema public to authenticated;
grant  execute on function public.ping() to anon;
revoke execute on function public.write_audit(uuid, text, text, uuid, jsonb) from authenticated;
revoke execute on function public.handle_new_user() from authenticated;
revoke execute on function public.touch_updated_at() from authenticated;
revoke execute on function public.notify(uuid[], public.notif_level, text, text, text) from authenticated;
revoke execute on function public.log_event(uuid, text, text, jsonb) from authenticated;
revoke execute on function public.org_manager_ids(uuid) from authenticated;
revoke execute on function public.assigned_user_ids(uuid) from authenticated;
