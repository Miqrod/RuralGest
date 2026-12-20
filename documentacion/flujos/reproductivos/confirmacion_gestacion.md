# Flujo reproductivo — Confirmación de Gestación

> Documento de flujo de la Base de Conocimiento.
>
> Define qué significa confirmar una gestación, desde qué situaciones puede hacerse, qué consecuencias tiene sobre el ciclo reproductivo y cómo se refleja en la historia del animal.
>
> Las secciones 1–10 describen reglas de dominio. La sección 11 documenta la implementación vigente como evidencia (RPC, UI, ficheros) y la sección 12 recoge discrepancias y huecos detectados.
>
> Fuentes: `documentacion/base_conocimiento/dominios/reproductivo.md`, `documentacion/base_conocimiento/modelo/modelo_reproductivo.md`, `documentacion/agentes/claude/memory/decisions.md`, migrations `20260829000001_robustez_registrar_confirmacion.sql` (versión anterior) y `20261212000000_coherencia_fechas_ciclo_cubricion_confirmacion_aborto.sql` (versión vigente de `registrar_confirmacion_gestacion`), `confirmarGestacion.ts`, `FormConfirmacionGestacion.tsx`, `ReproductiveProjection.ts`.

---

# 1. Propósito

La Confirmación de Gestación registra el resultado positivo de una comprobación de gestación.

A partir de ella, el sistema ya no se limita a saber que la hembra fue cubierta: puede afirmar que está gestante.

```text
VACÍA ──── CUBRICIÓN ────► CUBIERTA ──── CONFIRMACIÓN ────► GESTANTE
  │                                                            ▲
  └──────────────────── CONFIRMACIÓN ──────────────────────────┘
                     (sin Cubrición registrada)
```

La Confirmación puede llegar por dos caminos: después de una Cubrición registrada o como primer hecho conocido del ciclo, cuando la Cubrición no se registró.

---

# 2. Qué significa la Confirmación

> **Confirmación de Gestación = hecho conocido de que la hembra está gestante, comprobado en una fecha determinada.**

Es un hecho reproductivo real y se persiste siempre como evento `CONFIRMACION_GESTACION`.

La Confirmación no representa:

- la fecha en que empezó la gestación;
- una Cubrición;
- el inicio del ciclo reproductivo (el ciclo ya existe; ver §6);
- un desenlace del ciclo.

El modelo representa conocimiento, no biología. La Confirmación no reconstruye la Cubrición que la originó: si no se registró, su ausencia forma parte de la historia conocida.

---

# 3. Precondiciones

La Confirmación requiere simultáneamente:

1. El animal está **vivo**.
2. Existe un **ciclo reproductivo abierto** sin resultado: el ciclo actual del animal.
3. El estado reproductivo es **`CUBIERTA` o `VACÍA`**.

| Estado reproductivo | ¿Permitida? | Motivo |
|---|:---:|---|
| `CUBIERTA` | Sí | Caso habitual: existe una Cubrición registrada (§4) |
| `VACÍA` | Sí | Confirmación sin Cubrición registrada (§5) |
| `GESTANTE` | No | La gestación ya está confirmada; no se confirma dos veces |
| `NULL` | No | El animal no participa en el dominio reproductivo |

---

# 4. Confirmación desde CUBIERTA

Es el recorrido habitual.

```text
Ciclo N
  10/03  Cubrición     → CUBIERTA   (fecha prevista de parto calculada)
  15/05  Confirmación  → GESTANTE   (fecha prevista de parto conservada)
```

- La Confirmación queda asociada al mismo ciclo que la Cubrición.
- La fecha prevista de parto ya está calculada desde la última Cubrición y se conserva.
- No se pide el padre: se obtiene de la Cubrición (§9).

---

# 5. Confirmación desde VACÍA (sin Cubrición registrada)

Representa una situación frecuente: la explotación no registró la Cubrición o no conoce su fecha, pero sí sabe que la hembra está gestante. También es el camino para una hembra comprada ya gestante (§8.1).

```text
Ciclo N
  VACÍA
  15/05  Confirmación  → GESTANTE   (fecha prevista de parto estimada)
```

En este caso el formulario pide dos datos más:

| Dato | Obligatorio | Significado |
|---|:---:|---|
| Meses de gestación | Sí | "¿De cuántos meses está gestante?", de 1 a 9 |
| Padre | Sí | Semental o verraco vivo de la misma especie, o "Desconocido" |

Antes de enviar, el formulario avisa de que lo recomendable es registrar primero la Cubrición y de que, una vez registrada la Confirmación, ya no se podrá añadir una Cubrición para esa misma gestación.

## 5.1 Los meses de gestación no se guardan

Los meses de gestación son un dato auxiliar. Sirven para estimar la fecha prevista de parto durante el registro y después se descartan. No se crea una Cubrición ficticia ni se guarda una fecha de inicio de la gestación.

La interfaz no habla de "edad gestacional": pregunta "¿de cuántos meses está gestante?", que es como lo expresa el ganadero.

## 5.2 No se puede añadir después una Cubrición

Una vez confirmada la gestación, el estado es `GESTANTE` y la Cubrición deja de estar disponible. La Cubrición que no se registró queda fuera de la historia de ese proceso. El modelo no reconstruye hechos desconocidos.

---

# 6. La Confirmación no crea ciclos

> **El ciclo existe antes de la Confirmación.**

Tanto desde `CUBIERTA` como desde `VACÍA`, la Confirmación se registra en el ciclo actual. Ese ciclo se creó cuando la hembra entró en el dominio reproductivo o tras el desenlace anterior.

La Confirmación puede ser el primer hecho conocido del ciclo, pero no lo abre. Sin ciclo abierto no puede registrarse.

---

# 7. Consecuencias

| Elemento | Consecuencia |
|---|---|
| Evento | Se registra `CONFIRMACION_GESTACION` en el ciclo actual |
| Estado reproductivo | Pasa a `GESTANTE` |
| Fecha prevista de parto | Desde `CUBIERTA`: se conserva. Desde `VACÍA`: se estima (§7.1) |
| Ciclo | No se crea ni se cierra; no cambia su resultado |
| Vínculos madre-cría | No se modifican |

## 7.1 Fecha prevista de parto desde VACÍA

```text
fecha_prevista_parto = fecha_confirmación + (duración de la gestación − meses × 30)
```

| Especie | Duración estimada |
|---|---:|
| Vacuno | 283 días |
| Porcino | 114 días |

Ejemplo (vacuno): confirmación el 15-07-2026 con 3 meses → 283 − 90 = 193 días → 24-01-2027.

Es una aproximación (30 días por mes) y una proyección, no un hecho.

## 7.2 Qué cambia al estar GESTANTE

Con la gestación confirmada:

- ya no se admiten nuevas Cubriciones en el ciclo;
- la Machorra no puede registrarse (si se pierde la gestación, el hecho es un Aborto);
- la hembra no puede dejar de ser reproductora hasta que se registre el Parto o el Aborto.

---

# 8. Fecha de la Confirmación

La fecha representa el día en que se comprobó la gestación.

Reglas:

- no puede ser futura;
- no puede ser anterior al último evento registrado en el ciclo;
- no puede ser anterior a la fecha de inicio del ciclo.

En el formulario, el selector de fecha ya limita ese rango. El backend lo vuelve a comprobar y rechaza una fecha fuera de él con un mensaje que lo explica.

## 8.1 Hembras compradas ya gestantes

El ciclo de una reproductora comprada empieza en la fecha de compra. Si la hembra llega gestante, se registra una Confirmación de Gestación desde `VACÍA` cuando se confirme, con fecha igual o posterior a la compra, indicando los meses de gestación. La cubrición que ocurrió antes de la compra no se registra.

---

# 9. Relación con el padre de las crías

Al registrar un Parto, el sistema deduce el padre de las crías a partir del ciclo:

1. el macho de la Cubrición más reciente del ciclo, si tiene uno;
2. si no, el padre indicado en la Confirmación de Gestación;
3. si no hay ninguno, el padre queda sin informar.

Las claves son distintas a propósito: `macho_id` en la Cubrición (el macho del acto de cubrición) y `padre_id` en la Confirmación (el padre identificado después). Así cualquier consulta sabe en qué momento y con qué certeza se conoció al padre.

---

# 10. Historia del animal

## 10.1 El evento

```text
codigo         CONFIRMACION_GESTACION
fecha          fecha de la confirmación
ciclo_id       ciclo actual del animal
metadata_json  { "observaciones": <texto>, "padre_id": <id> }   (sin claves vacías; NULL si no hay ninguna)
animal         vinculado vía evento_animales con rol 'madre'
```

## 10.2 Log de historial (`EventosList`)

Categoría **Reproductivo**, con la descripción "Confirmación gestación".

## 10.3 Carrusel reproductivo (`HistorialCarousel`)

Aparece en el slide del ciclo al que pertenece, con las observaciones, si las hay.

---

# 11. Implementación vigente (evidencia)

## 11.1 Pasos

```text
UI — ficha del animal
  1. La acción "Confirmar gestación" aparece si hay ciclo abierto y el estado es cubierta o vacía
     (getAvailableActions)
  2. FormConfirmacionGestacion
       · fecha (DatePicker entre la fecha del último evento del ciclo y hoy)
       · solo desde vacía: aviso + meses de gestación (1–9) + padre (obligatorio, con "Desconocido")
       · observaciones (opcional)

Server Action — app/(main)/vacuno/animales/[id]/actions.ts
  3. submitConfirmacionGestacion(...)

Use Case — modules/ganadero/reproductivo/application/actions/confirmarGestacion.ts
  4. Contexto: animal + ciclo abierto + meses de gestación (solo desde vacía)
  5. checkEligibility: estado compatible (cubierta o vacía)
  6. evalCycleRules: reutiliza el ciclo abierto (nunca crea ciclos)
  7. buildSnapshot: estado 'gestante' + fecha prevista (solo desde vacía)
  8. supabase.rpc('registrar_confirmacion_gestacion', ...)

RPC — supabase/migrations/20261212000000_coherencia_fechas_ciclo_cubricion_confirmacion_aborto.sql
  9.  SELECT ... FROM animal FOR UPDATE          ← bloqueo anti-concurrencia
 10.  valida estado_vital = 'vivo'
 11.  revalida estado reproductivo ∈ (cubierta, vacia)
 12.  valida fecha no futura
 13.  valida que el ciclo existe, está abierto, no tiene resultado y pertenece al animal
 14.  valida fecha >= último evento del ciclo y fecha >= inicio del ciclo
 15.  INSERT eventos (CONFIRMACION_GESTACION, metadata sin claves vacías) + evento_animales (rol 'madre')
 16.  UPDATE animal SET estado_reproductivo = 'gestante',
                        fecha_prevista_parto = COALESCE(nueva, anterior)
```

Toda la operación es una única transacción.

## 11.2 Ficheros

| Capa | Fichero |
|---|---|
| RPC (vigente) | `supabase/migrations/20261212000000_coherencia_fechas_ciclo_cubricion_confirmacion_aborto.sql` |
| RPC (versiones anteriores) | `20260715000000_rpc_confirmacion_gestacion.sql` → … → `20260829000001_robustez_registrar_confirmacion.sql` |
| Use Case | `modules/ganadero/reproductivo/application/actions/confirmarGestacion.ts` |
| Reglas de dominio | `modules/ganadero/reproductivo/domain/rules.ts` (`TRANSICIONES`), `rules/ReproductiveEligibilityRules.ts`, `rules/ReproductiveCycleRules.ts`, `rules/ReproductiveProjection.ts` |
| Deducción del padre | `modules/ganadero/reproductivo/infrastructure/repository.ts` → `getPadreIdFromCiclo` |
| Acciones disponibles | `modules/ganadero/animales/domain/availableActions.ts` |
| Server Action | `app/(main)/vacuno/animales/[id]/actions.ts` → `submitConfirmacionGestacion` |
| UI | `modules/ganadero/reproductivo/ui/FormConfirmacionGestacion.tsx` |
| Historial y carrusel | `modules/ganadero/animales/ui/ficha/EventosList.tsx`, `modules/ganadero/reproductivo/ui/HistorialCarousel.tsx` |
| Evals | `evals/confirmacion-gestacion.eval.ts` (transiciones, elegibilidad, decisión de ciclo y proyección, con `TZ=Europe/Madrid`) |
| Verificación del RPC contra BD | `supabase/tests/coherencia_fechas_ciclo.test.sql` (pgTAP) |

---

# 12. Discrepancias y huecos detectados

Registro de lo detectado al documentar el flujo y cómo quedó cada punto. No queda ninguno abierto.

## ~~12.1 Fecha prevista de parto con un día menos~~ ✅ RESUELTO

Desde `VACÍA`, la fecha prevista se calculaba con `toISOString()` y en la zona horaria de la explotación salía un día antes. Ahora se usa el día local. Mismo arreglo que en la Cubrición.

## ~~12.2 Fecha anterior al inicio del ciclo~~ ✅ RESUELTO

El RPC solo comparaba la fecha con los eventos ya registrados en el ciclo. Ahora rechaza también una fecha anterior a `fecha_inicio`.

## ~~12.3 El RPC no exigía un ciclo sin resultado~~ ✅ RESUELTO

Ahora filtra también `resultado IS NULL`, como Parto, Aborto y Machorra. Un ciclo de parto que espera destetes ya no admite una Confirmación.

## ~~12.4 Comentario desactualizado~~ ✅ RESUELTO

El comentario del paso de persistencia en `confirmarGestacion.ts` decía que el RPC crea el ciclo "si procede". Se corrigió: el RPC no crea ni cierra ciclos.

---

# 13. Invariantes del flujo

1. Solo se confirma una gestación en un animal vivo con un ciclo actual abierto.
2. La Confirmación solo es válida desde `CUBIERTA` o `VACÍA`; nunca dos veces en el mismo ciclo.
3. La Confirmación no crea, cierra ni reabre ciclos.
4. Tras la Confirmación, el estado reproductivo es `GESTANTE`.
5. Desde `CUBIERTA` se conserva la fecha prevista de parto; desde `VACÍA` se estima a partir de los meses de gestación.
6. Los meses de gestación nunca se persisten ni generan una Cubrición ficticia.
7. Desde `VACÍA`, el padre es obligatorio o se declara expresamente "Desconocido".
8. Tras una Confirmación desde `VACÍA` no puede registrarse una Cubrición del mismo proceso.
9. La fecha de la Confirmación no es futura ni anterior al último evento del ciclo ni al inicio del ciclo.
10. La Confirmación no modifica vínculos madre-cría.

---

# 14. Relación con otros flujos

- **Cubrición** — precede habitualmente a la Confirmación. Tras confirmar la gestación ya no se admiten más cubriciones en el ciclo.
- **Parto** — continúa el proceso desde `GESTANTE`. Usa el padre de la Confirmación si no hay macho en la Cubrición.
- **Aborto** — registra la pérdida de una gestación confirmada.
- **Machorra** — no puede registrarse desde `GESTANTE`.
- **Cambio de tipo productivo** — bloqueado en `GESTANTE` hasta que se registre el Parto o el Aborto.
