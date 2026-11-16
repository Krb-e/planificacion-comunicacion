-- =============================================================================
-- migracion-v35 — Post-migracion a la cuenta de la agencia
--
--   Origen:  kcimrkqafrwoftoatwgl  (cuenta personal, plan Pro)
--   Destino: asxxonwmtwdyutfwnzjd  (planificaciones-krabe, org Krab-e)
--
-- Un pg_dump acotado a --schema=public NO trae nada de lo que hay aca:
-- el bucket, sus policies, las extensiones y el cron viven fuera de public.
-- Y la reescritura de URLs no esta en ningun lado: es un hueco del runbook.
--
-- Orden: BLOQUE A antes del restore, BLOQUE B despues, BLOQUE C para verificar.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- BLOQUE A — Antes del restore (no depende de datos ni de funciones)
-- -----------------------------------------------------------------------------

-- A1) Extensiones.
--     pg_net  -> lo usa _slack() via net.http_post() para los avisos a Slack
--                (alertas de presupuesto v31/v32 y status semanal v33/v34).
--     pg_cron -> agenda el status semanal.
--
--     OJO: el codigo llama net.http_post() sin calificar, asi que pg_net tiene
--     que quedar en un esquema llamado net. Si el create lo manda a otro lado,
--     _slack() va a fallar en silencio. Verificar con el chequeo de C3.
create extension if not exists pg_net;
create extension if not exists pg_cron;

-- A2) Bucket de previews (publico).
--     Tiene que existir ANTES de copiar los archivos (Paso 4 del runbook).
insert into storage.buckets (id, name, public)
values ('previews', 'previews', true)
on conflict (id) do nothing;

-- A3) Policies del bucket — estado final segun migracion-v2:
--     lectura publica, subida solo para miembros autenticados con Google.
--     La subida anonima se elimino el 13 jul 2026 y no se reintroduce.
drop policy if exists "previews_public_read" on storage.objects;
create policy "previews_public_read" on storage.objects
  for select using (bucket_id = 'previews');

drop policy if exists "previews_auth_upload" on storage.objects;
create policy "previews_auth_upload" on storage.objects
  for insert to authenticated with check (bucket_id = 'previews');

drop policy if exists "previews_anon_upload" on storage.objects;


-- -----------------------------------------------------------------------------
-- BLOQUE B — Despues del restore (depende de los datos y de las funciones)
-- -----------------------------------------------------------------------------

-- B1) Reescritura de las URLs absolutas de storage.  <-- CRITICO
--
--     pieces.preview_url y clients.ig_avatar guardan la URL COMPLETA que
--     devuelve getPublicUrl() en el frontend, con el ref del proyecto viejo
--     adentro. El dump las trae tal cual. Si no se reescriben, todo sigue
--     andando hasta que se pause o borre el proyecto personal (Paso 8) y ahi
--     se caen TODAS las previews y los avatares de golpe.
--
--     El filtro por LIKE deja intactos los links de Drive y cualquier otra URL.
update pieces
   set preview_url = replace(preview_url,
                             'kcimrkqafrwoftoatwgl.supabase.co',
                             'asxxonwmtwdyutfwnzjd.supabase.co')
 where preview_url like '%kcimrkqafrwoftoatwgl.supabase.co%';

update clients
   set ig_avatar = replace(ig_avatar,
                           'kcimrkqafrwoftoatwgl.supabase.co',
                           'asxxonwmtwdyutfwnzjd.supabase.co')
 where ig_avatar like '%kcimrkqafrwoftoatwgl.supabase.co%';

-- B2) Cron del status semanal — estado final segun migracion-v34:
--     lunes 15:00 UTC = 12:00 (mediodia) Argentina. Salta feriados.
--     Depende de _status_semanal(), que si viene en el dump de public.
do $$ begin
  perform cron.unschedule('status-semanal-lunes');
exception when others then null; end $$;

select cron.schedule('status-semanal-lunes', '0 15 * * 1',
                     $job$ select _status_semanal(); $job$);


-- -----------------------------------------------------------------------------
-- BLOQUE C — Verificacion
-- -----------------------------------------------------------------------------

-- C1) Conteos. Comparar uno a uno contra el proyecto viejo.
--     El que mas importa es shares: son los tokens de los links que ya tienen
--     los clientes. Si ese numero coincide, los links siguen funcionando.
select 'clients'           as tabla, count(*) as filas from clients
union all select 'plans',             count(*) from plans
union all select 'publications',      count(*) from publications
union all select 'pieces',            count(*) from pieces
union all select 'comments',          count(*) from comments
union all select 'comment_reactions', count(*) from comment_reactions
union all select 'plan_comments',     count(*) from plan_comments
union all select 'status_history',    count(*) from status_history
union all select 'shares',            count(*) from shares
union all select 'team_members',      count(*) from team_members
union all select 'mentions',          count(*) from mentions
union all select 'reads',             count(*) from reads
union all select 'plan_reads',        count(*) from plan_reads
union all select 'app_settings',      count(*) from app_settings
union all select 'budget_alerts',     count(*) from budget_alerts
union all select 'feriados',          count(*) from feriados
order by tabla;

-- C2) URLs que todavia apuntan al proyecto viejo. Tiene que dar 0 y 0.
select (select count(*) from pieces  where preview_url like '%kcimrkqafrwoftoatwgl%') as pieces_sin_reescribir,
       (select count(*) from clients where ig_avatar   like '%kcimrkqafrwoftoatwgl%') as avatars_sin_reescribir;

-- C3) pg_net quedo en el esquema correcto? Tiene que devolver una fila.
select n.nspname as esquema, p.proname as funcion
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where p.proname = 'http_post';

-- C4) Cron activo. Tiene que listar status-semanal-lunes con 0 15 * * 1.
select jobname, schedule, active from cron.job;

-- C5) Bucket publico y con archivos (correr despues del Paso 4).
select (select public from storage.buckets where id = 'previews')              as bucket_publico,
       (select count(*) from storage.objects where bucket_id = 'previews')     as archivos;
