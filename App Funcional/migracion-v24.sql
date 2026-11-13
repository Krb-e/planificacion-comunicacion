-- ============================================================
-- MIGRACION V24 - (30 sep 2026)
-- Respuestas / comentarios del EQUIPO visibles para el CLIENTE.
--  * comments.client_visible boolean  -> marca lo que el cliente puede ver
--  * api_add_comment gana p_client_visible (solo aplica a comentarios de equipo)
--  * api_pub_comments -> lista AUTORITATIVA de comentarios de una publicacion,
--    ya filtrada por rol del lado del servidor:
--       - equipo: ve todo
--       - cliente: ve solo sus propios comentarios + los de equipo con client_visible=true
--    y SIEMPRE limitada a publicaciones de la planificacion de ESE cliente
--    (imposible ver comentarios de otro cliente).
--  * api_toggle_reaction -> el cliente solo puede reaccionar a lo que efectivamente ve.
-- ============================================================

alter table comments add column if not exists client_visible boolean not null default false;

-- 1) api_add_comment con marca de visibilidad para el cliente ----
drop function if exists api_add_comment(text, uuid, int, text, text, uuid);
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
  end if;

  -- si es respuesta, el parent debe pertenecer a la misma publicacion
  if p_parent_id is not null then
    if not exists (select 1 from comments c where c.id = p_parent_id and c.publication_id = p_pub_id) then
      p_parent_id := null;
    end if;
  end if;

  -- solo el equipo puede marcar visible para el cliente; el cliente siempre ve lo suyo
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

  -- Aviso por @menciones explicitas
  select string_agg(
      case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||split_part(tm.name,' ',1)||'*' end, ' ')
    into ats
  from team_members tm where tm.active and nullif(tm.name,'') is not null and _mention_hit(p_text, tm.name);
  if ats is not null then
    perform _slack('*' || real_author || '* menciono a ' || ats || ' en ' || _pub_label(p_pub_id)
      || E'\n"' || left(p_text,180) || '"'
      || E'\n<' || _pub_link(p_pub_id) || '|Abrir publicacion>');
  end if;

  -- Si es el CLIENTE, avisar al canal arrobando responsables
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

-- 2) api_pub_comments: lista autoritativa filtrada por rol -------
create or replace function api_pub_comments(p_token text, p_pub_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $function$
declare v record; me text; is_team boolean; res jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;
  is_team := (v.role <> 'cliente');

  if not is_team then
    -- la publicacion debe pertenecer a la planificacion de ESTE cliente
    if not exists (select 1 from publications pb join plans pl on pl.id = pb.plan_id
                   where pb.id = p_pub_id and pl.client_id = v.client_id) then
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
        'id', c.id,
        'parent_id', c.parent_id,
        'piece_idx', c.piece_idx,
        'author_name', c.author_name,
        'author_role', c.author_role,
        'text', c.text,
        'created_at', c.created_at,
        'client_visible', c.client_visible,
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

-- 3) api_toggle_reaction: el cliente solo reacciona a lo que ve --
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

select 'MIGRACION V24 OK' as resultado;
