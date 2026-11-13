-- ============================================================
-- MIGRACION V31 - (10 nov 2026)
-- Alertas a Slack por canal de cada cuenta cuando lo PLANIFICADO
-- llega al 100% del presupuesto o lo excede.
--  - Posteos vs monthly_posts  y  Historias vs monthly_stories (por separado).
--  - Avisa al 100% y una vez por cada pieza extra por encima (anti-spam).
--  - Cada cliente tiene su propio webhook (canal). Si está vacío, no avisa.
--  - Se dispara por TRIGGERS ante cualquier cambio de publicaciones/piezas.
-- ============================================================

-- 1) Webhook por cliente (canal propio de la cuenta)
alter table clients add column if not exists slack_webhook text default '';

-- 2) Estado anti-spam: último nivel avisado por plan y tipo
create table if not exists budget_alerts (
  plan_id uuid not null references plans(id) on delete cascade,
  kind text not null,                -- 'feed' | 'stories'
  last_count int not null default 0, -- último nivel ya avisado
  updated_at timestamptz not null default now(),
  primary key (plan_id, kind)
);
alter table budget_alerts enable row level security; -- sin policies: solo via funciones

-- 3) Envío a un webhook puntual (no al global)
create or replace function _slack_to(p_hook text, p_msg text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if coalesce(p_hook,'') = '' then return; end if;
  perform net.http_post(p_hook,
    jsonb_build_object('text', p_msg),
    '{}'::jsonb,
    '{"Content-Type":"application/json"}'::jsonb);
exception when others then
  return; -- nunca romper la operación por un fallo de notificación
end $$;

-- 4) Evalúa un presupuesto (feed o stories) y avisa si corresponde
create or replace function _budget_eval(p_plan_id uuid, p_kind text, p_lbl text,
                                        p_planned int, p_bud int, p_hook text, p_label text)
returns void language plpgsql security definer set search_path = public as $$
declare last int; msg text;
begin
  if p_bud is null or p_bud <= 0 then return; end if;
  select last_count into last from budget_alerts where plan_id = p_plan_id and kind = p_kind;
  if last is null then last := 0; end if;

  if p_planned < p_bud then
    -- volvió por debajo del presupuesto: reseteo para poder volver a avisar
    if last <> 0 then
      insert into budget_alerts(plan_id, kind, last_count) values (p_plan_id, p_kind, 0)
        on conflict (plan_id, kind) do update set last_count = 0, updated_at = now();
    end if;
    return;
  end if;

  -- planned >= presupuesto
  if p_planned <= last then return; end if; -- ese nivel ya se avisó

  if p_planned = p_bud then
    msg := ':warning: *' || p_label || '*  ·  ' || p_lbl || ' al *100%* (' || p_planned || '/' || p_bud || ')';
  else
    msg := ':rotating_light: *' || p_label || '*  ·  ' || p_lbl || ' *EXCEDIDOS*: '
           || p_planned || ' sobre ' || p_bud || ' presupuestados (+' || (p_planned - p_bud) || ')';
  end if;
  perform _slack_to(p_hook, msg);

  insert into budget_alerts(plan_id, kind, last_count) values (p_plan_id, p_kind, p_planned)
    on conflict (plan_id, kind) do update set last_count = p_planned, updated_at = now();
end $$;

-- 5) Recalcula el avance de un plan y dispara las alertas
create or replace function _check_budget(p_plan_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  pl plans; c clients;
  feed_planned int; st_planned int; feed_bud int; st_bud int;
  v_mes text; label text;
begin
  if p_plan_id is null then return; end if;
  select * into pl from plans where id = p_plan_id;
  if pl.id is null then return; end if;
  select * into c from clients where id = pl.client_id;
  if c.id is null then return; end if;

  -- POSTEOS: flyer/carrusel/reel + todas las collab, excluyendo descartado
  select count(*) into feed_planned from publications pb
   where pb.plan_id = p_plan_id and pb.status <> 'descartado'
     and (coalesce(pb.collab,false) = true or pb.type in ('flyer','carrusel','reel'));

  -- HISTORIAS: cada story (no collab), contando sus frames (mín. 1)
  select coalesce(sum(greatest(1,(select count(*) from pieces pc where pc.publication_id = pb.id))),0)
    into st_planned from publications pb
   where pb.plan_id = p_plan_id and pb.status <> 'descartado'
     and pb.type = 'stories' and coalesce(pb.collab,false) = false;

  feed_bud := nullif(regexp_replace(coalesce(c.monthly_posts,''),   '\D','','g'),'')::int;
  st_bud   := nullif(regexp_replace(coalesce(c.monthly_stories,''), '\D','','g'),'')::int;

  v_mes := (array['Enero','Febrero','Marzo','Abril','Mayo','Junio','Julio','Agosto',
                  'Septiembre','Octubre','Noviembre','Diciembre'])[pl.month];
  label := c.name || ' · ' || coalesce(v_mes, pl.month::text) || ' ' || pl.year;

  perform _budget_eval(p_plan_id, 'feed',    'Posteos',   feed_planned, feed_bud, coalesce(c.slack_webhook,''), label);
  perform _budget_eval(p_plan_id, 'stories', 'Historias', st_planned,   st_bud,   coalesce(c.slack_webhook,''), label);
end $$;

-- 6) Triggers: cualquier cambio en publicaciones o piezas recalcula el plan
create or replace function _trg_budget_pub()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform _check_budget(coalesce(NEW.plan_id, OLD.plan_id));
  if TG_OP = 'UPDATE' and NEW.plan_id is distinct from OLD.plan_id then
    perform _check_budget(OLD.plan_id); -- mover de mes afecta a ambos planes
  end if;
  return null;
end $$;
drop trigger if exists trg_budget_pub on publications;
create trigger trg_budget_pub after insert or update or delete on publications
  for each row execute function _trg_budget_pub();

create or replace function _trg_budget_piece()
returns trigger language plpgsql security definer set search_path = public as $$
declare pid uuid;
begin
  select plan_id into pid from publications where id = coalesce(NEW.publication_id, OLD.publication_id);
  perform _check_budget(pid);
  return null;
end $$;
drop trigger if exists trg_budget_piece on pieces;
create trigger trg_budget_piece after insert or update or delete on pieces
  for each row execute function _trg_budget_piece();

-- 7) Guardar/leer el webhook por cliente (solo equipo)
create or replace function api_update_client(p_token text, p_client_id uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _require_team(p_token);
  update clients set
    name = coalesce(p->>'name', name), industry = coalesce(p->>'industry', industry),
    channels = coalesce(p->>'channels', channels), cm = coalesce(p->>'cm', cm),
    dg = coalesce(p->>'dg', dg), drive_url = coalesce(p->>'drive_url', drive_url),
    monthly_posts = coalesce(p->>'monthly_posts', monthly_posts),
    monthly_stories = coalesce(p->>'monthly_stories', monthly_stories),
    pm = coalesce(p->>'pm', pm),
    ig_handle = coalesce(p->>'ig_handle', ig_handle),
    ig_avatar = coalesce(p->>'ig_avatar', ig_avatar),
    slack_webhook = coalesce(p->>'slack_webhook', slack_webhook)
  where id = p_client_id;
end $$;

create or replace function api_create_client(p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare cid uuid; ctoken text;
begin
  perform _require_team(p_token);
  insert into clients (name, slug, industry, channels, cm, dg, drive_url, monthly_posts, monthly_stories, pm, ig_handle, ig_avatar, slack_webhook)
  values (p->>'name',
          lower(regexp_replace(coalesce(p->>'slug', p->>'name'), '[^a-zA-Z0-9]+', '-', 'g')),
          coalesce(p->>'industry',''), coalesce(p->>'channels',''),
          coalesce(p->>'cm',''), coalesce(p->>'dg',''), coalesce(p->>'drive_url',''),
          coalesce(p->>'monthly_posts',''), coalesce(p->>'monthly_stories',''), coalesce(p->>'pm',''),
          coalesce(p->>'ig_handle',''), coalesce(p->>'ig_avatar',''), coalesce(p->>'slack_webhook',''))
  returning id into cid;
  insert into shares (client_id, role) values (cid, 'cliente') returning token into ctoken;
  if (p->>'year') is not null then
    insert into plans (client_id, year, month) values (cid, (p->>'year')::int, (p->>'month')::int);
  end if;
  return jsonb_build_object('id', cid, 'client_token', ctoken);
end $$;

-- lee el webhook de un cliente (para precargar la ficha) - solo equipo
create or replace function api_client_slack(p_token text, p_client_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare v text;
begin
  perform _require_team(p_token);
  select coalesce(slack_webhook,'') into v from clients where id = p_client_id;
  return coalesce(v,'');
end $$;

grant execute on function api_client_slack(text, uuid) to anon, authenticated;

select 'MIGRACION V31 OK' as resultado;
