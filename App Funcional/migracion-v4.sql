-- ============================================================
-- MIGRACIÓN V4 · Nuevo tipo de contenido: Posteo/Flyer (16 jul 2026)
-- ============================================================

alter table publications drop constraint publications_type_check;
alter table publications add constraint publications_type_check
  check (type in ('reel','carrusel','flyer','stories','otro'));

select 'MIGRACION V4 OK' as resultado;
