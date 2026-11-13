# Documentación técnica — Sistema de Planificaciones Mensuales (Krab-e)

> Documento de referencia para reproducir, mantener y evolucionar el sistema en otro entorno.
> Última actualización: **30 sep 2026** — corresponde a la app **site_v49** + base **migración v25**.

---

## 1. Qué es

Aplicación interna de Krab-e para planificar el contenido mensual de cada cliente en un solo lugar, que funciona como espacio de trabajo para community managers (CM) y diseñadores gráficos (DG), y como espacio de revisión/aprobación para el cliente.

Flujo general: el CM arma el calendario, el brief y las bajadas → el DG sube las piezas → el equipo hace un control de calidad interno (QA) → recién después el cliente ve, comenta y aprueba. Todos trabajan sobre los mismos datos, en vivo, cada uno con su nivel de acceso.

---

## 2. Arquitectura y stack

- **Frontend:** un único archivo `index.html` estático (HTML + CSS + JS embebidos, sin build step). SPA con router por hash (`route()`), estado global `S`, y un helper `rpc()` que llama funciones de Postgres vía supabase-js (CDN).
- **Backend:** **Supabase**
  - **PostgreSQL** con **RLS activada y sin políticas**: nadie lee/escribe las tablas directamente, ni con la anon key. Todo el acceso pasa por funciones `api_*` `SECURITY DEFINER` con `set search_path = public`, revocadas de `public` y otorgadas (`grant execute`) a `anon` y `authenticated`.
  - **Auth:** Google OAuth para el equipo; tokens por link (tabla `shares`) para los clientes.
  - **Storage:** bucket público `previews` para imágenes/videos y avatares.
  - **Realtime (Broadcast):** un “ping” por canal `plan:<id>` dispara un refetch seguro en los clientes conectados (no se transmiten datos sensibles por el canal).
  - **Edge Function `generate-plan`:** generación de propuestas con IA (Gemini).
- **Hosting:** Netlify (deploy arrastrando el `site_vNN.zip` que contiene `index.html`).
- **Proyecto Supabase de la app:** ref `kcimrkqafrwoftoatwgl` (“planificaciones-krabe”).

> Nota: el conector MCP de Supabase disponible en el entorno de trabajo apunta a otro proyecto (“krab-e-datawarehouse”). Las migraciones de ESTA app se aplican por el **SQL Editor** del dashboard del proyecto `kcimrkqafrwoftoatwgl`.

---

## 3. Modelo de datos (tablas principales)

- **clients** — datos del cliente: `name`, `cm`, `dg`, `pm`, `monthly_posts`, `monthly_stories`, `ig_handle`, `ig_avatar`, foco/brief, etc.
- **plans** — un plan por `client_id` + `year` + `month`. Contenedor del mes.
- **publications** — cada contenido del mes: `plan_id`, `date`, `type` (`reel`, `carrusel`, `flyer`, `stories`, `otro`), `title`, `objective`, `bajada`, `copy`, `refs`, `status`, `internal_ok` (QA interno), flags `collab` y `highlight`, `schedule_time`, etc.
- **pieces** — piezas de una publicación: `publication_id`, `idx` (1..N contiguo), `preview_url`, `drive_link`, `text`, `reference`, `is_video`.
- **comments** — feedback por publicación/pieza: `publication_id`, `piece_idx` (o null = general), `author_name`, `author_role` (`equipo` | `cliente`), `text`, `created_at`, **`parent_id`** (respuestas en hilo, v23), **`client_visible`** (comentario de equipo visible para el cliente, v24).
- **comment_reactions** (v23) — reacciones emoji: `comment_id`, `actor` (`equipo:<email>` o `cliente:<client_id>`), `emoji`, `created_at`, `unique(comment_id, actor, emoji)`.
- **status_history** — historial de estados por publicación (`to_status`, `author`, `created_at`).
- **shares** — tokens de acceso: `role` (`equipo` | `cliente`), `client_id`, `token`, flags (`can_comment`, `see_internal`, `active`).
- **team_members** — allowlist del equipo: `email`, `name`, `active`, `role` (`admin`/…), `slack_id`.
- **mentions** — registro de @menciones (por `publication_id` o `plan_id`, `email`, `created_at`).
- **reads** / **plan_reads** — marca de “última vez visto” por `person` + `publication_id` / `plan_id` (para Pendientes y notificaciones).
- **app_settings** — configuración (p. ej. `slack_webhook`).

Reglas de negocio de datos:
- El `idx` de las piezas se mantiene **contiguo 1..N**. Al borrar, se renumera (`_renumber_pieces`, v19); al reordenar, se reasigna por array de ids (`api_reorder_pieces`, v21). Los `comments.piece_idx` se remapean en consecuencia.

---

## 4. Seguridad

- **RLS cerrada + fachada de RPCs.** Todas las tablas tienen RLS activada sin políticas. La anon key sólo puede ejecutar las funciones `api_*` (definidas `SECURITY DEFINER`), nunca tocar tablas.
- **Contexto de identidad:**
  - `_ctx(p_token)` resuelve el token entrante a un contexto: `role`, `client_id`, `can_comment`, etc. Para el equipo, además, la identidad real sale del **JWT de Google** (`auth.jwt()->>'email'`).
  - `_person(p_token)` devuelve el identificador de persona usado en `reads`/`mentions`.
- **Equipo:** Google OAuth restringido a la organización `krab-e.com` **y** allowlist en `team_members` (no hay auto-registro). El token de respaldo del equipo está **desactivado** (Google es la única puerta); reactivación de emergencia documentada en `ACCESOS.md`.
- **Cliente:** entra sólo con su link (token en `shares`). Su contexto lo limita a **su** `client_id`. Nunca ve otros clientes ni el tablero.
- **Aislamiento multi-cliente (reforzado en v24):** la lista de comentarios que recibe un cliente la arma y filtra el **servidor** (`api_pub_comments`), no el navegador, y siempre está acotada a publicaciones de la planificación de ESE cliente. Verificado en vivo: con el token de un cliente se puede leer su propia publicación pero se rechaza (`ACCESO_DENEGADO`) el intento de leer la de otro cliente.

---

## 5. Autenticación

- **Google OAuth (PKCE)** vía Supabase Auth (Provider Google). Cliente OAuth en Google Cloud (proyecto “planificaciones-krabe”, org krab-e.com). El secret vive sólo en Supabase.
- **Tokens de cliente:** generados por `shares`. El modal “Compartir con cliente” copia el link (con el token) y permite toggles (comentar/aprobar, ver flujo interno, acceso activo) y **regenerar** (invalida el link anterior).
- **Precedencia de sesión (frontend):** si hay sesión de Google activa y no viene token por URL, se limpia el token guardado; el token sólo se persiste cuando no hay sesión (evita que un miembro quede “atrapado” dentro de un cliente).

---

## 6. Storage

- Bucket público **`previews`**. Subida sólo para usuarios autenticados con Google (se eliminó la subida anónima).
- Piezas: imágenes y videos (`image/*`, `video/*`, límite ~50 MB video). Avatares de cliente: path `avatars/<ts>.<ext>`.
- Avatares/logos: además de subida directa, se soportan links de Drive convertidos a `https://drive.google.com/thumbnail?id=<id>&sz=w400`.
- Video: reproducción inline para clips propios subidos; para links de Drive marcados como video, se abre `https://drive.google.com/file/d/<id>/view` en pestaña nueva (limitación de streaming embebido de Drive).

---

## 7. Tiempo real

Supabase Realtime por **Broadcast**: cuando algo cambia, se emite un ping en el canal `plan:<id>` y los clientes conectados hacen un **refetch seguro** (vuelven a llamar los `api_*`). No se abren datos sensibles por el canal. La barra muestra el estado: verde “En vivo”, ámbar “Conectando”, gris “Auto” (respaldo por polling).

---

## 8. IA (Edge Function `generate-plan`)

Función Edge (Deno/TypeScript) que arma una propuesta de planificación con **Gemini**, a partir de un **brief estructurado de 4 campos** (objetivo, focos, productos/temas, tono) más el **historial de los últimos 2 meses** del cliente. La IA propone; el equipo revisa/edita/aprueba en el wizard antes de crear nada. La API key de Gemini vive como secret de la función.

---

## 9. Catálogo de RPCs (funciones `api_*`)

Selección de las más relevantes (todas `SECURITY DEFINER`, validan token con `_ctx`):

- **Bootstrap / lectura**
  - `api_bootstrap(p_token)` — arranque: clientes visibles, equipo, flags de sesión, config.
  - `api_get_plan(p_token, p_client_id, p_year, p_month)` — plan del mes con publicaciones, piezas, comentarios e historial (respeta QA interno para el cliente).
  - `api_pub_comments(p_token, p_pub_id)` **(v24)** — lista **autoritativa** de comentarios de una publicación, filtrada por rol en el servidor: el equipo ve todo; el cliente ve sólo lo suyo + comentarios de equipo con `client_visible=true`. Incluye `parent_id` y reacciones agregadas.
  - `api_pendings(p_token)` — bandeja “Pendientes” por rol (ver §11).
- **Escritura de contenido**
  - `api_upsert_piece`, `api_delete_piece` (v19, renumera), `api_reorder_pieces` (v21).
  - `api_update_publication`, `api_set_status`, `api_delete_publication`, mover entre meses.
  - `api_update_client`, `api_create_client`.
- **Comentarios / colaboración**
  - `api_add_comment(p_token, p_pub_id, p_piece_idx, p_author, p_text, p_parent_id default null, p_client_visible default false)` — crea comentario o **respuesta en hilo** (`p_parent_id`); si lo escribe el equipo y `p_client_visible=true`, queda **visible para el cliente**. Dispara Slack por @menciones y, si el autor es el cliente, avisa “FEEDBACK DEL CLIENTE” arrobando responsables.
  - `api_toggle_reaction(p_token, p_comment_id, p_emoji)` **(v23/v24)** — agrega/saca una reacción; el cliente sólo puede reaccionar a lo que efectivamente ve.
  - `api_delete_comment`, `api_add_plan_comment`, `api_delete_plan_comment`.
- **Notificaciones / lecturas**
  - `api_mark_read`, marcar todo leído, etc.
- **Helpers internos** (no expuestos como API pública de la app): `_ctx`, `_person`, `_renumber_pieces`, `_mention_hit`, `_norm` (v22, normaliza acentos), `_slack`, `_slack_at` (v22, arroba tolerante a acentos + primer nombre único), `_pub_label`, `_pub_link`.

---

## 10. Colaboración en comentarios (v23–v25)

- **Responder (hilos):** `comments.parent_id`. Las respuestas se agrupan bajo el comentario raíz; el input de respuesta soporta @menciones.
- **Reaccionar:** tabla `comment_reactions`, toggle por actor (equipo por email, cliente por client_id). Set de emojis en el frontend. Aplica a comentarios de cliente y de equipo. La agregación devuelve `{emoji, n, mine}`.
- **Responder/mencionar al cliente (visible):** `comments.client_visible`. Sólo el equipo puede marcarlo. En el frontend hay un check “Que lo vea [nombre del cliente]” (muestra el nombre exacto de la cuenta) tanto al comentar como al responder; los comentarios visibles llevan una etiqueta naranja “Cliente”. Lo que no se marca queda interno.
- **Aviso al cliente (v25):** en `api_pendings`, la razón “Respuesta nueva del equipo” del cliente ahora se dispara **sólo** si existe un comentario de equipo con `client_visible=true` más nuevo que su última lectura. Así el cliente recibe el aviso en Pendientes (y el pill flotante) cuando se le deja algo visible, y **no** se le avisa por notas internas. Al abrir la publicación se marca leído y el pendiente se limpia.

---

## 11. Notificaciones

- **En la app:** campana con contador → “Pendientes” (bandeja personal por rol, cruza todos los clientes donde sos responsable); notificaciones estilo dynamic island (pill flotante); “marcar como leído” por ítem y global; abrir la publicación también marca leído.
  - El pill de **feedback del cliente** es más prominente (blur/glow naranja + etiqueta “Cliente”).
- **Escritorio:** Web Notifications de Chrome (permiso una vez desde Pendientes).
- **Slack (`#status_planificaciones`):** sólo lo importante — el aviso único de “Estado de toda la planificación”, las **@menciones**, y el **feedback del cliente** (v22, arroba a CM/DG/PM responsables con matcheo tolerante a acentos). Requiere `slack_id` cargado por miembro para arrobar de verdad.

---

## 12. Frontend (index.html) — puntos clave

- Router `route()` por hash; estado `S` (boot, plan, pubId, token, etc.); `rpc(fn, args)`.
- Vista publicación (`renderPub`): bajada/piezas a la izquierda; feedback + QA por pieza + historial a la derecha.
- Comentarios: `commentsTree()` arma hilos (raíz + respuestas); `commentHtml()` con barra de reacciones (`reactionsBar`), botón Responder, etiqueta “Cliente”. `loadComments()` trae la lista autoritativa de `api_pub_comments` y reemplaza `pb.comments` (fuente de verdad del lado servidor).
- Filtro de visibilidad del cliente: además del filtrado en servidor, el frontend muestra al cliente sólo `author_role==='cliente'` o `client_visible===true` (doble resguardo).
- Otros: feed preview con fallback de pieza, reordenar piezas (flechas + drag&drop), avatar por subida o Drive, link de compartir con el mes seleccionado, vista mobile responsive.

---

## 13. Historial de migraciones

Cada migración es un `.sql` en `App Funcional/`. Resumen de las relevantes:

- **v2–v11** — login Google + Pendientes + menciones; IA + brief estructurado; campos IG + capa de QA interno; ajustes varios.
- **v12–v18** — constraint de QA interno, comentarios privados del equipo, plan visible, progreso/presupuesto, flags colaboración/destacada, realtime.
- **v19** — `_renumber_pieces` + `api_delete_piece` renumera al borrar.
- **v20** — `pieces.is_video` + soporte de video en `api_upsert_piece`/`api_get_plan`.
- **v21** — `api_reorder_pieces(p_token, p_pub_id, p_ids uuid[])` (reordena + remapea comentarios).
- **v22** — `_norm` (normaliza acentos), `_slack_at` reescrito (arroba tolerante) y `api_add_comment` avisa “FEEDBACK DEL CLIENTE” a Slack arrobando responsables.
- **v23** — `comments.parent_id`; tabla `comment_reactions`; `api_add_comment` gana `p_parent_id`; `api_toggle_reaction`; `api_pub_comment_extras` (parent_id + reacciones) para no tocar el `api_get_plan` grande.
- **v24** — `comments.client_visible`; `api_add_comment` gana `p_client_visible`; **`api_pub_comments`** (lista autoritativa filtrada por rol, con aislamiento por cliente); `api_toggle_reaction` restringe al cliente a lo que ve. (El frontend pasa a usar `api_pub_comments` en lugar de los extras.)
- **v25** — `api_pendings`: la razón “Respuesta nueva del equipo” del cliente sólo se dispara con `client_visible=true` (aviso al cliente cuando se le deja algo visible; deja de avisar por notas internas).

> Técnica de aplicación (por SQL Editor con navegador): inyectar SQL ASCII como texto (base64 → `atob`, decodificando UTF-8 con `TextDecoder` cuando hay acentos), y confirmar el diálogo “Potential issue detected” para operaciones con `DROP/ALTER`. Para literales acentuados dentro del SQL, o se decodifica en UTF-8 o se usan escapes Unicode `U&'\00E1...'`.

---

## 14. Deploy y configuración

1. **Supabase:** crear proyecto → correr `schema.sql` (crea tablas, RLS, RPCs, bucket `previews`, seed del token de equipo) → aplicar migraciones en orden por el SQL Editor.
2. **index.html:** completar `SB_URL` y `SB_KEY` (Project URL + anon key) al inicio del `<script>`.
3. **Netlify:** arrastrar el `site_vNN.zip` (contiene `index.html`) en Deploys.
4. **Google OAuth:** configurar Provider Google en Supabase con el cliente OAuth de Google Cloud (restringido a krab-e.com).
5. **Slack:** crear Incoming Webhook y guardarlo en `app_settings.slack_webhook`; cargar `slack_id` por miembro.
6. **IA:** desplegar la Edge Function `generate-plan` y cargar el secret de la API key de Gemini.

Config que vive fuera del código: credenciales de Supabase, secret de Google, webhook de Slack, API key de Gemini.

---

## 15. Operación y problemas comunes

- **App da error al entrar:** Supabase pausado (plan gratis se pausa tras 7 días sin uso) → Resume desde el dashboard.
- **El cliente no ve una pieza:** falta la aprobación interna (QA) de esa publicación.
- **Slack no arroba (sale el nombre en negrita):** falta el `slack_id` de esa persona en Gestionar equipo.
- **“OAuth state has expired”:** reintentar el flujo de corrido.
- **Actualizar la app:** Netlify → Deploys → arrastrar el zip nuevo.
- **Alta/baja de miembros y sus IDs de Slack:** desde la app (Gestionar equipo).

---

## 16. Checklist de reproducción en otro entorno

1. Crear proyecto Supabase + correr `schema.sql`.
2. Aplicar migraciones v2 → v25 en orden.
3. Configurar Google OAuth (org + allowlist en `team_members`).
4. Crear bucket `previews` (lo crea el schema) y verificar subida autenticada.
5. Configurar Slack webhook + `slack_id` por miembro.
6. Desplegar Edge Function `generate-plan` + secret Gemini.
7. Completar `SB_URL`/`SB_KEY` en `index.html` y subir a Netlify.
8. Alta del primer cliente, mes de prueba, compartir link y validar: comentar, responder, reaccionar, marcar visible al cliente, aprobar; y verificar el aislamiento entre dos clientes.

---

*Documento técnico — Sistema de Planificaciones Mensuales — Krab-e — 30 sep 2026 (app site_v49 · base v25).*
