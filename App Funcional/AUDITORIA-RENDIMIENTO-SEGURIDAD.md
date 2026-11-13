# Auditoría de rendimiento y ciberseguridad — Sistema de Planificaciones Krab-e
Fecha: 28 oct 2026 · Build revisado: v57 · Backend: Supabase (proyecto `kcimrkqafrwoftoatwgl`)

## Resumen ejecutivo
El sistema está **bien diseñado en su núcleo de seguridad** y es sólido para el uso actual. El modelo de acceso (RLS cerrada + funciones RPC que validan token) es la decisión correcta y está bien implementada, con aislamiento entre clientes verificado del lado del servidor. No se detectaron vulnerabilidades críticas ni exposición de datos de una cuenta a otra.

Los puntos de mejora son de **endurecimiento (defensa en profundidad)** y de **escala a futuro**, no fallas abiertas. Confianza global del diagnóstico: **0.85**.

Prioridades: (1) 2FA en las cuentas de administración, (2) cabeceras de seguridad (CSP) en Netlify, (3) escape de comilla simple + validación de esquema de URL en el front, (4) índices en claves foráneas para rendimiento a escala, (5) revisar lectura/listado público del bucket de previews.

---

## 1. Lo que está bien (fortalezas confirmadas)

- **Arquitectura de acceso (confianza 0.95).** RLS activada en todas las tablas sin policies: nadie toca las tablas directo. Todo pasa por funciones `api_*` `SECURITY DEFINER` con `search_path=public` fijo (endurecido en v29). Es el patrón recomendado.
- **Aislamiento entre clientes (confianza 0.9).** Verificado en el servidor: `api_get_plan` rechaza si el token de un cliente pide otro `client_id`; `api_add_comment` valida que la publicación pertenezca al cliente del token. Un cliente no puede ver ni tocar datos de otro.
- **Tokens de alta entropía (confianza 0.9).** 64 caracteres hex (dos UUID concatenados). Fuerza bruta inviable. Revocables y con flag `active`.
- **Clave expuesta correcta (confianza 0.95).** En el front está la *publishable key* (`sb_publishable_…`), que es la que corresponde exponer. La service key no está en el cliente.
- **Subida a storage cerrada a anónimos (confianza 0.9).** La subida anónima al bucket se eliminó (v2). Solo miembros autenticados con Google pueden subir previews.
- **Permisos mínimos (confianza 0.9).** Se revocó `execute` de todo a `anon`/`authenticated` y se habilitó solo la lista blanca de `api_*`. Los helpers internos (`_*`) quedaron sin acceso público (v29/v29b).
- **Sin XSS por comentarios (confianza 0.85).** El texto de usuario se escapa y la linkificación solo reconoce `http(s)://` (no `javascript:`). Un cliente no puede inyectar scripts por comentarios.
- **Realtime eficiente (confianza 0.85).** Un solo canal por mes, "ping" sin datos + refetch por RPC segura, limpieza con `removeChannel`, y polling de respaldo de 12s solo con la pestaña visible.
- **Caché corregida (v57).** `_headers` con `no-cache` en `index.html` evita que queden versiones viejas pegadas (causa del bug que se vio).

---

## 2. Hallazgos de ciberseguridad (endurecimiento)

### A. `esc()` no escapa la comilla simple (')  — severidad MEDIA · confianza 0.8
La función de escape cubre `& < > "` pero no `'`. En los pocos lugares donde se arma JS en línea con datos (`onclick="fn('${esc(x)}')"`) o CSS `url('${esc(u)}')`, un valor con comilla simple puede romper el literal e inyectar código.
- Campos afectados: `drive_link`, email de miembro, URL de avatar — **todos los carga el equipo**, no los clientes. No es explotable por un cliente.
- Exposición real: baja hoy, pero es el vector de inyección más concreto.
- Fix: (1) agregar escape de `'` a `esc`; (2) para URLs usadas como `href`, pasar por un `safeUrl()` que solo permita `http/https`; (3) idealmente, mover esos `onclick` con datos a `data-*` + listeners.

### B. `href` sin validar esquema — severidad MEDIA · confianza 0.8
`drive_url` y `drive_link` se vuelcan directo a `href`. Un `javascript:…` ejecutaría al hacer clic. Entrada solo del equipo. `safeUrl()` lo cierra. (En `src` de imagen/video no ejecuta, así que ahí el riesgo es nulo.)

### C. Bucket `previews` público y listable — severidad MEDIA · confianza 0.85
El bucket permite lectura pública y **listado** de archivos (lo marca el advisor de Supabase). Cualquiera podría enumerar y ver previews (diseños de clientes). Es confidencialidad de contenido, no de datos de cuenta.
- Tensión: la vista del cliente entra como rol anónimo de Supabase y hoy depende de la lectura pública.
- Opciones: quitar el listado amplio manteniendo lectura por ruta, o migrar a *signed URLs* (más trabajo). Mínimo recomendado: desactivar el listado del bucket.

### D. Tokens en la URL (`?acceso=…`) — severidad BAJA/MEDIA · confianza 0.8
Los links de cliente llevan el token en la URL: queda en historial del navegador y posibles logs. Es inherente al modelo de "compartir por link". Mitigaciones ya presentes: `rel="noopener"`, posibilidad de revocar/regenerar. Recomendación: tratarlos como sensibles (el recordatorio ya empuja a compartir solo por el botón oficial) y revocar los que se filtren.

### E. Sin límite de tasa (rate limiting) a nivel app — severidad BAJA · confianza 0.7
No hay throttling propio sobre las RPC. Supabase aplica límites por plan, pero con un token válido se podría abusar dentro de su alcance. Riesgo acotado por la alta entropía del token. A futuro: throttling por token si se vuelve público el uso.

### F. Suplantación de nombre de autor — severidad BAJA · confianza 0.8
El cliente envía `author_name` desde su `localStorage`; podría poner cualquier nombre. Es solo texto de display dentro de su propio cliente. Impacto mínimo.

### G. 2FA en cuentas de administración — severidad ALTA (operativa) · confianza 0.75
`ACCESOS.md` marca como pendiente el 2FA obligatorio en Google Workspace, Supabase y Netlify. **La vía más probable de un compromiso real es el robo de credenciales de admin**, no el código. Recomendación fuerte: 2FA/passkeys obligatorio en esas tres cuentas. Es el cambio de mayor retorno de seguridad.

### H. Faltan cabeceras de seguridad (CSP, etc.) — severidad MEDIA · confianza 0.8
No hay `Content-Security-Policy` ni cabeceras de endurecimiento. Agregarlas en el `_headers` de Netlify da defensa en profundidad y **reduce el impacto de A/B** aunque algo se cuele:
- `Content-Security-Policy` (limitar orígenes de scripts a self + CDN de Supabase/fuentes)
- `X-Content-Type-Options: nosniff`
- `Referrer-Policy: strict-origin-when-cross-origin` (evita filtrar el `?acceso` por referrer)
- `X-Frame-Options: DENY` (anti-clickjacking)
- `Strict-Transport-Security` (HTTPS forzado)

---

## 3. Hallazgos de rendimiento

### P1. Índices faltantes en claves foráneas — severidad MEDIA (a escala) · confianza 0.8
`shares.token` sí está indexado (es `unique`) y `plans`/`pieces` tienen índices compuestos útiles. Pero faltan índices en:
- `comments(publication_id)`
- `publications(plan_id)`
- `status_history(publication_id)`

`api_get_plan` y `api_bootstrap` recorren estas tablas por esas columnas. Hoy con el volumen actual el impacto es tolerable, pero a medida que crezcan las publicaciones se nota. Es un arreglo seguro (solo agrega índices, no toca datos). Recomiendo también correr el **Performance Advisor** de Supabase para confirmar.

### P2. `api_bootstrap` trae todo de una — severidad BAJA · confianza 0.75
Para el equipo arma en una query todos los clientes + meses + conteos por estado. Con 12 clientes va bien; a mucha más escala conviene *lazy-load* de meses por cliente. No urgente.

### P3. Carga de previews desde Google Drive — severidad BAJA · confianza 0.6
Las miniaturas vía Drive dependen de la latencia y permisos de Drive. Para fiabilidad, lo más robusto es subir el archivo al bucket (ya soportado) en vez de depender de links de Drive.

### Fortalezas de rendimiento
Single-file sin build (carga rápida), render local-first (evita refetch completo en cada acción), realtime liviano y caché ya corregida (v57).

---

## 4. Plan de acción priorizado

| # | Acción | Tipo | Severidad | Esfuerzo |
|---|--------|------|-----------|----------|
| 1 | 2FA/passkeys obligatorio en Google, Supabase y Netlify | Operativo | Alta | Bajo |
| 2 | Cabeceras de seguridad (CSP + 4 más) en `_headers` | Front/infra | Media | Bajo |
| 3 | `esc()` + comilla simple y `safeUrl()` para `href` | Front | Media | Bajo |
| 4 | Migración de índices (comments, publications, status_history) | DB | Media | Bajo |
| 5 | Desactivar listado público del bucket `previews` | DB/storage | Media | Bajo |
| 6 | Correr Performance Advisor y revisar sugerencias | DB | Baja | Bajo |
| 7 | (Futuro) rate limiting por token y lazy-load de meses | Ambos | Baja | Medio |

Ninguno es un incendio. 1–5 son "quick wins" de bajo esfuerzo que llevan el sistema de "sólido" a "muy endurecido".

## Caveats
- No se ejecutó un pentest dinámico ni fuzzing; es una revisión de código y configuración.
- El estado real de las policies de storage y los índices conviene confirmarlo en vivo (SQL editor / advisors) antes de aplicar cambios.
- La confianza de cada punto está indicada; los de confianza <0.8 merecen verificación puntual.
