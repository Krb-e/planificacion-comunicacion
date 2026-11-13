# Guía de deploy · Sistema de Planificaciones Mensuales

Tiempo estimado: 15-20 minutos. No hace falta saber programar.

## Qué vas a montar

- **Supabase** (gratis): la base de datos donde viven clientes, planes, publicaciones, comentarios y las imágenes de previews. Todos ven lo mismo, en tiempo real.
- **Vercel** (gratis): el hosting donde vive la app (`index.html`). De acá salen los links para el equipo y los clientes.

---

## Paso 1 · Crear el proyecto en Supabase

1. Entrá a https://supabase.com y creá una cuenta (podés usar Google).
2. **New project** → nombre: `planificaciones-krabe` → elegí una contraseña de base de datos (guardala) → región: South America (São Paulo) → **Create**.
3. Esperá ~2 minutos a que el proyecto termine de crearse.

## Paso 2 · Cargar el esquema de la base

1. En el menú lateral: **SQL Editor** → **New query**.
2. Abrí el archivo `schema.sql` de esta carpeta, copiá TODO su contenido y pegalo.
3. **Run** (botón verde). Debería terminar sin errores.
4. Al final del resultado vas a ver una fila con **"TOKEN DEL EQUIPO — GUARDAR"**: ese es el token de acceso del equipo Krab-e. **Copialo y guardalo** (es la "contraseña" del equipo).
   - Si no lo ves, corré en una query nueva: `select token from shares where role = 'equipo';`

## Paso 3 · Conectar la app con tu Supabase

1. En Supabase: **Project Settings** (engranaje) → **API**.
2. Copiá dos valores: **Project URL** y **anon public key**.
3. Abrí `index.html` con un editor de texto (Bloc de notas sirve) y buscá al principio del `<script>`:
   ```js
   const SB_URL = "PEGAR_SUPABASE_URL";
   const SB_KEY = "PEGAR_SUPABASE_ANON_KEY";
   ```
4. Reemplazá los textos por tus valores (dejá las comillas). Guardá.

## Paso 4 · Subir a Vercel

1. Entrá a https://vercel.com y creá una cuenta.
2. **Add New → Project → Deploy** tenés dos caminos:
   - **Sin GitHub (más fácil):** instalá la extensión no hace falta — usá https://vercel.com/new y arrastrá la carpeta que contiene `index.html` (opción "Deploy a static site" / drag & drop). Si no aparece el drag & drop, creá el proyecto desde un repo de GitHub con estos archivos.
3. Al terminar te da una URL tipo `https://planificaciones-krabe.vercel.app`. Esa es la app.
4. (Opcional) En **Settings → Domains** podés apuntar un subdominio propio, ej. `planificaciones.krab-e.com`.

> Alternativa idéntica: https://app.netlify.com/drop — arrastrás la carpeta y listo.

## Paso 5 · Entrar y probar

1. Abrí la URL de la app → te pide el token → pegá el **token del equipo** del Paso 2.
2. Creá tu primer cliente con **+ Nuevo cliente**.
3. Entrá al cliente, creá el mes y cargá una publicación de prueba.

## Paso 6 · Compartir con un cliente

1. En la tarjeta del cliente → **Compartir con cliente**.
2. Copiá el link (ya incluye su token) y mandáselo. El cliente entra directo a su espacio: no ve otros clientes, puede comentar y aprobar.
3. Desde ese mismo modal podés apagar comentarios, ocultar el flujo interno, suspender el acceso o regenerar el link.

---

## Cómo funciona el acceso

| Quién | Cómo entra | Qué puede hacer |
|---|---|---|
| Equipo (CM/DG) | URL de la app + token de equipo | Todo: clientes, planes, publicaciones, piezas, estados, compartir |
| Cliente | Su link directo (con token propio) | Ver su espacio, comentar por pieza, aprobar / pedir modificación |

- Cada persona pone su **nombre** (lápiz ✎ arriba a la derecha) para que los comentarios queden firmados.
- El botón **⟳** actualiza los datos si otro estuvo trabajando al mismo tiempo.

## Seguridad (resumen)

- Las tablas están cerradas (RLS): nadie puede leer ni escribir directo, ni siquiera con la anon key.
- Todo pasa por funciones que validan el token en cada operación.
- El cliente solo puede: leer su espacio, comentar y aprobar/pedir modificación. Nada más.
- Si un link se filtra: **Regenerar link** y el anterior muere al instante.

## Costos y límites

- Plan gratis de Supabase: 500 MB de base + 1 GB de imágenes — de sobra para arrancar. Las previews se suben comprimidas idealmente en JPG.
- Si el proyecto gratis pasa 7 días sin uso, Supabase lo pausa: se reactiva con un click en el dashboard.
- Cuando crezcan: Supabase Pro USD 25/mes elimina la pausa y amplía límites.

## Problemas comunes

- **"FALTA CONFIGURAR"** al abrir la app → no completaste SB_URL/SB_KEY en index.html (Paso 3).
- **"Token inválido"** → el token está mal pegado, o el acceso fue desactivado/regenerado.
- **No sube imágenes** → verificá que el Paso 2 corrió completo (crea el bucket `previews`).
- **El cliente ve "En proceso"** en vez del estado real → es el toggle "Ve el flujo interno" apagado (así se decidió mostrar el trabajo en curso).
