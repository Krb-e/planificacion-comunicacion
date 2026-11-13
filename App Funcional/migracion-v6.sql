-- ============================================================
-- MIGRACIÓN V6 · Slack con Ñ/acentos, arrobado por rol y formato (21 jul 2026)
-- ============================================================

-- Slack ID por miembro (opcional) + URL base de la app
alter table team_members add column if not exists slack_id text default '';
insert into app_settings (key, value)
  values ('app_url','https://planificaciones-krabe.netlify.app')
  on conflict (key) do update set value = excluded.value;

-- helper: "arroba" de Slack para un nombre de miembro
-- si tiene slack_id → <@ID> (notifica); si no → *Nombre* (texto)
create or replace function _slack_at(p_name text)
returns text language sql security definer set search_path = public as $$
  select coalesce(
    (select case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||tm.name||'*' end
     from team_members tm where tm.active and lower(tm.name) = lower(p_name) limit 1),
    case when nullif(p_name,'') is not null then '*'||p_name||'*' else '' end);
$$;

-- helper: link a la publicación
create or replace function _pub_link(p_pub_id uuid)
returns text language sql security definer set search_path = public as $$
  select (select value from app_settings where key='app_url')
    || '/#c/' || pl.client_id::text || '/' || pl.year::text || '/' || pl.month::text
    || '/pub/' || pb.id::text
  from publications pb join plans pl on pl.id = pb.plan_id where pb.id = p_pub_id;
$$;

-- SET STATUS: mensaje con formato + arrobado por rol
create or replace function api_set_status(p_token text, p_pub_id uuid, p_status text, p_author text)
returns void language plpgsql security definer set search_path = public as $$
declare v record; old text; lbl text; lnk text; cm_name text; dg_name text; msg text;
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
  lnk := _pub_link(p_pub_id);
  select c.cm, c.dg into cm_name, dg_name
  from publications pb join plans pl on pl.id=pb.plan_id join clients c on c.id=pl.client_id
  where pb.id = p_pub_id;

  msg := null;
  if p_status = 'listo_disenar' then
    msg := '🎨 *Listo para diseñar*' || E'\n' || lbl
        || case when nullif(dg_name,'') is not null then E'\n👉 Diseño: ' || _slack_at(dg_name) else '' end;
  elsif p_status = 'esperando' then
    msg := '👀 *Diseñado · para revisar / aprobar*' || E'\n' || lbl
        || case when nullif(cm_name,'') is not null then E'\n👉 CM: ' || _slack_at(cm_name) else '' end;
  elsif p_status = 'modificando' then
    msg := '✏️ *Pidieron modificación*' || E'\n' || lbl;
  elsif p_status = 'modificado' then
    msg := '🔁 *Modificado · para revisar / aprobar*' || E'\n' || lbl
        || case when nullif(cm_name,'') is not null then E'\n👉 CM: ' || _slack_at(cm_name) else '' end;
  elsif p_status = 'aprobado' then
    msg := '✅ *Aprobado*' || E'\n' || lbl;
  elsif p_status = 'programado' then
    msg := '🗓️ *Programado*' || E'\n' || lbl;
  elsif p_status = 'publicado' then
    msg := '🚀 *Publicado*' || E'\n' || lbl;
  end if;
  if msg is not null then perform _slack(msg || E'\n<' || lnk || '|Abrir publicación>'); end if;
end $$;

-- COMENTARIOS: arroba real a los mencionados (por slack_id)
create or replace function api_add_comment(p_token text, p_pub_id uuid, p_piece_idx int,
                                           p_author text, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; r comments; real_author text; ats text;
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

  select string_agg(
      case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||split_part(tm.name,' ',1)||'*' end, ' ')
    into ats
  from team_members tm where tm.active and nullif(tm.name,'') is not null
    and position('@'||lower(split_part(tm.name,' ',1)) in lower(p_text)) > 0;
  if ats is not null then
    perform _slack('💬 *' || real_author || '* mencionó a ' || ats || ' en ' || _pub_label(p_pub_id)
      || E'\n“' || left(p_text,180) || '”'
      || E'\n<' || _pub_link(p_pub_id) || '|Abrir publicación>');
  end if;
  return jsonb_build_object('id', r.id, 'created_at', r.created_at);
end $$;

-- COMENTARIOS DE PLAN: arroba real a mencionados
create or replace function api_add_plan_comment(p_token text, p_plan_id uuid, p_author text, p_text text)
returns void language plpgsql security definer set search_path = public as $$
declare real_author text; ats text; lbl text;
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

  select string_agg(
      case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||split_part(tm.name,' ',1)||'*' end, ' ')
    into ats
  from team_members tm where tm.active and nullif(tm.name,'') is not null
    and position('@'||lower(split_part(tm.name,' ',1)) in lower(p_text)) > 0;
  if ats is not null then
    select c.name || ' · plan ' || to_char(make_date(pl.year,pl.month,1),'MM/YYYY') into lbl
    from plans pl join clients c on c.id=pl.client_id where pl.id = p_plan_id;
    perform _slack('💬 *' || real_author || '* mencionó a ' || ats || ' en ' || lbl || E'\n“' || left(p_text,180) || '”');
  end if;
end $$;

-- LIST TEAM: incluir slack_id
create or replace function api_list_team(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  return coalesce((select jsonb_agg(jsonb_build_object(
    'email', email, 'name', name, 'role', role, 'active', active, 'slack_id', slack_id) order by created_at)
    from team_members), '[]'::jsonb);
end $$;

-- UPSERT MEMBER: aceptar slack_id
create or replace function api_upsert_member(p_token text, p_email text, p_name text, p_slack_id text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  insert into team_members (email, name, slack_id) values (lower(trim(p_email)), coalesce(p_name,''), coalesce(p_slack_id,''))
  on conflict (email) do update set
    name = coalesce(nullif(p_name,''), team_members.name),
    slack_id = coalesce(p_slack_id, team_members.slack_id),
    active = true;
end $$;

revoke execute on function api_upsert_member(text, text, text, text) from public;
grant execute on function api_upsert_member(text, text, text, text) to anon, authenticated;

select 'MIGRACION V6 OK' as resultado;
