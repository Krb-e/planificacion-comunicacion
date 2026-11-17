-- =============================================================================
-- migracion-v35 — Post-migracion a la cuenta de la agencia
--
--   Origen:  kcimrkqafrwoftoatwgl  (org Krab-e INT, cuenta personal)
--   Destino: asxxonwmtwdyutfwnzjd  (planificaciones-krabe, org Krab-e)
--
-- Alcance: una sola mudanza. Planificaciones, KB-Status, Gantt y Hub viven
-- en el mismo schema public (27 tablas). Base de 27 MB + bucket de 3,07 GB.
--
-- Un pg_dump de --schema=public NO trae: extensiones, bucket, policies de
-- storage, trigger sobre storage.objects, Realtime, Vault ni crons.
-- Todo eso esta aca, en el orden en que se corre.
--
-- Los bloques estan numerados segun el momento de la ventana. Correr en orden.
-- =============================================================================


-- #############################################################################
-- PASO 3 — ANTES DEL RESTORE
-- #############################################################################

-- 3.1) Extensiones.
create extension if not exists pg_cron;
create extension if not exists pg_net;

-- 3.2) VERIFICADO el 17/11/2026 en el destino: pg_net registra la extension
--      en public pero expone sus funciones en el esquema net, igual que en el
--      origen. O sea que las llamadas a net.http_post() que vienen dentro de
--      las funciones del dump resuelven bien. No hay nada que ajustar.
--      Chequeo por las dudas (tiene que devolver "net"):
select n.nspname as esquema_de_http_post
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where p.proname = 'http_post';

-- 3.3) Bucket de previews (publico). Tiene que existir ANTES de copiar los
--      3.073 MB / 2.078 objetos del paso 5.
insert into storage.buckets (id, name, public)
values ('previews', 'previews', true)
on conflict (id) do nothing;

-- 3.4) Policies del bucket, tal como estan en el origen: las dos son para el
--      rol authenticated. La lectura publica de las previews no depende de
--      policy, va por la URL publica del bucket.
drop policy if exists "previews_auth_upload" on storage.objects;
create policy "previews_auth_upload" on storage.objects
  for insert to authenticated with check (bucket_id = 'previews');

drop policy if exists "previews_team_list" on storage.objects;
create policy "previews_team_list" on storage.objects
  for select to authenticated using (bucket_id = 'previews');

-- OJO: NO crear el trigger compress_new_preview todavia. Si existe antes de
-- copiar el bucket, se dispara una vez por cada uno de los 2.078 archivos.
-- Va en el paso 6.


-- #############################################################################
-- PASO 4 — RESTORE  (fuera de este archivo)
--
--   pg_dump "URI_ORIGEN" --schema=public --no-owner --no-privileges -f backup_planis.sql
--   psql    "URI_DESTINO" -f backup_planis.sql
--
--   Requiere pg_dump 17 y una PC con acceso directo al puerto de la base.
-- #############################################################################


-- #############################################################################
-- PASO 5 — COPIA DEL BUCKET previews  (fuera de este archivo)
-- #############################################################################


-- #############################################################################
-- PASO 6 — DESPUES DEL RESTORE Y DE COPIAR EL BUCKET
-- #############################################################################

-- 6.1) Reescritura del ref viejo EN LOS DATOS.
--      Solo pieces.preview_url: clients.ig_avatar tiene 0 filas con el ref.
--      Esperado: ~2.082 filas.
update pieces
   set preview_url = replace(preview_url,
                             'kcimrkqafrwoftoatwgl',
                             'asxxonwmtwdyutfwnzjd')
 where preview_url like '%kcimrkqafrwoftoatwgl%';

-- 6.2) Reescritura del ref viejo EN EL CODIGO.
--      El ref esta hardcodeado dentro de varias funciones de public
--      (_preview_storage_path, api_set_piece_preview_by_id,
--      trg_cleanup_old_preview y las que haya). En vez de listarlas, se
--      recorre todo public: se lee la definicion, se reemplaza el ref y se
--      vuelve a crear. CREATE OR REPLACE conserva owner, SECURITY DEFINER
--      y search_path, asi que no se pierde nada.
do $$
declare r record; src text; n int := 0;
begin
  for r in
    select p.oid, p.proname
      from pg_proc p
      join pg_namespace ns on ns.oid = p.pronamespace
     where ns.nspname = 'public'
       and p.prokind in ('f','p')
       and pg_get_functiondef(p.oid) like '%kcimrkqafrwoftoatwgl%'
  loop
    src := replace(pg_get_functiondef(r.oid),
                   'kcimrkqafrwoftoatwgl', 'asxxonwmtwdyutfwnzjd');
    execute src;
    n := n + 1;
    raise notice 'Funcion reescrita: %', r.proname;
  end loop;
  raise notice '--- Total de funciones reescritas: % ---', n;
end $$;

-- 6.3) Realtime. Sin esto KB-Status y Gantt dejan de actualizarse en vivo.
do $$
declare t text;
begin
  foreach t in array array['gantt_checks','kb_clients','kb_mail_status',
                           'kb_months','kb_resources','kb_team']
  loop
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
      raise notice 'Realtime: % agregada', t;
    exception when duplicate_object then
      raise notice 'Realtime: % ya estaba', t;
    end;
  end loop;
end $$;

-- 6.4) Trigger de compresion sobre storage.objects.
--      Ahora si: el bucket ya esta copiado, no se dispara en masa.
--      La funcion public.trg_compress_new_preview() viene en el dump.
--      ANTES de crearlo, leer el cuerpo para confirmar el evento correcto:
--        select pg_get_functiondef('public.trg_compress_new_preview'::regproc);
drop trigger if exists compress_new_preview on storage.objects;
create trigger compress_new_preview
  after insert on storage.objects
  for each row
  when (new.bucket_id = 'previews')
  execute function public.trg_compress_new_preview();

-- 6.5) Crons del status (los dos del dia habil).
--      Horarios en UTC, igual que en el origen:
--        0 12 * * 1-5  = 09:00 Argentina
--        0 20 * * 1-5  = 17:00 Argentina
do $$ begin perform cron.unschedule('status-9h');  exception when others then null; end $$;
do $$ begin perform cron.unschedule('status-17h'); exception when others then null; end $$;

select cron.schedule('status-9h',  '0 12 * * 1-5', $job$ select _status_semanal(); $job$);
select cron.schedule('status-17h', '0 20 * * 1-5', $job$ select _status_semanal(); $job$);

-- NOTA: falta el tercer cron, preview-replacements-hourly (5 * * * *), que
-- hace net.http_post a la edge function previews-maintenance. Va en la FASE 2,
-- despues de desplegar esa funcion y cargar el secreto de Vault, porque la URL
-- y el token recien existen ahi. No afecta el funcionamiento del sistema:
-- la compresion de imagenes al subir la sigue haciendo el navegador (v66).


-- #############################################################################
-- PASO 7 — VERIFICACION
-- #############################################################################

-- 7.1) Conteo de las 27 tablas. Comparar contra el origen.
--      El numero que importa es shares: son los tokens de los links que ya
--      tienen los clientes. Si coincide, los links siguen funcionando.
select relname as tabla, n_live_tup as filas
  from pg_stat_user_tables
 where schemaname = 'public'
 order by relname;

-- 7.2) No tiene que quedar NINGUNA referencia al ref viejo. Las tres en 0.
select
  (select count(*) from pieces where preview_url like '%kcimrkqafrwoftoatwgl%')
    as datos_sin_reescribir,
  (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind in ('f','p')
      and pg_get_functiondef(p.oid) like '%kcimrkqafrwoftoatwgl%')
    as funciones_sin_reescribir,
  (select count(*) from cron.job where command like '%kcimrkqafrwoftoatwgl%')
    as crons_sin_reescribir;

-- 7.3) Crons activos. Tienen que estar status-9h y status-17h.
select jobname, schedule, active from cron.job order by jobname;

-- 7.4) Realtime: tienen que aparecer las 6 tablas.
select tablename from pg_publication_tables
 where pubname = 'supabase_realtime' order by tablename;

-- 7.5) Bucket y archivos copiados. Esperado: true y ~2.078.
select (select public from storage.buckets where id = 'previews')          as bucket_publico,
       (select count(*) from storage.objects where bucket_id = 'previews') as archivos;

-- 7.6) Trigger creado.
select tgname, tgenabled from pg_trigger
 where tgrelid = 'storage.objects'::regclass and not tgisinternal;


-- =============================================================================
-- FASE 2 — despues de la ventana, sin apuro y sin cortar el servicio
--
--   a) Desplegar las edge functions generate-plan y previews-maintenance.
--   b) Cargar sus secrets y el secreto de Vault preview_replacement_worker.
--   c) Crear el cron preview-replacements-hourly apuntando a la URL nueva.
--   d) Recien cuando todo esto este verificado, pausar el proyecto viejo.
--
-- Hasta entonces el sistema funciona completo: login, previews, comentarios,
-- aprobaciones, KB-Status y Gantt en vivo, y los avisos de los dos status.
-- =============================================================================
