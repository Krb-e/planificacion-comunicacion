# Memoria interna · Planificaciones Mensuales (Krab-e)

_Última actualización: 2026-11-13_

## Aprendizaje crítico (no repetir)
- **Lectura de números con coma/punto:** en el panel de uso de Supabase los valores venían con **coma decimal** (ej. `5,082 GB` = 5 GB; `12,805 GB` = 12 GB), y los leí como separador de miles (5 mil / 12 mil GB). Sobre ese error armé una hipótesis falsa de "cuota de egress reventada 20x".
  - Regla: ante cualquier número con coma/punto, confirmar explícitamente la convención (decimal vs miles) ANTES de concluir, sobre todo si dispara una hipótesis fuerte. Contrastar siempre contra el límite real del plan antes de calificar una métrica como "crítica".
- La cuota real de Supabase (storage, egress, DB) está **holgada dentro del plan Pro**. No había problema de cuota.

## Qué resolvió Codex (13 nov 2026) — para tener presente
- La causa real de las previews rotas era **desincronización base ↔ storage**: piezas cuyo archivo físico ya no está en el bucket `previews` (la fila en `pieces.preview_url` sigue apuntando a un objeto inexistente → "NoSuchKey").
- Deploy en producción quedó en **build v66 (de Codex)**. Ese v66 agrega **compresión de imágenes al subir (canvas/toBlob)** del lado del cliente. NO incluye nada de lo que yo había probado (wsrv/CDN, cacheControl).

## Mis cambios de esta sesión — REVERTIDOS
- Había tocado `App Funcional/index.html` (ruteo de imágenes por wsrv.nl, cacheControl 30d, build→v66) por el diagnóstico equivocado. **Todo revertido**: el workspace quedó en el v65 original limpio (sin kimg/wsrv/cacheControl). Mi v66 **nunca se desplegó**.

## OJO para GitHub / sincronización
- El `index.html` del **workspace está en v65 original**, pero **producción corre el v66 de Codex**. Antes de subir a GitHub hay que traer el fuente real v66 de Codex (no commitear el v65 viejo como si fuera el actual).

## Estado backend verificado (13 nov 2026)
- Cron `status-semanal-lunes`: `0 15 * * 1` (lunes 12:00 ART) — intacto. Tabla `feriados`: 28 cargados.
- Storage bucket `previews`: 2012 objetos. Piezas con preview: 2031; con archivo faltante: 19 (fracción chica; el fix de Codex es del lado de la subida, los huérfanos históricos siguen).

## Trabajo legítimo previo que sigue vigente
- Alertas a Slack por canal de cada cuenta al llegar/exceder presupuesto (gap +4). Migraciones v31/v32.
- Status semanal automático a los canales (lunes 12:00 ART, salta feriados), mes en curso + mes siguiente. Migraciones v33/v33b/v34.
- Botón "Descargar backup" (api_export_backup).
