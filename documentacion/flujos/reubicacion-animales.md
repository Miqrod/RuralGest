# Flujo — Reubicación de animales

> Documento de flujo de la Base de Conocimiento.
>
> Define cómo se registra el cambio de ubicación física de uno o varios animales, desde qué pantallas, con qué validaciones y qué consecuencias tiene sobre la historia del animal.
>
> Las secciones 1–7 describen reglas de dominio y de interfaz. La sección 8 documenta la implementación vigente como evidencia (RPC, UI, ficheros) y la sección 9 recoge discrepancias y huecos detectados y cómo se resolvieron.
>
> Los conceptos de instalación, ubicación y `CAMBIO_UBICACION` pertenecen a `documentacion/base_conocimiento/modelo/modelo_instalaciones_y_ubicaciones.md`; este documento no los repite.
>
> Fuentes: modelo de instalaciones y ubicaciones, `documentacion/agentes/claude/memory/decisions.md` (PRD014), migrations `20260906170427_rpc_registrar_reubicacion_animales.sql` (original), `20261215000001_coherencia_fechas_compra_y_reubicacion.sql` y `20261215000002_reubicacion_mensajes_con_nombre_y_crotal.sql` (vigente), `registrarReubicacionAnimales.ts`, `ReubicacionFlow.tsx`.

---

# 1. Propósito

La reubicación registra que uno o varios animales pasan a estar en otra instalación de la explotación, en una fecha determinada.

```text
animales seleccionados ──► instalación de destino + fecha ──► un CAMBIO_UBICACION por animal
                                                              + ubicación actual actualizada
```

Es un movimiento físico. No cambia el lote del animal ni genera entradas o salidas (ver §8.4 del modelo de instalaciones).

---

# 2. Qué significa la reubicación

> **Reubicación = hecho conocido de que uno o varios animales vivos cambian a una misma instalación de destino, en una misma fecha.**

Cada animal genera su propio evento `CAMBIO_UBICACION`, con su instalación de origen (la que tenía) y la de destino. La ubicación actual del animal (`ubicacion_actual_id`) es un dato derivado de esos eventos que se mantiene actualizado en la misma operación.

La reubicación es la operación explícita del usuario. Otras operaciones también cambian la ubicación como consecuencia propia, sin pasar por este flujo:

| Operación | Cambio de ubicación |
|---|---|
| Compra | Si se indica instalación: desde ninguna a esa instalación |
| Parto | Las crías vivas nacen en la instalación de la madre |
| Salida (venta o muerte) | Desde su instalación a ninguna |

---

# 3. Dónde se registra

La misma operación se ofrece desde cuatro pantallas, cada una con un modo de selección:

| Pantalla | Modo | Animales que se pueden elegir |
|---|---|---|
| Instalaciones → "Reubicar animales" (`/instalaciones/reubicar-animales`) | `global` | Todos los animales vivos, con búsqueda y filtros por ubicación y tipo productivo |
| Ficha de una instalación | `location` | Los animales que están en esa instalación |
| Ficha del animal | `individual` | Solo ese animal: el flujo empieza directamente en la elección de destino y fecha |
| Widget "Pendientes de ubicar" (inicio) | `pending` | Los animales vivos sin ubicación asignada |

---

# 4. Pasos del flujo

**Paso 1. Selección de animales** (no aparece en modo `individual`).

**Paso 2. Destino y fecha.**

- **Destino:** solo instalaciones activas que admiten animales. En modo `individual` no se ofrece la instalación en la que ya está el animal.
- **Animales que ya están en el destino:** se omiten de la operación y el formulario lo avisa. Solo los demás generan un cambio de ubicación.
- **Fecha:** entre la fecha mínima (§5) y hoy. Si se cambia el destino o la selección, la fecha elegida se conserva; si deja de ser válida porque sube la fecha mínima, el formulario lo avisa (indicando qué animal la impone y por qué) y no permite confirmar hasta corregirla.

---

# 5. Fecha de la reubicación

La fecha representa el día en que los animales cambiaron de instalación.

| La fecha no puede ser… | Motivo |
|---|---|
| futura | La reubicación es un hecho ya ocurrido |
| anterior a la fecha de nacimiento del animal (real o estimada) | El animal no existía |
| anterior a la fecha de entrada del animal | El animal todavía no estaba en la explotación |
| anterior al último cambio de ubicación del animal | La historia de ubicaciones quedaría desordenada |

Las tres últimas se comprueban animal por animal. Se permite el mismo día.

No se exige que la reubicación sea posterior a todos los eventos del animal. A diferencia de la salida, puede registrarse con una fecha anterior a otros hechos ya registrados (por ejemplo, una cubrición), y eso es coherente.

El formulario aplica la misma regla: la fecha mínima es la más reciente de todas esas referencias entre los animales que se van a mover. Si la fecha elegida deja de ser válida (por ejemplo, al cambiar la selección), se avisa de qué animal impone el límite y por qué: su último cambio de ubicación, su entrada o su nacimiento.

---

# 6. Validaciones y atomicidad

Además de la fecha, la operación exige:

- al menos un animal, sin repetidos y todos existentes;
- animales vivos;
- un destino que exista, esté activo y admita animales;
- que ningún animal de la operación esté ya en el destino.

La operación es **atómica**: si un animal o el destino no cumplen las condiciones, no se reubica ninguno. Así una misma acción no produce una reubicación parcial que el usuario no ha pedido.

Los mensajes de error identifican al animal como lo reconoce el ganadero: por su nombre y su crotal ("Lucera (ES001234561001)"), o por el que tenga.

---

# 7. Historia del animal

## 7.1 El evento

```text
codigo                CAMBIO_UBICACION
fecha                 fecha de la reubicación
ubicacion_origen_id   instalación que tenía (NULL si no tenía ninguna)
ubicacion_destino_id  instalación de destino
animal                vinculado vía evento_animales con rol 'self'
```

Los cambios de ubicación que generan otras operaciones llevan además `metadata_json.contexto` (`compra`, `parto`, `venta`, `muerte`). La reubicación explícita no lo lleva.

## 7.2 Log de historial (`EventosList`)

El cambio se muestra como "origen → destino". Desde ninguna instalación aparece como "(Alta) → destino" y hacia ninguna como "origen → (Baja)".

---

# 8. Implementación vigente (evidencia)

## 8.1 Pasos

```text
UI — cuatro puntos de entrada (§3) con ReubicacionFlow (modo global | location | individual | pending)
  1. Paso 1: selección (salvo modo individual)
  2. Paso 2: destino (listarDestinosReubicacion: activo + admite_animales) y fecha
       · animalesNoOp: ya en el destino → se omiten con aviso
       · animalesEfectivos: los que se moverán
       · fecha mínima = fechaMinimaReubicacion(efectivos): la más reciente entre último cambio
         de ubicación, entrada y nacimiento (real o estimado), con el animal y el motivo
  3. Confirmar

Server Action — submitReubicacion (app/(main)/instalaciones/actions.ts)

Use Case — modules/ganadero/instalaciones/application/actions/registrarReubicacionAnimales.ts
  4. validateRegistrarReubicacion: lista no vacía, sin duplicados, fecha no futura (día local)
  5. repository → supabase.rpc('registrar_reubicacion_animales', { p_animal_ids, p_ubicacion_destino_id, p_fecha })

RPC — supabase/migrations/20261215000002_reubicacion_mensajes_con_nombre_y_crotal.sql
  6.  valida lista (no vacía, sin duplicados), destino (existe, activo, admite animales) y fecha no futura
  7.  recorre los animales en orden por id con FOR UPDATE (evita bloqueos cruzados):
        · vivo; fecha no anterior a nacimiento, nacimiento estimado ni entrada;
        · no está ya en el destino; fecha no anterior a su último CAMBIO_UBICACION
        · INSERT eventos (CAMBIO_UBICACION, origen = ubicación actual, destino)
        · INSERT evento_animales (rol 'self')
        · UPDATE animal SET ubicacion_actual_id = destino
  8.  si falta algún animal de la lista → error (todo se revierte)
```

Toda la operación es una única transacción.

## 8.2 Ficheros

| Capa | Fichero |
|---|---|
| RPC (vigente) | `supabase/migrations/20261215000002_reubicacion_mensajes_con_nombre_y_crotal.sql` |
| RPC (versiones anteriores) | `20260906170427_rpc_registrar_reubicacion_animales.sql` (original) → `20261215000001_coherencia_fechas_compra_y_reubicacion.sql` (fechas) |
| Use Case | `modules/ganadero/instalaciones/application/actions/registrarReubicacionAnimales.ts` |
| Repositorio y mapper | `modules/ganadero/instalaciones/infrastructure/repository.ts`, `mapper.ts` |
| Consultas | `listarDestinosReubicacion.ts`, `listarAnimalesParaReubicar.ts`, `getAnimalesSinUbicacion.ts`, `getAnimalesEnInstalacion.ts` |
| Regla de la fecha mínima | `modules/ganadero/instalaciones/domain/rules.ts` (`fechaMinimaReubicacion`) |
| UI | `modules/ganadero/instalaciones/ui/reubicacion/ReubicacionFlow.tsx` |
| Puntos de entrada | `app/(main)/instalaciones/reubicar-animales/ReubicacionesGlobal.tsx`, `app/(main)/instalaciones/[id]/SeccionAnimales.tsx`, `modules/ganadero/animales/ui/ficha/SeccionAcciones.tsx`, `modules/ganadero/instalaciones/ui/dashboard/WidgetPendientesUbicacion.tsx` |
| Evals | `evals/instalaciones.eval.ts` (mapper de la reubicación, fecha no futura con el día local y fecha mínima) |
| Tests contra BD | `supabase/tests/reubicacion_animales.test.sql` (pgTAP) |

---

# 9. Discrepancias y huecos detectados

## 9.1 El formulario no limitaba la fecha por nacimiento ni por entrada — resuelto

La fecha mínima del formulario solo tenía en cuenta el último cambio de ubicación, y la regla de nacimiento y entrada (§5) solo la aplicaba el backend. Afectaba sobre todo a los animales sin ubicación previa, los del widget "Pendientes de ubicar", para los que el formulario no ponía fecha mínima.

`AnimalParaReubicar` incluye ahora la fecha de nacimiento (real y estimada) y la de entrada, y la fecha mínima se calcula con la regla pura `fechaMinimaReubicacion`, igual que en el backend. En el modo `location` no hacen falta: el animal ya tiene un cambio de ubicación en esa instalación, que nunca es anterior a su entrada ni a su nacimiento.

---

# 10. Invariantes del flujo

1. Solo se reubican animales vivos.
2. Cada animal reubicado genera un `CAMBIO_UBICACION` con su origen real y el destino.
3. La ubicación actual del animal se actualiza en la misma operación que el evento.
4. El destino existe, está activo y admite animales.
5. Un animal que ya está en el destino no forma parte de la operación.
6. La fecha no es futura ni anterior al nacimiento, a la entrada o al último cambio de ubicación de cada animal.
7. La operación es atómica: o se reubican todos o ninguno.
8. La reubicación no cambia el lote del animal.

---

# 11. Relación con otros flujos

- **Compra** — puede fijar la ubicación inicial del animal con su propio `CAMBIO_UBICACION`.
- **Parto** — las crías vivas nacen en la instalación de la madre.
- **Salida** — libera la ubicación del animal con un `CAMBIO_UBICACION` hacia ninguna.
