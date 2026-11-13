-- ============================================================
-- MIGRACION V33 - (10 nov 2026)
-- Status automático a Slack todos los lunes 09:00 (hora Argentina).
--  - _status_broadcast(year, month): manda a cada canal el estado del mes.
--  - _status_semanal(): llama al broadcast con el mes EN CURSO (TZ Argentina).
--  - pg_cron agenda _status_semanal() cada lunes 12:00 UTC = 09:00 ART.
-- Mismo criterio que el envío manual: gap de +4 (en presupuesto / margen / excedido).
-- Solo cuentas con webhook cargado y con plan de ese mes. Krab-e/KrabStudio no tienen webhook.
-- ============================================================

-- 1) Broadcast reutilizable para un mes puntual. Devuelve cuántos canales recibieron.
create or replace function _status_broadcast(p_year int, p_month int)
returns int language plpgsql security definer set search_path = public as $$
declare
  c record; feedp int; stp int; feedb int; stb int; okc int; totc int;
  gap int := 4; msg text; st_feed text; st_st text; n int := 0;
  meses text[] := array['Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio','Agosto',
                        'Septiembre','Octubre','Noviembre','Diciembre'];
  mname text;
begin
  mname := meses[p_month];
  for c in
    select cl.name, cl.slack_webhook, cl.monthly_posts, cl.monthly_stories, p.id as plan_id
    from clients cl
    join plans p on p.client_id = cl.id and p.year = p_year and p.month = p_month
    where coalesce(cl.slack_webhook,'') <> ''
  loop
    select count(*) into feedp from publications pb
      where pb.plan_id = c.plan_id and pb.status <> 'descartado'
        and (coalesce(pb.collab,false) = true or pb.type in ('flyer','carrusel','reel'));
    select coalesce(sum(greatest(1,(select count(*) from pieces pc where pc.publication_id = pb.id))),0) into stp
      from publications pb
      where pb.plan_id = c.plan_id and pb.status <> 'descartado'
        and pb.type = 'stories' and coalesce(pb.collab,false) = false;
    feedb := nullif(regexp_replace(coalesce(c.monthly_posts,''),   '\D','','g'),'')::int;
    stb   := nullif(regexp_replace(coalesce(c.monthly_stories,''), '\D','','g'),'')::int;
    select count(*) into totc from publications pb where pb.plan_id = c.plan_id and pb.status <> 'descartado';
    select count(*) into okc  from publications pb where pb.plan_id = c.plan_id and pb.status in ('aprobado','programado','publicado');

    st_feed := case when feedb is null or feedb = 0 then ''
      when feedp <= feedb        then ' · :white_check_mark: en presupuesto'
      when feedp <= feedb + gap  then ' · :large_yellow_circle: en el margen (+' || (feedp - feedb) || ')'
      else ' · :rotating_light: excedido (+' || (feedp - feedb) || ')' end;
    st_st := case when stb is null or stb = 0 then ''
      when stp <= stb         then ' · :white_check_mark: en presupuesto'
      when stp <= stb + gap   then ' · :large_yellow_circle: en el margen (+' || (stp - stb) || ')'
      else ' · :rotating_light: excedido (+' || (stp - stb) || ')' end;

    msg := ':clipboard: *' || c.name || ' · ' || coalesce(mname, p_month::text) || ' ' || p_year || ' — estado de la planificación*'
      || E'\n• Posteos: '   || feedp || ' / ' || coalesce(feedb,0) || case when coalesce(feedb,0) > 0 then ' (' || round(feedp*100.0/feedb) || '%)' else '' end || st_feed
      || E'\n• Historias: ' || stp   || ' / ' || coalesce(stb,0)   || case when coalesce(stb,0)   > 0 then ' (' || round(stp*100.0/stb)   || '%)' else '' end || st_st
      || E'\n• Aprobado o publicado: ' || okc || ' / ' || totc || case when totc > 0 then ' (' || round(okc*100.0/totc) || '%)' else '' end;

    perform _slack_to(c.slack_webhook, msg);
    n := n + 1;
  end loop;
  return n;
end $$;

-- 2) Wrapper: mes EN CURSO (hora Argentina) para el disparo semanal.
create or replace function _status_semanal()
returns int language plpgsql security definer set search_path = public as $$
declare hoy date;
begin
  hoy := (now() at time zone 'America/Argentina/Buenos_Aires')::date;
  return _status_broadcast(extract(year from hoy)::int, extract(month from hoy)::int);
end $$;

-- 3) pg_cron: habilitar y agendar.
create extension if not exists pg_cron;

-- limpiar un agendamiento previo con el mismo nombre (si existiera)
do $$ begin
  perform cron.unschedule('status-semanal-lunes');
exception when others then null; end $$;

-- lunes 12:00 UTC = 09:00 Argentina (UTC-3, sin horario de verano)
select cron.schedule('status-semanal-lunes', '0 12 * * 1', $job$ select _status_semanal(); $job$);

select 'MIGRACION V33 OK' as resultado;
