-- =====================================================================
-- WESHA CONNECT — Migration 14 : relevés d'ébrasements (cahier Phase 1
-- §14-25, §32-33 ; §134 Simplicity ; §135 relevé ultra-simple), lot L1.
--
--  * ouvrage (ascenseur…) → niveaux → accès (type, face A/B) ;
--  * relevés EN AJOUT SEUL : rien n'est jamais modifié ni supprimé, une
--    correction est une nouvelle version ; la mesure brute n'est jamais
--    écrasée ;
--  * 4 catégories : brut (terrain), client (exigences), valide (décidé par
--    le responsable), interne (paramètres de la macro, responsable seul) ;
--  * méthode : cotes saisies, photo du dessin, dessin libre ;
--  * identifiant d'opération fourni par l'appareil : un envoi rejoué après
--    une coupure réseau ne crée pas de doublon ;
--  * données privées de l'entreprise qui exécute : ni le donneur d'ordre,
--    ni le client, ni une autre entreprise n'y ont accès ;
--  * aucune donnée existante n'est modifiée.
-- =====================================================================

create table if not exists public.survey_structures (
  id              uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations (id),
  site_id         uuid not null references public.sites (id),
  label           text not null check (char_length(trim(label)) between 1 and 60),   -- REF, ex. « ASC1 »
  kind            text not null default 'ascenseur' check (kind in ('ascenseur','monte_charge','autre')),
  created_by      uuid not null references auth.users (id),
  created_at      timestamptz not null default now(),
  unique (site_id, organization_id, label)
);

create table if not exists public.survey_levels (
  id              uuid primary key default gen_random_uuid(),
  structure_id    uuid not null references public.survey_structures (id),
  organization_id uuid not null references public.organizations (id),
  site_id         uuid not null references public.sites (id),
  label           text not null check (char_length(trim(label)) between 1 and 30),   -- ETAGE, ex. « RDC », « N-6 »
  sort_order      int not null default 0,
  created_by      uuid not null references auth.users (id),
  created_at      timestamptz not null default now(),
  unique (structure_id, label)
);

create table if not exists public.survey_accesses (
  id              uuid primary key default gen_random_uuid(),
  level_id        uuid not null references public.survey_levels (id),
  structure_id    uuid not null references public.survey_structures (id),
  organization_id uuid not null references public.organizations (id),
  site_id         uuid not null references public.sites (id),
  face            text not null default 'A' check (face in ('A','B')),
  access_type     text not null default 'public' check (access_type in ('public','technique','sans_porte','non_concerne','a_renseigner')),
  added_on_site   boolean not null default false,   -- ajouté par le technicien sur place
  created_by      uuid not null references auth.users (id),
  created_at      timestamptz not null default now(),
  unique (level_id, face)
);

create table if not exists public.survey_entries (
  id              uuid primary key default gen_random_uuid(),
  access_id       uuid not null references public.survey_accesses (id),
  organization_id uuid not null references public.organizations (id),
  site_id         uuid not null references public.sites (id),
  intervention_id uuid references public.interventions (id),
  category        text not null check (category in ('brut','client','valide','interne')),
  method          text not null default 'cotes' check (method in ('cotes','photo','dessin','bureau')),
  position        text check (position in ('saillie','ras','retrait')),
  vals            jsonb not null default '{}'::jsonb,
  photo_path      text,
  sketch          jsonb,
  note            text,
  version         int not null,
  author          uuid not null references auth.users (id),
  author_label    text,
  client_op_id    uuid not null,
  recorded_at     timestamptz,            -- heure sur l'appareil (hors ligne)
  created_at      timestamptz not null default now(),
  unique (author, client_op_id),
  unique (access_id, category, version)
);
create index if not exists survey_entries_access on public.survey_entries (access_id, category, version desc);

alter table public.survey_structures enable row level security;
alter table public.survey_levels     enable row level security;
alter table public.survey_accesses   enable row level security;
alter table public.survey_entries    enable row level security;
revoke all on public.survey_structures, public.survey_levels, public.survey_accesses, public.survey_entries from anon, authenticated;
grant select on public.survey_structures, public.survey_levels, public.survey_accesses, public.survey_entries to authenticated;

-- Technicien affecté à au moins une intervention de CETTE entreprise sur CE chantier
create or replace function public.is_assigned_on_site(p_org uuid, p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.org_is_verified(p_org) and exists (
    select 1 from public.assignments a
    join public.interventions i on i.id = a.intervention_id
    join public.memberships m on m.id = a.membership_id
    where i.organization_id = p_org and i.site_id = p_site
      and m.user_id = auth.uid() and m.status = 'active' and m.organization_id = p_org);
$$;

create or replace function public.can_see_survey(p_org uuid, p_site uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_manager_of_site(p_org, p_site) or public.is_staff_on_site(p_org, p_site)
      or public.is_assigned_on_site(p_org, p_site);
$$;

create policy survey_structures_read on public.survey_structures for select to authenticated
  using (public.can_see_survey(organization_id, site_id));
create policy survey_levels_read on public.survey_levels for select to authenticated
  using (public.can_see_survey(organization_id, site_id));
create policy survey_accesses_read on public.survey_accesses for select to authenticated
  using (public.can_see_survey(organization_id, site_id));
-- Paramètres internes : jamais visibles des techniciens ni du secrétariat
create policy survey_entries_read on public.survey_entries for select to authenticated
  using (case when category = 'interne' then public.is_manager_of_site(organization_id, site_id)
              else public.can_see_survey(organization_id, site_id) end);

-- Champs autorisés par catégorie (mêmes listes que l'application)
create or replace function public.survey_allowed_keys(p_category text)
returns text[] language sql immutable set search_path = '' as $$
  select case p_category
    when 'brut'    then array['A_HAUT','A_BAS','B_HAUT','B_BAS','D_HAUT','D_BAS','E_HAUT','E_BAS','PL_HAUT','PL_LARG','DECAISSE']
    when 'client'  then array['C_HAUT','C_BAS','Y_HAUT','Y_BAS','G','G_GAUCHE','G_DROIT']
    when 'interne' then array['DELTA_D1','DELTA_E1','I','J','K','L','M','TD','TE','DIJ','POSU','D_OB','L_OB']
    when 'valide'  then array['A_HAUT','A_BAS','B_HAUT','B_BAS','C_HAUT','C_BAS','Y_HAUT','Y_BAS','D_HAUT','D_BAS',
                              'E_HAUT','E_BAS','DELTA_D1','DELTA_E1','F','DECAISSE','G','PL_HAUT','PL_LARG',
                              'I','J','K','L','M','TD','TE','DIJ','POSU','D_OB','L_OB']
  end;
$$;

-- ---------- Préparation (responsable du chantier) ----------
create or replace function public.create_survey_structure(p_site uuid, p_org uuid, p_label text, p_kind text default 'ascenseur')
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid;
begin
  if not public.org_is_verified(p_org) or not public.is_manager_of_site(p_org, p_site)
     or public.site_kind_of(p_site, p_org) is distinct from 'entreprise' then
    raise exception 'FORBIDDEN';
  end if;
  insert into public.survey_structures (organization_id, site_id, label, kind, created_by)
  values (p_org, p_site, upper(trim(p_label)), coalesce(p_kind, 'ascenseur'), auth.uid())
  returning id into v_id;
  perform public.write_audit(p_org, 'survey.structure_created', 'survey_structures', v_id);
  return v_id;
end $$;

-- Niveaux : le responsable, ou le technicien affecté sur place (porte non prévue)
create or replace function public.add_survey_level(p_structure uuid, p_label text, p_sort int default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.survey_structures; v_id uuid;
begin
  select * into s from public.survey_structures where id = p_structure;
  if s.id is null or not (public.is_manager_of_site(s.organization_id, s.site_id)
                          or public.is_assigned_on_site(s.organization_id, s.site_id)) then
    raise exception 'FORBIDDEN';
  end if;
  insert into public.survey_levels (structure_id, organization_id, site_id, label, sort_order, created_by)
  values (s.id, s.organization_id, s.site_id, upper(trim(p_label)),
          coalesce(p_sort, (select coalesce(max(sort_order), 0) + 1 from public.survey_levels where structure_id = s.id)),
          auth.uid())
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.add_survey_access(p_level uuid, p_face text default 'A', p_type text default 'public')
returns uuid language plpgsql security definer set search_path = '' as $$
declare l public.survey_levels; v_id uuid; v_mgr boolean;
begin
  select * into l from public.survey_levels where id = p_level;
  if l.id is null then raise exception 'FORBIDDEN'; end if;
  v_mgr := public.is_manager_of_site(l.organization_id, l.site_id);
  if not (v_mgr or public.is_assigned_on_site(l.organization_id, l.site_id)) then raise exception 'FORBIDDEN'; end if;
  insert into public.survey_accesses (level_id, structure_id, organization_id, site_id, face, access_type, added_on_site, created_by)
  values (l.id, l.structure_id, l.organization_id, l.site_id, coalesce(p_face, 'A'),
          case when v_mgr then coalesce(p_type, 'public') else 'a_renseigner' end, not v_mgr, auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- ---------- Saisie (ajout seul, rejouable) ----------
create or replace function public.record_survey(p_access uuid, p_category text, p_vals jsonb, p_client_op uuid,
  p_method text default 'cotes', p_int uuid default null, p_position text default null,
  p_photo text default null, p_sketch jsonb default null, p_note text default null, p_recorded_at timestamptz default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare a public.survey_accesses; v_id uuid; v_mgr boolean; v_tech boolean; k text; v jsonb; v_ver int; i public.interventions;
begin
  if p_client_op is null then raise exception 'INVALID_INPUT'; end if;
  -- Rejeu après coupure réseau : même appareil, même opération → même relevé
  select id into v_id from public.survey_entries where author = auth.uid() and client_op_id = p_client_op;
  if v_id is not null then
    if not exists (select 1 from public.survey_entries where id = v_id and access_id = p_access) then raise exception 'INVALID_INPUT'; end if;
    return v_id;
  end if;

  select * into a from public.survey_accesses where id = p_access for update;
  if a.id is null then raise exception 'FORBIDDEN'; end if;
  v_mgr := public.is_manager_of_site(a.organization_id, a.site_id);
  v_tech := false;
  if p_int is not null then
    select * into i from public.interventions where id = p_int;
    if i.id is null or i.organization_id <> a.organization_id or i.site_id <> a.site_id then raise exception 'INVALID_INTERVENTION'; end if;
    v_tech := public.is_assigned(p_int);
  end if;
  -- Terrain : technicien affecté à l'intervention, ou responsable. Le reste : responsable seulement.
  if p_category = 'brut' then
    if not (v_mgr or v_tech) then raise exception 'FORBIDDEN'; end if;
  elsif p_category in ('client', 'valide', 'interne') then
    if not v_mgr then raise exception 'FORBIDDEN'; end if;
  else
    raise exception 'INVALID_INPUT';
  end if;

  if p_vals is null or jsonb_typeof(p_vals) <> 'object' then raise exception 'INVALID_INPUT'; end if;
  for k, v in select * from jsonb_each(p_vals) loop
    if not (k = any (public.survey_allowed_keys(p_category))) then raise exception 'INVALID_FIELD: %', k; end if;
    if jsonb_typeof(v) <> 'number' or abs((v #>> '{}')::numeric) > 100000 then raise exception 'INVALID_VALUE: %', k; end if;
  end loop;
  if p_position is not null and p_category <> 'brut' then raise exception 'INVALID_INPUT'; end if;
  if p_photo is not null and split_part(p_photo, '/', 3) <> a.id::text then raise exception 'INVALID_INPUT'; end if;
  -- Un relevé vide n'apporte rien (§134) : il faut au moins une cote, une photo, un dessin ou la position
  if p_vals = '{}'::jsonb and p_photo is null and p_sketch is null and p_position is null then raise exception 'EMPTY_SURVEY'; end if;

  select coalesce(max(version), 0) + 1 into v_ver from public.survey_entries where access_id = a.id and category = p_category;
  insert into public.survey_entries (access_id, organization_id, site_id, intervention_id, category, method, position,
    vals, photo_path, sketch, note, version, author, author_label, client_op_id, recorded_at)
  values (a.id, a.organization_id, a.site_id, p_int, p_category,
    case when p_category = 'brut' then coalesce(p_method, 'cotes') else 'bureau' end,
    p_position, p_vals, p_photo, p_sketch, nullif(trim(p_note), ''), v_ver, auth.uid(),
    public.user_label(a.organization_id), p_client_op, p_recorded_at)
  returning id into v_id;
  perform public.write_audit(a.organization_id, 'survey.' || p_category, 'survey_entries', v_id);
  return v_id;
end $$;

-- ---------- Photos des dessins : stockage privé ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('survey-media', 'survey-media', false, 10485760, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

-- Chemin attendu : <entreprise>/<chantier>/<accès>/<fichier>
create or replace function public.survey_media_access(p_name text, p_write boolean)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.survey_accesses a
    where a.id::text = split_part(p_name, '/', 3)
      and a.organization_id::text = split_part(p_name, '/', 1)
      and a.site_id::text = split_part(p_name, '/', 2)
      and case when p_write then public.is_manager_of_site(a.organization_id, a.site_id)
                                 or public.is_assigned_on_site(a.organization_id, a.site_id)
               else public.can_see_survey(a.organization_id, a.site_id) end);
$$;
drop policy if exists survey_media_insert on storage.objects;
create policy survey_media_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'survey-media' and public.survey_media_access(name, true));
drop policy if exists survey_media_read on storage.objects;
create policy survey_media_read on storage.objects for select to authenticated
  using (bucket_id = 'survey-media' and public.survey_media_access(name, false));
-- Pas de modification ni de suppression : la photo originale est conservée.

revoke execute on all functions in schema public from public, anon;
grant  execute on all functions in schema public to authenticated;
grant  execute on function public.ping() to anon;
revoke execute on function public.write_audit(uuid, text, text, uuid, jsonb) from authenticated;
revoke execute on function public.handle_new_user() from authenticated;
revoke execute on function public.touch_updated_at() from authenticated;
revoke execute on function public.notify(uuid[], public.notif_level, text, text, text) from authenticated;
revoke execute on function public.log_event(uuid, text, text, jsonb) from authenticated;
revoke execute on function public.org_manager_ids(uuid) from authenticated;
revoke execute on function public.site_manager_ids(uuid, uuid) from authenticated;
revoke execute on function public.assigned_user_ids(uuid) from authenticated;
revoke execute on function public.site_client_user_ids(uuid) from authenticated;
revoke execute on function public.log_material_event(uuid, text, text) from authenticated;
revoke execute on function public.doc_technician_ids(uuid) from authenticated;
revoke execute on function public.hide_notifications_on_exit() from authenticated;
revoke execute on function public.check_verification_fields(uuid, text, date, text, text, text) from authenticated;
revoke execute on function public.assert_neutral_admin(uuid) from authenticated;
