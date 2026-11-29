-- =====================================================================
-- WESHA CONNECT — Intempéries (§133) : tests
-- Transaction annulée à la fin. Jamais en production.
-- =====================================================================
\set ON_ERROR_STOP on
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;

create function pg_temp.login(p_uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
$$;
create function pg_temp.ok(p_cond boolean, p_msg text) returns void language plpgsql as $$
begin
  if p_cond is distinct from true then raise exception 'ÉCHEC : %', p_msg; end if;
  raise notice 'OK  %', p_msg;
end $$;
create function pg_temp.fails(p_sql text, p_expected text, p_msg text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlerrm ilike '%' || p_expected || '%' then raise notice 'OK  % (%)', p_msg, sqlerrm; return; end if;
    raise exception 'ÉCHEC : % — attendu %, obtenu : %', p_msg, p_expected, sqlerrm;
  end;
  raise exception 'ÉCHEC : % — l''action a été ACCEPTÉE', p_msg;
end $$;
create temp table ids (k text primary key, v text);
grant all on ids to public;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v::uuid from ids where k = p_k $$;
grant execute on all functions in schema pg_temp to public;

insert into auth.users (id, email) values
  ('a9100000-0000-4000-8000-000000000001', 'dirigeant@a.test'),
  ('a9100000-0000-4000-8000-000000000002', 'tech@a.test'),
  ('a9100000-0000-4000-8000-000000000003', 'ca-autre@a.test'),     -- chargé d'affaires non attribué
  ('b9100000-0000-4000-8000-000000000001', 'chef@promoteur.test'),  -- donneur d'ordre
  ('c9100000-0000-4000-8000-000000000001', 'chef@concurrent.test');
insert into public.organizations (id, siren, legal_name, verification, verified_at, created_by) values
  ('0a910000-0000-4000-8000-00000000000a', '791111111', 'A', 'verified', now(), 'a9100000-0000-4000-8000-000000000001'),
  ('0b910000-0000-4000-8000-00000000000b', '791111112', 'Promoteur', 'verified', now(), 'b9100000-0000-4000-8000-000000000001'),
  ('0c910000-0000-4000-8000-00000000000c', '791111113', 'Concurrent', 'verified', now(), 'c9100000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa910000-0000-4000-8000-000000000001', '0a910000-0000-4000-8000-00000000000a', 'a9100000-0000-4000-8000-000000000001', 'owner'),
  ('aa910000-0000-4000-8000-000000000002', '0a910000-0000-4000-8000-00000000000a', 'a9100000-0000-4000-8000-000000000002', 'technician'),
  ('aa910000-0000-4000-8000-000000000003', '0a910000-0000-4000-8000-00000000000a', 'a9100000-0000-4000-8000-000000000003', 'manager'),
  ('bb910000-0000-4000-8000-000000000001', '0b910000-0000-4000-8000-00000000000b', 'b9100000-0000-4000-8000-000000000001', 'owner'),
  ('cc910000-0000-4000-8000-000000000001', '0c910000-0000-4000-8000-00000000000c', 'c9100000-0000-4000-8000-000000000001', 'owner');

select pg_temp.login('b9100000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'S', public.create_site('0b910000-0000-4000-8000-00000000000b', 'Tour', 'Promoteur')::text;
insert into ids select 'tA', public.create_site_invitation(pg_temp.id('S'), 'Façadier');
insert into ids select 'tC', public.create_site_invitation(pg_temp.id('S'), 'Autre lot');
reset role;
select pg_temp.login('c9100000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'tC'), '0c910000-0000-4000-8000-00000000000c');
reset role;
select pg_temp.login('a9100000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'tA'), '0a910000-0000-4000-8000-00000000000a');
insert into ids select 'i', public.create_intervention('0a910000-0000-4000-8000-00000000000a', pg_temp.id('S'), 'Pose bardage R+5', 'pose',
  current_date, p_go_required => false)::text;
select public.assign_technician(pg_temp.id('i'), 'aa910000-0000-4000-8000-000000000002');
reset role;

-- ===== Le technicien signale, mais ne décide pas l'arrêt ==================
select pg_temp.login('a9100000-0000-4000-8000-000000000002');
set local role authenticated;
select public.create_report(pg_temp.id('S'), '0a910000-0000-4000-8000-00000000000a', 'intemperies', 'Rafales très fortes en façade', 'haute', pg_temp.id('i'));
select pg_temp.ok(true, 'le technicien peut signaler des intempéries');
select pg_temp.fails(format($q$select public.record_weather_stop(%L, '0a910000-0000-4000-8000-00000000000a', 'vent', 'Arrêt')$q$, pg_temp.id('S')),
  'FORBIDDEN', 'mais la décision d''arrêt appartient au responsable');
reset role;

-- ===== Le dirigeant décide l'arrêt ======================================
select pg_temp.login('a9100000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$select public.record_weather_stop(%L, '0a910000-0000-4000-8000-00000000000a', 'vent', '')$q$, pg_temp.id('S')),
  'REASON_REQUIRED', 'décision obligatoire');
select pg_temp.fails(format($q$select public.record_weather_stop(%L, '0a910000-0000-4000-8000-00000000000a', 'tornade', 'x x x')$q$, pg_temp.id('S')),
  'check', 'motif inconnu refusé');
insert into ids select 'w', public.record_weather_stop(pg_temp.id('S'), '0a910000-0000-4000-8000-00000000000a', 'vent',
  'Arrêt travaux en hauteur, nacelle descendue', pg_temp.id('i'), 'Façade nord', 'Bâches arrimées', 'Rafales < 45 km/h mesurées sur place',
  'Retard de 1 jour', 'SECRET-COUT 2 400 € de main-d''œuvre', '{"source":"Open-Meteo","rafales_kmh":72}'::jsonb)::text;
select pg_temp.ok((select status = 'bloque' from public.interventions where id = pg_temp.id('i')), 'l''intervention passe « bloquée »');
reset role;
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a9100000-0000-4000-8000-000000000002'
  and title = 'Arrêt pour intempéries' and level = 'red') = 1, 'le technicien affecté est prévenu immédiatement (rouge)');
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a9100000-0000-4000-8000-000000000003'
  and title = 'Arrêt pour intempéries') = 0, 'un chargé d''affaires non attribué n''est pas prévenu');

-- ===== Qui voit quoi =====================================================
select pg_temp.login('a9100000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.weather_stops) = 1, 'le technicien affecté voit l''arrêt');
select pg_temp.ok((select count(*) from public.weather_stop_costs) = 0, 'mais pas les conséquences financières');
select pg_temp.fails(format($q$select public.close_weather_stop(%L, 'beau temps')$q$, pg_temp.id('w')), 'FORBIDDEN', 'il ne lève pas l''arrêt');
reset role;
select pg_temp.login('b9100000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.weather_stops) = 0, 'non partagé : le donneur d''ordre ne le voit pas');
reset role;
select pg_temp.login('c9100000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.weather_stops) = 0 and (select count(*) from public.weather_stop_costs) = 0,
  'l''autre entreprise du chantier ne voit rien');
reset role;
select pg_temp.login('a9100000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.ok((select count(*) from public.weather_stops) = 0, 'le chargé d''affaires non attribué ne voit rien');
reset role;
select pg_temp.login('a9100000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.weather_stop_costs where financial_impact like 'SECRET-COUT%') = 1, 'le dirigeant voit le coût');
-- partage pour justificatif au donneur d'ordre
insert into ids select 'w2', public.record_weather_stop(pg_temp.id('S'), '0a910000-0000-4000-8000-00000000000a', 'pluie',
  'Arrêt étanchéité', p_financial => 'SECRET-COUT2 800 €', p_shared => true)::text;
reset role;
select pg_temp.login('b9100000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.weather_stops) = 1, 'partagé : le donneur d''ordre voit l''arrêt (justificatif)');
select pg_temp.ok((select count(*) from public.weather_stop_costs) = 0, 'sans jamais voir le coût');
reset role;

-- ===== Fin de l'arrêt : pas de déblocage automatique =====================
select pg_temp.login('a9100000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$select public.close_weather_stop(%L, '')$q$, pg_temp.id('w')), 'REASON_REQUIRED', 'fin d''arrêt motivée');
select public.close_weather_stop(pg_temp.id('w'), 'Vent retombé, mesuré 30 km/h');
select pg_temp.ok((select status = 'bloque' from public.interventions where id = pg_temp.id('i')),
  'l''intervention reste bloquée : la reprise est une décision séparée');
select pg_temp.fails(format($q$select public.close_weather_stop(%L, 'deux fois')$q$, pg_temp.id('w')), 'INVALID_STATUS', 'pas de double clôture');
reset role;
select pg_temp.ok((select count(*) from public.audit_log where action like 'weather_stop.%'
  and organization_id = '0a910000-0000-4000-8000-00000000000a') = 3, 'enregistrement et clôture journalisés');

rollback;
\echo '>>> TOUS LES TESTS INTEMPÉRIES SONT PASSÉS'
