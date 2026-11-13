-- ============================================================
-- Envía a cada canal de Slack el estado de la planificación de NOVIEMBRE 2026,
-- incluyendo el estado vs presupuesto (en presupuesto / en el margen +4 / excedido).
-- Solo a cuentas con webhook cargado y con plan de ese mes.
-- Lee todo de la base; no toca datos, solo publica el mensaje.
-- ============================================================
do $$
declare
  c record; feedp int; stp int; feedb int; stb int; okc int; totc int;
  gap int := 4; msg text; st_feed text; st_st text;
begin
  for c in
    select cl.name, cl.slack_webhook, cl.monthly_posts, cl.monthly_stories, p.id as plan_id
    from clients cl
    join plans p on p.client_id = cl.id and p.year = 2026 and p.month = 11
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

    msg := ':clipboard: *' || c.name || ' · Noviembre 2026 — estado de la planificación*'
      || E'\n• Posteos: '   || feedp || ' / ' || coalesce(feedb,0) || case when coalesce(feedb,0) > 0 then ' (' || round(feedp*100.0/feedb) || '%)' else '' end || st_feed
      || E'\n• Historias: ' || stp   || ' / ' || coalesce(stb,0)   || case when coalesce(stb,0)   > 0 then ' (' || round(stp*100.0/stb)   || '%)' else '' end || st_st
      || E'\n• Aprobado o publicado: ' || okc || ' / ' || totc || case when totc > 0 then ' (' || round(okc*100.0/totc) || '%)' else '' end;

    perform _slack_to(c.slack_webhook, msg);
  end loop;
end $$;

select 'STATUS ENVIADO' as resultado;
