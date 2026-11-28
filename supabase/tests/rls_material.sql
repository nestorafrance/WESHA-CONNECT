-- =====================================================================
-- WESHA CONNECT — Tests des demandes de matériel (migration 6)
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
    if sqlerrm ilike '%' || p_expected || '%' then
      raise notice 'OK  % (refusé : %)', p_msg, sqlerrm; return;
    end if;
    raise exception 'ÉCHEC : % — erreur inattendue : %', p_msg, sqlerrm;
  end;
  raise exception 'ÉCHEC : % — aucune erreur, l''action a été acceptée', p_msg;
end $$;
create temp table ids (k text primary key, v text);
grant all on ids to public;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v::uuid from ids where k = p_k $$;
grant execute on all functions in schema pg_temp to public;

insert into auth.users (id, email) values
  ('a3000000-0000-4000-8000-000000000001', 'chef.a@m.wesha'),
  ('a3000000-0000-4000-8000-000000000002', 'tech.a@m.wesha'),
  ('a3000000-0000-4000-8000-000000000003', 'tech2.a@m.wesha'),
  ('b3000000-0000-4000-8000-000000000001', 'chef.b@m.wesha'),
  ('d3000000-0000-4000-8000-000000000001', 'client.k@m.wesha'),
  ('f3000000-0000-4000-8000-000000000001', 'admin@m.wesha');
insert into public.organizations (id, siren, legal_name, verification, created_by) values
  ('0a300000-0000-4000-8000-00000000000a', '511111111', 'Métallerie A', 'verified', 'a3000000-0000-4000-8000-000000000001'),
  ('0b300000-0000-4000-8000-00000000000b', '522222222', 'Ascenseurs B', 'verified', 'b3000000-0000-4000-8000-000000000001'),
  ('0d300000-0000-4000-8000-00000000000d', '544444444', 'Bailleur K',   'verified', 'd3000000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa300000-0000-4000-8000-000000000001', '0a300000-0000-4000-8000-00000000000a', 'a3000000-0000-4000-8000-000000000001', 'owner'),
  ('aa300000-0000-4000-8000-000000000002', '0a300000-0000-4000-8000-00000000000a', 'a3000000-0000-4000-8000-000000000002', 'technician'),
  ('aa300000-0000-4000-8000-000000000003', '0a300000-0000-4000-8000-00000000000a', 'a3000000-0000-4000-8000-000000000003', 'technician'),
  ('bb300000-0000-4000-8000-000000000001', '0b300000-0000-4000-8000-00000000000b', 'b3000000-0000-4000-8000-000000000001', 'owner'),
  ('dd300000-0000-4000-8000-000000000001', '0d300000-0000-4000-8000-00000000000d', 'd3000000-0000-4000-8000-000000000001', 'owner');
insert into public.platform_admins (user_id) values ('f3000000-0000-4000-8000-000000000001');

-- B crée le chantier, invite A (entreprise) et K (client)
select pg_temp.login('b3000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'site', public.create_site('0b300000-0000-4000-8000-00000000000b', 'Chantier M', 'Ascensoriste')::text;
insert into ids select 'tokA', public.create_site_invitation(pg_temp.id('site'), 'Métallier');
insert into ids select 'tokK', public.create_site_invitation(pg_temp.id('site'), null, 'client');
reset role;
select pg_temp.login('a3000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'tokA'), '0a300000-0000-4000-8000-00000000000a');
insert into ids select 'int', public.create_intervention('0a300000-0000-4000-8000-00000000000a', pg_temp.id('site'),
  'Pose garde-corps', 'pose', current_date, p_go_required => false)::text;
select public.assign_technician(pg_temp.id('int'), 'aa300000-0000-4000-8000-000000000002');
reset role;
select pg_temp.login('d3000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'tokK'), '0d300000-0000-4000-8000-00000000000d');
reset role;

-- ===== Technicien affecté : exprime un besoin ===========================
select pg_temp.login('a3000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.fails(format($q$select public.create_material_request('0a300000-0000-4000-8000-00000000000a', 'Vide', '[]'::jsonb, p_int => %L)$q$, pg_temp.id('int')),
  'NO_ITEM', 'une demande sans article est refusée');
insert into ids select 'req', public.create_material_request('0a300000-0000-4000-8000-00000000000a', 'Chevilles et platines',
  '[{"designation":"Cheville M8","quantity":50,"unit":"u","dimensions":"M8x80"},
    {"designation":"Platine sur mesure","quantity":4,"material":"acier S235","dimensions":"200x200x10","finish":"galva"}]'::jsonb,
  p_int => pg_temp.id('int'), p_need_kind => 'sur_mesure', p_urgency => 'haute', p_date_needed => current_date + 3,
  p_blocks => true)::text;
select pg_temp.ok((select site_id = pg_temp.id('site') and blocks_intervention and status = 'soumise'
                   from public.material_requests where id = pg_temp.id('req')),
  'la demande du technicien est rattachée au chantier et à l''intervention, statut « soumise »');
select pg_temp.ok((select count(*) from public.material_request_items where request_id = pg_temp.id('req')) = 2,
  'le technicien voit les 2 articles de sa demande');
select pg_temp.fails(format($q$select public.decide_material_request(%L, true)$q$, pg_temp.id('req')),
  'FORBIDDEN', 'le technicien ne peut pas valider sa propre demande (aucune dépense sans autorisation)');
select pg_temp.fails(format($q$select public.set_material_request_status(%L, 'commandee')$q$, pg_temp.id('req')),
  'FORBIDDEN', 'le technicien ne peut pas passer la demande en « commandée »');
reset role;
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a3000000-0000-4000-8000-000000000001'
                   and title = 'Demande de matériel à valider') = 1, 'le chef d''entreprise est prévenu');

-- Un technicien non affecté ne peut pas viser l'intervention
select pg_temp.login('a3000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.fails(format($q$select public.create_material_request('0a300000-0000-4000-8000-00000000000a', 'X', '[{"designation":"Y"}]'::jsonb, p_int => %L)$q$, pg_temp.id('int')),
  'FORBIDDEN', 'un technicien non affecté ne peut pas demander pour cette intervention');
select pg_temp.ok((select count(*) from public.material_requests) = 0, 'un autre technicien ne voit pas la demande de son collègue');
reset role;

-- ===== Isolation : autres entreprises, client, administrateur ==========
select pg_temp.login('b3000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.material_requests) = 0, 'l''entreprise B ne voit PAS les demandes de matériel de A');
select pg_temp.ok((select count(*) from public.material_request_items) = 0, 'l''entreprise B ne voit pas les articles de A');
select pg_temp.fails(format($q$select public.decide_material_request(%L, true)$q$, pg_temp.id('req')),
  'FORBIDDEN', 'l''entreprise B ne peut pas valider une demande de A');
reset role;
select pg_temp.login('d3000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.material_requests) = 0, 'le client ne voit pas les demandes de matériel');
select pg_temp.fails(format($q$select public.create_material_request('0d300000-0000-4000-8000-00000000000d', 'X', '[{"designation":"Y"}]'::jsonb, p_site => %L)$q$, pg_temp.id('site')),
  'FORBIDDEN', 'un client ne peut pas créer de demande de matériel sur le chantier');
reset role;
select pg_temp.login('f3000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.material_requests) = 0, 'l''administrateur WESHA ne voit pas les besoins internes');
reset role;

-- ===== Chef d'entreprise : refus motivé, validation, suivi ============
select pg_temp.login('a3000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.material_requests) = 1, 'le chef d''entreprise voit la demande');
select pg_temp.fails(format($q$select public.decide_material_request(%L, false)$q$, pg_temp.id('req')),
  'REASON_REQUIRED', 'un refus sans motif est impossible');
select public.decide_material_request(pg_temp.id('req'), true, 'OK, commande chez le négoce habituel');
select pg_temp.fails(format($q$select public.decide_material_request(%L, true)$q$, pg_temp.id('req')),
  'INVALID_STATUS', 'une demande déjà décidée ne peut pas l''être deux fois');
select public.set_material_request_status(pg_temp.id('req'), 'commandee', 'Bon de commande 4512');
reset role;
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a3000000-0000-4000-8000-000000000002'
                   and title = 'Matériel validé') = 1, 'le technicien est prévenu de la validation');

-- Le technicien affecté confirme la réception
update public.interventions set status = 'bloque' where id = pg_temp.id('int');
select pg_temp.login('a3000000-0000-4000-8000-000000000002');
set local role authenticated;
select public.set_material_request_status(pg_temp.id('req'), 'recue', 'Livré sur site');
reset role;
select pg_temp.ok((select status from public.material_requests where id = pg_temp.id('req')) = 'recue', 'la réception est enregistrée');
select pg_temp.ok((select status from public.interventions where id = pg_temp.id('int')) = 'bloque',
  'la réception du matériel NE débloque PAS automatiquement l''intervention');
select pg_temp.ok((select count(*) from public.material_request_events where request_id = pg_temp.id('req')) = 4,
  'l''historique trace soumission, validation, commande et réception');

rollback;
\echo '>>> TOUS LES TESTS MATÉRIEL SONT PASSÉS'
