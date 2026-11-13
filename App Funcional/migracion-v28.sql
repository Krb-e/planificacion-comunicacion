-- ============================================================
-- MIGRACION V28 - (02 oct 2026)
-- FIX: separar el "compartir cliente" GLOBAL (mes completo) de los
-- links de FECHA PUNTUAL (v26). Ambos usan role='cliente' en shares,
-- pero el global tiene publication_id IS NULL y el puntual lo tiene seteado.
-- api_bootstrap / api_update_share / api_regenerate_share tomaban
-- "cualquier" share del cliente -> podian agarrar uno puntual y por eso
-- el link global abria la vista individual. Ahora apuntan SOLO al global.
-- ============================================================

-- api_bootstrap (v11) con el share global filtrado por publication_id IS NULL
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
        'ig_handle', c.ig_handle, 'ig_avatar', c.ig_avatar,
        'share', case when v.role = 'equipo' then (
          select jsonb_build_object('token', s.token, 'can_comment', s.can_comment,
                 'see_internal', s.see_internal, 'active', s.active)
          from shares s where s.client_id = c.id and s.role = 'cliente' and s.publication_id is null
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

-- api_update_share: solo el share global del cliente
create or replace function api_update_share(p_token text, p_client_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update shares set
    can_comment = coalesce((p->>'can_comment')::boolean, can_comment),
    see_internal = coalesce((p->>'see_internal')::boolean, see_internal),
    active = coalesce((p->>'active')::boolean, active)
  where client_id = p_client_id and role = 'cliente' and publication_id is null;
end $$;

-- api_regenerate_share: solo el share global del cliente
create or replace function api_regenerate_share(p_token text, p_client_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare t text;
begin
  perform _require_team(p_token);
  update shares set token = replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '')
  where client_id = p_client_id and role = 'cliente' and publication_id is null
  returning token into t;
  -- por si algun cliente viejo no tuviera fila global, la crea
  if t is null then
    insert into shares (client_id, role) values (p_client_id, 'cliente') returning token into t;
  end if;
  return t;
end $$;

select 'MIGRACION V28 OK' as resultado;
