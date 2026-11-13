# Runbook — Migrar la app de Supabase personal → Supabase de la agencia
Para hacer cuando vuelvas de licencia · Tiempo estimado: 45–90 min · Dificultad: media (con esta guía, manejable)

## Contexto
- **Origen (hoy):** proyecto personal `kcimrkqafrwoftoatwgl` (cuenta personal de Erick).
- **Destino:** organización **"Krab-e"** (plan Pro, ya pago). Ahí creamos un proyecto nuevo.
- **Meta:** mover todo sin romper los links que ya tienen los clientes y sin perder datos.

## Qué puedo hacer yo (Claude) y qué tenés que hacer vos
- **Yo (vía mi conexión a la org de la agencia):** crear el proyecto nuevo, correr todo el esquema + migraciones, verificar, y correr las comprobaciones finales.
- **Vos:** exportar los datos del proyecto personal (requiere la contraseña de tu base, que no la manejo yo), reconfigurar el login de Google, y redeployar el frontend. Te guío en cada paso en vivo.

> Decisión clave: vamos a **preservar los tokens de compartir** (tabla `shares`). Si se preservan, **los links que ya enviaste a clientes siguen funcionando** tal cual. Por eso usamos dump/restore de toda la base, no un re-armado desde cero.

---

## Preparación (10 min)
1. Instalá en tu compu (una sola vez):
   - **PostgreSQL client tools** (trae `pg_dump` y `psql`): en Windows, instalá "PostgreSQL" desde su web y tildá "Command Line Tools".
   - (Opcional) **Supabase CLI** si preferís: https://supabase.com/docs/guides/cli
2. Elegí una **ventana de poca actividad** (ej. noche) para que nadie edite durante el corte.
3. Avisá al equipo: "el sistema va a estar ~1 hora en mantenimiento".

---

## Paso 1 — Crear el proyecto nuevo en la agencia
Opción A (te lo hago yo): decime "creá el proyecto" y lo creo en la org Krab-e vía mi conexión, te paso el nombre y la región (sa-east-1, misma que el datawarehouse).
Opción B (vos): Supabase → org **Krab-e** → **New project** → nombre `planificaciones-krabe` → región South America (São Paulo) → generá y **guardá la contraseña de base** (la vas a necesitar).

Anotá del proyecto nuevo: **Project URL**, **publishable key** (Settings → API) y la **database password**.

---

## Paso 2 — Exportar la base del proyecto personal  [LO HACÉS VOS]
1. En el proyecto **personal**: Settings → Database → **Connection string** → copiá la cadena "URI" (modo *Session*, puerto 5432).
2. En una terminal, exportá todo (esquema + datos) a un archivo:
   ```
   pg_dump "LA_URI_DEL_PROYECTO_PERSONAL" --no-owner --no-privileges -f backup_planis.sql
   ```
   - Te va a pedir la contraseña de base del proyecto personal.
   - Esto crea `backup_planis.sql` con todo: tablas, funciones, datos y tokens.

> Si preferís, hay un camino alternativo por el dashboard, pero `pg_dump` es el más confiable y completo. Te acompaño en vivo si algo no corre.

---

## Paso 3 — Importar en el proyecto nuevo  [LO HACÉS VOS, te guío]
1. Del proyecto **nuevo** (agencia): copiá su **Connection string** (URI, 5432).
2. Importá el backup:
   ```
   psql "LA_URI_DEL_PROYECTO_NUEVO" -f backup_planis.sql
   ```
3. Al terminar, avisame y **yo verifico vía mi conexión** que estén todas las tablas, los clientes, las publicaciones y los tokens (hago un conteo y lo comparamos con el original).

---

## Paso 4 — Copiar los archivos del bucket "previews"  [juntos]
Los archivos subidos (previews/avatares) no viajan en el dump; se copian aparte.
- Camino simple: Supabase CLI
  ```
  supabase storage cp --recursive \
    "ss://previews" "ss://previews" \
    --experimental \
    --source-project kcimrkqafrwoftoatwgl \
    --dest-project NUEVO_PROJECT_REF
  ```
  (Si el comando cambió de sintaxis, lo resolvemos en el momento; alternativa: script con descarga/subida.)
- Camino manual (si son pocos): descargar del bucket viejo y subir al nuevo desde el dashboard.

> Si algún preview no se copia, no se pierde el dato: el equipo puede re-subir esa pieza. Lo importante (texto, estados, comentarios, tokens) ya viajó en el Paso 3.

---

## Paso 5 — Reconfigurar el login con Google  [LO HACÉS VOS]
1. En el proyecto **nuevo**: Authentication → Providers → **Google** → activar.
2. Vas a necesitar el **Client ID** y **Client Secret** de Google (los mismos que usás hoy, o unos nuevos desde Google Cloud Console).
3. En **Google Cloud Console** → Credenciales → tu OAuth client → **Authorized redirect URIs**: agregá la nueva
   `https://NUEVO_PROJECT_REF.supabase.co/auth/v1/callback`
4. Authentication → URL Configuration: poné el **Site URL** = `https://planificaciones-krabe.netlify.app`.

> El equipo no pierde nada: se identifican por email (tabla `team_members`, ya migrada). Solo vuelven a "Entrar con Google" la primera vez.

---

## Paso 6 — Apuntar el frontend al proyecto nuevo  [juntos]
1. En `index.html`, cambiar las dos líneas de config:
   - `SB_URL` → URL del proyecto nuevo
   - `SB_KEY` → publishable key del proyecto nuevo
   (Yo te dejo el `index.html` ya editado y el `site_vNN.zip` listo; vos solo lo arrastrás a Netlify.)
2. Deploy en Netlify (arrastrar el zip).

---

## Paso 7 — Pruebas antes de dar por cerrado  [juntos]
- [ ] Entrar como equipo (Google) y ver los clientes.
- [ ] Abrir un mes y ver publicaciones, piezas, comentarios e historial.
- [ ] Abrir un **link de cliente** ya existente (`?acceso=...`) → tiene que entrar igual que antes.
- [ ] Abrir un **link de fecha puntual** → ídem.
- [ ] Subir una pieza nueva (prueba de storage) y verla.
- [ ] Dejar un comentario y aprobar/pedir cambio.
- [ ] Revisar que las previews viejas se vean.

---

## Paso 8 — Cierre
- Cuando todo esté verificado por 1–2 días, **pausar o borrar** el proyecto personal (así frena cualquier gasto).
- Correr en el proyecto nuevo las mejoras de mantenimiento (los SQL de rendimiento/seguridad) si no quedaron incluidos — yo los corro vía mi conexión al ser de la agencia.
- Actualizar `ACCESOS.md` y la documentación con los datos del proyecto nuevo.

## Rollback (si algo falla)
Como el proyecto personal **no se toca** hasta el Paso 8, si algo sale mal solo revertís el `index.html` a las claves viejas y redeployás: todo vuelve a funcionar como antes. Cero riesgo de pérdida.

## Ventaja extra post-migración
Una vez en la agencia, **yo voy a poder correr los SQL directamente** por mi conexión (hoy no puedo porque el proyecto es personal). O sea, el soporte futuro se vuelve mucho más ágil.
