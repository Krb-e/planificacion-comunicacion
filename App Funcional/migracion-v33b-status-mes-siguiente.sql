-- ============================================================
-- MIGRACION V33b - (10 nov 2026)
-- El status semanal ahora cubre el MES EN CURSO + el MES SIGUIENTE
-- (el que se está armando por adelantado). Cada mes que ya tenga plan
-- cargado genera su mensaje; el que todavía no existe, no manda nada.
-- No requiere cambiar el cron (sigue llamando a _status_semanal()).
-- ============================================================
create or replace function _status_semanal()
returns int language plpgsql security definer set search_path = public as $$
declare hoy date; prox date; n int := 0;
begin
  hoy  := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
  prox := (date_trunc('month', hoy) + interval '1 month')::date;  -- primer día del mes siguiente
  -- mes en curso (la plani que se está ejecutando)
  n := n + _status_broadcast(extract(year from hoy)::int,  extract(month from hoy)::int);
  -- mes siguiente (la plani que se está armando por adelantado)
  n := n + _status_broadcast(extract(year from prox)::int, extract(month from prox)::int);
  return n;
end $$;

select 'MIGRACION V33b OK' as resultado;
