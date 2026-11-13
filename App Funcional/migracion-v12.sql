-- ============================================================
-- MIGRACIÓN V12 · (24 ago 2026)
-- Fix: el CHECK constraint de publications.status no incluía 'qa_interno'
-- (agregado en v11). Se recrea el constraint con el estado nuevo.
-- ============================================================
alter table publications drop constraint if exists publications_status_check;
alter table publications add constraint publications_status_check
  check (status in ('listo_disenar','en_diseno','qa_interno','esperando','modificando','modificado','aprobado','programado','publicado','descartado'));

select 'MIGRACION V12 OK' as resultado;
