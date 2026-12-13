# Flujo reproductivo — Machorra

> Documento de flujo de la Base de Conocimiento.
>
> Define qué significa registrar una Machorra, cuándo está permitido, cómo se relaciona con la revisión reproductiva, qué consecuencias tiene sobre el ciclo y cómo se refleja en la historia del animal.
>
> Las secciones 1–10 describen reglas de dominio. La sección 11 documenta la implementación vigente como evidencia (RPC, UI, ficheros) y la sección 12 recoge observaciones detectadas.
>
> Fuentes: `documentacion/base_conocimiento/dominios/reproductivo.md`, `documentacion/base_conocimiento/modelo/modelo_reproductivo.md`, `documentacion/agentes/claude/memory/decisions.md` y `deferred.md`, migrations `20260830220936_robustez_aborto_machorra_resultado_null.sql` (versión vigente de `registrar_machorra`) y `20260924000000_registrar_machorra_animales.sql`, `registrarMachorra.ts`, `getRevisionReproductiva.ts`, `ConfirmMachorraModal.tsx`, `WidgetRevisionReproductiva.tsx`, `HistorialCarousel.tsx`.

---

# 1. Propósito

La Machorra registra la decisión del ganadero de dar por terminado un proceso reproductivo que no ha producido una gestación viable.

```text
VACÍA ─────┐
           ├──→ MACHORRA ──→ ciclo cerrado (resultado machorra) ──→ nuevo ciclo VACÍA
CUBIERTA ──┘
```

Permite cerrar un ciclo que, de otro modo, quedaría abierto indefinidamente sin desenlace, y que la hembra empiece una nueva oportunidad reproductiva.

---

# 2. Qué significa la Machorra

> **Machorra = decisión explícita del usuario de que la oportunidad reproductiva actual de la hembra no ha dado resultado.**

Es un hecho registrado por el usuario y se persiste siempre como evento `MACHORRA`.

La Machorra no representa:

- un diagnóstico automático de infertilidad;
- una conclusión basada solo en el paso del tiempo;
- un estado reproductivo (los estados son `VACÍA`, `CUBIERTA` y `GESTANTE`);
- la pérdida de una gestación confirmada (eso es un Aborto);
- un cambio de tipo productivo ni el desecho de la hembra.

Deben distinguirse tres conceptos:

- **Estado reproductivo:** situación conocida del ciclo actual.
- **Resultado del ciclo:** desenlace del proceso que representa ese ciclo.
- **Machorra:** uno de los posibles resultados de un ciclo, no un estado del animal.

---

# 3. Precondiciones

La Machorra requiere simultáneamente:

1. El animal es **reproductora** (`es_reproductora = true`).
2. Existe un **ciclo reproductivo abierto** sin resultado: el ciclo actual del animal.
3. El estado reproductivo es **`VACÍA` o `CUBIERTA`**.

| Estado reproductivo | ¿Permitida? | Motivo |
|---|:---:|---|
| `VACÍA` | Sí | La hembra no ha llegado a quedar gestante |
| `CUBIERTA` | Sí | La cubrición registrada no ha dado resultado |
| `GESTANTE` | No | La gestación está confirmada: si se pierde, el hecho es un Aborto |
| `NULL` | No | El animal no participa en el dominio reproductivo |

A diferencia del Parto y del Aborto, la Machorra **no permite completar** la historia de un animal que ya no es reproductora: exige que lo siga siendo.

---

# 4. Relación con la revisión reproductiva

La revisión reproductiva es una consulta de lectura que señala hembras que podrían requerir una comprobación. La Machorra es la decisión que el usuario puede tomar a partir de ella.

```text
revisión reproductiva  ──(propone)──►  usuario valora  ──(decide)──►  MACHORRA
   (consulta, no registra nada)                                       (hecho registrado)
```

Una hembra entra en revisión cuando, simultáneamente:

- es hembra, está viva y es reproductora;
- tiene un ciclo abierto sin resultado, en estado `VACÍA` o `CUBIERTA`;
- los días desde el inicio del ciclo superan el umbral de revisión de **su especie**.

```text
hoy − fecha_inicio del ciclo  >  umbral_revision_reproductiva_dias (de la especie)
```

Cada especie tiene su propio umbral. Si una especie no tiene umbral configurado, no se sugiere revisión para sus animales. El valor inicial para vacuno es de 240 días.

La revisión no registra la Machorra ni la impone. Solo la propone. Tampoco es un requisito: desde el panel de acciones de la ficha, el usuario puede registrar la Machorra antes de que la hembra entre en revisión (§5). El modelo no cierra ciclos por antigüedad: no existe un `TIMEOUT`.

---

# 5. Dónde se registra

La Machorra se registra desde tres lugares:

| Lugar | Cuándo aparece | Alcance |
|---|---|---|
| Ficha de la hembra, panel de acciones | Siempre que la hembra cumpla las precondiciones (§3), esté o no en revisión | Una hembra |
| Ficha de la hembra, carrusel reproductivo | En el ciclo actual, si además la hembra está en revisión | Una hembra |
| Widget "Revisión reproductiva" (inicio) | Lista las hembras en revisión de la especie | Una o varias hembras seleccionadas |

El panel de acciones permite registrar la Machorra en cualquier momento, sin esperar a que la hembra supere el umbral de revisión: el usuario puede saber que el proceso no ha dado resultado antes de que el sistema lo proponga.

Como hacerlo antes del umbral puede ser un error, la confirmación desde el panel informa siempre de los días que lleva la hembra en el ciclo actual y se comporta así:

| Situación | Qué muestra la confirmación |
|---|---|
| La hembra ha superado el umbral de su especie | Los días en el ciclo, sin aviso |
| La hembra no ha superado el umbral | Los días, un aviso ("todavía no ha superado el umbral de revisión… comprueba que no se trata de un error") y una casilla obligatoria para poder confirmar |
| La especie no tiene umbral configurado | Los días y una nota de que no hay umbral de referencia |

El umbral se supera con el mismo criterio que la revisión: días en el ciclo mayores que el umbral. El aviso no bloquea la operación: la Machorra sigue siendo una decisión del usuario y el backend no la limita por tiempo.

El carrusel y el widget, en cambio, nacen de la revisión reproductiva. El carrusel muestra un aviso con los días que lleva la hembra en el ciclo y el botón "Marcar como machorra". En el widget, el usuario selecciona las hembras y confirma la operación.

En todos los casos hay un paso de confirmación que explica la consecuencia: el ciclo actual se cerrará y la hembra quedará de nuevo en `VACÍA`, lista para una nueva oportunidad reproductiva.

## 5.1 Registro de varias hembras

El registro desde el widget es una única operación atómica. Si alguna de las hembras seleccionadas no cumple las condiciones, no se registra ninguna. Así una misma acción no puede producir un resultado parcial que el usuario no ha pedido.

---

# 6. Consecuencias

| Elemento | Consecuencia |
|---|---|
| Evento | Se registra `MACHORRA` en el ciclo actual |
| Ciclo actual | Se cierra con `resultado = 'machorra'` y `fecha_fin` = fecha del registro |
| Nuevo ciclo | Se crea siempre un nuevo ciclo en `VACÍA`, con la misma fecha de inicio |
| Estado reproductivo | Pasa a `VACÍA` |
| Fecha prevista de parto | Se elimina |
| Vínculos madre-cría | No se modifican |
| Tipo productivo | No cambia |

Como la Machorra solo puede registrarse sobre una reproductora, el nuevo ciclo se crea en todos los casos.

```text
Ciclo N
  10/03  Cubrición     → CUBIERTA
  20/11  Machorra      → ciclo N cerrado, resultado machorra

Ciclo N+1  (inicio 20/11)
  VACÍA
```

El ciclo cerrado conserva toda su historia, incluida la Cubrición que no dio resultado.

## 6.1 La Machorra no implica desechar la hembra

La hembra sigue siendo reproductora. Si el ganadero decide desecharla o destinarla a otro uso, lo registra explícitamente con un cambio de tipo productivo.

---

# 7. Fecha de la Machorra

La fecha de la Machorra es **la fecha en que se registra** (hoy). El usuario no puede indicar otra.

Es una decisión de gestión que se registra al tomarla, con el mismo criterio que el cambio de tipo productivo. La fecha se aplica a la vez a:

- `eventos.fecha` del evento `MACHORRA`;
- `fecha_fin` del ciclo cerrado;
- `fecha_inicio` del nuevo ciclo.

"Hoy" es el día de la explotación (`Europe/Madrid`): la base de datos trabaja en esa zona horaria.

---

# 8. La Machorra no es un Aborto

| | Machorra | Aborto |
|---|---|---|
| Desde | `VACÍA` o `CUBIERTA` | `CUBIERTA` o `GESTANTE` |
| Significado | El proceso no produjo una gestación viable | Se perdió una gestación |
| Origen | Decisión del usuario | Hecho conocido |
| Fecha | La del registro | La del hecho |
| Exige reproductora | Sí | No (puede completar la historia de una ex-reproductora) |

Desde `CUBIERTA` caben los dos: el usuario elige el que describe lo ocurrido.

---

# 9. Lo que la Machorra no hace

- No se infiere automáticamente por el paso del tiempo ni por la revisión reproductiva.
- No cambia el tipo productivo de la hembra.
- No finaliza vínculos maternos ni genera destetes.
- No reabre ni modifica ciclos anteriores.
- No necesita eventos artificiales de cierre o inicio de ciclo.

---

# 10. Historia del animal

## 10.1 El evento

```text
codigo         MACHORRA
fecha          fecha del registro
ciclo_id       ciclo que se cierra
metadata_json  —
animal         vinculado vía evento_animales con rol 'madre'
```

## 10.2 Log de historial (`EventosList`)

Categoría **Reproductivo**, con la descripción "Machorra".

## 10.3 Carrusel reproductivo (`HistorialCarousel`)

El evento aparece en el slide del ciclo que cerró y el badge de resultado del ciclo muestra "Machorra". El nuevo ciclo aparece con el hito virtual "Nuevo ciclo · Vacía".

---

# 11. Implementación vigente (evidencia)

## 11.1 Pasos — una hembra (ficha)

```text
UI — ficha del animal
  1. getAvailableActions incluye 'machorra' si es reproductora, hay ciclo abierto y el estado es
     vacía o cubierta
  2. Dos puntos de entrada:
       · SeccionAcciones: botón "Marcar como machorra" siempre que se cumpla el paso 1
       · HistorialCarousel: aviso y botón en el ciclo actual, si además la hembra está en
         revisión (umbral de su especie, umbralRevisionDesdeParametro)
  3. ConfirmMachorraModal: animal, fecha de hoy y consecuencia. Desde SeccionAcciones, además,
     días en el ciclo y, si no se ha superado el umbral (evaluarMachorraFrenteUmbral), aviso +
     casilla obligatoria

Server Action — app/(main)/vacuno/animales/[id]/actions.ts
  4. submitRegistrarMachorra(animalId)

Use Case — modules/ganadero/reproductivo/application/actions/registrarMachorra.ts
  5. valida es_reproductora
  6. checkEligibility: estado compatible (vacía o cubierta)
  7. supabase.rpc('registrar_machorra', { p_animal_id })

RPC — supabase/migrations/20260830220936_robustez_aborto_machorra_resultado_null.sql
  8.  SELECT ... FROM animal FOR UPDATE           ← bloqueo anti-concurrencia
  9.  valida es_reproductora y estado ∈ (vacia, cubierta)
 10.  busca y bloquea el ciclo abierto sin resultado más reciente
 11.  INSERT eventos (MACHORRA, CURRENT_DATE) + evento_animales (rol 'madre')
 12.  UPDATE ciclo SET fecha_fin = CURRENT_DATE, resultado = 'machorra'
        WHERE resultado IS NULL                   ← guardia de inmutabilidad
 13.  INSERT nuevo ciclo (numero_ciclo = MAX + 1, fecha_inicio = CURRENT_DATE)
 14.  UPDATE animal SET estado_reproductivo = 'vacia', fecha_prevista_parto = NULL
```

## 11.2 Pasos — varias hembras (widget de inicio)

```text
UI — WidgetRevisionReproductiva (lista de getRevisionReproductiva('vacuno'))
  1. selección de hembras + modal de confirmación

Server Action — app/(main)/home/actions.ts
  2. submitMachorraAnimales(ids)

RPC — supabase/migrations/20260924000000_registrar_machorra_animales.sql
  3. valida lista no vacía y sin IDs duplicados
  4. recorre las hembras en orden determinista por id (FOR UPDATE), para evitar bloqueos cruzados
  5. por cada una, las mismas validaciones y consecuencias que registrar_machorra
  6. cualquier fallo revierte la operación completa
```

Cada operación es una única transacción.

## 11.3 Ficheros

| Capa | Fichero |
|---|---|
| RPC una hembra (vigente) | `supabase/migrations/20260830220936_robustez_aborto_machorra_resultado_null.sql` |
| RPC varias hembras | `supabase/migrations/20260924000000_registrar_machorra_animales.sql` |
| Use Case | `modules/ganadero/reproductivo/application/actions/registrarMachorra.ts` |
| Revisión reproductiva | `modules/ganadero/reproductivo/application/queries/getRevisionReproductiva.ts` |
| Reglas de dominio | `modules/ganadero/reproductivo/domain/rules.ts` (`TRANSICIONES`), `rules/ReproductiveEligibilityRules.ts`, `rules/ReproductiveCycleRules.ts` (`shouldCreateNewCycleAfterDesenlace`) |
| Acciones disponibles | `modules/ganadero/animales/domain/availableActions.ts` |
| Server Actions | `app/(main)/vacuno/animales/[id]/actions.ts` → `submitRegistrarMachorra`; `app/(main)/home/actions.ts` → `submitMachorraAnimales` |
| UI | `modules/ganadero/animales/ui/ficha/SeccionAcciones.tsx`, `modules/ganadero/reproductivo/ui/ConfirmMachorraModal.tsx`, `ui/HistorialCarousel.tsx`, `ui/dashboard/WidgetRevisionReproductiva.tsx` |
| Regla del aviso | `modules/ganadero/reproductivo/domain/rules.ts` → `evaluarMachorraFrenteUmbral` |
| Tests y evals | `tests/machorra.test.ts` (elegibilidad, transiciones, ciclo nuevo; los casos de concurrencia contra BD están como `it.todo`), `evals/revision-reproductiva.eval.ts` (filtro de revisión, umbral por especie y aviso de Machorra antes del umbral) |

---

# 12. Observaciones

## ~~12.1 Comentario desactualizado en `availableActions.ts`~~ ✅ RESUELTO

El comentario de la regla decía que la Machorra se presentaba en el carrusel y "NO" en `SeccionAcciones`, cuando el panel de acciones sí ofrece el botón. Se corrigió para reflejar los dos puntos de entrada de la ficha.

## ~~12.4 Machorra antes del umbral sin aviso~~ ✅ RESUELTO

El panel de acciones permitía marcar una machorra en cualquier momento del ciclo, incluso el día siguiente a abrirse, sin ninguna referencia al umbral de revisión. Se mantiene la posibilidad, pero la confirmación muestra ahora los días en el ciclo y, si no se ha superado el umbral de la especie, avisa y exige una confirmación explícita (§5).

## 12.2 Fecha no seleccionable

La fecha es siempre la del registro (§7). Si el ganadero registra la Machorra días después de decidirla, la historia queda desplazada. Está anotado en `deferred.md` junto con el mismo caso del cambio de tipo productivo, con lo que habría que definir si se reabre.

## 12.3 Especie del widget

El widget de inicio pide la revisión de vacuno (`getRevisionReproductiva('vacuno')`), igual que el resto de la pantalla de inicio. Cuando se incorpore otra especie, su pantalla deberá pedir su propia revisión.

---

# 13. Invariantes del flujo

1. Solo una reproductora con un ciclo actual abierto puede registrarse como machorra.
2. La Machorra solo es válida desde `VACÍA` o `CUBIERTA`, nunca desde `GESTANTE`.
3. La Machorra es siempre una decisión explícita del usuario; nunca se infiere automáticamente.
4. El ciclo se cierra con `resultado = 'machorra'` y la fecha del registro; un resultado ya fijado nunca se sobrescribe.
5. Siempre se crea un nuevo ciclo en `VACÍA`, con la misma fecha.
6. Tras la Machorra, el estado es `VACÍA` y no hay fecha prevista de parto.
7. La Machorra no cambia el tipo productivo ni modifica vínculos madre-cría.
8. El registro de varias hembras es atómico: o se registran todas o ninguna.
9. La fecha es la del registro; el usuario no puede elegirla.
10. Marcar una machorra antes de superar el umbral de revisión de la especie requiere una confirmación explícita del usuario.

---

# 14. Relación con otros flujos

- **Revisión reproductiva** — propone las hembras que podrían requerir una revisión; la Machorra es la decisión que puede seguirla.
- **Cubrición** — una hembra en `CUBIERTA` puede registrarse como machorra si la cubrición no dio resultado.
- **Aborto** — alternativa desde `CUBIERTA`; desde `GESTANTE` es la única opción si se pierde la gestación.
- **Cambio de tipo productivo** — si el ganadero decide desechar la hembra, lo registra explícitamente; la Machorra no lo implica.
