-- ============================================================
-- MIGRACION V34 - (10 nov 2026)
-- 1) El status semanal pasa a las 12:00 (mediodia) hora Argentina.
-- 2) No se envia si ese lunes es feriado (tabla feriados, mantenible).
-- El job sigue siendo semanal (lunes); cambia la hora y agrega el chequeo.
-- ============================================================

-- Tabla de feriados (fecha exacta). El reporte NO se manda si hoy esta aca.
create table if not exists feriados (
  fecha date primary key,
  nombre text
);
alter table feriados enable row level security; -- solo via funciones/servicio

-- Semilla 2026/2027 (nacionales). Revisar/ajustar trasladables si hace falta.
insert into feriados (fecha, nombre) values
 ('2026-01-01','Ano Nuevo'),
 ('2026-02-16','Carnaval'),
 ('2026-02-17','Carnaval'),
 ('2026-03-24','Dia de la Memoria'),
 ('2026-04-02','Malvinas'),
 ('2026-04-03','Viernes Santo'),
 ('2026-05-01','Dia del Trabajador'),
 ('2026-05-25','Revolucion de Mayo'),
 ('2026-06-15','Guemes (trasladado)'),
 ('2026-06-20','Belgrano'),
 ('2026-07-09','Independencia'),
 ('2026-08-17','San Martin (trasladado)'),
 ('2026-10-12','Diversidad Cultural'),
 ('2026-11-23','Soberania Nacional (trasladado)'),
 ('2026-12-08','Inmaculada Concepcion'),
 ('2026-12-25','Navidad'),
 ('2027-01-01','Ano Nuevo'),
 ('2027-02-08','Carnaval'),
 ('2027-02-09','Carnaval'),
 ('2027-03-24','Dia de la Memoria'),
 ('2027-03-26','Viernes Santo'),
 ('2027-04-02','Malvinas'),
 ('2027-05-01','Dia del Trabajador'),
 ('2027-05-25','Revolucion de Mayo'),
 ('2027-06-20','Belgrano'),
 ('2027-07-09','Independencia'),
 ('2027-12-08','Inmaculada Concepcion'),
 ('2027-12-25','Navidad')
on conflict (fecha) do nothing;

-- Wrapper semanal: salta feriados; cubre mes en curso + mes siguiente.
create or replace function _status_semanal()
returns int language plpgsql security definer set search_path = public as $$
declare hoy date; prox date; n int := 0;
begin
  hoy := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
  -- si hoy es feriado, no se envia nada
  if exists (select 1 from feriados where fecha = hoy) then
    return 0;
  end if;
  prox := (date_trunc('month', hoy) + interval '1 month')::date;
  n := n + _status_broadcast(extract(year from hoy)::int,  extract(month from hoy)::int);
  n := n + _status_broadcast(extract(year from prox)::int, extract(month from prox)::int);
  return n;
end $$;

-- Reprogramar: lunes 15:00 UTC = 12:00 (mediodia) Argentina (UTC-3)
do $$ begin
  perform cron.unschedule('status-semanal-lunes');
exception when others then null; end $$;
select cron.schedule('status-semanal-lunes', '0 15 * * 1', $job$ select _status_semanal(); $job$);

select 'MIGRACION V34 OK' as resultado;
