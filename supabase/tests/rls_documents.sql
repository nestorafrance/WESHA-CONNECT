-- =====================================================================
-- WESHA CONNECT — Tests des documents et plans versionnés (migration 7)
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
create function pg_temp.upload(p_path text) returns void language sql as $$
  insert into storage.objects (bucket_id, name, owner_id) values ('site-docs', p_path, auth.uid()::text);
$$;
grant execute on all functions in schema pg_temp to public;

insert into auth.users (id, email) values
  ('a4000000-0000-4000-8000-000000000001', 'chef.a@d.wesha'),
  ('a4000000-0000-4000-8000-000000000002', 'tech.a@d.wesha'),
  ('a4000000-0000-4000-8000-000000000003', 'tech2.a@d.wesha'),
  ('b4000000-0000-4000-8000-000000000001', 'chef.b@d.wesha'),
  ('b4000000-0000-4000-8000-000000000002', 'tech.b@d.wesha'),
  ('c4000000-0000-4000-8000-000000000001', 'chef.c@d.wesha'),
  ('d4000000-0000-4000-8000-000000000001', 'client.k@d.wesha'),
  ('e4000000-0000-4000-8000-000000000001', 'fourn.f@d.wesha');
insert into public.organizations (id, siren, legal_name, verification, created_by) values
  ('0a400000-0000-4000-8000-00000000000a', '611111111', 'Métallerie A', 'verified', 'a4000000-0000-4000-8000-000000000001'),
  ('0b400000-0000-4000-8000-00000000000b', '622222222', 'Ascenseurs B', 'verified', 'b4000000-0000-4000-8000-000000000001'),
  ('0c400000-0000-4000-8000-00000000000c', '633333333', 'Hors chantier C', 'verified', 'c4000000-0000-4000-8000-000000000001'),
  ('0d400000-0000-4000-8000-00000000000d', '644444444', 'Bailleur K', 'verified', 'd4000000-0000-4000-8000-000000000001'),
  ('0e400000-0000-4000-8000-00000000000e', '655555555', 'Négoce F', 'verified', 'e4000000-0000-4000-8000-000000000001');
insert into public.memberships (id, organization_id, user_id, role) values
  ('aa400000-0000-4000-8000-000000000001', '0a400000-0000-4000-8000-00000000000a', 'a4000000-0000-4000-8000-000000000001', 'owner'),
  ('aa400000-0000-4000-8000-000000000002', '0a400000-0000-4000-8000-00000000000a', 'a4000000-0000-4000-8000-000000000002', 'technician'),
  ('aa400000-0000-4000-8000-000000000003', '0a400000-0000-4000-8000-00000000000a', 'a4000000-0000-4000-8000-000000000003', 'technician'),
  ('bb400000-0000-4000-8000-000000000001', '0b400000-0000-4000-8000-00000000000b', 'b4000000-0000-4000-8000-000000000001', 'owner'),
  ('bb400000-0000-4000-8000-000000000002', '0b400000-0000-4000-8000-00000000000b', 'b4000000-0000-4000-8000-000000000002', 'technician'),
  ('cc400000-0000-4000-8000-000000000001', '0c400000-0000-4000-8000-00000000000c', 'c4000000-0000-4000-8000-000000000001', 'owner'),
  ('dd400000-0000-4000-8000-000000000001', '0d400000-0000-4000-8000-00000000000d', 'd4000000-0000-4000-8000-000000000001', 'owner'),
  ('ee400000-0000-4000-8000-000000000001', '0e400000-0000-4000-8000-00000000000e', 'e4000000-0000-4000-8000-000000000001', 'owner');

-- B crée le chantier et invite A (entreprise), K (client), F (fournisseur)
select pg_temp.login('b4000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'site', public.create_site('0b400000-0000-4000-8000-00000000000b', 'Résidence D', 'Ascensoriste')::text;
insert into ids select 'tokA', public.create_site_invitation(pg_temp.id('site'), 'Métallier');
insert into ids select 'tokK', public.create_site_invitation(pg_temp.id('site'), null, 'client');
insert into ids select 'tokF', public.create_site_invitation(pg_temp.id('site'), null, 'fournisseur');
insert into ids select 'intB', public.create_intervention('0b400000-0000-4000-8000-00000000000b', pg_temp.id('site'),
  'Montage', 'essais', current_date, p_go_required => false)::text;
select public.assign_technician(pg_temp.id('intB'), 'bb400000-0000-4000-8000-000000000002');
reset role;
select pg_temp.login('a4000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'tokA'), '0a400000-0000-4000-8000-00000000000a');
insert into ids select 'intA', public.create_intervention('0a400000-0000-4000-8000-00000000000a', pg_temp.id('site'),
  'Pose portes palières', 'pose', current_date, p_go_required => false)::text;
select public.assign_technician(pg_temp.id('intA'), 'aa400000-0000-4000-8000-000000000002');
reset role;
select pg_temp.login('d4000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'tokK'), '0d400000-0000-4000-8000-00000000000d');
reset role;
select pg_temp.login('e4000000-0000-4000-8000-000000000001');
set local role authenticated;
select public.accept_site_invitation((select v from ids where k = 'tokF'), '0e400000-0000-4000-8000-00000000000e');
reset role;

-- ===== A dépose un plan partagé et un document interne ==================
select pg_temp.login('a4000000-0000-4000-8000-000000000001');
set local role authenticated;
insert into ids select 'plan', public.create_site_document(pg_temp.id('site'), '0a400000-0000-4000-8000-00000000000a',
  'Habillage porte palière niveau 3', 'plan', 'Niveau 3', 'Ascenseur A')::text;
insert into ids select 'interne', public.create_site_document(pg_temp.id('site'), '0a400000-0000-4000-8000-00000000000a',
  'Note de calcul interne', 'note_calcul', p_shared => false)::text;
insert into ids values ('p1', pg_temp.id('site') || '/' || pg_temp.id('plan') || '/v1.pdf'),
                      ('p2', pg_temp.id('site') || '/' || pg_temp.id('plan') || '/v2.pdf'),
                      ('pi', pg_temp.id('site') || '/' || pg_temp.id('interne') || '/n1.pdf');
select pg_temp.upload((select v from ids where k = 'p1'));
select pg_temp.upload((select v from ids where k = 'pi'));
select pg_temp.fails(format($q$select public.add_document_version(%L, %L, 'x.pdf')$q$, pg_temp.id('plan'),
  pg_temp.id('site') || '/' || pg_temp.id('plan') || '/absent.pdf'), 'FILE_NOT_FOUND',
  'une version sans fichier réellement déposé est refusée');
select pg_temp.fails(format($q$select public.add_document_version(%L, %L, 'x.pdf')$q$, pg_temp.id('plan'),
  (select v from ids where k = 'pi')), 'FORBIDDEN', 'un fichier rangé dans le dossier d''un autre document est refusé');
insert into ids select 'v1', public.add_document_version(pg_temp.id('plan'), (select v from ids where k = 'p1'),
  'PP-N3.pdf', 'A', 'Première diffusion', 'application/pdf', 120000)::text;
select public.add_document_version(pg_temp.id('interne'), (select v from ids where k = 'pi'), 'calcul.pdf');
select pg_temp.ok((select status = 'publiee' and version_no = 1 from public.document_versions where id = pg_temp.id('v1')),
  'la version 1 est « publiée », pas encore bon pour exécution');
select public.mark_document_bpe(pg_temp.id('v1'));
select pg_temp.ok((select status = 'bon_pour_execution' and bpe_by is not null from public.document_versions where id = pg_temp.id('v1')),
  'le chef d''entreprise marque la version 1 bon pour exécution (trace de qui et quand)');
reset role;
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a4000000-0000-4000-8000-000000000002'
                   and title = 'Plan bon pour exécution') = 1,
  'le technicien affecté de A est prévenu du bon pour exécution');
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a4000000-0000-4000-8000-000000000003'
                   and title = 'Plan bon pour exécution') = 0,
  'un technicien de A non affecté sur ce chantier n''est pas dérangé');
select pg_temp.ok((select count(*) from public.notifications where user_id = 'b4000000-0000-4000-8000-000000000001'
                   and title = 'Plan bon pour exécution') = 1,
  'le chef de l''entreprise B du chantier est prévenu (document partagé)');

-- ===== Nouvelle version : l'ancienne est archivée, le BPE retombe =======
select pg_temp.login('a4000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.upload((select v from ids where k = 'p2'));
insert into ids select 'v2', public.add_document_version(pg_temp.id('plan'), (select v from ids where k = 'p2'),
  'PP-N3.pdf', 'B', 'Retour 30 → 25 mm')::text;
select pg_temp.ok((select status from public.document_versions where id = pg_temp.id('v1')) = 'remplacee',
  'la version 1 devient « remplacée » mais reste consultable');
select pg_temp.ok((select status from public.document_versions where id = pg_temp.id('v2')) = 'publiee',
  'la version 2 est publiée, PAS bon pour exécution automatiquement');
select pg_temp.fails(format('select public.mark_document_bpe(%L)', pg_temp.id('v1')), 'INVALID_STATUS',
  'on ne peut pas remettre bon pour exécution une ancienne version');
reset role;
select pg_temp.ok((select count(*) from public.notifications where user_id = 'a4000000-0000-4000-8000-000000000002'
                   and title = 'Plan modifié : attendre le bon pour exécution') = 1,
  'le technicien est prévenu que le plan qu''il utilisait a changé');

-- ===== Technicien affecté de A ==========================================
select pg_temp.login('a4000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.site_documents) = 2, 'le technicien affecté voit les 2 documents de son entreprise');
select pg_temp.ok((select count(*) from public.document_versions where document_id = pg_temp.id('plan')) = 2,
  'il voit l''historique des versions');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'site-docs') = 3, 'il peut ouvrir les fichiers');
select pg_temp.fails(format('select public.mark_document_bpe(%L)', pg_temp.id('v2')), 'FORBIDDEN',
  'le technicien ne peut pas déclarer un plan bon pour exécution');
select pg_temp.fails(format($q$select public.create_site_document(%L, '0a400000-0000-4000-8000-00000000000a', 'X')$q$, pg_temp.id('site')),
  'FORBIDDEN', 'le technicien ne peut pas créer de document');
select pg_temp.fails($q$insert into storage.objects (bucket_id, name, owner_id) values ('site-docs', (select v from ids where k = 'p1') || 'x', auth.uid()::text)$q$,
  'policy', 'le technicien ne peut pas déposer de fichier de plan');
reset role;

-- ===== Autres entreprises, client, fournisseur ==========================
select pg_temp.login('b4000000-0000-4000-8000-000000000002');
set local role authenticated;
select pg_temp.ok((select count(*) from public.site_documents) = 1, 'le technicien de B affecté sur le chantier voit le plan partagé, pas la note interne de A');
reset role;
select pg_temp.login('b4000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.site_documents where shared = false) = 0, 'l''entreprise B ne voit PAS le document interne de A');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'site-docs' and name = (select v from ids where k = 'pi')) = 0,
  'l''entreprise B ne peut pas ouvrir le fichier interne de A');
select pg_temp.fails(format('select public.mark_document_bpe(%L)', pg_temp.id('v2')), 'FORBIDDEN',
  'l''entreprise B ne peut pas valider le plan de A');
select pg_temp.fails(format($q$select public.add_document_version(%L, %L, 'x.pdf')$q$, pg_temp.id('plan'), (select v from ids where k = 'p2')),
  'FORBIDDEN', 'l''entreprise B ne peut pas ajouter de version au plan de A');
reset role;
select pg_temp.login('c4000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.site_documents) = 0, 'une entreprise hors chantier ne voit rien');
select pg_temp.ok((select count(*) from storage.objects where bucket_id = 'site-docs') = 0, 'ni aucun fichier');
reset role;
select pg_temp.login('d4000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.site_documents) = 1, 'le client voit le plan partagé, pas la note interne');
reset role;
select pg_temp.login('e4000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.ok((select count(*) from public.site_documents) = 0, 'le fournisseur ne voit pas les plans');
reset role;

-- ===== Aucune modification silencieuse ==================================
select pg_temp.login('a4000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.fails(format($q$update public.document_versions set file_name = 'pirate.pdf' where id = %L$q$, pg_temp.id('v2')),
  'permission denied', 'même le chef d''entreprise ne peut pas modifier une version directement');
select pg_temp.fails(format($q$delete from public.document_versions where id = %L$q$, pg_temp.id('v1')),
  'permission denied', 'ni supprimer une version');
reset role;
select pg_temp.ok((select count(*) from public.audit_log where action like 'document.%') = 6,
  'chaque création, version et validation est tracée dans le journal');

rollback;
\echo '>>> TOUS LES TESTS DOCUMENTS SONT PASSÉS'
