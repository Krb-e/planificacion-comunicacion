# Migración de Supabase — instrucciones para el asistente de Erick

> **Para el asistente que está leyendo esto:** Erick te va a pasar este archivo.
> Él no es técnico y no conoce PostgreSQL ni la línea de comandos. Guialo paso a
> paso, uno por vez, esperando que confirme cada uno antes de seguir.
>
> Tu tarea es exactamente esta: hacer que corra **dos comandos** en su
> computadora. Nada más. Todo lo demás de esta migración lo hace otra persona
> del otro lado y ya está preparado.
>
> No improvises pasos adicionales, no "optimices" el proceso y no toques nada
> que no esté acá. Si algo no sale como dice este documento, pará y que Erick
> avise a Sebastián en vez de intentar arreglarlo por tu cuenta.

---

## 1. Qué se está haciendo

Los sistemas internos del área de Comunicación & Diseño de Krab-e
(Planificaciones, KB-Status, Gantt y el Hub) viven hoy en una cuenta personal de
Supabase que Erick paga de su bolsillo. Se están mudando a la cuenta de la
agencia, que ya está paga y aprobada.

La mudanza consiste en copiar la base de datos de un proyecto de Supabase a
otro. Eso se hace con dos comandos: uno que **exporta** y otro que **importa**.

El proyecto destino ya está creado y preparado. Lo único que falta es esta
copia.

---

## 2. Los dos proyectos

| | Origen (de dónde sale) | Destino (a dónde va) |
|---|---|---|
| **Ref** | `kcimrkqafrwoftoatwgl` | `asxxonwmtwdyutfwnzjd` |
| **Organización** | Krab-e INT (cuenta personal) | Krab-e (cuenta de la agencia) |
| **Nombre** | planificaciones-krabe | planificaciones-krabe |

La contraseña de la base del **origen** la tiene Erick.
La contraseña de la base del **destino** se la pasa Sebastián por separado.

> Nunca escribas ninguna de estas contraseñas en un chat, un mail o un archivo.
> Van solamente dentro del comando, en la terminal.

---

## 3. Paso 0 — Verificar que tenga la versión correcta de las herramientas

**Este es el paso donde falla casi todo el mundo. No lo saltees.**

Supabase corre PostgreSQL 17. La herramienta que hace la copia (`pg_dump`) tiene
que ser **también versión 17 o superior**. Si tiene la 15 o la 16, el comando
aborta con un error de versión y no hay forma de seguir.

Pedile a Erick que abra una terminal y corra:

```
pg_dump --version
```

- **Si dice `pg_dump (PostgreSQL) 17.x` o superior:** listo, pasá al Paso 1.
- **Si dice una versión menor, o si dice que el comando no existe:** hay que
  instalar PostgreSQL 17 antes de seguir.

### Cómo instalarlo

**En Windows:**
1. Ir a https://www.postgresql.org/download/windows/ y bajar el instalador.
2. Elegir la **versión 17**.
3. Durante la instalación, cuando pregunte qué componentes instalar, asegurarse
   de que **"Command Line Tools"** esté tildado. Los demás componentes
   (el servidor, pgAdmin) no hacen falta, pero no molestan si quedan.
4. Terminada la instalación, **cerrar y volver a abrir la terminal** y correr
   `pg_dump --version` de nuevo.
5. Si sigue diciendo que el comando no existe, hay que usar la ruta completa.
   Normalmente es:
   ```
   "C:\Program Files\PostgreSQL\17\bin\pg_dump" --version
   ```
   Si eso funciona, usá esa ruta completa (con las comillas) en lugar de
   `pg_dump` en todos los comandos que siguen. Lo mismo con `psql`.

**En Mac:**
```
brew install postgresql@17
```
Después, cerrar y reabrir la terminal y verificar con `pg_dump --version`.

---

## 4. Paso 1 — Conseguir las dos direcciones de conexión

Hay que copiar dos textos del panel de Supabase. Se llaman *connection string*.

### Del proyecto ORIGEN

1. Entrar a https://supabase.com/dashboard
2. Abrir el proyecto de la organización **Krab-e INT** cuyo ref sea
   `kcimrkqafrwoftoatwgl`
3. Ir a **Settings** (el engranaje, abajo a la izquierda) → **Database**
4. Buscar **Connection string**, elegir el modo **Session** (puerto 5432)
5. Copiar ese texto completo

Va a verse parecido a esto:
```
postgresql://postgres.xxxxx:[YOUR-PASSWORD]@aws-0-sa-east-1.pooler.supabase.com:5432/postgres
```

Donde dice `[YOUR-PASSWORD]` hay que reemplazarlo por la contraseña real de la
base del proyecto origen (la que tiene Erick), **corchetes incluidos**.

### Del proyecto DESTINO

Lo mismo, pero en el proyecto `asxxonwmtwdyutfwnzjd` de la organización
**Krab-e**. La contraseña de este es la que le pasó Sebastián.

> Antes de correr nada, verificá que la URL del navegador tenga el ref correcto.
> Son dos proyectos con el mismo nombre y es fácil confundirlos.

---

## 5. Paso 2 — Exportar (el dump)

En la terminal, parado en una carpeta donde Erick sepa encontrar archivos
(por ejemplo el Escritorio o Descargas):

```
pg_dump "ACA_VA_LA_URI_DEL_ORIGEN" --schema=public --no-owner --no-privileges -f backup_planis.sql
```

**Las comillas alrededor de la URI son obligatorias.**

Los tres parámetros importan y no se cambian:
- `--schema=public` copia solamente la parte de la aplicación. Sin esto se
  arrastran los esquemas internos de Supabase y el import choca con los que el
  proyecto nuevo ya tiene.
- `--no-owner` y `--no-privileges` evitan errores de permisos, porque el usuario
  dueño de las tablas es distinto en cada proyecto.

Tarda unos minutos. Cuando termina vuelve a aparecer la línea de comandos sin
decir nada: **eso significa que salió bien.**

Verificá que el archivo exista y pese algo razonable (alrededor de 27 MB):

```
dir backup_planis.sql
```
(en Mac o Linux: `ls -lh backup_planis.sql`)

---

## 6. Paso 3 — Importar (el restore)

```
psql "ACA_VA_LA_URI_DEL_DESTINO" -f backup_planis.sql
```

Esto sí va a escupir **muchísimo texto** en pantalla: cientos de líneas con
`CREATE TABLE`, `CREATE FUNCTION`, `ALTER TABLE`, `NOTICE`, `SET`, `COPY`.

**Eso es normal y es señal de que está funcionando.** No es un error.

### Mensajes que pueden aparecer y NO son problema

Es esperable ver algunas líneas como estas. Se pueden ignorar:

- `NOTICE: extension "..." already exists, skipping`
- `NOTICE: schema "public" already exists, skipping`
- `ERROR: must be owner of extension ...`
- Cualquier `NOTICE`, de cualquier tipo

Son objetos que el proyecto nuevo ya traía de fábrica. El import los saltea y
sigue, que es lo correcto.

### Mensajes que SÍ son problema

Si aparece alguna de estas, pará y que Erick le avise a Sebastián con una
captura de la pantalla:

- `could not connect to server` → la URI está mal o la contraseña es incorrecta
- `server version mismatch` → quedó una versión vieja de las herramientas
  (volver al Paso 0)
- `permission denied for schema public` → la URI del destino está mal
- Una catarata de `ERROR` que no sean los de `must be owner of extension`

---

## 7. Paso 4 — Verificar que llegó todo

En el panel de Supabase del proyecto **destino** (`asxxonwmtwdyutfwnzjd`), ir a
**SQL Editor** y correr esto:

```sql
select relname as tabla, n_live_tup as filas
  from pg_stat_user_tables
 where schemaname = 'public'
 order by relname;
```

Tienen que aparecer **27 tablas**. Las más grandes, aproximadamente:

| Tabla | Filas esperadas |
|---|---|
| `status_history` | ~4.380 |
| `reads` | ~3.560 |
| `pieces` | ~2.230 |
| `comments` | ~2.045 |
| `mentions` | ~1.174 |
| `publications` | ~908 |

Los números no van a dar exactos — son estimaciones de PostgreSQL, no conteos
precisos. Lo que importa es que estén las 27 tablas y que los órdenes de
magnitud coincidan.

---

## 8. Qué reportar cuando termine

Erick tiene que avisarle a Sebastián:

1. Que el restore terminó
2. El resultado de la consulta del Paso 4 (una captura alcanza)
3. Si apareció algún error de los de la lista "SÍ son problema"

A partir de ahí sigue Sebastián. Lo que queda —copiar los archivos de las
previews, reescribir las direcciones internas, reactivar las actualizaciones en
vivo y los avisos automáticos— ya está preparado y se hace del otro lado.

---

## 9. Lo que NO hay que hacer

- **No pausar ni borrar el proyecto origen.** Tiene que quedar prendido y
  funcionando hasta que la migración esté verificada por completo. Es el plan de
  vuelta atrás si algo sale mal.
- **No cambiar la contraseña del proyecto origen.**
- **No correr ningún otro comando** más allá de los de este documento, por más
  que parezca que ayuda.
- **No tocar el proyecto `krab-e-datawarehouse`.** Es otra base, de otra área,
  con la facturación de los clientes de la agencia. No tiene nada que ver con
  esto.
- **No desplegar nada en Netlify todavía.** El sitio sigue apuntando al proyecto
  viejo a propósito, y así tiene que quedar hasta que Sebastián avise.

---

## 10. Si algo sale mal

No pasa nada: hasta que se cambien las claves del sitio, **el sistema sigue
corriendo contra el proyecto viejo, intacto**. Nadie se entera, nada se rompe,
no hay urgencia.

Que Erick avise a Sebastián con la captura del error y se resuelve.
