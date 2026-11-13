-- ============================================================
-- MIGRACIÓN V5 · Notificaciones (16 jul 2026)
-- Estados nuevos + eliminar cliente/mes + avisos a Slack (pg_net)
-- ============================================================

-- ---------- ESTADOS NUEVOS ----------
-- listo_disenar (nuevo) → en_diseno → esperando (diseñado·esperando aprob.)
-- → modificando → modificado (·esperando aprob.) → aprobado → programado
-- → publicado · descartado
alter table publications drop constraint publications_status_check;
alter table publications add constraint publications_status_check
  check (status in ('listo_disenar','en_diseno','esperando','modificando','modificado','aprobado','programado','publicado','descartado'));
alter table publications alter column status set default 'listo_disenar';

-- ---------- CONFIG (webhook de Slack) ----------
create table if not exists app_settings (
  key text primary key,
  value text default ''
);
alter table app_settings enable row level security;
insert into app_settings (key, value) values ('slack_webhook','') on conflict (key) do nothing;

-- ---------- pg_net + helper de Slack ----------
create extension if not exists pg_net;

create or replace function _slack(msg text)
returns void language plpgsql security definer set search_path = public as $$
declare hook text;
begin
  select value into hook from app_settings where key = 'slack_webhook';
  if hook is null or hook = '' then return; end if;
  perform net.http_post(hook,
    jsonb_build_object('text', msg),
    '{}'::jsonb,
    '{"Content-Type":"application/json"}'::jsonb);
exception when others then
  return; -- nunca romper la operación por un fallo de notificación
end $$;

create or replace function api_set_slack_webhook(p_token text, p_url text)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update app_settings set value = coalesce(p_url,'') where key = 'slack_webhook';
end $$;

-- ---------- BOOTSTRAP: exponer si hay Slack configurado ----------
create or replace function api_bootstrap(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; result jsonb; my_display text; has_slack boolean;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  my_display := coalesce(
    (select nullif(tm.name,'') from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    (select split_part(lower(auth.jwt()->>'email'),'@',1)
     where coalesce(auth.jwt()->>'email','') <> ''), '');
  select (value <> '') into has_slack from app_settings where key = 'slack_webhook';

  select jsonb_build_object(
    'role', v.role, 'can_comment', v.can_comment,
    'see_internal', (v.role = 'equipo') or v.see_internal,
    'me', jsonb_build_object('display', my_display),
    'slack_on', coalesce(has_slack,false),
    'team', case when v.role='equipo' then coalesce((
      select jsonb_agg(nullif(tm.name,'') order by tm.name) from team_members tm
      where tm.active and nullif(tm.name,'') is not null), '[]'::jsonb) else '[]'::jsonb end,
    'clients', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'slug', c.slug, 'industry', c.industry,
        'channels', c.channels, 'cm', c.cm, 'dg', c.dg, 'drive_url', c.drive_url,
        'monthly_posts', c.monthly_posts, 'monthly_stories', c.monthly_stories, 'pm', c.pm,
        'share', case when v.role = 'equipo' then (
          select jsonb_build_object('token', s.token, 'can_comment', s.can_comment,
                 'see_internal', s.see_internal, 'active', s.active)
          from shares s where s.client_id = c.id and s.role = 'cliente'
          order by s.created_at desc limit 1) else null end,
        'months', coalesce((
          select jsonb_agg(jsonb_build_object('year', p.year, 'month', p.month,
                 'counts', (select jsonb_object_agg(x.status, x.n) from
                   (select status, count(*) n from publications where plan_id = p.id group by status) x))
                 order by p.year, p.month)
          from plans p where p.client_id = c.id), '[]'::jsonb)
      ) order by c.name)
      from clients c
      where v.role = 'equipo' or c.id = v.client_id), '[]'::jsonb)
  ) into result;
  return result;
end $$;

-- ---------- helper: descripción corta de una publicación ----------
create or replace function _pub_label(p_pub_id uuid)
returns text language sql security definer set search_path = public as $$
  select c.name || ' · ' || pb.type || ' ' || to_char(pb.date,'DD/MM')
         || case when nullif(pb.title,'')is not null then ' · '||pb.title else '' end
  from publications pb join plans pl on pl.id=pb.plan_id join clients c on c.id=pl.client_id
  where pb.id = p_pub_id;
$$;

-- ---------- SET STATUS con aviso a Slack ----------
create or replace function api_set_status(p_token text, p_pub_id uuid, p_status text, p_author text)
returns void language plpgsql security definer set search_path = public as $$
declare v record; old text; lbl text;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  if v.role = 'cliente' then
    if not v.can_comment or p_status not in ('aprobado','modificando') then
      raise exception 'ACCESO_DENEGADO';
    end if;
    if not exists (select 1 from publications pb join plans pl on pl.id = pb.plan_id
                   where pb.id = p_pub_id and pl.client_id = v.client_id) then
      raise exception 'ACCESO_DENEGADO';
    end if;
  end if;
  select status into old from publications where id = p_pub_id;
  update publications set status = p_status where id = p_pub_id;
  insert into status_history (publication_id, from_status, to_status, author)
  values (p_pub_id, old, p_status, coalesce(p_author,''));

  lbl := _pub_label(p_pub_id);
  if p_status = 'listo_disenar' then
    perform _slack('🎨 *Listo para diseñar* — ' || lbl);
  elsif p_status = 'esperando' then
    perform _slack('👀 *Diseñado · para revisar/aprobar* — ' || lbl);
  elsif p_status = 'modificando' then
    perform _slack('✏️ *Pidieron modificación* — ' || lbl);
  elsif p_status = 'modificado' then
    perform _slack('🔁 *Modificado · para revisar/aprobar* — ' || lbl);
  elsif p_status = 'aprobado' then
    perform _slack('✅ *Aprobado* — ' || lbl);
  elsif p_status = 'publicado' then
    perform _slack('🚀 *Publicado* — ' || lbl);
  end if;
end $$;

-- ---------- COMENTARIOS con aviso de menciones a Slack ----------
create or replace function api_add_comment(p_token text, p_pub_id uuid, p_piece_idx int,
                                           p_author text, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; r comments; real_author text; menciona text;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  if v.role = 'cliente' then
    if not v.can_comment then raise exception 'ACCESO_DENEGADO'; end if;
    if not exists (select 1 from publications pb join plans pl on pl.id = pb.plan_id
                   where pb.id = p_pub_id and pl.client_id = v.client_id) then
      raise exception 'ACCESO_DENEGADO';
    end if;
  end if;
  real_author := coalesce(
    (select nullif(tm.name,'') from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    nullif(p_author,''), 'Sin nombre');
  insert into comments (publication_id, piece_idx, author_name, author_role, text)
  values (p_pub_id, p_piece_idx, real_author,
          case when v.role = 'cliente' then 'cliente' else 'equipo' end, p_text)
  returning * into r;
  insert into mentions (comment_id, publication_id, email)
  select r.id, p_pub_id, tm.email from team_members tm
  where tm.active and nullif(tm.name,'') is not null
    and position('@'||lower(split_part(tm.name,' ',1)) in lower(p_text)) > 0;

  select string_agg('@'||split_part(tm.name,' ',1), ' ') into menciona
  from team_members tm where tm.active and nullif(tm.name,'') is not null
    and position('@'||lower(split_part(tm.name,' ',1)) in lower(p_text)) > 0;
  if menciona is not null then
    perform _slack('💬 ' || real_author || ' mencionó a ' || menciona || ' en ' || _pub_label(p_pub_id) || ': “' || left(p_text,180) || '”');
  end if;
  return jsonb_build_object('id', r.id, 'created_at', r.created_at);
end $$;

-- ---------- COMENTARIOS DE PLAN con aviso de menciones ----------
create or replace function api_add_plan_comment(p_token text, p_plan_id uuid, p_author text, p_text text)
returns void language plpgsql security definer set search_path = public as $$
declare real_author text; menciona text; lbl text;
begin
  perform _require_team(p_token);
  real_author := coalesce(
    (select nullif(tm.name,'') from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    nullif(p_author,''), 'Sin nombre');
  insert into plan_comments (plan_id, author_name, text) values (p_plan_id, real_author, p_text);
  insert into mentions (plan_id, email)
  select p_plan_id, tm.email from team_members tm
  where tm.active and nullif(tm.name,'') is not null
    and position('@'||lower(split_part(tm.name,' ',1)) in lower(p_text)) > 0;

  select string_agg('@'||split_part(tm.name,' ',1), ' ') into menciona
  from team_members tm where tm.active and nullif(tm.name,'') is not null
    and position('@'||lower(split_part(tm.name,' ',1)) in lower(p_text)) > 0;
  if menciona is not null then
    select c.name || ' · plan ' || to_char(make_date(pl.year,pl.month,1),'MM/YYYY') into lbl
    from plans pl join clients c on c.id=pl.client_id where pl.id = p_plan_id;
    perform _slack('💬 ' || real_author || ' mencionó a ' || menciona || ' en ' || lbl || ': “' || left(p_text,180) || '”');
  end if;
end $$;

-- ---------- ELIMINAR MES (plan) ----------
create or replace function api_delete_plan(p_token text, p_plan_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  delete from plans where id = p_plan_id;  -- cascada borra publicaciones/piezas/comentarios
end $$;

-- (api_delete_client ya existe desde el schema base)

-- ---------- PENDIENTES con estados nuevos ----------
create or replace function api_pendings(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; me text; result jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  me := _person(p_token);

  if v.role = 'equipo' then
    select coalesce(jsonb_agg(q.x order by (q.x->>'last_activity') desc), '[]'::jsonb) into result
    from (
      select jsonb_build_object(
        'pub_id', pb.id, 'client_id', pl.client_id, 'client', c.name,
        'year', pl.year, 'month', pl.month, 'date', pb.date,
        'type', pb.type, 'title', pb.title, 'status', pb.status,
        'reasons', coalesce((select jsonb_agg(rs.r) from (
            select 'Listo para diseñar' as r where pb.status = 'listo_disenar'
            union all
            select 'Diseñado · para revisar' where pb.status in ('esperando','modificado')
            union all
            select 'Aplicar feedback' where pb.status = 'modificando'
            union all
            select 'Feedback nuevo del cliente' where exists (
              select 1 from comments cm where cm.publication_id = pb.id and cm.author_role = 'cliente'
                and cm.created_at > coalesce((select last_seen from reads
                     where person = me and publication_id = pb.id), 'epoch'::timestamptz))
            union all
            select 'Te mencionaron' where exists (
              select 1 from mentions mn where mn.publication_id = pb.id and mn.email = me
                and mn.created_at > coalesce((select last_seen from reads
                     where person = me and publication_id = pb.id), 'epoch'::timestamptz))
          ) rs), '[]'::jsonb),
        'last_activity', greatest(pb.created_at,
          coalesce((select max(created_at) from comments where publication_id = pb.id), pb.created_at))
      ) as x
      from publications pb join plans pl on pl.id = pb.plan_id join clients c on c.id = pl.client_id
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
            select 'Esperando tu aprobación' as r where pb.status in ('esperando','modificado')
            union all
            select 'Respuesta nueva del equipo' where exists (
              select 1 from comments cm where cm.publication_id = pb.id and cm.author_role <> 'cliente'
                and cm.created_at > coalesce((select last_seen from reads
                     where person = me and publication_id = pb.id), 'epoch'::timestamptz))
          ) rs), '[]'::jsonb),
        'last_activity', greatest(pb.created_at,
          coalesce((select max(created_at) from comments where publication_id = pb.id), pb.created_at))
      ) as x
      from publications pb join plans pl on pl.id = pb.plan_id join clients c on c.id = pl.client_id
      where pl.client_id = v.client_id
    ) q
    where jsonb_array_length(q.x->'reasons') > 0;
  end if;
  return result;
end $$;

-- ---------- PERMISOS ----------
revoke execute on function api_set_slack_webhook(text, text), api_delete_plan(text, uuid) from public;
grant execute on function api_set_slack_webhook(text, text), api_delete_plan(text, uuid) to anon, authenticated;

select 'MIGRACION V5 OK' as resultado;
