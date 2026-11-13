-- ============================================================
-- MIGRACION V30 - (28 oct 2026)  RENDIMIENTO
-- Indices en claves foraneas que recorren api_get_plan / api_bootstrap.
-- 100% seguro: solo agrega indices, no toca ni borra datos.
-- (shares.token, plans y pieces ya estan indexados; estos faltaban.)
-- ============================================================
create index if not exists idx_comments_publication on comments(publication_id);
create index if not exists idx_publications_plan on publications(plan_id);
create index if not exists idx_status_history_publication on status_history(publication_id);

select 'MIGRACION V30 OK' as resultado;
