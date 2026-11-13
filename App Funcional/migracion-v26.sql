-- ============================================================
-- MIGRACION V26 - (01 oct 2026)
-- Compartir UNA fecha/publicacion puntual (ademas del link global).
--  * shares.publication_id -> token acotado a una sola publicacion
--  * _pub_scope(token) -> devuelve esa publicacion (o null si es global/equipo)
--  * api_pub_share / api_regenerate_pub_share / api_revoke_pub_share (equipo)
--  * api_get_single(token) -> devuelve SOLO esa publicacion (muestra el
--    contenido siempre, saltea el QA interno), o null si el token no es puntual
--  * Guard de alcance agregado a api_add_comment, api_set_status,
--    api_pub_comments y api_toggle_reaction: un token puntual solo puede
--    comentar/aprobar/reaccionar sobre SU publicacion (aislamiento total).
-- Permisos del link puntual: comentar + aprobar/pedir modificacion.
-- ============================================================

alter table shares add column if not exists publication_id uuid references publications(id) on delete cascade;
create index if not exists idx_shares_publication on shares(publication_id);

-- Alcance de una publicacion para un token (null = global/equipo)
create or replace function _pub_scope(p_token text)
returns uuid language sql security definer set search_path = public as $$
  select s.publication_id from shares s
  where s.token = p_token and s.active and s.publication_id is not null
  limit 1;
$$;
revoke all on function _pub_scope(text) from public;
grant execute on function _pub_scope(text) to anon, authenticated;

-- Crear / obtener el link puntual de una publicacion (equipo)
create or replace function api_pub_share(p_token text, p_pub_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare cid uuid; tk text; cm boolean; si boolean; act boolean;
begin
  perform _require_team(p_token);
  select pl.client_id into cid from publications pb join plans pl on pl.id = pb.plan_id where pb.id = p_pub_id;
  if cid is null then raise exception 'NO_EXISTE'; end if;
  select token, can_comment, see_internal, active into tk, cm, si, act
    from shares where publication_id = p_pub_id and role = 'cliente'
    order by created_at desc limit 1;
  if tk is null then
    insert into shares (client_id, role, publication_id, can_comment, see_internal, active)
    values (cid, 'cliente', p_pub_id, true, false, true)
    returning token, can_comment, see_internal, active into tk, cm, si, act;
  elsif not act then
    update shares set active = true where publication_id = p_pub_id and role = 'cliente' and token = tk;
    act := true;
  end if;
  return jsonb_build_object('token', tk, 'can_comment', cm, 'active', act);
end $$;
revoke all on function api_pub_share(text, uuid) from public;
grant execute on function api_pub_share(text, uuid) to anon, authenticated;

-- Regenerar el link puntual (invalida el anterior)
create or replace function api_regenerate_pub_share(p_token text, p_pub_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare cid uuid; tk text;
begin
  perform _require_team(p_token);
  select pl.client_id into cid from publications pb join plans pl on pl.id = pb.plan_id where pb.id = p_pub_id;
  if cid is null then raise exception 'NO_EXISTE'; end if;
  update shares
    set token = replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
        active = true
    where publication_id = p_pub_id and role = 'cliente'
    returning token into tk;
  if tk is null then
    insert into shares (client_id, role, publication_id, can_comment, see_internal, active)
    values (cid, 'cliente', p_pub_id, true, false, true)
    returning token into tk;
  end if;
  return jsonb_build_object('token', tk);
end $$;
revoke all on function api_regenerate_pub_share(text, uuid) from public;
grant execute on function api_regenerate_pub_share(text, uuid) to anon, authenticated;

-- Desactivar el link puntual
create or replace function api_revoke_pub_share(p_token text, p_pub_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update shares set active = false where publication_id = p_pub_id and role = 'cliente';
end $$;
revoke all on function api_revoke_pub_share(text, uuid) from public;
grant execute on function api_revoke_pub_share(text, uuid) to anon, authenticated;

-- Vista de UNA sola publicacion (link puntual). Muestra el contenido siempre.
create or replace function api_get_single(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v record; scope uuid; result jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null or v.role <> 'cliente' then return null; end if;
  scope := _pub_scope(p_token);
  if scope is null then return null; end if;

  select jsonb_build_object(
    'can_comment', v.can_comment,
    'client', (select jsonb_build_object('id', c.id, 'name', c.name,
                 'ig_handle', c.ig_handle, 'ig_avatar', c.ig_avatar)
               from publications pb join plans pl on pl.id = pb.plan_id join clients c on c.id = pl.client_id
               where pb.id = scope),
    'pub', (select jsonb_build_object(
        'id', pb.id, 'date', pb.date, 'type', pb.type, 'title', pb.title,
        'objective', pb.objective, 'strategy', pb.strategy, 'bajada', pb.bajada,
        'copy', pb.copy, 'refs', pb.refs, 'schedule_time', pb.schedule_time,
        'status', pb.status, 'internal_ok', true, 'collab', pb.collab, 'highlight', pb.highlight,
        'pieces', coalesce((select jsonb_agg(jsonb_build_object(
            'id', pc.id, 'idx', pc.idx, 'text', pc.text, 'reference', pc.reference,
            'preview_url', pc.preview_url, 'drive_link', pc.drive_link, 'is_video', pc.is_video) order by pc.idx)
          from pieces pc where pc.publication_id = pb.id), '[]'::jsonb),
        'history', coalesce((select jsonb_agg(jsonb_build_object(
            'from', sh.from_status, 'to', sh.to_status, 'author', sh.author, 'at', sh.created_at) order by sh.created_at)
          from status_history sh where sh.publication_id = pb.id), '[]'::jsonb)
      ) from publications pb where pb.id = scope)
  ) into result;
  return result;
end $$;
revoke all on function api_get_single(text) from public;
grant execute on function api_get_single(text) to anon, authenticated;

-- ============================================================
-- Guard de alcance en las funciones alcanzables por el cliente
-- ============================================================

-- api_add_comment (reescrita: v24 + guard de publicacion)
create or replace function api_add_comment(p_token text, p_pub_id uuid, p_piece_idx int,
                                           p_author text, p_text text,
                                           p_parent_id uuid default null,
                                           p_client_visible boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $function$
declare v record; r comments; real_author text; ats text; cm_n text; dg_n text; pm_n text; resp text; vis boolean;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  if v.role = 'cliente' then
    if not v.can_comment then raise exception 'ACCESO_DENEGADO'; end if;
    if not exists (select 1 from publications pb join plans pl on pl.id = pb.plan_id
                   where pb.id = p_pub_id and pl.client_id = v.client_id) then
      raise exception 'ACCESO_DENEGADO';
    end if;
    if _pub_scope(p_token) is not null and _pub_scope(p_token) <> p_pub_id then
      raise exception 'ACCESO_DENEGADO';
    end if;
  end if;

  if p_parent_id is not null then
    if not exists (select 1 from comments c where c.id = p_parent_id and c.publication_id = p_pub_id) then
      p_parent_id := null;
    end if;
  end if;

  vis := case when v.role = 'cliente' then false else coalesce(p_client_visible, false) end;

  real_author := coalesce(
    (select nullif(tm.name,'') from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    nullif(p_author,''), 'Sin nombre');

  insert into comments (publication_id, piece_idx, author_name, author_role, text, parent_id, client_visible)
  values (p_pub_id, p_piece_idx, real_author,
          case when v.role = 'cliente' then 'cliente' else 'equipo' end, p_text, p_parent_id, vis)
  returning * into r;

  insert into mentions (comment_id, publication_id, email)
  select r.id, p_pub_id, tm.email from team_members tm
  where tm.active and nullif(tm.name,'') is not null and _mention_hit(p_text, tm.name);

  select string_agg(
      case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||split_part(tm.name,' ',1)||'*' end, ' ')
    into ats
  from team_members tm where tm.active and nullif(tm.name,'') is not null and _mention_hit(p_text, tm.name);
  if ats is not null then
    perform _slack('*' || real_author || '* menciono a ' || ats || ' en ' || _pub_label(p_pub_id)
      || E'\n"' || left(p_text,180) || '"'
      || E'\n<' || _pub_link(p_pub_id) || '|Abrir publicacion>');
  end if;

  if v.role = 'cliente' then
    select c.cm, c.dg, coalesce(c.pm,'') into cm_n, dg_n, pm_n
    from publications pb join plans pl on pl.id = pb.plan_id join clients c on c.id = pl.client_id
    where pb.id = p_pub_id;
    resp := nullif(trim(concat_ws(' ',
              nullif(_slack_at(cm_n),''), nullif(_slack_at(dg_n),''), nullif(_slack_at(pm_n),''))), '');
    perform _slack('*FEEDBACK DEL CLIENTE* - ' || _pub_label(p_pub_id)
      || case when resp is not null then E'\nResponsables: ' || resp else '' end
      || E'\n"' || left(p_text,240) || '"'
      || E'\n<' || _pub_link(p_pub_id) || '|Abrir publicacion>');
  end if;

  return jsonb_build_object('id', r.id, 'created_at', r.created_at, 'client_visible', r.client_visible);
end $function$;
revoke all on function api_add_comment(text, uuid, int, text, text, uuid, boolean) from public;
grant execute on function api_add_comment(text, uuid, int, text, text, uuid, boolean) to anon, authenticated;

-- api_set_status (reescrita: v11 + guard de publicacion)
create or replace function api_set_status(p_token text, p_pub_id uuid, p_status text, p_author text)
returns void language plpgsql security definer set search_path = public as $function$
declare v record; old text;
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
    if _pub_scope(p_token) is not null and _pub_scope(p_token) <> p_pub_id then
      raise exception 'ACCESO_DENEGADO';
    end if;
  end if;
  select status into old from publications where id = p_pub_id;
  update publications set
    status = p_status,
    internal_ok = (internal_ok or p_status in ('esperando','modificado','aprobado','programado','publicado'))
  where id = p_pub_id;
  insert into status_history (publication_id, from_status, to_status, author)
  values (p_pub_id, old, p_status, coalesce(p_author,''));
end $function$;
revoke all on function api_set_status(text, uuid, text, text) from public;
grant execute on function api_set_status(text, uuid, text, text) to anon, authenticated;

-- api_pub_comments (reescrita: v24 + guard de publicacion)
create or replace function api_pub_comments(p_token text, p_pub_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $function$
declare v record; me text; is_team boolean; res jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  is_team := (v.role <> 'cliente');

  if not is_team then
    if not exists (select 1 from publications pb join plans pl on pl.id = pb.plan_id
                   where pb.id = p_pub_id and pl.client_id = v.client_id) then
      raise exception 'ACCESO_DENEGADO';
    end if;
    if _pub_scope(p_token) is not null and _pub_scope(p_token) <> p_pub_id then
      raise exception 'ACCESO_DENEGADO';
    end if;
    me := 'cliente:' || v.client_id::text;
  else
    me := 'equipo:' || coalesce(nullif(lower(auth.jwt()->>'email'),''), 'token');
  end if;

  select coalesce(jsonb_agg(j order by ca), '[]'::jsonb) into res
  from (
    select c.created_at as ca,
      jsonb_build_object(
        'id', c.id, 'parent_id', c.parent_id, 'piece_idx', c.piece_idx,
        'author_name', c.author_name, 'author_role', c.author_role, 'text', c.text,
        'created_at', c.created_at, 'client_visible', c.client_visible,
        'reactions', coalesce((
           select jsonb_agg(jsonb_build_object('emoji', x.emoji, 'n', x.n, 'mine', x.mine) order by x.first_at)
           from (
             select emoji, count(*)::int as n, bool_or(actor = me) as mine, min(created_at) as first_at
             from comment_reactions where comment_id = c.id group by emoji
           ) x
        ), '[]'::jsonb)
      ) as j
    from comments c
    where c.publication_id = p_pub_id
      and ( is_team or c.author_role = 'cliente' or c.client_visible = true )
  ) sub;
  return res;
end $function$;
revoke all on function api_pub_comments(text, uuid) from public;
grant execute on function api_pub_comments(text, uuid) to anon, authenticated;

-- api_toggle_reaction (reescrita: v24 + guard de publicacion)
create or replace function api_toggle_reaction(p_token text, p_comment_id uuid, p_emoji text)
returns jsonb language plpgsql security definer set search_path = public as $function$
declare v record; k text; existed boolean;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;

  if v.role = 'cliente' then
    if not v.can_comment then raise exception 'ACCESO_DENEGADO'; end if;
    if not exists (select 1 from comments c
                   join publications pb on pb.id = c.publication_id
                   join plans pl on pl.id = pb.plan_id
                   where c.id = p_comment_id and pl.client_id = v.client_id
                     and (c.author_role = 'cliente' or c.client_visible = true)) then
      raise exception 'ACCESO_DENEGADO';
    end if;
    if _pub_scope(p_token) is not null and not exists (
         select 1 from comments where id = p_comment_id and publication_id = _pub_scope(p_token)) then
      raise exception 'ACCESO_DENEGADO';
    end if;
    k := 'cliente:' || v.client_id::text;
  else
    if not exists (select 1 from comments c where c.id = p_comment_id) then
      raise exception 'NO_EXISTE';
    end if;
    k := 'equipo:' || coalesce(nullif(lower(auth.jwt()->>'email'),''), 'token');
  end if;

  select exists(select 1 from comment_reactions
                where comment_id = p_comment_id and actor = k and emoji = p_emoji) into existed;
  if existed then
    delete from comment_reactions where comment_id = p_comment_id and actor = k and emoji = p_emoji;
  else
    insert into comment_reactions (comment_id, actor, emoji)
    values (p_comment_id, k, p_emoji)
    on conflict (comment_id, actor, emoji) do nothing;
  end if;

  return jsonb_build_object('emoji', p_emoji, 'mine', not existed);
end $function$;
revoke all on function api_toggle_reaction(text, uuid, text) from public;
grant execute on function api_toggle_reaction(text, uuid, text) to anon, authenticated;

select 'MIGRACION V26 OK' as resultado;
