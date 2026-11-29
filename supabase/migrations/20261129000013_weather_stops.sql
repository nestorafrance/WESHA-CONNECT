-- =====================================================================
-- WESHA CONNECT — Migration 13 : intempéries (§133, lot V1)
--
--  * nouveau type de signalement « intempéries » (tout intervenant) ;
--  * registre des interruptions pour intempéries, tenu par les responsables
--    habilités du chantier (dirigeant, chargé d'affaires attribué) :
--    motif, zone, début/fin, intervention, décision, mesures de protection,
--    conditions de reprise, conséquences techniques, relevé météo ;
--  * les conséquences financières sont dans une table à part, lisible
--    seulement par le dirigeant / chargé d'affaires (jamais par les
--    techniciens, ni par le donneur d'ordre, ni par le client) ;
--  * une interruption liée à une intervention la passe « bloquée » et
--    prévient tout de suite les techniciens affectés et les responsables
--    (pas d'attente hiérarchique) ;
--  * clore l'interruption NE DÉBLOQUE PAS l'intervention : la reprise reste
--    une décision humaine distincte ;
--  * aucune donnée existante n'est modifiée.
-- =====================================================================

alter table public.reports drop constraint if exists reports_category_check;
alter table public.reports add constraint reports_category_check check (category in (
  'chantier_non_pret','acces_impossible','materiel_manquant','defaut_technique',
  'erreur_dimensions','retard','danger','coactivite','zone_occupee','stationnement',
  'absence_autorisation','reserve','conditions_travail','intemperies','autre'));

create table if not exists public.weather_stops (
  id                 uuid primary key default gen_random_uuid(),
  site_id            uuid not null references public.sites (id),
  organization_id    uuid not null references public.organizations (id),
  intervention_id    uuid references public.interventions (id),
  reason             text not null check (reason in ('pluie','vent','orage','grele','neige','gel','verglas','chaleur','froid','brouillard','inondation','autre')),
  zone               text,
  started_at         timestamptz not null default now(),
  ended_at           timestamptz,
  decision           text not null,
  protection_measures text,
  resume_conditions  text,
  technical_impact   text,
  weather_snapshot   jsonb,
  shared             boolean not null default false,
  created_by         uuid not null references auth.users (id),
  created_label      text,
  closed_by          uuid references auth.users (id),
  closed_note        text,
  created_at         timestamptz not null default now()
);
create index if not exists weather_stops_site on public.weather_stops (site_id, started_at desc);
alter table public.weather_stops enable row level security;
revoke all on public.weather_stops from anon, authenticated;
grant select on public.weather_stops to authenticated;

create table if not exists public.weather_stop_costs (
  stop_id          uuid primary key references public.weather_stops (id),
  organization_id  uuid not null references public.organizations (id),
  site_id          uuid not null references public.sites (id),
  financial_impact text not null
);
alter table public.weather_stop_costs enable row level security;
revoke all on public.weather_stop_costs from anon, authenticated;
grant select on public.weather_stop_costs to authenticated;

-- Lecture : responsables et personnel rattaché de l'entreprise, techniciens
-- affectés à l'intervention concernée ; donneur d'ordre seulement si partagé.
create policy weather_stops_read on public.weather_stops for select to authenticated
  using (public.is_manager_of_site(organization_id, site_id)
         or public.is_staff_on_site(organization_id, site_id)
         or (intervention_id is not null and public.is_assigned(intervention_id))
         or (shared and public.is_site_owner_manager(site_id))
         or public.is_platform_admin());
create policy weather_stop_costs_read on public.weather_stop_costs for select to authenticated
  using (public.is_manager_of_site(organization_id, site_id));

create or replace function public.record_weather_stop(p_site uuid, p_org uuid, p_reason text, p_decision text,
  p_int uuid default null, p_zone text default null, p_measures text default null, p_resume_conditions text default null,
  p_technical text default null, p_financial text default null, p_weather jsonb default null, p_shared boolean default false)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; i public.interventions; v_users uuid[];
begin
  if not public.org_is_verified(p_org) or not public.is_manager_of_site(p_org, p_site)
     or public.site_kind_of(p_site, p_org) is distinct from 'entreprise' then
    raise exception 'FORBIDDEN';
  end if;
  if coalesce(char_length(trim(p_decision)), 0) < 3 then raise exception 'REASON_REQUIRED'; end if;
  if p_int is not null then
    select * into i from public.interventions where id = p_int for update;
    if i.id is null or i.organization_id <> p_org or i.site_id <> p_site then raise exception 'INVALID_INTERVENTION'; end if;
  end if;
  insert into public.weather_stops (site_id, organization_id, intervention_id, reason, zone, decision, protection_measures,
    resume_conditions, technical_impact, weather_snapshot, shared, created_by, created_label)
  values (p_site, p_org, p_int, p_reason, nullif(trim(p_zone), ''), trim(p_decision), nullif(trim(p_measures), ''),
    nullif(trim(p_resume_conditions), ''), nullif(trim(p_technical), ''), p_weather, coalesce(p_shared, false),
    auth.uid(), public.user_label(p_org))
  returning id into v_id;
  if nullif(trim(p_financial), '') is not null then
    insert into public.weather_stop_costs (stop_id, organization_id, site_id, financial_impact) values (v_id, p_org, p_site, trim(p_financial));
  end if;
  if p_int is not null and i.status not in ('termine', 'receptionne', 'bloque') then
    update public.interventions set status = 'bloque', updated_at = now() where id = p_int;
    perform public.log_event(p_int, 'status', 'Intempéries : ' || trim(p_decision),
      jsonb_build_object('from', i.status, 'to', 'bloque', 'weather_stop', v_id));
  end if;
  perform public.write_audit(p_org, 'weather_stop.recorded', 'weather_stops', v_id);
  v_users := public.site_manager_ids(p_org, p_site)
          || case when p_int is not null then public.assigned_user_ids(p_int) else '{}'::uuid[] end;
  perform public.notify(array(select distinct u from unnest(v_users) u where u <> auth.uid()), 'red',
    'Arrêt pour intempéries', coalesce(i.title || ' — ', '') || trim(p_decision),
    case when p_int is not null then '#/intervention/' || p_int else '#/chantier/' || p_site end);
  return v_id;
end $$;

-- Fin de l'interruption : ne débloque JAMAIS l'intervention automatiquement
create or replace function public.close_weather_stop(p_stop uuid, p_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare w public.weather_stops;
begin
  select * into w from public.weather_stops where id = p_stop for update;
  if w.id is null or not public.is_manager_of_site(w.organization_id, w.site_id) then raise exception 'FORBIDDEN'; end if;
  if w.ended_at is not null then raise exception 'INVALID_STATUS'; end if;
  if coalesce(char_length(trim(p_note)), 0) < 3 then raise exception 'REASON_REQUIRED'; end if;
  update public.weather_stops set ended_at = now(), closed_by = auth.uid(), closed_note = trim(p_note) where id = p_stop;
  perform public.write_audit(w.organization_id, 'weather_stop.closed', 'weather_stops', p_stop);
end $$;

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
