-- ============================================================
-- EJECUTAR TODO JUNTO EN EL SQL EDITOR DE SUPABASE (28 oct 2026)
-- Son dos mejoras de la auditoría, juntas en un solo paso.
-- Seguro: los índices no tocan datos; la política de storage solo
-- cierra el listado del bucket (la lectura por URL sigue funcionando).
-- Al terminar, abajo tiene que decir: TODO OK
-- ============================================================

-- 1) RENDIMIENTO: índices en claves foráneas
create index if not exists idx_comments_publication      on comments(publication_id);
create index if not exists idx_publications_plan          on publications(plan_id);
create index if not exists idx_status_history_publication on status_history(publication_id);

-- 2) SEGURIDAD: cerrar el listado/enumeración del bucket "previews"
drop policy if exists "previews_public_read" on storage.objects;
create policy "previews_team_list" on storage.objects
  for select to authenticated using (bucket_id = 'previews');

select 'TODO OK' as resultado;
