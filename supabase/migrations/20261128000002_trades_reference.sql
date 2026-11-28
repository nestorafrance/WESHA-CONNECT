-- =====================================================================
-- WESHA CONNECT — Migration 2 : référentiel des métiers
-- Liste extensible : ajouter une ligne suffit, sans refonte.
-- La correspondance APE -> métiers n'est qu'une SUGGESTION ;
-- l'utilisateur confirme ou corrige toujours.
-- À revérifier contre la nomenclature NAF en vigueur (NAF rév. 2 / NAF 2025).
-- =====================================================================

insert into public.trades (code, label_fr, category) values
  -- Bâtiment
  ('serrurier','Serrurier','batiment'),
  ('metallier','Métallier','batiment'),
  ('ascensoriste','Ascensoriste','batiment'),
  ('plombier','Plombier','batiment'),
  ('electricien','Électricien','batiment'),
  ('macon','Maçon','batiment'),
  ('coffreur','Coffreur','batiment'),
  ('ferrailleur','Ferrailleur','batiment'),
  ('terrassier','Terrassier','batiment'),
  ('peintre','Peintre','batiment'),
  ('menuisier','Menuisier','batiment'),
  ('carreleur','Carreleur','batiment'),
  ('plaquiste','Plaquiste','batiment'),
  ('couvreur','Couvreur','batiment'),
  ('etancheur','Étancheur','batiment'),
  ('chauffagiste','Chauffagiste','batiment'),
  ('climaticien','Climaticien','batiment'),
  ('facadier','Façadier','batiment'),
  ('vitrier','Vitrier','batiment'),
  ('soudeur','Soudeur','batiment'),
  ('technicien_maintenance','Technicien de maintenance','batiment'),
  -- Conception et coordination
  ('architecte','Architecte','conception'),
  ('maitre_oeuvre','Maître d''œuvre','conception'),
  ('maitre_ouvrage','Maître d''ouvrage','conception'),
  ('bureau_etudes','Bureau d''études','conception'),
  ('opc','OPC','conception'),
  ('conducteur_travaux','Conducteur de travaux','conception'),
  ('chef_chantier','Chef de chantier','conception'),
  ('charge_affaires','Chargé d''affaires','conception'),
  ('chef_projet','Chef de projet','conception'),
  ('economiste','Économiste de la construction','conception'),
  -- Sécurité et prévention
  ('coordinateur_sps','Coordinateur SPS','securite'),
  ('ssiap','Agent SSIAP','securite'),
  ('agent_securite','Agent de sécurité','securite'),
  ('bureau_controle','Bureau de contrôle','securite'),
  ('qhse','Responsable QHSE','securite'),
  ('preventeur','Préventeur','securite'),
  -- Commerce et fabrication
  ('fournisseur','Fournisseur','commerce'),
  ('grossiste','Grossiste','commerce'),
  ('distributeur','Distributeur','commerce'),
  ('fabricant','Fabricant','commerce'),
  ('usineur','Usineur','commerce'),
  -- Transport
  ('livreur','Livreur','transport'),
  ('transporteur','Transporteur','transport'),
  ('grutier','Grutier','transport'),
  ('logisticien','Logisticien','transport'),
  -- Immobilier
  ('promoteur','Promoteur','immobilier'),
  ('bailleur','Bailleur','immobilier'),
  ('syndic','Syndic','immobilier'),
  ('gestionnaire_immobilier','Gestionnaire immobilier','immobilier'),
  ('collectivite','Collectivité','immobilier');

insert into public.specialties (code, trade_code, label_fr) values
  ('asc_installation','ascensoriste','Installation neuve'),
  ('asc_modernisation','ascensoriste','Modernisation'),
  ('asc_maintenance','ascensoriste','Maintenance'),
  ('asc_depannage','ascensoriste','Dépannage'),
  ('asc_reparation','ascensoriste','Réparation'),
  ('asc_sous_traitance','ascensoriste','Sous-traitance'),
  ('met_ascenseur','metallier','Serrurerie-métallerie pour ascenseurs'),
  ('met_portes','metallier','Portes et fermetures métalliques'),
  ('met_garde_corps','metallier','Garde-corps et escaliers'),
  ('ser_depannage','serrurier','Dépannage serrurerie'),
  ('ser_controle_acces','serrurier','Contrôle d''accès'),
  ('ssiap_1','ssiap','SSIAP 1'),
  ('ssiap_2','ssiap','SSIAP 2'),
  ('ssiap_3','ssiap','SSIAP 3');

-- Exemples fournis dans le cahier des charges (indicatifs)
insert into public.naf_trade_map (naf_code, trade_code) values
  ('43.32B','serrurier'), ('43.32B','metallier'),
  ('43.29B','ascensoriste'),
  ('43.22A','plombier'),
  ('43.21A','electricien'),
  ('43.99C','macon'),
  ('43.34Z','peintre'), ('43.34Z','vitrier'),
  ('71.11Z','architecte'),
  ('71.12B','bureau_etudes'),
  ('80.10Z','agent_securite'), ('80.10Z','ssiap'),
  ('46.74A','grossiste'), ('46.74A','fournisseur');

-- Suggestion de métiers pour un code APE (lecture seule)
create or replace function public.suggest_trades(p_naf_code text)
returns table (trade_code text, label_fr text)
language sql stable security definer set search_path = '' as $$
  select t.code, t.label_fr from public.naf_trade_map m
  join public.trades t on t.code = m.trade_code
  where m.naf_code = p_naf_code order by t.label_fr;
$$;
revoke execute on function public.suggest_trades(text) from public, anon;
grant execute on function public.suggest_trades(text) to authenticated;
