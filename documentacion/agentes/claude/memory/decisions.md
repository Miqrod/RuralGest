# Decisions

## Un único archivo de tipos generados por Supabase (PRD014)

**Contexto:** el proyecto tenía dos archivos con tipos generados por `supabase gen types`:
- `types/supabase.ts` — salida natural del CLI, usado por `lib/supabase/`
- `modules/shared/db/database.types.ts` — copia completa, usado por `modules/shared/db/helpers.ts`

Mantener dos copias es un antipatrón: basta con no sincronizarlas una vez para que `DbRow<T>`
deje de conocer tablas nuevas, con errores TypeScript difíciles de diagnosticar.

**Decisión:** `database.types.ts` es un re-export de una línea:
```ts
export type { Json, Database } from '@/types/supabase'
```

**Por qué funciona:** el alias `@/` está configurado en `tsconfig.json` como `"./*"` (raíz del
proyecto) y es válido en cualquier archivo, incluyendo `modules/shared/db/helpers.ts`.

**Consecuencias:**
- `supabase gen types typescript --local 2>/dev/null > types/supabase.ts` es el único comando necesario tras cada reset
- `database.types.ts` nunca necesita tocarse manualmente
- `helpers.ts`, `lib/supabase/client.ts` y `server.ts` no cambian sus rutas de import
- Fuente de verdad única: `types/supabase.ts`

---

## es_reproductora y ciclo abierto son dimensiones independientes (PRD011)

`es_reproductora` responde a: ¿puede participar en NUEVOS ciclos reproductivos?
`ciclo abierto` responde a: ¿hay una historia reproductiva actualmente en curso?

Son compatibles sin restricción:
- `es_reproductora = false` + ciclo abierto + `estado_reproductivo = GESTANTE` → válido
- `es_reproductora = false` + ciclo abierto + `estado_reproductivo = LACTANTE` → válido

**Consecuencia**: eliminado el `CHECK chk_estado_reproductivo` (migración
`20260814000000_drop_constraint_chk_estado_reproductivo.sql`), que expresaba
una invariante obsoleta (`es_reproductora=false → estado_reproductivo IS NULL`).

La nueva regla vive en los casos de uso:
- **Cierre de ciclo**: si `es_reproductora=false` al cerrar → `estado_reproductivo=NULL`, sin nuevo ciclo.
- **Cambio a reproductora** (futuro): si no hay ciclo abierto → abrir nuevo ciclo en VACÍA.
- **Cambio a no-reproductora** (futuro): no cierra el ciclo en curso; el ciclo continúa hasta su desenlace.

## Eventos como source of truth

- Los eventos no se editan nunca (`assertEventoNoEditable`)
- Los estados (`estado_vital`, `estado_reproductivo`, etc.) son derivados de eventos, nunca editados directamente
- Las correcciones se hacen creando eventos compensatorios, nunca modificando el histórico

## Backend vs DB

- El backend (capa `application/`) decide la lógica de negocio
- La DB protege la integridad con constraints (`CHECK`, FK, `UNIQUE`)
- No hay lógica compleja en triggers de Postgres

## ~~Workflow Supabase: remote-only sin Docker~~ — SUPERSEDIDO

Ver sección "Supabase local vs remote" más abajo. El proyecto migró a local-first desde PRD002/Tarea 7.

## FK circulares: ALTER TABLE al final

- `animal` referencia `eventos` y `eventos` referencia `animal` (ciclo)
- Solución: crear `animal.evento_creacion_id` y `animal.evento_origen_id` como `UUID NULL` sin FK, añadir las FK con `ALTER TABLE` después de crear `eventos`

## UUIDs fijos para seed jerárquico

- `categoria_financiera` tiene una estructura de árbol (`parent_id`)
- Para el seed, se usan UUIDs predecibles (`00000000-0000-0000-0000-000000000001`, etc.) para poder referenciar `parent_id` dentro del mismo archivo de migración

## Estructura de módulos: Clean Architecture

- Cada submódulo tiene 4 capas: `domain/`, `application/`, `infrastructure/`, `ui/`
- La dependencia fluye hacia adentro: `ui → application → domain`, `infrastructure → domain`
- Los repositorios son funciones Supabase concretas, no interfaces abstractas (una sola fuente de datos)
- El puente ganadero ↔ financiero es explícito en `cross-domain/monetizacion-eventos/`

## Ventas: nunca automáticas

- El sistema nunca crea ventas automáticamente
- El usuario controla explícitamente la creación, agrupación y asociación
- Una venta con transacciones se vuelve inmutable

## Autenticación: sesión larga, rol único, RLS mínima

- `jwt_expiry = 604800` (7 días). La sesión no expira en el uso normal del día a día.
- Un solo rol `authenticated`. Sin roles complejos, sin ownership avanzado, sin multi-tenant.
- RLS habilitada en todas las tablas pero con política `USING (true) WITH CHECK (true)` — protege contra acceso anónimo, la lógica de autorización fina va en `application/`.
- El refresco de sesión lo gestiona automáticamente `proxy.ts` + `@supabase/ssr`.

## proxy.ts (Next.js 16)

- Next.js 16 depreca `middleware.ts` → renombrar a `proxy.ts` y la función de `middleware` a `proxy`.
- La lógica de protección de rutas vive en `proxy.ts`. No añadir lógica entre `createServerClient` y `getUser()`.
- `PUBLIC_PATHS` usa comparación exacta (`includes`), nunca `startsWith` (evita que `/login123` sea tratada como pública).

## Seed de desarrollo vs migraciones

- `supabase/seed.sql` es para datos de desarrollo — se ejecuta con `supabase db reset`, nunca con `supabase db push`.
- Las migraciones son para estructura y catálogos del sistema (datos que van a producción).
- `db reset` borra también `auth.users` → recrear usuario dev con `node scripts/create-dev-user.mjs` tras cada reset.
- UUIDs fijos en seed para poder referenciar FKs dentro del mismo INSERT (mismo patrón que seed_catalogo).

## AnimalListItem como proyección de UI

- La UI nunca recibe `Animal` completo ni `DbRow`. Recibe `AnimalListItem`, definido en `application/`.
- Definir la proyección en el use case (no en el dominio ni en la UI) mantiene el desacoplamiento.
- Si la tabla necesita más o menos campos, solo cambia `AnimalListItem` y el mapeo en el use case.

## Estrategia de entornos (.env)

- `.env.local` es el archivo activo (gitignored). No editar a mano.
- `.env.local.local` contiene las credenciales del Supabase local — está en git porque la anon key es pública.
- `.env.prod` contiene las credenciales de producción — gitignored.
- Cambio de entorno: `npm run env:local` / `npm run env:prod`.

## Transacciones: inmutables

- Las transacciones son hechos históricos, no se editan
- Las correcciones crean nuevas transacciones
- `importe` siempre >= 0; la dirección del dinero la da el campo `tipo` (ingreso/gasto)

## Una proyección por vista

Cada vista define exactamente los campos que necesita. `AnimalListItem` (listado) y `AnimalDetail` (ficha) son proyecciones separadas aunque compartan campos. No existe un tipo de dominio "universal" para la UI.

- Las proyecciones se definen en `application/`, junto al use case que las produce.
- Si la vista cambia de necesidades, solo cambia su proyección y el mapeo en el use case.

## `.maybeSingle()` vs `.single()`

Usar `.maybeSingle()` cuando el registro puede no existir (retorna `null` sin lanzar). Usar `.single()` solo cuando la ausencia del registro es un error del sistema. En páginas de detalle, siempre `.maybeSingle()` + `notFound()` explícito.

## `params` como Promise en Next.js 16

En Next.js 16, `params` en páginas y layouts es `Promise<{...}>` y debe ser awaiteado antes de usarse. Tiparlo como `Promise<{ id: string }>` y hacer `const { id } = await params`.

## Razas: catálogo por especie, no texto libre

- Tabla `raza(id, nombre, especie, activa)` con `UNIQUE(nombre, especie)`.
- FK `animal.raza_id → raza(id) ON DELETE RESTRICT`: no se puede borrar una raza referenciada. La baja se hace con `activa = false`, que la excluye del selector pero preserva el histórico.
- `raza_nombre` se resuelve con un JOIN en el repositorio (`select('*, raza(nombre)')`), no con una consulta separada. Evita N+1 en listados.
- El nombre resuelto viaja como `raza_nombre: string | null` en `Animal`, `AnimalListItem` y `AnimalDetail`. El mapper es el único punto que conoce el JOIN.

## Cabecera de ficha con color de mundo

`AnimalHeader` usa `var(--world-accent-soft)` como fondo y `border-world` como borde para anclar visualmente la ficha al mundo activo (vacuno, porcino…). Este es el patrón para cabeceras de identidad en fichas de entidad.

## `tipo_productivo`: catálogo por especie, FK en animal

`animal.tipo: 'normal' | 'reproductor'` se elimina. En su lugar:
- Tabla `tipo_productivo(id, nombre, especie, activa)` con `UNIQUE(nombre, especie)`.
- FK `animal.tipo_productivo_id → tipo_productivo(id) ON DELETE RESTRICT`.
- Mismo patrón que `raza`: soft-delete con `activa`, `ON DELETE RESTRICT` protege histórico.
- Valores iniciales: vacuno → recría, reproductora, semental, engorde; porcino → recría, reproductora, cebo, verraco.
- El nombre resuelto viaja como `tipo_productivo_nombre: string | null` en proyecciones. El mapper usa `select('*, raza(nombre), tipo_productivo(nombre)')`.
- Los tipos pueden evolucionar per-especie sin cambiar el modelo de `animal`.

## Supabase local vs remote: workflow de migraciones

- `supabase db push` aplica migraciones al **remoto** (producción/staging)
- La app en desarrollo usa el **Supabase local** (puerto 54321), que es una instancia separada
- Para sincronizar el local tras crear nuevas migraciones: `supabase db reset`
  (`db reset` aplica todas las migraciones + seed desde cero en local)
- Consecuencia: si se empuja al remoto pero no se ejecuta `db reset`, el local queda desactualizado
  y las llamadas a RPCs nuevos fallan con "function not found in schema cache"

## Tipos Supabase: siempre generados, nunca manuales

Los tipos de tablas, enums y RPCs se generan automáticamente desde el schema real:
```bash
supabase gen types typescript --local > types/supabase.ts
```
El cliente se tipa con `createServerClient<Database>(...)` y `createBrowserClient<Database>(...)`.
Nunca escribir tipos de DB a mano — se desincronizarían con el schema real.
Regenerar después de cada migración que modifique el schema.

## estado_vital: snapshot derivado, no fuente de verdad

`animal.estado_vital` es un campo de conveniencia que el RPC mantiene sincronizado.
No es la fuente de verdad — los eventos lo son.

- Nunca actualizar `estado_vital` directamente desde UI ni desde Use Case
- Solo el RPC lo modifica, y siempre como último paso después de insertar el evento
- Si el snapshot difiriera de los eventos, los eventos prevalecen (fuente canónica)

## Acciones inline: en la ficha, no en una página separada

Las acciones sobre una entidad (salida de animal, registro de evento, etc.) se implementan
como formularios inline en la ficha de la entidad, dentro de un panel `SeccionAcciones`.
No se navega a una página separada de "registrar X".

Razones: el usuario no pierde el contexto de la ficha, la acción es visible junto a los datos
que la justifican, y `router.refresh()` actualiza los Server Components sin navegación.

## `fecha_prevista_parto` y `dias_restantes`: cálculo y persistencia

`animal.fecha_prevista_parto` es un snapshot derivado que se actualiza mediante RPC cuando se registra una cubrición.

**Cómo se calcula:**
- Vacuno: `fecha_cubricion + 283 días` (duración media de gestación bovina)
- Porcino: `fecha_cubricion + 114 días` (duración media de gestación porcina, regla 3-3-3: 3 meses, 3 semanas, 3 días)
- La especie se obtiene de `animal.especie` en el momento de registrar la cubrición.

**`dias_restantes` NO se persiste.**
- Se calcula en `ReproductiveProjection` como `fecha_prevista_parto - fecha_actual`.
- Persistirlo crearía un valor que envejece: el día siguiente sería incorrecto sin actualizarlo.
- Cualquier componente que lo necesite lo calcula: `differenceInDays(fechaPrevistaParto, new Date())`.

**Invariante:**
- Si `estado_reproductivo = 'gestante'` entonces `fecha_prevista_parto` debe ser no nula.
- Si `estado_reproductivo != 'gestante'` (parto, aborto, etc.) el RPC limpia `fecha_prevista_parto = NULL`.

## `es_reproductora`: flag interno, solo backend

`es_reproductora` es una derivación computada por el backend, nunca expuesta al usuario ni modificable directamente.

- `true` **únicamente** para hembras con `tipo_productivo.nombre = 'Reproductora'`. Cualquier otro caso → `false`.
- El cambio es automático cuando el backend actualiza `tipo_productivo_id`.
- Para machos siempre `false` (el ciclo reproductivo no aplica).
- Objetivo: todas las validaciones reproductivas usan `if (!animal.es_reproductora)` sin interpretar sexo + tipo + estado.
- En el dominio `Animal` el campo existe (es útil en reglas de negocio). En cualquier tipo de input del usuario (`RegistrarCompraAnimalInput`, etc.) nunca aparece.

**Restricción para eventos reproductivos (CUBRICIÓN, PARTO, DESTETE, ABORTO):**
El animal debe cumplir `sexo === 'hembra' && es_reproductora === true`.
Si falla cualquiera de las dos condiciones, el evento se rechaza antes de ejecutar la transición de estado.
Esta validación la implementa `ReproductiveEligibilityRules`.

## `estado_reproductivo` inicial al crear una reproductora

Al registrar la compra de un animal con `tipo_productivo = Reproductora` (→ `es_reproductora = true`),
el RPC `registrar_compra_animal` inicializa `estado_reproductivo = 'vacia'`, nunca `NULL`.

Invariante: `es_reproductora = true` ↔ `estado_reproductivo IS NOT NULL`.
El valor `NULL` significa que el módulo reproductivo no aplica a ese animal.

## Visibilidad contextual de acciones reproductivas en `SeccionAcciones`

Los botones de acción reproductiva se muestran u ocultan según `estado_reproductivo`, no solo según `es_reproductora`.

Reglas actuales (PRD008):
- "Registrar cubrición" → visible cuando `estado_reproductivo ∈ {vacia, cubierta}` (etiqueta cambia a "Registrar nueva cubrición" cuando `cubierta`)
- "Confirmar gestación" → visible cuando `estado_reproductivo ∈ {cubierta, vacia}` (PRD008: ampliado desde solo `cubierta`)
- En estado `gestante` o `lactante` no se muestra ninguna acción reproductiva hasta que el ciclo avance

Cuando "Confirmar gestación" se activa desde `vacia` (sin cubrición previa), el formulario muestra un aviso
informativo y un campo adicional obligatorio de edad gestacional estimada en meses.
La edad gestacional estimada es un dato auxiliar efímero: se usa para calcular `fecha_prevista_parto`
durante el procesamiento del evento y nunca se persiste.

Esto evita que el backend reciba eventos con transiciones inválidas y orienta al usuario sin mensajes de error.

## Ordenación del historial de eventos

Los eventos en `EventosList` se ordenan `fecha DESC` (fecha biológica introducida por el usuario),
con `created_at DESC` como desempate cuando dos eventos comparten la misma fecha.

Limitación aceptada: si el usuario introduce eventos retroactivos el mismo día en orden incorrecto,
el `created_at` puede no reflejar la realidad biológica. Se difiere un `numero_secuencia` hasta que
haya un caso real que lo justifique.

## `tipo_productivo` de crías: Cría → Recría en el destete

Las crías vivas nacidas en un parto reciben `tipo_productivo = 'Cría'` (no 'Recría').
Las crías nacidas muertas siguen con `tipo_productivo = NULL`.

Ciclo de vida del tipo_productivo para animales nacidos internamente:
```
Parto → Cría → (destete) → Recría → (decisión ganadero) → Semental / Reproductora / Engorde / …
```

**Por qué 'Cría' y no 'Recría' desde el nacimiento:**
Permite distinguir en el censo cuántos animales son lactantes (Cría) y cuántos están
estrictamente en fase de recría post-destete (Recría). Son fases productivas distintas.

**Transición automática en el destete:**
El RPC de destete (`registrar_destete` en PRD010; hoy `registrar_destete_crias`) actualiza `tipo_productivo_id` de cada cría
de 'Cría' → 'Recría' como parte de la misma transacción del evento.
Esta es la única transición de tipo_productivo que el sistema realiza automáticamente.
El resto de cambios de tipo_productivo son manuales (decisión del ganadero).

**El catálogo 'Cría' existe para vacuno y porcino.**

**Transiciones manuales (decisión del usuario, 2026-11-07; migration `20261107000000`):**
- **Cría no admite cambios manuales.** Su único cambio (→ Recría) lo hace el destete (`registrar_destete_crias`,
  destete implícito en `registrar_salida_animal`). Toda Cría viva tiene madre y
  vínculo activo, así que siempre puede destetarse: ninguna queda atrapada.
- **Recría nunca es destino de un cambio manual.** Es la fase de transición tras el destete, no un tipo
  "comodín". Una vez el animal pasa a Reproductora / Semental / Engorde, no vuelve.
- **Reactivación permitida:** Engorde → Reproductora / Semental, también para ex-reproductoras (ciclo nuevo
  en VACÍA, historial intacto).
- **Porcino:** Cebo = Engorde, Verraco = Semental.
- **Compra:** `registrar_compra_animal` rechaza Cría como tipo de entrada (sin madre ni vínculo nunca podría
  destetarse → Cría para siempre) y exige coherencia sexo ↔ tipo. Recría sí es un tipo de entrada válido.
- Matriz completa en `documentacion/flujos/reproductivos/cambio_tipo_productivo.md` §4.1.

## Rol del animal en eventos compartidos: "Parto" vs "Nacimiento" / Destete en madre y cría

Los eventos reproductivos pueden asociarse a múltiples animales mediante `evento_animales.rol`.
El `rol` determina cómo se muestra el evento en la ficha de cada animal participante.

**PARTO:**
- Madre (`rol = 'madre'`) → muestra "Parto"
- Cría (`rol = 'cria'`) → muestra "Nacimiento" (el parto le ocurrió a la madre, no a la cría)

Este patrón se implementa en `EventosList`: la descripción del evento depende del `tipo_codigo` Y del `rol` del animal en ese evento. La query `listarEventosDeAnimal` selecciona `rol` de `evento_animales` para que la UI pueda hacer esta distinción.

**DESTETE (implementado en PRD010):**
El RPC de destete (hoy `registrar_destete_crias`) inserta en `evento_animales`:
- La madre con `rol = 'madre'`
- Cada cría destetada con `rol = 'cria'`

El destete aparece en la ficha de ambos animales. El historial de eventos de la madre muestra el crotal y sexo (♂/♀) de cada cría destetada; el historial de la cría muestra el evento de destete con fecha.

## Inferencia del padre en el parto: `macho_id` vs `padre_id`

El sistema necesita conocer al padre de las crías en el momento del parto para asignarlo a `animal.padre_id`.
Existen dos vías para que esa información llegue al ciclo reproductivo, cada una con una clave distinta en `eventos.metadata_json`:

| Clave | Evento | Contexto |
|---|---|---|
| `macho_id` | `CUBRICION` | El macho que cubrió físicamente a la hembra. Se registra en el momento de la cubrición. |
| `padre_id` | `CONFIRMACION_GESTACION` | El padre declarado por el ganadero cuando no existía cubrición previa registrada. Se registra retrospectivamente al confirmar la gestación. |

Las claves son distintas porque representan momentos y contextos distintos:
- `macho_id` es el macho en el acto de cubrición (contexto de `CUBRICION`).
- `padre_id` es el padre conocido identificado a posteriori (contexto de `CONFIRMACION_GESTACION` desde estado `vacia`).

**Regla de prioridad en `getPadreIdFromCiclo`:**
La función busca primero en `CUBRICION` (fuente más fiable: hecho biológico registrado).
Solo si no encuentra nada busca en `CONFIRMACION_GESTACION`.
Nunca deben coexistir ambos en el mismo ciclo (la confirmación directa cierra la posibilidad de añadir cubrición posterior), pero la prioridad queda definida para proteger contra estados corruptos.

**Por qué no usar la misma clave en ambos eventos:**
Usar `macho_id` en CONFIRMACION_GESTACION habría ocultado el origen del dato. Con claves distintas, cualquier consulta directa al evento sabe inmediatamente en qué momento y con qué certeza se conoció al padre.

## PRD010 — `estado_vinculo_materno`: dependencia funcional madre-cría

`animal.estado_vinculo_materno` representa si existe una dependencia funcional activa entre la cría y su madre durante la lactancia. Es un campo derivado, interno y no editable directamente por el usuario.

**Valores y semántica:**
- `NULL` — sin información suficiente. Ocurre en animales anteriores a PRD010 sin historial de parto registrado, o en cualquier animal al que el sistema no puede atribuir con certeza una dependencia funcional.
- `'activo'` — dependencia funcional conocida: la cría está viva, bajo lactación, y el sistema tiene constancia de ello.
- `'finalizado'` — la dependencia ya no existe: la cría fue destetada (→ 'Recría'), vendida o murió antes del destete.

**Diferencia crítica con `madre_id`:**
`madre_id` es genealogía permanente e inmutable. Nunca cambia aunque la cría muera, sea vendida o destetada.
`estado_vinculo_materno` es estado temporal de dependencia funcional. Cambia durante la vida del animal.
Son conceptos distintos y no deben confundirse.

**Reglas de asignación:**
- Cría viva nacida en parto registrado: `ACTIVO`
- Nacido muerto: `FINALIZADO` (nunca existió dependencia funcional)
- Destete: `ACTIVO → FINALIZADO` + tipo_productivo `Cría → Recría`
- Muerte/venta antes del destete: `ACTIVO → FINALIZADO` (la cría permanece como tipo_productivo `Cría`)
- Solo el sistema modifica este campo mediante RPC; nunca la UI directamente

## PRD010 — Regla de continuidad del ciclo reproductivo

El ciclo reproductivo permanece abierto mientras exista al menos una cría que cumpla simultáneamente:
```
tipo_productivo = 'Cría'
AND estado_vital = 'vivo'
AND estado_vinculo_materno = 'activo'
```

Cuando el count de crías que cumplen esa condición llega a **0** (por destete, venta o muerte de la última):
1. El ciclo se cierra: `ciclo_reproductivo.fecha_fin = fecha_evento`, `resultado = 'parto'`
2. Si `madre.es_reproductora = true` → `madre.estado_reproductivo = 'vacia'`

**El cierre del ciclo no genera un evento.** Es una consecuencia derivada, no un hecho biológico registrado. El historial solo contiene hechos reales (PARTO, DESTETE, VENTA, MUERTE).

La misma regla se aplica independientemente del motivo que redujo el count a 0: el mecanismo es idéntico para último destete, última muerte y última venta.

## PRD010 — Patrón de finalización de vínculo por muerte/venta de la cría

El RPC `registrar_salida_animal` se extendió en PRD010 para finalizar el vínculo materno cuando la cría tiene `estado_vinculo_materno = 'activo'`.

**Flujo añadido (paso 4 del RPC, tras actualizar `estado_vital`):**
1. Detecta que `estado_vinculo_materno = 'activo'` AND `madre_id IS NOT NULL` AND `parto_evento_id IS NOT NULL`
2. Actualiza `estado_vinculo_materno = 'finalizado'` en la cría
3. Resuelve `ciclo_id` via `parto_evento_id → eventos.ciclo_id`
4. Cuenta vínculos activos restantes en ese ciclo
5. Si quedan 0: cierra el ciclo y pone la madre en `estado_reproductivo = 'vacia'`

La cría permanece con `tipo_productivo = 'Cría'` (a diferencia del destete, que la promueve a 'Recría'). Biológicamente correcto: murió/vendida antes de ser destetada.

## PRD010 — Backfill conservador de `estado_vinculo_materno`

El backfill **no establece `ACTIVO` indiscriminadamente** en todas las crías vivas existentes.
Solo se infiere ACTIVO cuando hay evidencia suficiente:

| Condición | Valor asignado |
|-----------|---------------|
| `tipo_productivo='Cría'` AND `estado_vital='vivo'` AND `madre_id IS NOT NULL` | `'activo'` |
| `estado_vital IN ('muerto','vendido')` con `tipo_productivo='Cría'` | `'finalizado'` |
| `tipo_productivo='Recría'` (o superior) — ya fue destetada | `'finalizado'` |
| Nacido muerto (`estado_vital='muerto'` desde el parto) | `'finalizado'` |
| Cualquier otro caso sin información suficiente | `NULL` (se conserva la ausencia) |

El principio es que el sistema representa conocimiento, no inventa retrospectivamente información que nunca fue registrada.

## PRD010 — `registrar_destete`: un evento por cría, agrupación en UI

El RPC `registrar_destete` crea **un evento DESTETE por cría** para preservar la fecha individual de destete de cada una (las crías de un mismo parto pueden destetarse en fechas distintas).

La UI agrupa todos los eventos DESTETE de un mismo ciclo en una sola fila del carrusel reproductivo mediante `agruparDestetes()` (en `HistorialCarousel.tsx`):
- El título del grupo muestra la fecha del **último** destete (cuando la madre quedó libre)
- Cada cría conserva su `fecha_destete` individual visible dentro del grupo
- Los símbolos ♂/♀ identifican el sexo de cada cría en el carrusel y en el historial de eventos

Esta agrupación es presentacional y vive exclusivamente en la UI. El modelo de datos mantiene la trazabilidad individual de cada destete.

## PRD013 — Inmutabilidad del `resultado` de ciclo reproductivo

`ciclo_reproductivo.resultado` es un hecho histórico: una vez fijado, no puede sobreescribirse.
Los únicos movimientos válidos son `NULL → valor`. Nunca `valor → otro valor`.

**Por qué importa:**
Si un RPC pudiera sobreescribir el resultado silenciosamente (p.ej. `resultado='aborto'` sobre un ciclo que ya tiene `resultado='parto'`), se corrompería el historial reproductivo sin error visible. El invariante protege contra bugs futuros o acceso directo a la DB.

**Implementación: guardias en RPC, no trigger.**
Alternativa descartada: trigger `BEFORE UPDATE` en `ciclo_reproductivo`.
Razón del descarte: el proyecto concentra toda la lógica en RPCs `SECURITY DEFINER` para mantener un único punto de verdad. Los triggers dispersan lógica entre la capa de almacenamiento y la de aplicación, dificultando el razonamiento sobre el sistema (ver principio en `decisions.md §Backend vs DB`).
Como todos los cambios a `ciclo_reproductivo` pasan por RPCs controlados, aplicar la guardia en los propios RPCs es suficiente y coherente con la arquitectura.
Limitación aceptada: alguien con acceso SQL directo a la DB puede saltarse la guardia. Se acepta como riesgo de disciplina de equipo.

**Patrón aplicado** en cada RPC que fija `resultado` (`registrar_parto`, `registrar_aborto`, `registrar_machorra`):
```sql
UPDATE ciclo_reproductivo
SET resultado = '<valor>'
WHERE id = v_ciclo_id
  AND resultado IS NULL;   -- guardia de inmutabilidad

IF NOT FOUND THEN
  RAISE EXCEPTION 'El ciclo % ya tiene resultado fijado', v_ciclo_id;
END IF;
```

**Segunda línea de defensa:** el SELECT que busca el ciclo activo también filtra `AND resultado IS NULL`
(además de `fecha_fin IS NULL`), de forma que el RPC nunca llega al UPDATE con un ciclo ya cerrado.
Esto además alinea la definición de "ciclo activo" entre SQL y TypeScript (`getCicloAbierto`).

Migración: `20260830220936_robustez_aborto_machorra_resultado_null.sql`

**Ampliación a Cubrición y Confirmación.** La segunda línea de defensa (`AND resultado IS NULL` en el
SELECT del ciclo) se aplica también en `registrar_cubricion` y `registrar_confirmacion_gestacion`, que
no la tenían. Un ciclo de parto que espera destetes (`resultado = 'parto'`, `fecha_fin IS NULL`) no
admite nuevos eventos reproductivos aunque se llame a la RPC directamente.
Migración: `20261212000000_coherencia_fechas_ciclo_cubricion_confirmacion_aborto.sql`

## Fecha de un evento reproductivo ≥ inicio de su ciclo

Toda RPC reproductiva que recibe la fecha del hecho (`registrar_cubricion`,
`registrar_confirmacion_gestacion`, `registrar_parto`, `registrar_aborto`) rechaza una fecha anterior a
`ciclo_reproductivo.fecha_inicio`, además de las validaciones existentes (no futura, no anterior al
último evento del ciclo). Una fecha así solo puede ser un error de entrada: se rechaza con un mensaje
claro para que el usuario la corrija, en lugar de ajustarla o dejar que salte `chk_fechas_ciclo`.

**Por qué:** el formulario ya limitaba la fecha mínima al inicio del ciclo, pero la regla no estaba en
el backend. En Parto (cierre con 0 crías vivas) y Aborto, cerrar el ciclo con esa fecha violaría
`chk_fechas_ciclo` con un error genérico.

**Consecuencia de dominio (decisión del usuario):** el ciclo de una reproductora comprada empieza en la
fecha de compra. Una cubrición ocurrida antes de que la hembra llegara a la explotación no se registra
como Cubrición. Si llega gestante, se registra una Confirmación de Gestación desde VACÍA cuando se
confirme; si después se vuelve a cubrir, esa Cubrición se registra con su fecha.

Migraciones: `20261112000000_registrar_parto_cierre_sin_crias_vivas.sql` (Parto) y
`20261212000000_coherencia_fechas_ciclo_cubricion_confirmacion_aborto.sql` (Cubrición, Confirmación,
Aborto). Verificación contra BD: `supabase/tests/registrar_parto.test.sql`, `supabase/tests/coherencia_fechas_ciclo.test.sql`.

## Propuesta de macho en la Cubrición por instalación

En una cubrición natural, el formulario propone los sementales que están en la misma instalación que la
hembra, porque en la gran mayoría de los casos el semental que comparte cercado con ella es el que la ha
cubierto.

Reglas (decisión del usuario):
- Referencia: la instalación **actual** de la hembra (`animal.ubicacion_actual_id`), no la del día de la
  cubrición.
- Se proponen todos los sementales de esa instalación, uno o varios.
- **Nunca se preselecciona ninguno.** Los propuestos aparecen primero en el selector, marcados con `**`,
  y debajo del selector un texto explica el motivo.
- Sin instalación de la hembra no se propone ninguno.

Es una ayuda de interfaz: no cambia lo que se registra (`macho_id` es siempre el que elige el usuario) ni
la regla de inferencia del padre. Regla pura: `proponerMachosPorInstalacion`
(`reproductivo/domain/rules.ts`), protegida por `evals/propuesta-macho.eval.ts`.

## Machorra antes del umbral de revisión: permitida con aviso y confirmación

El panel de acciones de la ficha ofrece "Marcar como machorra" siempre que la hembra cumpla las
precondiciones (reproductora, ciclo abierto, `vacia` o `cubierta`), sin esperar al umbral de revisión: el
ganadero puede saber antes que el sistema que el proceso no ha dado resultado. El carrusel y el widget de
inicio, en cambio, solo la proponen a partir del umbral.

Decisión del usuario: se mantiene, pero la confirmación informa de los días en el ciclo y, si la hembra no
ha superado el umbral de su especie (`días <= umbral`), muestra un aviso y exige una casilla de
confirmación explícita. Sin umbral configurado para la especie, solo se informan los días. El backend no
limita la Machorra por tiempo.

Regla pura: `evaluarMachorraFrenteUmbral` (`reproductivo/domain/rules.ts`), protegida por
`evals/revision-reproductiva.eval.ts`.

## Compra de un animal: nombre opcional y fecha de compra frente al nacimiento

- **Nombre:** el formulario de alta por compra permite indicar el nombre del animal, opcional, entre el
  crotal y el número de hierro. `registrar_compra_animal` recibe `p_nombre` (al final de la firma); un
  nombre vacío o solo con espacios se guarda como `NULL`.
- **Fecha de compra (decisión del usuario):** si se indica fecha de nacimiento, real o estimada, la fecha de
  compra no puede ser anterior a ella. Se permite el mismo día. El RPC lo valida antes de escribir y el
  formulario lo previene (`minDate` del selector + `validarFechaCompra` en `animales/domain/rules.ts`).

**Por qué:** una reproductora comprada empieza su ciclo 1 en la fecha de compra, así que una fecha
errónea arrastraba el error a todo su historial reproductivo.

Migración: `20261215000000_registrar_compra_animal_nombre_y_fecha.sql` (incluye el `DROP` de la firma
anterior en la misma migración). Tests: `supabase/tests/compra_animal.test.sql`, `evals/compra-animal.eval.ts`.

**Ampliación (mismo criterio que la salida):** la fecha de compra tampoco puede ser futura; ahora lo
valida también el RPC, no solo el formulario. Migración `20261215000001_coherencia_fechas_compra_y_reubicacion.sql`.

## Fecha de reubicación: no anterior a la existencia del animal

`registrar_reubicacion_animales` rechaza una fecha anterior a la fecha de nacimiento del animal (real o
estimada) o a su fecha de entrada, además de las reglas que ya tenía (no futura, no anterior a su último
cambio de ubicación). Cubre sobre todo a los animales comprados sin ubicación, que no tienen ningún cambio
de ubicación previo y antes admitían cualquier fecha pasada.

A diferencia de la salida, no se exige que la reubicación sea posterior a todos los eventos del animal: puede
registrarse con fecha anterior a otros hechos ya registrados (p.ej. una cubrición), y eso es coherente.

Migración: `20261215000001_coherencia_fechas_compra_y_reubicacion.sql`. Test:
`supabase/tests/reubicacion_animales.test.sql`.

## Fecha de salida: el último hecho del animal en la explotación

La fecha de una venta o muerte no puede ser futura ni anterior a ningún hecho ya registrado del animal:
fecha de nacimiento (real), fecha de entrada, último evento vinculado al animal (cualquier tipo y rol) e
inicio de un ciclo reproductivo abierto. Se permite el mismo día.

**Por qué (decisión del usuario):** si se ha registrado un hecho del animal (p.ej. una cubrición), es que
el animal seguía en la explotación. Además, la salida cierra los ciclos abiertos con su fecha
(`chk_fechas_ciclo`) y fecha los DESTETE implícitos de sus crías.

`registrar_salida_animal` lo valida antes de escribir, con un mensaje por caso (fuente de verdad). El
formulario limita el selector con `fechaMinimaSalida` (`animales/domain/rules.ts`) y lo explica.
Migración: `20261213000001_registrar_salida_animal_coherencia_fechas.sql`. Verificación contra BD:
`supabase/tests/salida_animal.test.sql`. Eval: `evals/salida-animal.eval.ts`.

## Claves del DESTETE implícito: `cierre_por_salida_madre` / `cierre_por_salida_cria`

`registrar_salida_animal` genera un DESTETE implícito cuando una venta o muerte finaliza una dependencia
materna activa. Su `metadata_json` lleva una clave que dice quién ha salido, con valor `venta` o `muerte`:

| Quién sale | Clave | Nombre anterior |
|---|---|---|
| La madre | `cierre_por_salida_madre` | `cierre_por_salida` |
| La cría | `cierre_por_salida_cria` | `cierre_por_cria` |

Decisión del usuario: los nombres anteriores no eran simétricos (uno nombraba la causa y el otro quién
sale). Los nuevos dicen las dos cosas. El evento se vincula siempre a los dos animales; la interfaz muestra
"(venta madre)" en la ficha de la cría y "(venta cría)" en la de la madre según la clave.

Migración: `20261213000000_renombrar_claves_destete_implicito.sql` (función + backfill de los eventos
existentes). Lectores: `EventosList.tsx`, `getDesenlacesCriasPeriodo.ts`. Evals: `salida-animal`,
`analitica-reproductiva`.

## PRD013 — Validación temporal en `registrar_destete`

El RPC `registrar_destete` validaba que `p_fecha <= CURRENT_DATE` pero no que `p_fecha >= fecha_nacimiento` de la cría. Un destete anterior al nacimiento es incoherente y produciría datos inválidos en el historial.

Fix: añadir `fecha_nacimiento` al SELECT de la cría y validar antes de cualquier escritura:
```sql
IF v_cria.fecha_nacimiento IS NOT NULL AND p_fecha < v_cria.fecha_nacimiento THEN
  RAISE EXCEPTION 'La fecha del destete (%) no puede ser anterior a la fecha de nacimiento (%)';
END IF;
```
Se guarda con `IS NOT NULL` porque `fecha_nacimiento` puede ser NULL en animales de origen externo sin fecha registrada (no debería afectar a crías internas, pero la guardia evita un RAISE innecesario en datos legacy).

Migración: `20260830220931_robustez_destete_coherencia_temporal.sql`

## `EventosList`: badge de categoría + descripción específica

Patrón visual unificado para el historial de eventos:
- **Badge** = categoría del evento: "Entrada", "Salida", "Reproductivo" (color por categoría)
- **Descripción** = nombre específico del evento: "compra", "cubrición", "confirmación gestación"

Para movimientos (ENTRADA/SALIDA), la descripción es el campo `motivo`.
Para eventos reproductivos, la descripción viene del mapa `EVENTO_DESCRIPCION` en `EventosList.tsx`.
Todos los eventos futuros siguen este esquema añadiendo entradas en `BADGE_LABEL`, `BADGE_CLASS` y `EVENTO_DESCRIPCION`.

## PRD-CORRECTIVO — Modelo reproductivo redefinido (previo PRD011)

Redefinición conceptual del modelo reproductivo aplicada antes de implementar Aborto.

**`lactante` eliminado como estado reproductivo.**
La lactancia no es un estado reproductivo — es una relación temporal madre-cría.
Se deriva de `estado_vinculo_materno = 'activo'` en las crías, nunca se persiste como `estado_reproductivo`.
`EstadoReproductivo = 'vacia' | 'cubierta' | 'gestante'` únicamente.

**`resultado` vs `fecha_fin` en ciclos: conceptos desacoplados.**
- `resultado` = desenlace reproductivo (`'parto' | 'aborto' | 'machorra' | 'cierre_manual'`). Se fija cuando ocurre el hecho biológico.
- `fecha_fin` = finalización histórica (cuando ya no pueden llegar más eventos al ciclo). Puede ser NULL con resultado ya fijado.
- Tras Parto: `resultado='parto'`, `fecha_fin=NULL` mientras existan vínculos activos madre-cría. `fecha_fin` se establece al destetarse/morir/venderse la última cría.
- Tras Aborto/Machorra/Cierre manual: `resultado` y `fecha_fin` coinciden en la misma fecha.

**`evalCycleRules` siempre devuelve `'reutilizar'`.**
Ningún evento reproductivo crea ciclos. Los ciclos se crean solo:
- Al convertirse el animal en REPRODUCTORA (primer ciclo)
- Tras un desenlace, por el RPC transaccional (atomicidad)
Si no existe ciclo abierto al llamar a `evalCycleRules`, lanza excepción (nunca crea implícitamente).

**Regla de elegibilidad contextual (`checkEligibility`).**
`es_reproductora = true` solo se exige cuando `cicloAbierto === null`. Si hay ciclo abierto, se omite la comprobación del flag: un historial en curso debe poder completarse independientemente del tipo productivo actual.

**`ResultadoCiclo` limpiado.**
Valores válidos: `'parto' | 'aborto' | 'machorra' | 'cierre_manual'`. Eliminados: `'desconocido'`, `'venta'`, `'muerte'` (no son desenlaces reproductivos).

## EventoVirtual: hitos de presentación, nunca persistidos

El log de eventos mezcla `EventoReal` (persistidos en DB) y `EventoVirtual` (inyectados en la query layer).

**Los `EventoVirtual` son ayudas visuales exclusivamente de presentación.** Se generan en `listarEventosDeAnimal` y nunca se persisten. No existe ningún `tipo_evento` 'INICIO_CICLO' ni 'NUEVO_CICLO' en la tabla `tipo_evento` de la DB.

**Discriminated union:** `EventoEnHistorial = EventoReal | EventoVirtual`. El campo `virtual: boolean` permite al renderizador diferenciar sin castings. El tipo canónico es `EventoEnHistorial` — el alias `EventoDeAnimal` fue eliminado en PRD013.

**Tipos actuales de EventoVirtual:**
- `'NUEVO_CICLO'` — señala el inicio de **todo** ciclo reproductivo, C1 incluido (decisión 2026-11-07, se generan en `generarHitosNuevoCiclo`).
  - Antes solo se inyectaba para `numero_ciclo >= 2` ("el primer ciclo no tiene un nuevo ciclo previo que señalizar"). Esa regla se pensó para ciclos abiertos tras un desenlace (Parto, Aborto, Machorra) y no contemplaba el C1 creado al pasar a Reproductora: la misma acción mostraba hito en C2 y no en C1.
  - Un C1 solo lo crean `registrar_compra_animal` (C1 = fecha de compra, junto a la Entrada) y `cambiar_tipo_productivo` (C1 = fecha del cambio). Siempre hay un evento real el mismo día y el hito aparece encima (ciclo con `clock_timestamp()`, evento con `now()`).
  - La etiqueta fija "Nuevo ciclo · Vacía" es correcta para todo ciclo: los 6 RPCs que abren ciclos lo hacen en `vacia`.
  - Las reproductoras del seed se insertan sin evento de Entrada, así que su hito C1 aparece sin evento que lo acompañe. Es una simplificación del seed; en el flujo real no ocurre.

**Etiqueta ordinal CX (`ciclo_numero`):**
- `ciclo_numero` es una etiqueta ordinal derivada de `numero_ciclo` en `ciclo_reproductivo` — nunca calculada en el momento del evento ni persistida en `evento`.
- Se resuelve en batch en `listarEventosDeAnimal` (una sola query `ciclo_reproductivo` para todos los `ciclo_id` del animal).
- Los eventos no-reproductivos tienen `ciclo_numero = null`.
- El label "C1", "C2"... es exclusivamente de presentación.

## PRD013 — getCicloAbiertoParaFicha: consulta de ciclo en una sola ida

Antes de PRD013, `page.tsx` hacía dos queries seriales y también importaba directamente desde `infrastructure/`:
```ts
// ❌ Antipatrón pre-PRD013
import { getCicloAbierto } from '.../infrastructure/repository'  // UI importando infra
const ciclo = await getCicloAbierto(animalId)
const fecha = await getLastEventoFechaForCiclo(ciclo?.id)
```

**Decisión:** crear `getCicloAbiertoParaFicha` en `application/queries/` que combina ambas queries en una sola y la expone como consulta de aplicación:

```ts
// ✅ Una sola query, una sola capa
const cicloConFecha = await getCicloAbiertoParaFicha(animalId)
// devuelve: { ciclo, lastEventoFecha } | null
```

**Reglas derivadas:**
- `page.tsx` nunca importa desde `infrastructure/` directamente — siempre a través de `application/`.
- Cuando un Server Component necesita ≥2 datos relacionados del mismo ciclo, deben viajan juntos en una sola query de aplicación.

## PRD014 — `admite_animales` y `admite_stock` como flags independientes

Una instalación tiene dos dimensiones de uso ortogonales:
- `admite_animales` — válida como destino de `CAMBIO_UBICACION`. Solo las instalaciones con `activo=true AND admite_animales=true` aparecen en el selector de reubicación.
- `admite_stock` — puede almacenar stock físico (paja, pienso, medicamentos).

Son independientes porque cualquier combinación es real: un cercado puede admitir animales sin stock (`Valdelera`), un pajar puede admitir stock sin animales (`Pajar "La nave"`), y un corral puede admitir ambos temporalmente.

Un enum de "tipo de uso" o una sola bandera habría colapsado combinaciones válidas y forzado lógica condicional ad hoc. Dos booleanos expresan el modelo directamente.

## PRD014 — `ubicacion_actual_id` como snapshot denormalizado en `animal`

La ubicación actual podría derivarse en tiempo de consulta (`SELECT ... FROM eventos WHERE tipo='CAMBIO_UBICACION' AND animal_id=X ORDER BY fecha DESC LIMIT 1`), pero el proyecto sigue el patrón snapshot para proyecciones leídas en listados y fichas. El RPC `registrar_reubicacion_animales` mantiene `ubicacion_actual_id` sincronizado como último paso de la transacción, igual que `estado_vital` o `estado_reproductivo`.

Consecuencia: cualquier RPC que mueva un animal (reubicación manual, parto, compra, salida) debe actualizar `ubicacion_actual_id` como parte de su transacción. Olvidarlo produce un snapshot desincronizado sin error visible.

## PRD014 — RPCs de ciclo de vida generan `CAMBIO_UBICACION` automáticamente

Los RPCs `registrar_parto`, `registrar_compra_animal` y `registrar_salida_animal` producen un evento `CAMBIO_UBICACION` como efecto derivado cuando corresponde:

- `registrar_compra_animal`: si se pasa `p_ubicacion_id`, ubica al animal en esa instalación en el momento de la compra.
- `registrar_parto`: ubica a las crías vivas en la misma instalación que la madre.
- `registrar_salida_animal`: genera `CAMBIO_UBICACION` con `destino=NULL` para registrar que el animal abandonó su ubicación.

Esta cadena no es visible en la UI — el usuario no registra una reubicación explícita. Un desarrollador que añada un nuevo RPC de ciclo de vida debe incluir el `CAMBIO_UBICACION` correspondiente si el evento implica un movimiento físico.

## PRD013-fix — Destete de varias crías: atomicidad vía un único RPC

**Problema:** el destete de N crías se implementaba como un `for` loop en el cliente que llamaba N veces al RPC `registrar_destete`. Si la cría K fallaba, las crías 1…K-1 ya habían quedado destetadas sin rollback posible.

**Decisión:** nuevo RPC `registrar_destete_crias(p_cria_ids UUID[], p_fecha DATE, p_observaciones TEXT)` (creado como `registrar_destete_lote`; renombrado el 2026-11-08, ver «Nomenclatura de operaciones sobre uno o varios animales») que procesa todas las crías en una única transacción Postgres. Si cualquier cría falla, ninguna queda aplicada.

**Invariante crítico — ciclo_id histórico:**
El evento DESTETE de cada cría se asocia al `ciclo_id` del ciclo en que nació (el de su parto), NO al ciclo reproductivo que pueda tener abierto la madre en ese momento.
Resolución: `parto_evento_id → eventos.ciclo_id` (el ciclo histórico del parto).
Esta regla preserve la trazabilidad animal → evento → ciclo sin corrupción temporal.

**Timing de cierre de ciclo:**
La comprobación de si el ciclo queda sin vínculos activos se hace DESPUÉS de procesar todas las crías de la operación. El cierre a mitad del bucle produciría counts incorrectos.

**Regla:** cualquier operación que afecte a N entidades de la misma familia en una sola acción del usuario debe ser un único RPC que reciba el array de ids, nunca N llamadas seriales desde la capa de aplicación.

## PRD analítica — Proyecciones analíticas: contratos de dominio, no entidades de BD

Los tipos de analítica (`PeriodoAnalisis`, `ActividadReproductivaHistorica`, `DesenlacesCriasPeriodo`, `SituacionReproductivaActual`, etc.) son **proyecciones calculadas en la capa de aplicación**, no mapeos directos de tablas.

Viven en `modules/ganadero/reproductivo/domain/analytics.ts` porque representan conceptos del dominio reproductivo (no de infraestructura), pero **no tienen entidad en DB**. Son el contrato entre las queries de `application/queries/` y los componentes de `ui/analitica/`.

**Consecuencias:**
- No se regeneran con `supabase gen types`: son tipos TypeScript puros.
- Si la UI necesita un campo nuevo, se añade al tipo y a la query — nunca se cambia el schema para acomodarlo.
- Los buckets, totales y porcentajes se calculan en la query, no en el componente.
- Las tasas derivadas (`tasaGestacion`, `tasaFertilidad`, `tasaAborto`) son `number | null` — `null` cuando el denominador es 0, para que la UI muestre "—" en lugar de 0%.

## PRD analítica — Regla de clasificación de crías: `undefined` vs `null` en `destetoMap`

En `getDesenlacesCriasPeriodo`, la detección de nacidas muertas se basa en la **presencia o ausencia** de la cría en el `destetoMap`, no en el valor almacenado:

| Estado en `destetoMap` | Significado | Clasificación |
|---|---|---|
| `undefined` (cría no en el mapa) | Sin evento DESTETE — nunca tuvo vínculo activo | `nacida_muerta` |
| `null` (en mapa, `metadata_json = NULL`) | DESTETE explícito del ganadero sin causa especial | `destete_natural` |
| `{ cierre_por_salida_madre: true }` | Madre salió (muerte/venta) con vínculo activo | `destete_forzado` |
| `{ cierre_por_salida_cria: 'muerte' }` | Cría murió con vínculo activo | `muerte_antes_destete` |
| `{ cierre_por_salida_cria: 'venta' }` | Cría vendida con vínculo activo | `vendida_antes_destete` |

**Por qué funciona:** las nacidas muertas reciben `estado_vinculo_materno = 'finalizado'` en el momento del parto (nunca estuvieron activas) pero el sistema **nunca crea un evento DESTETE para ellas**. Por tanto no aparecen en `destetoMap`. Cualquier animal con `finalizado` que no esté en el mapa es, por definición, una nacida muerta.

La distinción `undefined` vs `null` es intencional e importante: no usar `destetoMap.get(id) ?? null` — colapsa los dos casos.

## PRD analítica — Lógica pura exportada de queries para testabilidad

Las queries de analítica contienen lógica de dominio pura (cálculos, clasificaciones, filtros) que puede y debe ser testeable sin acceder a la BD. El patrón es **extraer y exportar** esa lógica como funciones nombradas dentro del mismo archivo de la query:

```ts
// Dentro de getXxx.ts — lógica pura, exportada para tests
export function calcularDistribucion(rows) { ... }
export function filtrarEnRevision(animales, ciclos, umbralDias, hoy) { ... }
export function generarBuckets(desde, hasta) { ... }
export function calcularTasas(m) { ... }
export function clasificarFinalizada(meta) { ... }

// La query principal usa estas funciones internamente
export async function getXxx(...) {
  const data = await supabase...
  return calcularDistribucion(data)
}
```

**Regla:** cualquier función con lógica no trivial dentro de una query (que no sea una llamada directa a Supabase) debe ser extraída y exportada. El eval correspondiente la importa directamente y la prueba sin mock.

**Riesgo a evitar:** no exportar funciones cuyo único propósito es encapsular una llamada a Supabase — esas no son testeables sin infraestructura y no aportan valor en un eval.

## PRD analítica — Recharts como librería de gráficos

**Recharts** (licencia MIT) es la librería de gráficos del proyecto. Elegida sobre soluciones CSS-puras por:
- Reutilización: el módulo de analítica crecerá con más tipos de gráficos (líneas, área, scatter).
- Accesibilidad y tooltip nativos.
- MIT — sin coste de licencia.

Alternativas descartadas: Chart.js (más pesado, API menos React-friendly), D3 directo (demasiado bajo nivel para el uso actual), Victory (menor comunidad).

**Requisito obligatorio en App Router:** `isAnimationActive={false}` en todos los `<Bar>`, `<Line>`, etc. La animación de entrada accede al DOM durante el montaje y falla en SSR produciendo hydration warnings.

## PRD analítica — Terminología de seguimiento de crías

El término **"cohorte"** (y su equivalente en inglés "cohort") está **rechazado explícitamente** por el usuario para este dominio. No usar en nombres de funciones, tipos, comentarios ni UI.

Terminología aprobada:
- `desenlaces` — resultado final de cada cría nacida en el periodo
- `getDesenlacesCriasPeriodo` — nombre canónico de la query
- `DesenlacesCriasPeriodo` — tipo de dominio
- `periodo` / `período` — rango temporal de análisis (ver patrón de "período" con acento en `patterns.md`)
## Cambio de tipo productivo — validación del tipo destino en backend (2026-11-04)

El RPC `cambiar_tipo_productivo` (migration `20261104000000`) valida el tipo destino antes de escribir nada: existe, misma especie que el animal, `activa = true`, ≠ `Cría`, y coherencia sexo ↔ tipo.

Decisiones de dominio tomadas por el usuario:
- **`Verraco` es el equivalente porcino de `Semental`**: solo machos. `Reproductora` solo hembras.
- **Sexo sin identificar (`sexo = NULL`) bloquea los tipos ligados al sexo** (Reproductora, Semental, Verraco), con un mensaje que pide indicar el sexo primero. Los tipos no ligados al sexo siguen permitidos.
- **Tipos inactivos del catálogo no son destino válido.**

UX: con sexo NULL, los tipos ligados al sexo **sí** aparecen en el selector. Al elegir uno se muestra el bloqueo y "Confirmar" queda deshabilitado, para que el usuario entienda por qué no puede, en vez de que la opción desaparezca sin explicación.

**Regla duplicada SQL ↔ TS:** el RPC es la fuente de verdad. `validarTipoProductivoDestino` (`animales/domain/rules.ts`) es un espejo solo para guiar la UI, protegido por `evals/cambio-tipo-productivo.eval.ts`. Si cambia una, cambiar la otra y mantener los mensajes alineados.

## Zona horaria — instantes en TIMESTAMPTZ y BD en Europe/Madrid (2026-11-06)

Migration `20261106000000_timestamptz_y_zona_horaria.sql`. Opción elegida por el usuario frente a
una función explícita `hoy_explotacion()` en cada RPC.

- **`CURRENT_DATE` significa "hoy en la explotación"** (Europe/Madrid), porque la BD tiene
  `timezone = Europe/Madrid` a nivel de base de datos. Los RPCs nuevos pueden usar `CURRENT_DATE`
  directamente. No hace falta un helper.
- **Todo instante (`created_at`, `updated_at`, auditoría) se declara `TIMESTAMPTZ`**, nunca `TIMESTAMP`.
  Con `TIMESTAMP` sin zona, `now()` guarda la hora de reloj de la sesión y depende de la zona configurada.
- **Las fechas de negocio son fechas, no instantes.** `eventos.fecha` y `movimiento.fecha` siguen
  siendo `TIMESTAMP` (siempre a medianoche, insertadas desde `DATE`) por compatibilidad: el código
  las normaliza con `slice(0, 10)`. Las columnas nuevas de fecha de negocio deben ser `DATE`.
- Motivo de la opción A: una sola configuración corrige los 10 RPCs con `CURRENT_DATE` (7 validan
  "no futura", 3 registran la fecha del hecho) y los futuros, sin depender de que cada RPC use un helper.
- Pendiente de despliegue: `TZ=Europe/Madrid` en el servidor Next.js (ver `deferred.md`).

## Despliegue — Netlify como plataforma (2026-11-06)

**Plataforma:** Netlify, con el adaptador oficial OpenNext para Next.js. La BD sigue en Supabase Cloud
(proyecto `RuralGest`). Ya se había elegido en una investigación anterior que no llegó a documentarse;
se registra aquí.

**Uso:** propio, no comercial.

**Plan:** empezar en **Free** (300 créditos/mes, límite estricto). Al agotarse, el sitio queda **en
pausa hasta el mes siguiente**, sin recarga posible. Si algún mes se acerca al límite, pasar a
**Personal** (9 $/mes, 1.000 créditos, recarga automática de 500 créditos por 5 $). Pro (20 $/mes) no
es necesario. La gestión de `TZ` no depende del plan.

**Qué consume créditos** (tabla oficial, nov 2026):
- Despliegue de producción: 15 créditos. Es lo que más consume: 300 créditos ≈ 20 despliegues al mes.
- Peticiones web: 2 por cada 10.000. Ancho de banda: 20 por GB. Cómputo de funciones: 10 por GB-hora.
  Los tres son insignificantes con uso propio.

**Estrategia de despliegue:** no desplegar a producción en cada push a `main`. Producción solo desde una
rama dedicada (p.ej. `production`) o de forma manual con versiones cerradas. Según la tabla de Netlify,
solo cobran los despliegues de producción.

**Arquitectura en Netlify:** las páginas del servidor, las Server Actions y las rutas van en Netlify
Functions (Node.js sobre AWS Lambda, UTC por defecto). `proxy.ts` va en una Edge Function. La
salvaguarda de zona horaria de `instrumentation.ts` solo actúa en el runtime Node.js, a propósito.

**`TZ=Europe/Madrid`:** se define como variable de entorno en la interfaz de Netlify, aplicada a todos
los ámbitos (que es el comportamiento por defecto; limitar ámbitos es una función de Pro). AWS Lambda no
reserva `TZ` y Netlify tampoco la lista como reservada. Aun así hay informes en el foro de que no tuvo
efecto, y la documentación de Netlify no menciona `instrumentation.ts`. Se verifica en el primer
despliegue (ver `deferred.md`).

## Identificación de animales — tres vías de acceso al mismo drawer (2026-11-07)

**Problema:** una cría destetada sin identificar quedaba sin forma de identificarse. La única vía era
"Crías con vínculo activo" en la ficha de la madre, y al destetarla desaparece de esa sección. El backend
nunca lo impedía: `identificarAnimal` solo exige que el animal esté en el workflow de identificación, no
que tenga vínculo activo.

**Decisión (usuario):** mismo `DrawerIdentificacion` (sin cambios), accesible desde tres sitios:
1. **Ficha de la madre → "Crías con vínculo activo" → Identificar**: se mantiene como estaba.
2. **Widget "Pendientes de identificar" del dashboard**: al pulsar un animal se abre el drawer sin salir
   del dashboard (antes navegaba a la ficha de la madre). Tras guardar, `router.refresh()` lo quita de la
   lista. Cada fila muestra "Madre: Nombre (crotal)" y un enlace discreto (↗) a la ficha de la madre.
3. **Ficha del propio animal**: `AccionIdentificar` (aviso "Identificación pendiente" + botón). Existía
   desde PRD009/010 pero nunca se había conectado a ninguna página.

**Detalle de `AccionIdentificar`:** se monta cuando `estado_identificacion !== null`, no solo cuando es
`'pendiente'`. Si se desmontara al pasar a `'completa'`, el refresh cerraría el drawer antes de que se
viera su banner de éxito. El aviso amarillo solo se muestra cuando está pendiente.

**HTML:** en el widget, la fila es un `<button>` (abre el drawer) y el enlace a la madre es un elemento
hermano, no anidado. Un enlace dentro de un botón no es HTML válido.

## Nomenclatura de operaciones sobre uno o varios animales (2026-11-08)

**Decisión (usuario):** las operaciones que el usuario aplica a uno o varios animales seleccionados
individualmente se nombran `registrar_<evento>_<objeto en plural>`, con el array como `p_<objeto>_ids UUID[]`:

- `registrar_reubicacion_animales(p_animal_ids, ...)`
- `registrar_machorra_animales(p_animal_ids)`
- `registrar_destete_crias(p_cria_ids, ...)` — antes `registrar_destete_lote` (migration `20261108000000`)

En TS se sigue el mismo patrón: `registrarDesteteCrias`, `RegistrarDesteteCriasInput/Result`.
No se usan adjetivos como "lote", "múltiple" o "masivo": la misma operación sirve para uno o para varios.

**Por qué:** **lote** es un concepto de dominio reservado para la agrupación productiva de animales
(entidad `lote`, `tipo_lote_enum`). En vacuno todavía no existe y se definirá al trabajar con porcino.
Destetar varias crías a la vez no es destetar un lote: son crías elegidas una a una. Un nombre con "lote"
llevaría a confundir ambos conceptos justo cuando se diseñen los lotes.

**Cómo aplicar:** "lote" solo aparece en nombres que operen realmente sobre la entidad `lote`.

## Destete — eliminado el RPC de una sola cría `registrar_destete` (2026-11-08)

**Decisión (usuario):** se elimina `registrar_destete` (migration `20261108000001`). Todo destete,
de una o varias crías, pasa por `registrar_destete_crias`.

**Por qué:** desde PRD013-fix no lo llamaba nadie. Las validaciones y efectos son los mismos que los de
`registrar_destete_crias`, así que no se pierde ninguna regla. Mantener las dos funciones obligaba a
replicar cada cambio y abría la puerta a que divergieran.

**Cómo aplicar:** las decisiones de PRD010 y PRD013 que mencionan `registrar_destete` (un evento por cría,
validación temporal, cierre con `resultado IS NOT NULL`) siguen vigentes; hoy las implementa
`registrar_destete_crias`. Patrón general en patterns.md, «RPC atómico para operaciones sobre varias entidades».

---

## Explotación y parametrización: garantías (2026-12-18)

Revisión del PRD015 contra la implementación. Se mantiene la filosofía original y se protegen los
invariantes en BD. Migración `20261218000000_explotacion_singleton_y_parametrizacion_protegida.sql`;
test `supabase/tests/explotacion_parametrizacion.test.sql`; anexo PRD015-A corregido (§26).

**Parametrización** (sin cambios funcionales):
- Parámetros definidos por el producto (migraciones); el usuario solo modifica el valor.
- Identidad `(codigo, especie)`, `especie` = `especie_enum` (NULL = general). Sin fallback
  especie → general ni entre especies.
- `valor` TEXT interpretado por `tipo_valor`. Nada de motor de reglas ni configuración por
  instalación/animal/explotación.
- El valor solo se modifica con la RPC `actualizar_valor_parametrizacion(p_id, p_valor)`:
  `updated_by = auth.uid()`, `updated_at = now()`, valida tipo en BD, atómica, solo toca el valor.
  `authenticated` no tiene UPDATE directo (se descartó dar UPDATE por columnas: permitía falsear
  `updated_by`/`updated_at` llamando a la API directamente).

**Explotación singleton** (sin triggers, por decisión del usuario):
- BD: `CREATE UNIQUE INDEX uq_explotacion_singleton ON explotacion ((true))`; fila creada por la
  migración. Aplica también al administrador.
- Permisos: `REVOKE ALL` a `anon` y `authenticated` (incluye TRUNCATE, que Supabase concede por
  defecto y se salta RLS) y `GRANT SELECT, UPDATE` a `authenticated`. Políticas RLS de SELECT y UPDATE.
- `getExplotacion` exige exactamente una fila (sin `limit(1)`). Si falta, la restaura vacía con la RPC
  `asegurar_explotacion()` y el layout avisa al usuario. Se prefirió a una pantalla de error porque el
  usuario no podría hacer nada con ella. Se descartó guardar una copia JSON de la fila: el mismo
  accidente o ataque que borra la fila puede borrar la copia, y son pocos datos fáciles de reintroducir.
- No se protege frente a un administrador que borre la fila directamente (aceptado).

**Datos neutros para una instalación nueva:** `nombre` pasa a admitir NULL y la migración lo vacía;
el nombre real y las coordenadas reales van en `seed.sql` (solo local). En producción se rellenan
desde Datos de la explotación. Una instalación nueva no debe mostrar los datos de ninguna explotación.

**Coordenadas base:** constantes globales en `lib/domain/coordenadas.ts` (neutras = centro peninsular,
zoom 6; con explotación, zoom 17). Única lectura: `getCoordenadasBase()`. Prioridad: coordenadas de la
instalación → de la explotación → neutras. Ningún componente define coordenadas propias.

**Roles:** se usan los roles técnicos de Supabase (`authenticated`, `anon`). No hay todavía roles
funcionales de RuralGest; el PRD de usuarios, perfiles y permisos revisará estas políticas y la
comprobación de acceso dentro de las RPC.

---

## Nombre de la explotación en la interfaz (2026-12-19)

Menú lateral, pantalla de login, pie y título de la pestaña muestran el nombre de la explotación si el
usuario lo ha configurado; si no, `NOMBRE_PRODUCTO = 'RuralGest'`. Única regla: `nombreVisible()` en
`lib/config.ts` (evals/explotacion.eval.ts). Antes estaba escrito en el código ("Hermanos Rodríguez").

El login se muestra sin sesión (rol `anon`), que no tiene acceso a `explotacion`. Opción elegida:
función `nombre_explotacion()` (`SECURITY DEFINER`, `STABLE`, `search_path` vacío) con EXECUTE para
`anon` y `authenticated`, que devuelve **solo** el nombre. Descartadas: conceder a `anon` SELECT sobre la
columna (reabre la tabla) y mostrar siempre "RuralGest" en el login. El nombre queda visible para
cualquiera que abra el login: aceptado. Migración `20261219000000_nombre_explotacion_publico.sql`.

---

## Endurecimiento de permisos y autoría (created_by) (2026-12-19)

Migración `20261219000001_endurecer_permisos_rpc_y_tablas.sql`; test
`supabase/tests/permisos_catalogo.test.sql` (revisa el catálogo entero, también objetos futuros).
**No cambia la lógica de ninguna RPC**: no se redefine ninguna función.

- **RPC:** `REVOKE ALL … FROM PUBLIC, anon, authenticated` y `GRANT EXECUTE … TO authenticated` en
  las 11 RPC que usa la aplicación. Las auxiliares `_resolve_*` no se conceden a nadie (las RPC
  `SECURITY DEFINER` las ejecutan como propietario). `search_path = public, pg_temp` con
  `ALTER FUNCTION`, sin reescribir los cuerpos (resuelve igual que antes: solo usan `public` y
  funciones del sistema).
- **Tablas:** `REVOKE TRUNCATE, REFERENCES, TRIGGER` a `authenticated` (TRUNCATE se salta RLS) y
  `REVOKE ALL` a `anon` (no tenía políticas RLS, pero sí TRUNCATE). `authenticated` conserva
  SELECT/INSERT/UPDATE/DELETE, limitados por RLS.
- **Privilegios por defecto** (rol `postgres`): las funciones nuevas no son ejecutables por nadie;
  las tablas nuevas no dan nada a `anon` ni TRUNCATE/REFERENCES/TRIGGER a `authenticated`.
  **⚠ Cada RPC nueva tiene que conceder EXECUTE a `authenticated` de forma explícita** (CLAUDE.md
  §11b, `rpc-transaccional.md`). Al redefinir una RPC con `CREATE OR REPLACE`, repetir el
  `SET search_path` (si no, se pierde; los permisos se conservan).
- **No se añade la comprobación de `auth.uid()` en las RPC existentes** (decisión del usuario): sin
  EXECUTE para `anon` no aporta protección, y rompería el seed y los tests (llaman a las RPC como
  administrador). Se revisará con el PRD de usuarios y permisos.
- **Autoría:** `DEFAULT auth.uid()` en las 9 columnas `created_by`. El usuario propuso una función
  única llamada por todas las RPC; se eligió el DEFAULT porque consigue lo mismo en un único sitio
  sin modificar ninguna RPC, se aplica también a las futuras y a las inserciones directas, y no se
  puede olvidar. Dentro de `SECURITY DEFINER`, `auth.uid()` sigue siendo el usuario que llama. Sin
  sesión (seed, tests como administrador) queda NULL.

---

## Anulación de operaciones y correcciones (2026-12-21, revisada 2026-12-26)

Diseño completo en `documentacion/base_conocimiento/modelo/anulacion_y_correcciones.md`. Anulaciones y
correcciones aún no implementadas; preparación aplicada.

**Revisión del 2026-12-26** (tras varias rondas de discusión, por decisión del usuario): el diseño se
acotó para evitar la sobreingeniería. Sustituye a lo decidido el 2026-12-21 en el mecanismo de
anulación y en el criterio de anulabilidad.

- **Filosofía:** ni todo por la vía administrativa ni un motor que lo corrija todo. El usuario corrige
  los **errores próximos** con operaciones simples que no repercuten en otros eventos; el resto,
  corrección administrativa quirúrgica. Base común y después **cada caso a medida**, uno a uno.
- **Tres pilares:** prevención (flujos claros, resumen de confirmación, "Deshacer" inmediato),
  anulación (el hecho no ocurrió) y corrección (el hecho ocurrió: revisión de datos o acción
  correctora). La corrección administrativa es el último recurso.
- **Regla del último hecho:** solo se anula o corrige un evento si es el último hecho vigente de todo lo
  que tocó (animales, ciclo, lote y lo que creó). **Estricta al principio**; excepciones declaradas una a
  una (candidata: un cambio de ubicación posterior no bloquea el parto). Sin plazo.
- **Inmutabilidad precisada:** lo registrado no se sobrescribe ni se elimina; la identidad y naturaleza
  del evento no cambian; las correcciones se añaden. Única excepción: al anular un evento que creó
  animales (parto, compra), se **eliminan** esos animales y sus participaciones, con su foto en el
  registro de anulación (marcarlos como "anulado" obligaría a filtrarlos en todas las consultas de
  animales).
- **Anulación = registro, no evento:** `evento_anulacion` (PK `evento_id`, motivo, datos, autor).
  Definitiva: no hay anulaciones de anulaciones ni reactivación; si fue un error, se registra un evento
  nuevo. `evento_referencia_id` queda sin uso para esto.
- **Corrección de datos = revisiones inmutables** (alternativa B): la fila original es la revisión 1;
  `evento_revision` guarda las siguientes como foto completa de los parámetros corregibles; vigente = la
  de mayor número. Lista **explícita** de parámetros corregibles por tipo (no crea/elimina/reasigna
  entidades, efecto calculable, coherente, atómico).
- **Parto en vacuno:** madre equivocada → anular; faltan crías → acción correctora que las añade; sobran
  → acción correctora que elimina las concretas elegidas. No anular y registrar de nuevo (perdería lo
  asignado a las crías correctas). Porcino: ajuste de cantidad de lote.
- **Modelo de datos de los eventos:** hecho (`eventos`), participantes (`evento_animales`/`evento_lotes`),
  parámetros (tabla específica si es FK, se valida/agrega o tiene invariantes; si no, `metadata_json`
  documentado) y consecuencias (proyecciones). `evento_parto` es la fuente canónica del parto.
- **Lectura:** vista `eventos_vigentes` (sin anulados, con la última revisión) para todas las reglas;
  el historial lee las tablas originales; test que detecta lecturas directas. Pendiente de prueba
  técnica con PostgREST.
- **Sin triggers:** permisos, escrituras solo por RPC y test del catálogo que detecta `UPDATE`/`DELETE`
  sobre eventos, revisiones y anulaciones.
- **Plan:** base → prueba PostgREST → infraestructura común → primer caso (cubrición) → caso a caso.
- **Descartadas** (no volver a plantearlas): acciones provisionales, plazo máximo, corregir con la
  operación inversa (p.ej. salida para corregir una entrada), mecanismo o motor genérico, todo por vía
  administrativa, anulación como evento, anulaciones de anulaciones, sustitución, evento rectificativo
  para todo, editar la fila con tabla de auditoría, llevar todos los parámetros a revisiones, columna
  "vigente", marcar animales como anulados, triggers, dar escritura sobre eventos a `authenticated`.
- **Preparado:** eventos inmutables en BD (`20261221000000_eventos_inmutables.sql`: `authenticated` solo
  lee `eventos`, `evento_animales`, `evento_parto`, `evento_lotes`); reglas para RPC nuevas
  (`estado_anterior` en `metadata_json`, anulabilidad y parámetros corregibles documentados, un evento
  por animal, regla del modelo de datos) en CLAUDE.md §11b y `rpc-transaccional.md`.
- **Correcciones administrativas:** el administrador (`postgres`, `service_role`) conserva todos los
  permisos. Vías: A) editor SQL para lo puntual y urgente; B) migración de corrección para lo sistemático
  o derivado de un fallo de RPC; C) correcciones de administrador en la app, con el PRD de usuarios.
  Protocolo y registro en el documento de diseño (§6). `eventos.md` corregido: su ejemplo de "salida
  compensatoria para una entrada errónea" contradecía este diseño.
