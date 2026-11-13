-- ============================================================
-- MIGRACION V22 - (28 sep 2026)
-- Feedback del cliente -> Slack, aunque NO arrobe a nadie.
-- Cuando un cliente deja un comentario, se avisa al canal de Slack
-- arrobando a los responsables de la cuenta (CM, DG, PM). Ademas se
-- vuelve mas tolerante el matcheo de nombres (ignora acentos y permite
-- match por primer nombre unico) para arrobar de verdad.
-- ============================================================

-- Normaliza texto: minusculas + saca acentos (aeiou con tilde, dieresis, enie)
create or replace function _norm(t text) returns text language sql immutable as $$
  select translate(lower(coalesce(t,'')), U&'\00E1\00E9\00ED\00F3\00FA\00FC\00F1', 'aeiouun');
$$;

-- _slack_at: devuelve <@slackID> si se puede arrobar, o *Nombre* si no.
-- Matchea por nombre completo (sin acentos) y, si no, por primer nombre unico.
create or replace function _slack_at(p_name text)
returns text language sql security definer set search_path = public as $$
  select coalesce(
    (select case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||tm.name||'*' end
       from team_members tm where tm.active and _norm(tm.name) = _norm(p_name) limit 1),
    (select case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||tm.name||'*' end
       from team_members tm where tm.active
         and _norm(split_part(tm.name,' ',1)) = _norm(split_part(p_name,' ',1))
         and (select count(*) from team_members t2 where t2.active
              and _norm(split_part(t2.name,' ',1)) = _norm(split_part(p_name,' ',1))) = 1
       limit 1),
    case when nullif(trim(p_name),'') is not null then '*'||p_name||'*' else '' end);
$$;

-- api_add_comment: suma aviso de FEEDBACK DE CLIENTE al canal (arroba responsables)
create or replace function api_add_comment(p_token text, p_pub_id uuid, p_piece_idx int,
                                           p_author text, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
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
  where tm.active and nullif(tm.name,'') is not null and _mention_hit(p_text, tm.name);

  -- Aviso por @menciones explicitas (como antes)
  select string_agg(
      case when nullif(tm.slack_id,'') is not null then '<@'||tm.slack_id||'>' else '*'||split_part(tm.name,' ',1)||'*' end, ' ')
    into ats
  from team_members tm where tm.active and nullif(tm.name,'') is not null and _mention_hit(p_text, tm.name);
  if ats is not null then
    perform _slack('*' || real_author || '* menciono a ' || ats || ' en ' || _pub_label(p_pub_id)
      || E'\n"' || left(p_text,180) || '"'
      || E'\n<' || _pub_link(p_pub_id) || '|Abrir publicacion>');
  end if;

  -- NUEVO: si es el CLIENTE, avisar SIEMPRE al canal arrobando a los responsables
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
end $$;

select 'MIGRACION V22 OK' as resultado;
