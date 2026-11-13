-- ============================================================
-- MIGRACION V23 - (30 sep 2026)
-- Responder (hilos) + Reaccionar comentarios (equipo y cliente).
--  * comments.parent_id  -> respuestas anidadas
--  * tabla comment_reactions -> reacciones con emoji, toggle por actor
--  * api_add_comment gana p_parent_id (respuestas)
--  * api_toggle_reaction -> agrega/saca reaccion
--  * api_pub_comment_extras -> devuelve parent_id + reacciones por comentario
--    (asi NO tocamos api_get_plan, que es enorme y central)
-- NOTA: nada de mails; eso queda para mas adelante.
-- ============================================================

-- 1) Hilos de respuestas ------------------------------------
alter table comments add column if not exists parent_id uuid references comments(id) on delete cascade;
create index if not exists idx_comments_parent on comments(parent_id);

-- 2) Reacciones ---------------------------------------------
create table if not exists comment_reactions (
  id         uuid primary key default gen_random_uuid(),
  comment_id uuid not null references comments(id) on delete cascade,
  actor      text not null,            -- 'equipo:email'  o  'cliente:client_id'
  emoji      text not null,
  created_at timestamptz not null default now(),
  unique (comment_id, actor, emoji)
);
alter table comment_reactions enable row level security;
create index if not exists idx_comment_reactions_comment on comment_reactions(comment_id);

-- 3) api_add_comment con soporte de respuestas --------------
drop function if exists api_add_comment(text, uuid, int, text, text);
create or replace function api_add_comment(p_token text, p_pub_id uuid, p_piece_idx int,
                                           p_author text, p_text text, p_parent_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $function$
declare v record; r comments; real_author text; ats text; cm_n text; dg_n text; pm_n text; resp text;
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

  real_author := coalesce(
    (select nullif(tm.name,'') from team_members tm
     where tm.email = lower(coalesce(auth.jwt()->>'email','')) and tm.active),
    nullif(p_author,''), 'Sin nombre');

  insert into comments (publication_id, piece_idx, author_name, author_role, text, parent_id)
  values (p_pub_id, p_piece_idx, real_author,
          case when v.role = 'cliente' then 'cliente' else 'equipo' end, p_text, p_parent_id)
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

  return jsonb_build_object('id', r.id, 'created_at', r.created_at);
end $function$;

revoke all on function api_add_comment(text, uuid, int, text, text, uuid) from public;
grant execute on function api_add_comment(text, uuid, int, text, text, uuid) to anon, authenticated;

-- 4) Toggle de reaccion -------------------------------------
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
                   where c.id = p_comment_id and pl.client_id = v.client_id) then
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

-- 5) Extras por publicacion (parent_id + reacciones) --------
create or replace function api_pub_comment_extras(p_token text, p_pub_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $function$
declare v record; me text; res jsonb;
begin
  select * into v from _ctx(p_token);
  if v is null then raise exception 'ACCESO_DENEGADO'; end if;

  if v.role = 'cliente' then
    if not exists (select 1 from publications pb join plans pl on pl.id = pb.plan_id
                   where pb.id = p_pub_id and pl.client_id = v.client_id) then
      raise exception 'ACCESO_DENEGADO';
    end if;
    me := 'cliente:' || v.client_id::text;
  else
    me := 'equipo:' || coalesce(nullif(lower(auth.jwt()->>'email'),''), 'token');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id,
      'parent_id', c.parent_id,
      'reactions', coalesce((
         select jsonb_agg(jsonb_build_object('emoji', x.emoji, 'n', x.n, 'mine', x.mine) order by x.first_at)
         from (
           select emoji, count(*)::int as n, bool_or(actor = me) as mine, min(created_at) as first_at
           from comment_reactions where comment_id = c.id group by emoji
         ) x
      ), '[]'::jsonb)
    )), '[]'::jsonb)
  into res
  from comments c where c.publication_id = p_pub_id;

  return res;
end $function$;

revoke all on function api_pub_comment_extras(text, uuid) from public;
grant execute on function api_pub_comment_extras(text, uuid) to anon, authenticated;

select 'MIGRACION V23 OK' as resultado;
