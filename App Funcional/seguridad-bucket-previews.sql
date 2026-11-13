-- ============================================================
-- SEGURIDAD - Bucket 'previews' (28 oct 2026)
-- Cierra la ENUMERACION/listado del bucket para usuarios anonimos.
-- La lectura de cada archivo por su URL publica NO se ve afectada
-- (el bucket es public=true, las descargas por URL no pasan por RLS),
-- asi que la vista del cliente sigue viendo las previews normalmente.
-- Antes: cualquiera (anon) podia listar TODOS los archivos del bucket.
-- Ahora: solo miembros autenticados (equipo con Google) pueden listar.
-- ============================================================
drop policy if exists "previews_public_read" on storage.objects;

create policy "previews_team_list" on storage.objects
  for select to authenticated using (bucket_id = 'previews');

select 'BUCKET PREVIEWS OK' as resultado;

-- NOTA: si alguna vez se pasa el bucket a privado (public=false), la vista
-- del cliente dejaria de cargar imagenes. Mantener el bucket como publico.
