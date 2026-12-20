# Flujo reproductivo — Cubrición

> Documento de flujo de la Base de Conocimiento.
>
> Define qué significa registrar una Cubrición, cuándo está permitido, qué consecuencias tiene sobre el ciclo reproductivo y cómo se refleja en la historia del animal.
>
> Las secciones 1–10 describen reglas de dominio. La sección 11 documenta la implementación vigente como evidencia (RPC, UI, ficheros) y la sección 12 recoge discrepancias y huecos detectados.
>
> Fuentes: `documentacion/base_conocimiento/dominios/reproductivo.md`, `documentacion/base_conocimiento/modelo/modelo_reproductivo.md`, migrations `20260829000000_robustez_registrar_cubricion.sql` (versión anterior) y `20261212000000_coherencia_fechas_ciclo_cubricion_confirmacion_aborto.sql` (versión vigente de `registrar_cubricion`), `registrarCubricion.ts`, `FormCubricion.tsx`, `ReproductiveProjection.ts`.

---

# 1. Propósito

La Cubrición registra el hecho de que una hembra reproductora ha sido cubierta.

Es, en la mayoría de los casos, el primer hecho reproductivo conocido de un ciclo: el que permite al sistema empezar a seguir un posible proceso de gestación.

```text
VACÍA ──── CUBRICIÓN ────► CUBIERTA ──── CONFIRMACIÓN ────► GESTANTE ──── PARTO
                              │                                │
                              └──────────── PARTO ─────────────┘
```

La Cubrición no afirma que exista una gestación. Solo afirma que se ha producido una cubrición. Por eso el estado resultante es `CUBIERTA` y no `GESTANTE`.

---

# 2. Qué significa la Cubrición

> **Cubrición = hecho conocido de que la hembra ha sido cubierta, de forma natural o por inseminación artificial, en una fecha determinada.**

Es un hecho reproductivo real y se persiste siempre como evento `CUBRICION`.

La Cubrición no representa:

- una gestación confirmada;
- el inicio del ciclo reproductivo (el ciclo ya existe; ver §6);
- un desenlace del ciclo;
- un diagnóstico veterinario.

El modelo representa conocimiento, no biología. Si una cubrición no se registra, no forma parte de la historia del animal, aunque haya ocurrido. El sistema nunca crea una Cubrición retrospectivamente para justificar otro hecho.

---

# 3. Precondiciones

La Cubrición requiere simultáneamente:

1. El animal está **vivo**.
2. Existe un **ciclo reproductivo abierto** sin resultado: el ciclo actual del animal.
3. El estado reproductivo es **`VACÍA` o `CUBIERTA`**.

```text
VACÍA ─────┐
           ├──→ CUBRICIÓN
CUBIERTA ──┘
```

| Estado reproductivo | ¿Permitida? | Motivo |
|---|:---:|---|
| `VACÍA` | Sí | Caso habitual: primera cubrición del ciclo |
| `CUBIERTA` | Sí | Nueva cubrición dentro del mismo ciclo (§5) |
| `GESTANTE` | No | La gestación ya está confirmada |
| `NULL` | No | El animal no participa en el dominio reproductivo |

En la práctica, solo una reproductora tiene un ciclo actual con estado `VACÍA` o `CUBIERTA`. Un animal que deja de ser reproductora pierde su estado reproductivo y no puede recibir nuevas cubriciones.

---

# 4. Datos de la Cubrición

| Dato | Obligatorio | Significado |
|---|:---:|---|
| Fecha | Sí | Fecha en que se produjo la cubrición (§8) |
| Tipo de cubrición | Sí | `natural` o `inseminacion` (inseminación artificial) |
| Macho | En cubrición natural | Semental (vacuno) o verraco (porcino) vivo de la misma especie, o "Desconocido" |
| Observaciones | No | Información adicional |

En la cubrición natural el usuario debe elegir un macho o indicar expresamente "Desconocido". Así la ausencia de macho es una decisión consciente y no un olvido.

En la inseminación artificial no se pide macho.

El macho no es un dato del estado de la hembra: se guarda en el propio evento y se usa después para deducir el padre de las crías (§9).

---

# 5. Varias Cubriciones en el mismo ciclo

Una hembra en `CUBIERTA` puede volver a ser cubierta. La nueva Cubrición pertenece al mismo ciclo.

```text
Ciclo N
  10/03  Cubrición     → CUBIERTA
  02/04  Cubrición     → CUBIERTA   (repetición)
  15/05  Confirmación  → GESTANTE
```

Representa una situación habitual: la primera cubrición no ha prendido o no se sabe si lo ha hecho, y se repite.

Cada Cubrición se conserva como hecho independiente en la historia. La más reciente es la referencia para la fecha prevista de parto (§7) y para deducir el padre (§9).

No existe un límite de cubriciones por ciclo. Cuando una hembra acumula tiempo sin quedar gestante, la revisión reproductiva puede proponer revisarla (ver flujo de Machorra).

---

# 6. La Cubrición no crea ciclos

> **El ciclo existe antes de la Cubrición.**

El ciclo reproductivo se crea cuando el animal entra en el dominio reproductivo como `Reproductora` (compra o cambio de tipo productivo) o tras un desenlace (Parto, Aborto o Machorra) si continúa siendo reproductora. En ambos casos nace en estado `VACÍA`.

La Cubrición se registra dentro de ese ciclo. Puede ser su primer hecho conocido, pero no lo abre.

Si no existe un ciclo abierto, la Cubrición no puede registrarse. La ausencia de ciclo no se resuelve creando uno desde la Cubrición.

---

# 7. Consecuencias

| Elemento | Consecuencia |
|---|---|
| Evento | Se registra `CUBRICION` en el ciclo actual |
| Estado reproductivo | Pasa a `CUBIERTA` (o se mantiene, si ya lo era) |
| Fecha prevista de parto | Se calcula a partir de la fecha de esta Cubrición |
| Ciclo | No se crea ni se cierra; no cambia su resultado |
| Vínculos madre-cría | No se modifican |

## 7.1 Fecha prevista de parto

```text
fecha_prevista_parto = fecha_cubrición + duración estimada de la gestación
```

| Especie | Duración estimada |
|---|---:|
| Vacuno | 283 días |
| Porcino | 114 días |

Es una proyección, no un hecho. Cada nueva Cubrición la recalcula con su propia fecha. Una Confirmación de Gestación posterior desde `CUBIERTA` la conserva.

---

# 8. Fecha de la Cubrición

La fecha representa el día en que ocurrió la cubrición, no el día en que se registra.

Reglas:

- no puede ser futura;
- no puede ser anterior al último evento registrado en el ciclo;
- no puede ser anterior a la fecha de inicio del ciclo.

```text
fecha_cubrición <= hoy
fecha_cubrición >= fecha del último evento del ciclo
fecha_cubrición >= fecha de inicio del ciclo
```

En el formulario, el selector de fecha ya limita ese rango. El backend lo vuelve a comprobar y rechaza una fecha fuera de él con un mensaje que lo explica.

## 8.1 Hembras compradas ya cubiertas o gestantes

El ciclo de una reproductora comprada empieza en la fecha de compra. Una cubrición ocurrida antes de que la hembra llegara a la explotación no se registra como Cubrición.

Si la hembra llega gestante, se registra una Confirmación de Gestación desde `VACÍA` cuando se confirme la gestación. Si después se vuelve a cubrir, esa nueva Cubrición se registra con su fecha.

---

# 9. Relación con el padre de las crías

Al registrar un Parto, el sistema deduce el padre de las crías a partir del ciclo:

1. el macho de la **Cubrición más reciente** del ciclo, si tiene uno;
2. si no, el padre indicado en la Confirmación de Gestación (cuando no hubo Cubrición previa);
3. si no hay ninguno, el padre queda sin informar.

Una cubrición por inseminación o con macho "Desconocido" no aporta padre.

---

# 10. Historia del animal

## 10.1 El evento

```text
codigo         CUBRICION
fecha          fecha de la cubrición
ciclo_id       ciclo actual del animal
metadata_json  { "tipo_cubricion": "natural" | "inseminacion",
                 "macho_id": <id> | null,
                 "observaciones": <texto> | null }
animal         vinculado vía evento_animales con rol 'madre'
```

## 10.2 Log de historial (`EventosList`)

Categoría **Reproductivo**, con la descripción "Cubrición".

## 10.3 Carrusel reproductivo (`HistorialCarousel`)

Aparece en el slide del ciclo al que pertenece, con el tipo de cubrición ("Natural" o "Inseminación artificial") y las observaciones, si las hay.

---

# 11. Implementación vigente (evidencia)

## 11.1 Pasos

```text
UI — ficha del animal
  1. La acción "Cubrición" aparece si hay ciclo abierto y el estado es vacía o cubierta
     (getAvailableActions)
  2. FormCubricion
       · fecha (DatePicker entre la fecha del último evento del ciclo y hoy)
       · tipo: Natural / Inseminación artificial
       · macho (solo en natural; obligatorio, con opción "Desconocido")
       · observaciones (opcional)

Server Action — app/(main)/vacuno/animales/[id]/actions.ts
  3. submitCubricionAnimal(...)

Use Case — modules/ganadero/reproductivo/application/actions/registrarCubricion.ts
  4. Contexto: animal + ciclo abierto (getCicloAbierto: fecha_fin y resultado NULL)
  5. checkEligibility: estado compatible (vacía o cubierta)
  6. evalCycleRules: reutiliza el ciclo abierto (nunca crea ciclos)
  7. buildSnapshot: estado 'cubierta' + fecha prevista de parto
  8. supabase.rpc('registrar_cubricion', ...)

RPC — supabase/migrations/20261212000000_coherencia_fechas_ciclo_cubricion_confirmacion_aborto.sql
  9.  SELECT ... FROM animal FOR UPDATE          ← bloqueo anti-concurrencia
 10.  valida estado_vital = 'vivo'
 11.  revalida estado reproductivo ∈ (vacia, cubierta)
 12.  valida fecha no futura
 13.  valida que el ciclo existe, está abierto, no tiene resultado y pertenece al animal
 14.  valida fecha >= último evento del ciclo y fecha >= inicio del ciclo
 15.  INSERT eventos (CUBRICION, metadata) + evento_animales (rol 'madre')
 16.  UPDATE animal SET estado_reproductivo, fecha_prevista_parto
```

Toda la operación es una única transacción.

## 11.2 Ficheros

| Capa | Fichero |
|---|---|
| RPC (vigente) | `supabase/migrations/20261212000000_coherencia_fechas_ciclo_cubricion_confirmacion_aborto.sql` |
| RPC (versión anterior) | `20260829000000_robustez_registrar_cubricion.sql` |
| Verificación del RPC contra BD | `supabase/tests/coherencia_fechas_ciclo.test.sql` (pgTAP) (fecha anterior al inicio del ciclo y ciclo con resultado, también para Confirmación y Aborto). Ejecutar tras `supabase db reset --local` |
| Use Case | `modules/ganadero/reproductivo/application/actions/registrarCubricion.ts` |
| Reglas de dominio | `modules/ganadero/reproductivo/domain/rules.ts` (`TRANSICIONES`), `rules/ReproductiveEligibilityRules.ts`, `rules/ReproductiveCycleRules.ts`, `rules/ReproductiveProjection.ts` |
| Machos disponibles | `modules/ganadero/animales/application/queries/getMachosDisponibles.ts` |
| Deducción del padre | `modules/ganadero/reproductivo/infrastructure/repository.ts` → `getPadreIdFromCiclo` |
| Acciones disponibles | `modules/ganadero/animales/domain/availableActions.ts` |
| Server Action | `app/(main)/vacuno/animales/[id]/actions.ts` → `submitCubricionAnimal` |
| UI | `modules/ganadero/reproductivo/ui/FormCubricion.tsx` |
| Historial y carrusel | `modules/ganadero/animales/ui/ficha/EventosList.tsx`, `modules/ganadero/reproductivo/ui/HistorialCarousel.tsx` |
| Evals | `evals/transiciones-reproductivas.eval.ts` (transiciones, decisión de ciclo y proyección de la Cubrición, con `TZ=Europe/Madrid`) |

---

# 12. Discrepancias y huecos detectados

Registro de lo detectado al documentar el flujo y cómo quedó cada punto. No queda ninguno abierto.

## ~~12.1 Fecha prevista de parto con un día menos~~ ✅ RESUELTO

`buildSnapshot` convertía la fecha calculada con `toISOString()`, que la pasa a UTC. Con la zona horaria de la explotación (`Europe/Madrid`), la medianoche local corresponde al día anterior en UTC, así que la fecha prevista quedaba un día antes. Por ejemplo, una Cubrición del 15-01-2026 daba el 24-10-2026 en lugar del 25-10-2026. Afectaba también a la Confirmación desde `VACÍA`.

Ahora se usa `format(…, 'yyyy-MM-dd')`, que da el día local. Las evals de la proyección comparan con fechas fijas y se ejecutan con `TZ=Europe/Madrid`, de modo que el error se reproduce también en CI.

## ~~12.2 Fecha anterior al inicio del ciclo~~ ✅ RESUELTO

El RPC solo comparaba la fecha con los eventos ya registrados en el ciclo. Ahora rechaza también una fecha anterior a `fecha_inicio` (§8). Se aplicó el mismo criterio a la Confirmación de Gestación y al Aborto.

## ~~12.3 El RPC no exigía un ciclo sin resultado~~ ✅ RESUELTO

El RPC validaba que el ciclo estuviera abierto (`fecha_fin IS NULL`), pero no que no tuviera resultado. Ahora filtra también `resultado IS NULL`, como ya hacían Parto, Aborto y Machorra. Un ciclo de parto que espera destetes ya no puede recibir una Cubrición, aunque se llame al RPC directamente. Se aplicó lo mismo a la Confirmación de Gestación.

## ~~12.4 Comentarios desactualizados~~ ✅ RESUELTO

Los comentarios de `registrarCubricion.ts` que hablaban de crear el ciclo se corrigieron: la Cubrición siempre reutiliza el ciclo abierto.

---

# 13. Invariantes del flujo

1. Solo se registra una Cubrición sobre un animal vivo con un ciclo actual abierto.
2. La Cubrición solo es válida desde `VACÍA` o `CUBIERTA`.
3. La Cubrición no crea, cierra ni reabre ciclos.
4. Tras la Cubrición, el estado reproductivo es `CUBIERTA`.
5. Cada Cubrición recalcula la fecha prevista de parto a partir de su propia fecha.
6. En una cubrición natural, el macho es obligatorio o se declara expresamente "Desconocido".
7. La fecha de la Cubrición no es futura ni anterior al último evento del ciclo ni al inicio del ciclo.
8. Varias Cubriciones pueden coexistir en el mismo ciclo; cada una es un hecho independiente.
9. La Cubrición no modifica vínculos madre-cría.

---

# 14. Relación con otros flujos

- **Confirmación de Gestación** — continúa el proceso desde `CUBIERTA` y lleva a `GESTANTE`. Una vez confirmada la gestación, ya no se admiten más cubriciones en el ciclo.
- **Parto** — puede registrarse directamente desde `CUBIERTA`, sin Confirmación. Usa el macho de la última Cubrición para deducir el padre.
- **Aborto** — puede registrarse desde `CUBIERTA`.
- **Machorra** — puede registrarse desde `CUBIERTA` cuando el proceso no ha producido una gestación viable.
- **Cambio de tipo productivo** — una reproductora en `CUBIERTA` puede dejar de serlo, previa confirmación explícita: la Cubrición queda sin desenlace y el ciclo se cierra con `cierre_manual`.
