-- =============================================================================
-- migracion-v36 — Restaurar los permisos de funciones tras la migracion
--
-- El dump se tomo con --no-privileges, asi que no viajo el
--   revoke execute on all functions in schema public ...
-- del schema.sql original (linea 393). Sin ese revoke, PostgreSQL deja
-- EXECUTE a PUBLIC por defecto, y en el proyecto destino quedaron 29
-- funciones internas (_ctx, _slack, _status_broadcast, _person, _pub_label...)
-- invocables con la clave publicable desde cualquier navegador.
--
-- Riesgo concreto: _slack() permite emitir mensajes al canal de la agencia.
--
-- Esto restaura el modelo original: solo la fachada api_* queda expuesta.
-- Aplicado y verificado en asxxonwmtwdyutfwnzjd el 17/11/2026.
-- =============================================================================

revoke execute on all functions in schema public from public, anon, authenticated;

do $$
declare r record; n int := 0;
begin
  for r in
    select p.oid::regprocedure as f
      from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public' and p.proname like 'api\_%' and p.prokind = 'f'
  loop
    execute format('grant execute on function %s to anon, authenticated', r.f);
    n := n + 1;
  end loop;
  raise notice 'Funciones api_* habilitadas: %', n;
end $$;

-- Verificacion: la primera tiene que dar ~43, la segunda 0.
select (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
         where n.nspname='public' and p.proname like 'api\_%'
           and has_function_privilege('anon', p.oid,'EXECUTE'))            as api_expuestas,
       (select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
         where n.nspname='public' and p.proname like '\_%'
           and p.proname not like 'api\_%'
           and has_function_privilege('anon', p.oid,'EXECUTE'))            as internas_expuestas;
