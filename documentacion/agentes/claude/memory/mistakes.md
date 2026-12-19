## 📄 `mistakes.md`

Tus “antipatrones detectados”.

# 💣 Mistakes

## TIPOS DE INPUT DE DOMINIO EN APPLICATION/

Error: colocar tipos como `RegistrarCompraAnimalInput` en `application/actions/` siguiendo
la analogía de las proyecciones de salida (`AnimalListItem` en `application/queries/`).

Solución: los tipos de **input para operaciones de dominio** van siempre en `domain/types.ts`.
`infrastructure/mapper.ts` los necesita para los mappers de escritura, e `infrastructure/`
solo puede importar de `domain/` — no de `application/`.

Las proyecciones de salida (`AnimalListItem`, `AnimalDetail`) sí pueden vivir en `application/`
porque solo las consume `ui/`, nunca `infrastructure/`.

Regla: si `infrastructure/mapper.ts` necesita el tipo → `domain/`. Si solo lo necesita la UI → `application/`.

---

## TAILWIND V4 + TURBOPACK: @source PATHS Y CLASES DE PADDING

**Síntoma recurrente:** las clases de padding de campos de formulario (`px-3.5`, `py-2.5`, etc.)
desaparecen visualmente después de reiniciar el servidor o añadir componentes shadcn.

**Causa:** En Next.js 16 con Turbopack, `@source` puede resolver paths relativos a la raíz
del proyecto en lugar del archivo CSS. Con `@source "../components/**/*.tsx"` desde
`styles/globals.css`, Turbopack buscaba **fuera del proyecto** y no encontraba nada.

**Solución establecida en `styles/globals.css` — NO modificar sin entender:**
```css
/* Rutas con ../ (PostCSS) y sin ../ (Turbopack) para cubrir ambas interpretaciones */
@source "../app/**/*.{tsx,ts}";
@source "../components/**/*.{tsx,ts}";
@source "../modules/**/*.{tsx,ts}";
@source "app/**/*.{tsx,ts}";
@source "components/**/*.{tsx,ts}";
@source "modules/**/*.{tsx,ts}";
/* Salvaguarda definitiva — estas clases se generan SIEMPRE */
@source inline("px-3.5 py-2.5 pr-2.5 pl-3.5 py-3 shadow-sm");
```

**Regla:** cuando se añadan nuevas clases de formulario que no aparezcan en el CSS generado,
añadirlas al `@source inline(...)`. No depender solo del escaneo de archivos.

**Si vuelve a romperse:** verificar que `styles/globals.css` tiene las 7 líneas de @source
intactas. El CLI de shadcn (`npx shadcn add`) puede regenerar componentes con padding incorrecto
(`h-8 px-2.5 py-1`) — tras cada `shadcn add`, revisar `input.tsx`, `select.tsx`, `textarea.tsx`.

---

## NULL VS UNDEFINED EN ARGS OPCIONALES DE RPC

**Síntoma:** TypeScript error `Type 'null' is not assignable to type 'string | undefined'`
al pasar args opcionales a `.rpc()`.

**Causa:** Los tipos generados por `supabase gen types` representan parámetros opcionales
como `param?: string` (es decir, `string | undefined`), nunca como `string | null`.
Los mappers que usaban `campo ?? null` producen `null`, que es incompatible.

**Solución:** En los mappers de args de RPC, usar `?? undefined` en lugar de `?? null`
para campos opcionales:

```ts
// ❌ Incorrecto
p_crotal: input.crotal ?? null     // null no es undefined

// ✅ Correcto
p_crotal: input.crotal ?? undefined
```

**Regla:** reservar `null` para campos de dominio que la DB acepta como NULL.
Usar `undefined` para parámetros opcionales de funciones TypeScript/RPC.

---

## CREATE OR REPLACE EN POSTGRES CON FIRMA DISTINTA CREA OVERLOAD

**Síntoma:** error "could not choose the best candidate function" al llamar a una función RPC
después de añadirle parámetros con `CREATE OR REPLACE FUNCTION`.

**Causa:** en Postgres, `CREATE OR REPLACE` solo reemplaza la función si la lista de tipos de
parámetros es idéntica a la definición existente. Si cambia la firma (por ejemplo, añadir
`p_fecha_prevista_parto DATE DEFAULT NULL`), Postgres crea una segunda sobrecarga en lugar de
sustituir la anterior. El cliente tiene entonces dos candidatos y no sabe cuál elegir.

**Solución:** antes de recrear una función cuya firma cambia, añadir un `DROP FUNCTION IF EXISTS`
explícito con la firma antigua:

```sql
-- Eliminar la firma anterior para evitar ambigüedad de overloads
DROP FUNCTION IF EXISTS nombre_funcion(uuid, date, uuid, text);

CREATE OR REPLACE FUNCTION nombre_funcion(
  p_animal_id UUID,
  p_fecha     DATE,
  p_ciclo_id  UUID    DEFAULT NULL,
  p_nuevo_param DATE  DEFAULT NULL,
  ...
) ...
```

**Regla:** cuando una migración modifique la firma de un RPC existente (añadir, eliminar o
reordenar parámetros), siempre incluir el DROP de la firma antigua **en la misma migración**,
antes del CREATE OR REPLACE. No en una migración separada posterior.
Visto en PRD008: `registrar_confirmacion_gestacion` v1 → v2.
Repetido en PRD014: `registrar_compra_animal` al añadir `p_ubicacion_id` — el DROP se hizo
en migración separada `20260907200957`, lo que requirió un reset adicional.

---

## LÓGICA EN FRONTEND

Error: validar estado en React
Solución: mover a backend

## DUPLICACIÓN BACKEND/DB

Error: misma lógica en ambos
Solución: backend único punto de decisión

---

## TIMESTAMP VS DATE EN COLUMNAS DE EVENTOS

**Síntoma:** `RangeError: Invalid Date` al intentar llamar `.toISOString()` sobre una Date construida
desde `isoStringToDate` con una cadena como `'2026-07-15T10:30:00+00:00'`.

**Causa:** `eventos.fecha` está definida como `TIMESTAMP NOT NULL` en la migración, no como `DATE`.
Supabase devuelve el valor como `'2026-07-15T10:30:00+00:00'`. La función `isoStringToDate` hacía
`.split('-').map(Number)` directamente, produciendo el tercer elemento `'15T10:30:00+00:00'` → NaN.

**Solución:** siempre usar `.slice(0, 10)` antes de parsear para aislar la parte `YYYY-MM-DD`:

```ts
export function isoStringToDate(iso: string): Date {
  const [y, m, d] = iso.slice(0, 10).split('-').map(Number)
  return new Date(y, m - 1, d)
}
```

**Regla:** antes de parsear cualquier campo de fecha desde Supabase, verificar en la migración si
la columna es `DATE` o `TIMESTAMP`. Nunca asumir que la cadena viene en formato `YYYY-MM-DD`.
La utilidad `isoStringToDate` ya incorpora este fix — usarla siempre en lugar de `new Date(string)`.

---

## DATEPICKER: startMonth NO ES minDate

**Síntoma:** el dropdown de año del DatePicker muestra solo el rango desde el año de `minDate`
hasta unos pocos años después, haciendo que el selector parezca roto cuando `minDate` es reciente.

**Causa:** `startMonth` en react-day-picker es el límite de **navegación**, no el mes inicial
mostrado. Si se pasa `minDate` (ej. julio 2026) como `startMonth`, el dropdown de año solo muestra
2026-2028 en lugar del rango completo.

**Solución:** `startMonth` debe ser siempre `new Date(FROM_YEAR, 0)` (año 2000, enero). La
restricción real de mínimo va en `disabled`, no en `startMonth`:

```tsx
const startMonth = new Date(FROM_YEAR, 0)   // SIEMPRE — nunca usar minDate aquí
```

**Regla:** `startMonth` = inicio del rango de navegación (2000). `minDate` = restricción de
selección → va en la función `disabled`. Son conceptos distintos; no mezclarlos.

---

## DATEPICKER: `disabled` como función, no como array de objetos

**Síntoma:** las fechas anteriores a `minDate` no quedan deshabilitadas visualmente; el usuario
puede seleccionarlas sin restricción.

**Causa:** con `captionLayout="dropdown"`, el matcher de objeto `[{ before: minDate }, { after: maxDate }]`
no funciona de forma fiable en react-day-picker.

**Solución:** usar una función matcher en lugar de array de objetos:

```tsx
disabled={(date: Date) => {
  if (maxDate && date > maxDate) return true
  if (minDate && date < minDate) return true
  return false
}}
```

**Regla:** con `captionLayout="dropdown"` usar siempre función `(date: Date) => boolean`
para `disabled`. El array de matchers de objeto no es fiable en este modo.

---

## CICLO RECIÉN ABIERTO SIN EVENTOS → getLastEventoFechaForCiclo DEVUELVE null

**Síntoma:** para animales con ciclo abierto pero sin eventos (ej. ciclo vacía recién creado
tras machorra o parto), `minDate` llega como `undefined` al DatePicker y no hay restricción
de fecha mínima.

**Causa:** `getLastEventoFechaForCiclo` devuelve `null` cuando el ciclo no tiene eventos
registrados aún (MAX sobre tabla vacía = NULL en Postgres).

**Solución aplicada en PRD013:** `getCicloAbiertoParaFicha` combina ciclo + last evento en una
sola query SQL con `COALESCE(MAX(e.fecha), c.fecha_inicio)`, eliminando el problema de raíz.
El fallback ya no es responsabilidad del caller sino de la query.

**Regla:** cualquier query que calcule MAX/MIN sobre eventos de un ciclo puede devolver null
para ciclos recién abiertos. Manejar con `COALESCE(MAX(...), fecha_inicio)` en SQL,
o con fallback explícito en TypeScript si la query no se puede modificar.

---

## DOS COPIAS DE LOS TIPOS GENERADOS POR SUPABASE

**Síntoma:** `DbRow<'nueva_tabla'>` o una llamada `supabase.rpc(...)` fallan en TypeScript aunque la
tabla o el parámetro ya existen en la BD, porque uno de los dos archivos de tipos está desactualizado.

**Causa:** el proyecto tiene dos archivos con los tipos generados de Supabase:
- `types/supabase.ts`, usado por `lib/supabase/`;
- `modules/shared/db/database.types.ts`, usado por `modules/shared/db/` (helpers `DbRow<T>`, cliente).

Si se regenera solo uno, divergen.

**Solución vigente:** los dos son copias completas e idénticas, generadas a la vez por el script
`db:types` de `package.json` (`supabase gen types … | tee database.types.ts > supabase.ts`).
Tras cualquier migración que cambie el esquema o la firma de una RPC:

```bash
npm run db:types
cmp -s modules/shared/db/database.types.ts types/supabase.ts && echo "idénticos"
npx tsc --noEmit
```

Nunca editar a mano ninguno de los dos ni regenerar solo uno con `supabase gen types` directamente.

(Antes se describía aquí como solución un re-export de una línea en `database.types.ts`; no es lo que
se aplica. El script mantiene las dos copias sincronizadas, que es lo que evita la divergencia.)

**Error a evitar:** definir tipos de fila a mano en `infrastructure/mapper.ts` para esquivar un archivo
desactualizado en lugar de usar `DbRow<T>`. Introduce type drift silencioso: los cambios de esquema
dejan de dar error en TypeScript.

---

## FOR LOOP EN CLIENTE PARA OPERACIONES MULTI-ENTIDAD

**Síntoma:** una operación de usuario que afecta a N entidades se implementa como un `for` loop
que llama N veces al RPC/action de la unidad individual. Si la iteración K falla, las K-1 previas
ya han quedado persistidas sin rollback.

**Causa:** operar a nivel de "unidad individual" cuando la acción del usuario es semánticamente
atómica sobre un grupo.

**Solución:** un único RPC en Postgres que recibe el array de ids y envuelve todas las N operaciones en una única transacción.
El caller pasa el array completo; si alguna falla, Postgres hace rollback de todo.

**Ejemplo concreto (PRD013-fix):**
- ❌ `for (const criaId of criaIds) await supabase.rpc('registrar_destete', { p_cria_id })`
- ✅ `await supabase.rpc('registrar_destete_crias', { p_cria_ids: criaIds })`

**Regla:** cuando el usuario realiza una acción sobre N elementos del mismo tipo en una misma
pantalla, la atomicidad debe garantizarse en la capa de base de datos, no en la de aplicación.

---

## MIGRACIONES QUE REDEFINEN FUNCIONES EXISTENTES

Error: al escribir una migration con `CREATE OR REPLACE FUNCTION` para una función ya existente,
copiar la firma/body de la primera migración que definió esa función, sin comprobar si
migraciones posteriores la redefinieron.

**Caso real:** `registrar_parto` fue redefinida 4 veces:
`20260804` (original) → `20260805` → `20260806` → `20260817` (eliminó `p_estado_reproductivo`
y `'lactante'` del enum) → `20260829` (versión actual con validaciones TOCTOU).
Copiar la firma de `20260804` en una nueva migration del 28-sep introdujo el parámetro
`DEFAULT 'lactante'` que ya no era válido, rompiendo `db reset`.

**Regla:** antes de escribir cualquier migration que redefina una función existente:
1. `grep -r "CREATE OR REPLACE FUNCTION nombre_funcion" supabase/migrations/ | sort` para
   encontrar TODAS las migraciones que la tocan, en orden cronológico.
2. Leer la MÁS RECIENTE como base. Nunca la original.
3. Añadir solo el cambio mínimo necesario sobre esa versión.
---

## `toISOString()` PARA FECHAS DE NEGOCIO

**Síntoma:** fechas de negocio con un día menos (fecha prevista de parto, "hoy" en un formulario)
solo en la zona horaria de la explotación, mientras las evals pasan en CI.

**Causa:** `toISOString()` convierte a UTC. En `Europe/Madrid` la medianoche local es el día anterior en
UTC, así que `fecha.toISOString().split('T')[0]` devuelve el día anterior. CI corre en UTC y no lo ve; y
si la eval calcula el valor esperado con el mismo método, tampoco.

**Solución:** para fechas de negocio usar `format(fecha, 'yyyy-MM-dd')` de date-fns (día local).
`toISOString()` solo para instantes (`updated_at`). En las evals, comparar con fechas fijas y forzar
`process.env.TZ = 'Europe/Madrid'` en `beforeAll`.

Casos corregidos: `registrarReubicacionAnimales`, `registrarMachorra`, `ReproductiveProjection`
(fecha prevista de parto), `FormDestete` ("hoy").

---

## Privilegios por defecto de Supabase: `REVOKE ALL` antes de conceder

Supabase concede por defecto a `anon` y `authenticated` **todos** los privilegios sobre las tablas de
`public` (SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER) y EXECUTE sobre las funciones
(a PUBLIC y, en este proyecto, también a `anon` por `20260705000001_grants_public_schema.sql`).
- `TRUNCATE` se salta RLS: una política restrictiva no impide vaciar la tabla.
- Retirar solo INSERT y DELETE deja TRUNCATE.
- Una función nueva hereda EXECUTE para `anon` por los privilegios por defecto.

**Cómo hacerlo:** `REVOKE ALL ON <tabla> FROM anon, authenticated;` y después `GRANT` solo lo necesario.
En funciones: `REVOKE ALL ON FUNCTION … FROM PUBLIC, anon;` y `GRANT EXECUTE … TO authenticated;`.
Comprobar el resultado en `information_schema.role_table_grants` o con `has_table_privilege` /
`has_function_privilege` en un test pgTAP.

---

## Denegar EXECUTE de una función tumba Postgres (supautils)

En la imagen de Postgres de Supabase `17.6.1.104`, una llamada a una función sin permiso de EXECUTE
con `anon`, `authenticated` o `service_role` hacía caer el servidor (fallo de la pista HINT de
`supautils`). Corregido en imágenes recientes (comprobado en 17.12).

**Lecciones:**
- Si el servidor local se cae ("server closed the connection unexpectedly"), comprobar primero la
  versión de la imagen (`select version()`) y si `supabase/.temp/postgres-version` la está fijando.
  `supabase link` escribe ahí la versión del proyecto remoto.
- Para aislar un fallo de una extensión, repetir la prueba con un rol propio que no esté en la
  configuración de la extensión (aquí, `supautils.hint_roles`).
- No resolver un fallo de plataforma relajando la seguridad (conceder EXECUTE para evitarlo) sin
  comprobar antes si una versión más reciente ya lo corrige.

---

## `supabase link` fija las versiones de TODOS los servicios locales, no solo Postgres

`supabase link` escribe en `supabase/.temp/` las versiones del proyecto remoto: `postgres-version`,
`storage-version`, `gotrue-version`, `rest-version`… y el CLI arranca los contenedores locales con
ellas. Si se cambia solo una (p.ej. se aparta `postgres-version`), los servicios quedan
desalineados.

Caso real (2026-12-19): Postgres 17.12 (esquema de Storage nuevo, con versionado de objetos y sin el
índice único clásico de `storage.objects`) con el Storage antiguo `1.58.17`, todavía fijado. Al subir
el logo, Storage hacía `ON CONFLICT ("name", "bucket_id")` y PostgreSQL respondía `42P10` (no hay
índice único que coincida). `supabase services` mostraba la versión nueva, pero el contenedor en
marcha era el viejo (se ve en `appVersion` de `docker logs supabase_storage_<proyecto>`).

**Cómo evitarlo:** tras cambiar el enlace o los ficheros de `supabase/.temp/`, hacer siempre
`supabase stop` + `supabase start` (los contenedores en marcha no cambian de versión solos). Al
enlazar un proyecto, comprobar que todas las versiones fijadas son recientes, no solo la de Postgres.
