-- ============================================================
-- MIGRACIÓN V16 · (31 ago 2026)
-- Menciones precisas: se puede arrobar por NOMBRE COMPLETO y notificar solo a
-- esa persona (desambigua homónimos, ej. dos "Celeste"). La mención por primer
-- nombre sigue funcionando solo cuando ese primer nombre es único en el equipo.
-- ============================================================

-- Helper: ¿el texto menciona a esta persona?
create or replace function _mention_hit(p_text text, p_name text)
returns boolean language sql stable security definer set search_path = public as $$
  select
    -- por nombre completo (preciso): "@Celeste Carlos"
    position('@'||lower(p_name)||' ' in lower(coalesce(p_text,''))||' ') > 0
    or (
      -- por primer nombre, solo si es único en el equipo activo
      position('@'||lower(split_part(p_name,' ',1)) in lower(coalesce(p_text,''))) > 0
      and (select count(*) from team_members t2
           where t2.active and lower(split_part(t2.name,' ',1)) = lower(split_part(p_name,' ',1))) = 1
    );
$$;

-- ---------- api_add_comment (usa _mention_hit) ----------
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
    and _mention_hit(p_text, tm.name);

  select string_agg(
      case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||split_part(tm.name,' ',1)||'*' end, ' ')
    into ats
  from team_members tm where tm.active and nullif(tm.name,'') is not null
    and _mention_hit(p_text, tm.name);
  if ats is not null then
    perform _slack('💬 *' || real_author || '* mencionó a ' || ats || ' en ' || _pub_label(p_pub_id)
      || E'\n“' || left(p_text,180) || '”'
      || E'\n<' || _pub_link(p_pub_id) || '|Abrir publicación>');
  end if;
  return jsonb_build_object('id', r.id, 'created_at', r.created_at);
end $$;

-- ---------- api_add_plan_comment (usa _mention_hit) ----------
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
    and _mention_hit(p_text, tm.name);

  select string_agg(
      case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||split_part(tm.name,' ',1)||'*' end, ' ')
    into ats
  from team_members tm where tm.active and nullif(tm.name,'') is not null
    and _mention_hit(p_text, tm.name);
  if ats is not null then
    select c.name || ' · plan ' || to_char(make_date(pl.year,pl.month,1),'MM/YYYY') into lbl
    from plans pl join clients c on c.id=pl.client_id where pl.id = p_plan_id;
    perform _slack('💬 *' || real_author || '* mencionó a ' || ats || ' en ' || lbl || E'\n“' || left(p_text,180) || '”');
  end if;
end $$;

select 'MIGRACION V16 OK' as resultado;
