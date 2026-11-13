-- ============================================================
-- MIGRACION V29 - (21 oct 2026)
-- Limpieza de advisors de Supabase (seguridad) + hardening:
--  1) Fija search_path = public en TODA funcion de public que no lo tenga
--     (quita el warning "Function Search Path Mutable"). Solo setea config,
--     no cambia la logica de la funcion.
--  2) Revoca EXECUTE a anon/authenticated de las funciones HELPER internas
--     (las que empiezan con "_": _ctx, _person, _slack, _pub_scope, etc.).
--     Son internas: las api_* (SECURITY DEFINER) las llaman como owner, asi
--     que el front sigue funcionando y el cliente ya no puede invocarlas
--     directo. Reduce warnings y endurece la seguridad.
-- NOTA: las ~40 funciones api_* siguen siendo SECURITY DEFINER ejecutables por
--   anon/authenticated A PROPOSITO: es el modelo de acceso (RLS cerrada + RPCs
--   que validan el token). Esos warnings son esperados y NO se tocan.
-- ============================================================

-- 1) search_path = public en funciones que no lo tienen
do $$
declare r record;
begin
  for r in
    select 'public.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'
      and (p.proconfig is null or not exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%'))
  loop
    execute 'alter function '||r.sig||' set search_path = public';
  end loop;
end $$;

-- 2) revocar EXECUTE a anon/authenticated en los helpers internos (_*)
do $$
declare r record;
begin
  for r in
    select 'public.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like '\_%'
  loop
    execute 'revoke execute on function '||r.sig||' from anon, authenticated';
  end loop;
end $$;

select 'MIGRACION V29 OK' as resultado;
