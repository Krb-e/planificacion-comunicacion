-- ============================================================
-- MIGRACIÓN V7 · Slack: quitar aviso por cambio individual +
-- acción masiva "estado de todo el mes" con 1 aviso resumen (21 jul 2026)
-- ============================================================

-- 1) api_set_status: SIN aviso a Slack (queda interno; historial + estado)
create or replace function api_set_status(p_token text, p_pub_id uuid, p_status text, p_author text)
returns void language plpgsql security definer set search_path = public as $$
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
  end if;
  select status into old from publications where id = p_pub_id;
  update publications set status = p_status where id = p_pub_id;
  insert into status_history (publication_id, from_status, to_status, author)
  values (p_pub_id, old, p_status, coalesce(p_author,''));
  -- (sin _slack: los cambios individuales quedan internos, alimentan Pendientes)
end $$;

-- 2) acción masiva: aplica un estado a TODA la planificación del mes + 1 aviso a Slack
create or replace function api_bulk_status(p_token text, p_plan_id uuid, p_status text, p_author text)
returns int language plpgsql security definer set search_path = public as $$
declare n int; cli text; yy int; mm int; icon text; label text; lnk text; meses text[];
begin
  perform _require_team(p_token);
  meses := ARRAY['','enero','febrero','marzo','abril','mayo','junio','julio','agosto','septiembre','octubre','noviembre','diciembre'];

  -- historial por cada publicación afectada (trazabilidad interna)
  insert into status_history (publication_id, from_status, to_status, author)
  select pb.id, pb.status, p_status, coalesce(p_author,'')
  from publications pb where pb.plan_id = p_plan_id and pb.status is distinct from p_status;

  update publications set status = p_status where plan_id = p_plan_id;
  get diagnostics n = row_count;

  select c.name, pl.year, pl.month into cli, yy, mm
  from plans pl join clients c on c.id = pl.client_id where pl.id = p_plan_id;

  select case p_status
    when 'listo_disenar' then '🎨' when 'esperando' then '👀' when 'modificando' then '✏️'
    when 'modificado' then '🔁' when 'aprobado' then '✅' when 'programado' then '🗓️'
    when 'publicado' then '🚀' when 'descartado' then '🗑️' else '📋' end,
   case p_status
    when 'listo_disenar' then 'Listo para diseñar' when 'en_diseno' then 'En diseño'
    when 'esperando' then 'Diseñado · esperando aprobación' when 'modificando' then 'Modificando'
    when 'modificado' then 'Modificado · esperando aprobación' when 'aprobado' then 'Aprobado'
    when 'programado' then 'Programado' when 'publicado' then 'Publicado' when 'descartado' then 'Descartado'
    else p_status end
  into icon, label;

  lnk := (select value from app_settings where key='app_url')
       || '/#c/' || (select client_id from plans where id=p_plan_id)::text
       || '/' || yy::text || '/' || mm::text;

  perform _slack(icon || ' *' || label || ' · toda la planificación*' || E'\n'
    || '*' || cli || '* · ' || meses[mm] || ' ' || yy::text || ' — ' || n::text || ' publicaciones'
    || E'\n<' || lnk || '|Abrir planificación>');
  return n;
end $$;

revoke execute on function api_bulk_status(text, uuid, text, text) from public;
grant execute on function api_bulk_status(text, uuid, text, text) to anon, authenticated;

select 'MIGRACION V7 OK' as resultado;
