-- ============================================================
-- CAMBIO DE EQUIPO (28 sep 2026)
-- Baja: Gabriel Jampi  ·  Alta: Victoria Nordenstahl (CM Senior)
-- ============================================================

-- YA APLICADO Y VERIFICADO EN LA BASE (se deja como referencia; re-correrlo es inofensivo):
--   * Victoria (victoria.n@krab-e.com) activa en team_members
--   * Gabriel Jampi desactivado
--   * CM = Victoria en: Aditi Consulting, Garcon Garcia, Goalty, Los Prados
-- (Comunidad Cool y McRun NO usan el sistema → se ignoran)

insert into team_members (email, name, active)
values ('victoria.n@krab-e.com', 'Victoria Nordenstahl', true)
on conflict (email) do update set name = excluded.name, active = true;

update team_members set active = false
where name ilike '%jampi%' or name ilike '%gabriel%' or email ilike '%gabriel%';

update clients set cm = 'Victoria Nordenstahl'
where name ilike '%aditi%' or name ilike '%goalty%'
   or name ilike '%garcon%garcia%' or name ilike '%los prados%';

-- ---- PASO FINAL PENDIENTE: KrabStudio pasa a Yaeli ----
update clients set cm = 'Yaeli Garcia'
where name ilike '%krabstudio%' or name ilike '%krab studio%';

-- Verificacion: no debe quedar ningun cliente con Gabriel; KrabStudio con Yaeli
select name as cliente, cm, dg from clients
where cm ilike '%jampi%' or cm ilike '%gabriel%' or dg ilike '%jampi%' or dg ilike '%gabriel%';
select name as cliente, cm from clients where name ilike '%krabstudio%';
