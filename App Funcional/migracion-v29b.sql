-- ============================================================
-- MIGRACION V29b - (21 oct 2026)
-- Complemento de v29. Los helpers internos (_*) seguian apareciendo en
-- los advisors porque Postgres otorga EXECUTE al rol generico PUBLIC por
-- defecto; v29 solo revoco anon/authenticated. Aca revocamos tambien de
-- PUBLIC para que esos warnings desaparezcan.
-- SEGURO: el frontend solo llama funciones api_* (verificado). Las api_*
-- son SECURITY DEFINER y ejecutan los helpers como owner, asi que siguen
-- funcionando. Ningun rol externo necesita ejecutar los _* directamente.
-- NO se tocan las api_*: esas DEBEN ser ejecutables por anon/authenticated
-- (es el modelo de acceso), y por eso sus warnings son esperados.
-- ============================================================

do $$
declare r record;
begin
  for r in
    select 'public.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')' as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like '\_%'
  loop
    execute 'revoke execute on function '||r.sig||' from public, anon, authenticated';
  end loop;
end $$;

select 'MIGRACION V29b OK' as resultado;
