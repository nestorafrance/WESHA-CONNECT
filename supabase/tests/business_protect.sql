-- =====================================================================
-- WESHA CONNECT — WESHA BUSINESS PROTECT (§118) : tests de fuite
--
-- Entreprises : EMC, un CONCURRENT, un DONNEUR D'ORDRE (promoteur),
-- un CLIENT commun, un FOURNISSEUR d'EMC.
--  * S1 : chantier du promoteur, EMC et le concurrent y travaillent tous
--    les deux, le client y est invité.
--  * S2 : chantier privé d'EMC, avec le client commun et le fournisseur.
--  * S3 : autre chantier privé d'EMC, sans personne d'autre.
-- Méthode : tout contenu d'EMC que le concurrent ou le fournisseur ne doit
-- jamais voir contient le marqueur SECRET-EMC (et INTERNE-EMC s'il est
-- interne à EMC). On balaie ensuite TOUTES les tables lisibles avec
-- l'identité du concurrent, du fournisseur, du client, du donneur
-- d'ordre : aucune ligne ne doit contenir le marqueur interdit.
-- Puis on rejoue des actions avec les identifiants techniques d'EMC
-- (URL directe / API / identifiant modifié) : toutes doivent être refusées.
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
-- Refus attendu : erreur métier ou droit insuffisant (jamais un succès)
create function pg_temp.denied(p_sql text, p_msg text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlerrm ~* '(FORBIDDEN|NOT_ALLOWED|NOT_FOUND|INVALID|NOT_MEMBER|permission denied|row-level security|RECIPIENT)' then
      raise notice 'OK  % (refusé : %)', p_msg, sqlerrm; return;
    end if;
    raise exception 'ÉCHEC : % — erreur inattendue : %', p_msg, sqlerrm;
  end;
  raise exception 'ÉCHEC : % — l''action a été ACCEPTÉE', p_msg;
end $$;
-- Balaye toutes les tables lisibles : renvoie « table=nombre » pour chaque fuite
create function pg_temp.leaks(p_marker text) returns text language plpgsql as $$
declare r record; n bigint; v_out text := '';
begin
  for r in select table_schema s, table_name t from information_schema.tables
           where table_schema in ('public', 'storage') and table_type = 'BASE TABLE' loop
    begin
      execute format('select count(*) from %I.%I x where row_to_json(x)::text ilike %L', r.s, r.t, '%' || p_marker || '%') into n;
    exception when insufficient_privilege then n := 0;
    end;
    if n > 0 then v_out := v_out || r.s || '.' || r.t || '=' || n || ' '; end if;
  end loop;
  return v_out;
end $$;
create temp table ids (k text primary key, v text);
grant all on ids to public;
create function pg_temp.id(p_k text) returns uuid language sql as $$ select v::uuid from ids where k = p_k $$;
grant execute on all functions in schema pg_temp to public;

insert into auth.users (id, email) values
  ('a5000000-0000-4000-8000-000000000001', 'chef@emc.test'),
  ('a5000000-0000-4000-8000-000000000002', 'tech1@emc.test'),
  ('a5000000-0000-4000-8000-000000000003', 'tech2@emc.test'),
  ('c5000000-0000-4000-8000-000000000001', 'chef@concurrent.test'),
  ('c5000000-0000-4000-8000-000000000002', 'tech@concurrent.test'),
  ('b5000000-0000-4000-8000-000000000001', 'chef@promoteur.test'),
  ('d5000000-0000-4000-8000-000000000001', 'contact@client.test'),
  ('e5000000-0000-4000-8000-000000000001', 'commercial@fournisseur.test');
insert into public.organizations (id, siren, legal_name, verification, created_by) values
  ('0a500000-0000-4000-8000-00000000000a', '711111111', 'EMC', 'verified', 'a5000000-0000-4000-8000-000000000001'),
  ('0c500000-0000-4000-8000-00000000000c', '733333333', 'Concurrent', 'verified', 'c5000000-0000-4000-8000-000000000001'),
  ('0b500000-0000-4000-8000-00000000000b', '722222222', 'Promoteur', 'verified', 'b5000000-0000-4000-8000-000000000001'),
  ('0d500000-0000-4000-8000-00000000000d', '744444444', 'Client commun', 'verified', 'd5000000-0000-4000-8000-000000000001'),
  ('0e500000-0000-4000-8000-00000000000e', '755555555', 'Fournisseur EMC', 'verified', 'e5000000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa500000-0000-4000-8000-000000000001', '0a500000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000001', 'owner'),
  ('aa500000-0000-4000-8000-000000000002', '0a500000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000002', 'technician'),
  ('aa500000-0000-4000-8000-000000000003', '0a500000-0000-4000-8000-00000000000a', 'a5000000-0000-4000-8000-000000000003', 'technician'),
  ('cc500000-0000-4000-8000-000000000001', '0c500000-0000-4000-8000-00000000000c', 'c5000000-0000-4000-8000-000000000001', 'owner'),
  ('cc500000-0000-4000-8000-000000000002', '0c500000-0000-4000-8000-00000000000c', 'c5000000-0000-4000-8000-000000000002', 'technician'),
  ('bb500000-0000-4000-8000-000000000001', '0b500000-0000-4000-8000-00000000000b', 'b5000000-0000-4000-8000-000000000001', 'owner'),
  ('dd500000-0000-4000-8000-000000000001', '0d500000-0000-4000-8000-00000000000d', 'd5000000-0000-4000-8000-000000000001', 'owner'),
  ('ee500000-0000-4000-8000-000000000001', '0e500000-0000-4000-8000-00000000000e', 'e5000000-0000-4000-8000-000000000001', 'owner');

-- ===== S1 : chantier du promoteur, EMC et le concurrent invités =========
select pg_temp.login('b5000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'S1', public.create_site('0b500000-0000-4000-8000-00000000000b', 'Tour S1', 'Promoteur')::text;
insert into ids select 't1A', public.create_site_invitation(pg_temp.id('S1'), 'Métallier');
insert into ids select 't1C', public.create_site_invitation(pg_temp.id('S1'), 'Serrurier');
insert into ids select 't1K', public.create_site_invitation(pg_temp.id('S1'), null, 'client');
reset role;
select pg_temp.login('a5000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 't1A'), '0a500000-0000-4000-8000-00000000000a');
reset role;
select pg_temp.login('c5000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 't1C'), '0c500000-0000-4000-8000-00000000000c');
insert into ids select 'intC', public.create_intervention('0c500000-0000-4000-8000-00000000000c', pg_temp.id('S1'),
  'Serrures parties communes', 'pose', current_date, p_go_required => false)::text;
select public.assign_technician(pg_temp.id('intC'), 'cc500000-0000-4000-8000-000000000002');
reset role;
select pg_temp.login('d5000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 't1K'), '0d500000-0000-4000-8000-00000000000d');
reset role;

-- EMC travaille sur S1
select pg_temp.login('a5000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'job1', public.create_job('0a500000-0000-4000-8000-00000000000a', pg_temp.id('S1'), 'EMC-118',
  'SECRET-EMC INTERNE-EMC affaire marge 32 %')::text;
insert into ids select 'int1', public.create_intervention('0a500000-0000-4000-8000-00000000000a', pg_temp.id('S1'),
  'SECRET-EMC pose habillages ascenseur', 'pose', current_date, p_go_required => true, p_job => pg_temp.id('job1'),
  p_notes => 'SECRET-EMC méthode de pose')::text;
select public.assign_technician(pg_temp.id('int1'), 'aa500000-0000-4000-8000-000000000002');
select public.post_message(pg_temp.id('S1'), '0a500000-0000-4000-8000-00000000000a', 'internal', 'SECRET-EMC INTERNE-EMC prix fournisseur 18 €');
select public.post_message(pg_temp.id('S1'), '0a500000-0000-4000-8000-00000000000a', 'shared', 'COMMUN : livraison lundi');
insert into ids select 'doc1', public.create_site_document(pg_temp.id('S1'), '0a500000-0000-4000-8000-00000000000a',
  'SECRET-EMC plan habillage', 'plan')::text;
insert into ids values ('path1', pg_temp.id('S1') || '/' || pg_temp.id('doc1') || '/v1.pdf');
insert into storage.objects (bucket_id, name, owner_id) values ('site-docs', (select v from ids where k = 'path1'), auth.uid()::text);
insert into ids select 'v1', public.add_document_version(pg_temp.id('doc1'), (select v from ids where k = 'path1'), 'SECRET-EMC.pdf')::text;
select public.mark_document_bpe(pg_temp.id('v1'));
insert into ids select 'bc1', public.create_broadcast(pg_temp.id('S1'), '0a500000-0000-4000-8000-00000000000a', 'consigne',
  'SECRET-EMC consigne interne', 'SECRET-EMC', array['0a500000-0000-4000-8000-00000000000a'::uuid], true, null, true)::text;
reset role;
select pg_temp.login('a5000000-0000-4000-8000-000000000002');
set local role authenticated;
select public.request_go(pg_temp.id('int1'), 'SECRET-EMC prêt');
insert into storage.objects (bucket_id, name, owner_id) values ('site-media', pg_temp.id('S1') || '/emc1.jpg', auth.uid()::text);
select public.register_media(pg_temp.id('S1'), '0a500000-0000-4000-8000-00000000000a', pg_temp.id('S1') || '/emc1.jpg',
  'pendant', 'SECRET-EMC détail fixation', pg_temp.id('int1'));
select public.create_report(pg_temp.id('S1'), '0a500000-0000-4000-8000-00000000000a', 'defaut_technique',
  'SECRET-EMC défaut sur notre ouvrage', 'normale', pg_temp.id('int1'));
insert into ids select 'mr1', public.create_material_request('0a500000-0000-4000-8000-00000000000a',
  'SECRET-EMC INTERNE-EMC tôles', '[{"designation":"SECRET-EMC tôle inox 1,5 mm"}]'::jsonb, p_int => pg_temp.id('int1'))::text;
reset role;

-- ===== S2 : chantier privé d'EMC avec client commun et fournisseur ======
select pg_temp.login('a5000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'S2', public.create_site('0a500000-0000-4000-8000-00000000000a', 'Chantier S2', 'Entreprise générale',
  p_delivery_notes => 'Livraison cour B')::text;
select public.set_site_secret(pg_temp.id('S2'), 'SECRET-EMC code portail 4589');
insert into ids select 't2K', public.create_site_invitation(pg_temp.id('S2'), null, 'client');
insert into ids select 't2F', public.create_site_invitation(pg_temp.id('S2'), null, 'fournisseur');
insert into ids select 'int2', public.create_intervention('0a500000-0000-4000-8000-00000000000a', pg_temp.id('S2'),
  'SECRET-EMC relevé S2', 'releve', current_date, p_go_required => false)::text;
select public.assign_technician(pg_temp.id('int2'), 'aa500000-0000-4000-8000-000000000003');
select public.post_message(pg_temp.id('S2'), '0a500000-0000-4000-8000-00000000000a', 'internal', 'SECRET-EMC INTERNE-EMC client difficile');
insert into ids select 'S3', public.create_site('0a500000-0000-4000-8000-00000000000a', 'SECRET-EMC chantier S3 confidentiel', 'Entreprise générale',
  p_client_name => 'SECRET-EMC Banque XY')::text;
reset role;
select pg_temp.login('d5000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 't2K'), '0d500000-0000-4000-8000-00000000000d');
reset role;
select pg_temp.login('e5000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 't2F'), '0e500000-0000-4000-8000-00000000000e');
reset role;

-- ===== 1. Le CONCURRENT ne voit rien d'EMC, nulle part ==================
select pg_temp.login('c5000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(pg_temp.leaks('SECRET-EMC') = '', 'concurrent (chef) : aucune donnée EMC dans aucune table ' || pg_temp.leaks('SECRET-EMC'));
select pg_temp.ok((select count(*) from public.interventions where id = pg_temp.id('int1')) = 0, 'concurrent : URL directe vers l''intervention EMC → rien');
select pg_temp.ok((select count(*) from public.sites where id in (pg_temp.id('S2'), pg_temp.id('S3'))) = 0, 'concurrent : chantiers privés EMC invisibles');
select pg_temp.ok((select count(*) from public.site_documents where id = pg_temp.id('doc1')) = 0, 'concurrent : plan EMC partagé invisible (collaboration contractuelle)');
select pg_temp.ok((select count(*) from storage.objects where bucket_id in ('site-docs', 'site-media')) = 0, 'concurrent : aucun fichier EMC');
select pg_temp.ok((select count(*) from public.messages where body like 'COMMUN%') = 1, 'concurrent : voit seulement le message « tout le chantier » (espace commun)');
select pg_temp.denied(format($q$select public.update_intervention(%L, '{"title":"pirate"}')$q$, pg_temp.id('int1')), 'API : modifier l''intervention EMC');
select pg_temp.denied(format($q$select public.set_intervention_status(%L, 'bloque')$q$, pg_temp.id('int1')), 'API : bloquer l''intervention EMC');
select pg_temp.denied(format($q$select public.decide_go(%L, false, 'x')$q$, pg_temp.id('int1')), 'API : refuser le GO d''EMC');
select pg_temp.denied(format($q$select public.request_go(%L)$q$, pg_temp.id('int1')), 'API : demander un GO pour EMC');
select pg_temp.denied(format($q$select public.assign_technician(%L, 'cc500000-0000-4000-8000-000000000002')$q$, pg_temp.id('int1')), 'API : s''affecter sur l''intervention EMC');
select pg_temp.denied(format($q$select public.get_site_secret(%L)$q$, pg_temp.id('S2')), 'API : codes d''accès du chantier privé EMC');
select pg_temp.denied(format($q$select public.post_message(%L, '0c500000-0000-4000-8000-00000000000c', 'shared', 'démarchage')$q$, pg_temp.id('S2')), 'API : écrire sur le chantier privé EMC');
select pg_temp.denied(format($q$select public.post_message(%L, '0a500000-0000-4000-8000-00000000000a', 'internal', 'usurpation')$q$, pg_temp.id('S1')), 'API : écrire au nom d''EMC (identifiant modifié)');
select pg_temp.denied(format($q$select public.create_report(%L, '0c500000-0000-4000-8000-00000000000c', 'autre', 'x')$q$, pg_temp.id('S2')), 'API : signaler sur le chantier privé EMC');
select pg_temp.denied(format($q$select public.update_site(%L, '{"name":"pirate"}')$q$, pg_temp.id('S2')), 'API : modifier le chantier EMC');
select pg_temp.denied(format($q$select public.create_site_invitation(%L, 'x')$q$, pg_temp.id('S2')), 'API : s''inviter sur le chantier EMC');
select pg_temp.denied(format($q$select public.decide_material_request(%L, true)$q$, pg_temp.id('mr1')), 'API : valider le matériel EMC');
select pg_temp.denied(format($q$select public.mark_document_bpe(%L)$q$, pg_temp.id('v1')), 'API : valider le plan EMC');
select pg_temp.denied(format($q$select public.broadcast_mark(%L, 'ack')$q$, pg_temp.id('bc1')), 'API : accuser réception d''une diffusion EMC');
select pg_temp.denied(format($q$select public.create_job('0a500000-0000-4000-8000-00000000000a', %L, 'X', 'X')$q$, pg_temp.id('S1')), 'API : créer une affaire au nom d''EMC');
select pg_temp.denied(format($q$select public.create_intervention('0a500000-0000-4000-8000-00000000000a', %L, 'X', 'pose')$q$, pg_temp.id('S1')), 'API : créer une intervention au nom d''EMC');
select pg_temp.denied($q$select public.invite_member('0a500000-0000-4000-8000-00000000000a', 'espion@concurrent.test', 'technician', null)$q$, 'API : s''inviter chez EMC');
select pg_temp.denied($q$insert into public.interventions (organization_id, site_id, title) values ('0a500000-0000-4000-8000-00000000000a', (select v::uuid from ids where k = 'S1'), 'x')$q$, 'API : écriture directe en table');
reset role;
select pg_temp.login('c5000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok(pg_temp.leaks('SECRET-EMC') = '', 'concurrent (technicien) : aucune donnée EMC ' || pg_temp.leaks('SECRET-EMC'));
reset role;

-- ===== 2. Le FOURNISSEUR d'EMC ne remonte pas vers les affaires d'EMC ====
select pg_temp.login('e5000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(pg_temp.leaks('SECRET-EMC') = '', 'fournisseur : ni affaires, ni interventions, ni autres chantiers, ni codes ' || pg_temp.leaks('SECRET-EMC'));
select pg_temp.ok((select count(*) from public.sites) = 1, 'fournisseur : ne voit que le chantier où il livre');
select pg_temp.ok((select count(*) from public.organizations where id = '0b500000-0000-4000-8000-00000000000b') = 0, 'fournisseur : ne découvre pas les autres donneurs d''ordre d''EMC');
reset role;

-- ===== 3. Le CLIENT commun et le DONNEUR D'ORDRE ========================
select pg_temp.login('d5000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(pg_temp.leaks('INTERNE-EMC') = '', 'client : aucune donnée interne d''EMC (prix, marges, matériel, messages internes) ' || pg_temp.leaks('INTERNE-EMC'));
select pg_temp.ok((select count(*) from public.sites where id = pg_temp.id('S3')) = 0, 'client : ne voit pas les autres chantiers d''EMC');
select pg_temp.ok((select count(*) from public.interventions where organization_id = '0c500000-0000-4000-8000-00000000000c') = 1, 'client : voit l''avancement des deux entreprises sur son chantier');
reset role;
select pg_temp.login('b5000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok(pg_temp.leaks('INTERNE-EMC') = '', 'donneur d''ordre : aucune donnée interne d''EMC ' || pg_temp.leaks('INTERNE-EMC'));
select pg_temp.ok((select count(*) from public.interventions where id = pg_temp.id('int1')) = 1, 'donneur d''ordre : voit l''intervention partagée d''EMC (collaboration contractuelle)');
select pg_temp.ok((select count(*) from public.site_documents where id = pg_temp.id('doc1')) = 1, 'donneur d''ordre : voit le plan partagé d''EMC');
select pg_temp.ok((select count(*) from public.sites where id in (pg_temp.id('S2'), pg_temp.id('S3'))) = 0, 'donneur d''ordre : ne voit pas les autres chantiers d''EMC');
reset role;

select pg_temp.login('a5000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.intervention_events where intervention_id = pg_temp.id('int1') and kind = 'material') = 1,
  'EMC garde son journal complet (demande de matériel visible en interne)');
reset role;

-- ===== 4. Notifications : rien d'EMC n'arrive chez le concurrent ========
select pg_temp.ok((select count(*) from public.notifications n join public.memberships m on m.user_id = n.user_id
                   where m.organization_id = '0c500000-0000-4000-8000-00000000000c'
                     and (n.title || coalesce(n.body, '')) ilike '%SECRET-EMC%') = 0,
  'notifications : aucune alerte sur une affaire EMC envoyée au concurrent');

-- ===== 5. Révocation : un technicien qui quitte EMC perd tout ===========
select pg_temp.login('a5000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.ok((select count(*) from public.interventions where id = pg_temp.id('int2')) = 1, 'avant révocation : le technicien voit son intervention');
reset role;
select pg_temp.login('a5000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.revoke_membership('aa500000-0000-4000-8000-000000000003');
reset role;
select pg_temp.login('a5000000-0000-4000-8000-000000000003');
set local role authenticated;
select pg_temp.ok(pg_temp.leaks('SECRET-EMC') = '', 'après révocation : l''ancien technicien ne voit plus rien d''EMC ' || pg_temp.leaks('SECRET-EMC'));
select pg_temp.denied(format($q$select public.set_intervention_status(%L, 'en_cours')$q$, pg_temp.id('int2')), 'après révocation : plus aucune action possible');
reset role;
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a5000000-0000-4000-8000-000000000003' and hidden_at is not null) >= 1,
  'après révocation : ses notifications sont masquées mais conservées en base (traçabilité)');

rollback;
\echo '>>> TOUS LES TESTS BUSINESS PROTECT SONT PASSÉS'
