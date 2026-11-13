-- ============================================================
-- MIGRACION V25 - (30 sep 2026)
-- Pendientes del CLIENTE: "Respuesta nueva del equipo" ahora solo
-- se dispara cuando el equipo dejo un comentario/respuesta marcado
-- como VISIBLE para el cliente (client_visible = true).
-- Asi el cliente recibe el aviso en su pestana Pendientes cuando le
-- respondemos/mencionamos algo visible, y no se le avisa por notas
-- internas del equipo.
-- (Recreada identica a v11 salvo esa condicion.)
-- ============================================================

create or replace function api_pendings(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; me text; myname text; isadmin boolean; result jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  me := _person(p_token);
  myname := coalesce((select tm.name from team_members tm where tm.email = me and tm.active), '');
  isadmin := coalesce((select tm.role = 'admin' from team_members tm where tm.email = me and tm.active), false);

  if v.role = 'equipo' then
    select coalesce(jsonb_agg(q.x order by (q.x->>'last_activity') desc), '[]'::jsonb) into result
    from (
      select jsonb_build_object(
        'pub_id', pb.id, 'client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month, 'date', pb.date,
        'type', pb.type, 'title', pb.title, 'status', pb.status,
        'reasons', coalesce((select jsonb_agg(rs.r) from (
            select 'Listo para diseñar' as r where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status = 'listo_disenar'
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Para control de calidad interno' where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status = 'qa_interno'
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Diseñado · para revisar' where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status in ('esperando','modificado')
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Aplicar feedback' where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status = 'modificando'
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Feedback nuevo del cliente' where exists (
              select 1 from comments cm where cm.publication_id = pb.id and cm.author_role = 'cliente'
                and cm.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Te mencionaron' where exists (
              select 1 from mentions mn where mn.publication_id = pb.id and mn.email = me
                and mn.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
          ) rs), '[]'::jsonb),
        'last_activity', greatest(pb.created_at,
          coalesce((select max(created_at) from comments where publication_id = pb.id), pb.created_at))
      ) as x
      from publications pb join plans pl on pl.id = pb.plan_id join clients c on c.id = pl.client_id
      where (
        isadmin
        or myname = ''
        or lower(split_part(btrim(c.cm),' ',1))          = lower(split_part(myname,' ',1))
        or lower(split_part(btrim(c.dg),' ',1))          = lower(split_part(myname,' ',1))
        or lower(split_part(btrim(coalesce(c.pm,'')),' ',1)) = lower(split_part(myname,' ',1))
        or exists (select 1 from mentions mn where mn.publication_id = pb.id and mn.email = me)
      )
    ) q
    where jsonb_array_length(q.x->'reasons') > 0;

    result := result || coalesce((
      select jsonb_agg(jsonb_build_object(
        'kind','plan','client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month,
        'reasons', jsonb_build_array('Te mencionaron en el plan del mes'),
        'last_activity', (select max(mn.created_at) from mentions mn where mn.plan_id = pl.id and mn.email = me)))
      from plans pl join clients c on c.id = pl.client_id
      where exists (select 1 from mentions mn where mn.plan_id = pl.id and mn.email = me
        and mn.created_at > coalesce((select last_seen from plan_reads where person = me and plan_id = pl.id), 'epoch'::timestamptz))
    ), '[]'::jsonb);
  else
    select coalesce(jsonb_agg(q.x order by (q.x->>'last_activity') desc), '[]'::jsonb) into result
    from (
      select jsonb_build_object(
        'pub_id', pb.id, 'client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month, 'date', pb.date,
        'type', pb.type, 'title', pb.title, 'status', pb.status,
        'reasons', coalesce((select jsonb_agg(rs.r) from (
            select 'Esperando tu aprobación' as r where exists (select 1 from status_history sh
              where sh.publication_id = pb.id and sh.to_status in ('esperando','modificado')
                and sh.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
            union all
            select 'Respuesta nueva del equipo' where exists (
              select 1 from comments cm where cm.publication_id = pb.id and cm.author_role <> 'cliente'
                and cm.client_visible = true
                and cm.created_at > coalesce((select last_seen from reads where person = me and publication_id = pb.id),'epoch'::timestamptz))
          ) rs), '[]'::jsonb),
        'last_activity', greatest(pb.created_at,
          coalesce((select max(created_at) from comments where publication_id = pb.id), pb.created_at))
      ) as x
      from publications pb join plans pl on pl.id = pb.plan_id join clients c on c.id = pl.client_id
      where pl.client_id = v.client_id and pb.internal_ok = true
    ) q
    where jsonb_array_length(q.x->'reasons') > 0;
  end if;
  return result;
end $$;

select 'MIGRACION V25 OK' as resultado;
