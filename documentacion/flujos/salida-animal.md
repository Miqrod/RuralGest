# Flujo — Salida de animal (venta / muerte)

> Documento de flujo de la Base de Conocimiento.
>
> Define qué significa la salida de un animal de la explotación, cuándo está permitida y qué consecuencias tiene sobre el propio animal, su ubicación, sus vínculos maternos y sus ciclos reproductivos.
>
> Las secciones 1–9 describen reglas de dominio. La sección 10 documenta la implementación vigente como evidencia (RPC, UI, ficheros) y la sección 11 recoge discrepancias y huecos detectados.
>
> Fuentes: `documentacion/base_conocimiento/dominios/reproductivo.md`, `documentacion/base_conocimiento/modelo/modelo_reproductivo.md`, `documentacion/base_conocimiento/modelo/modelo_instalaciones_y_ubicaciones.md`, `documentacion/agentes/claude/memory/decisions.md`, migration `20261213000001_registrar_salida_animal_coherencia_fechas.sql` (versión vigente de `registrar_salida_animal`), `FormSalidaAnimal.tsx`, `EventosList.tsx`, `HistorialCarousel.tsx`.

---

# 1. Propósito

Un animal sale de la explotación por dos motivos:

| Motivo | Significado | Estado vital resultante |
|---|---|---|
| `venta` | El animal se transfiere a un tercero | `vendido` |
| `muerte` | El animal fallece en la explotación | `muerto` |

Los dos motivos comparten el mismo flujo y la misma operación transaccional. La distinción se conserva en el evento, en el estado vital y en las consecuencias que se anotan en la historia.

La salida pertenece al dominio ganadero, pero puede tener consecuencias reproductivas: finalizar vínculos maternos y cerrar ciclos.

---

# 2. Qué significa la salida

> **Salida = hecho conocido de que un animal deja de formar parte de la explotación, por venta o por muerte, en una fecha determinada.**

Es un hecho real y se persiste siempre como evento `SALIDA` con su motivo.

La salida no representa:

- un desenlace reproductivo (no asigna resultado a ningún ciclo);
- un Destete explícito;
- un cambio de tipo productivo.

Las consecuencias sobre la ubicación, los vínculos y los ciclos se derivan del hecho y se registran en la misma operación.

---

# 3. Precondiciones

1. El animal está **vivo**. Un animal vendido o muerto no puede volver a salir.
2. El motivo es `venta` o `muerte`.

La salida **no exige ningún tipo productivo**: puede salir cualquier animal de la explotación. Las consecuencias reproductivas solo se aplican cuando la salida afecta a una dependencia materna activa (§6) o a un animal con ciclos abiertos (§7).

---

# 4. Fecha de la salida

La fecha representa el día en que se produjo la venta o el fallecimiento. El formulario la llama "Fecha de venta" o "Fecha de fallecimiento" según el motivo.

> **La salida es el último hecho de la vida del animal en la explotación.** Su fecha no puede ser anterior a ningún hecho ya registrado del animal.

| La fecha de salida no puede ser… | Motivo |
|---|---|
| futura | La salida es un hecho ya ocurrido |
| anterior a la fecha de nacimiento | El animal no existía |
| anterior a la fecha de entrada | El animal todavía no estaba en la explotación |
| anterior al último evento registrado del animal | Ese hecho se observó con el animal en la explotación: una cubrición, un cambio de ubicación o el destete de una de sus crías implican que todavía no había salido |
| anterior al inicio de un ciclo reproductivo abierto | La salida cierra ese ciclo con su fecha, y un ciclo no puede terminar antes de empezar |

Se permite el mismo día que el último hecho registrado. Se usa la fecha de nacimiento real; la estimada no es un hecho registrado.

Si la fecha incumple alguna regla, la salida se rechaza con un mensaje que indica qué fecha contradice (por ejemplo, "anterior al último hecho registrado del animal (CUBRICION del 2026-05-10)"). El formulario evita el error antes de enviar: el selector no permite elegir una fecha anterior a la mínima y, debajo, explica el límite ("No puede ser anterior al 10/05/2026, fecha del último hecho registrado del animal").

La misma fecha se aplica a todas las consecuencias de la operación: el evento `SALIDA`, el cambio de ubicación final, los `DESTETE` implícitos y el cierre de ciclos.

---

# 5. Consecuencias sobre el animal que sale

| Dato | Valor tras la salida |
|---|---|
| `estado_vital` | `vendido` o `muerto` |
| `fecha_salida` | Fecha de la salida |
| `estado_reproductivo` | `NULL` |
| `fecha_prevista_parto` | `NULL` |
| `ubicacion_actual_id` | `NULL` |

## 5.1 Ubicación

Si el animal tenía una ubicación asignada, se registra un evento `CAMBIO_UBICACION` desde esa instalación hacia ninguna (`destino = NULL`), con `metadata_json.contexto` igual al motivo (`venta` o `muerte`). Así la historia de ubicaciones refleja que el animal abandonó la explotación.

Si no tenía ubicación, no se registra ningún cambio de ubicación.

---

# 6. Consecuencias sobre los vínculos maternos

La salida finaliza las dependencias maternas que estén activas. Para dejar constancia en la historia, genera un `DESTETE` implícito, asociado al ciclo del Parto que originó la cría. No es un Destete explícito: el hecho real sigue siendo la salida.

El `DESTETE` implícito se vincula siempre a la madre y a la cría. Su `metadata_json` indica quién ha salido:

| Quién sale | Clave | Valor |
|---|---|---|
| La madre | `cierre_por_salida_madre` | `venta` / `muerte` |
| La cría | `cierre_por_salida_cria` | `venta` / `muerte` |

## 6.1 Sale una cría con vínculo activo

Se aplica cuando el animal que sale mantiene un vínculo materno activo y su madre y su Parto de origen son conocidos.

- El vínculo materno pasa a `finalizado`.
- Se registra un `DESTETE` implícito con `cierre_por_salida_cria`.
- La cría **no** pasa a `Recría`: deja la explotación como `Cría`.
- Si ya no queda ninguna cría viva con vínculo activo de ese Parto, el ciclo del Parto se cierra con la fecha de la salida, conservando su resultado `parto`.

## 6.2 Sale una madre con crías dependientes

Por cada cría viva que mantiene un vínculo activo con ella:

- se registra un `DESTETE` implícito con `cierre_por_salida_madre`;
- el vínculo materno pasa a `finalizado`;
- si la cría todavía es `Cría`, pasa a `Recría`.

La genealogía (`madre_id`) se conserva en todos los casos.

---

# 7. Consecuencias sobre los ciclos reproductivos

Todos los ciclos del animal que salen que permanezcan abiertos se cierran con la fecha de la salida: tanto el ciclo actual como los ciclos de Parto que todavía esperaban destetes.

- Los resultados ya establecidos se conservan: un ciclo de Parto mantiene `resultado = 'parto'`.
- Un ciclo sin resultado queda cerrado con `resultado = NULL`. La salida no es un desenlace reproductivo y no asigna `cierre_manual` ni ningún otro resultado.
- No se crea ningún ciclo nuevo para un animal que ha causado baja.

---

# 8. Historia del animal

## 8.1 Eventos

```text
SALIDA            fecha, motivo (venta | muerte); vinculado al animal que sale
CAMBIO_UBICACION  solo si tenía ubicación; origen = su instalación, destino = NULL,
                  metadata_json.contexto = motivo; rol 'self'
DESTETE           uno por cada dependencia materna finalizada; ciclo del Parto de la cría;
                  roles 'madre' y 'cria'; metadata_json con la clave de §6
```

## 8.2 Log de historial (`EventosList`)

- La salida aparece en la categoría **Salida**.
- El cambio de ubicación final se muestra como "<instalación> → (Baja)", con el motivo entre paréntesis.
- El `DESTETE` implícito se anota en la ficha del otro animal: "(venta madre)" o "(muerte madre)" en la cría cuando sale la madre, y "(venta cría)" o "(muerte cría)" en la madre cuando sale la cría.

## 8.3 Carrusel reproductivo (`HistorialCarousel`)

Un ciclo cerrado por la salida, sin resultado, muestra una entrada final "Animal vendido · Historia reproductiva finalizada" o "Animal fallecido · Historia reproductiva finalizada", con la fecha de cierre. Es una entrada de presentación derivada del estado del ciclo, no un evento.

---

# 9. Ejemplo

```text
Madre M (Reproductora, VACÍA, ciclo 3 abierto)
├── Cría A  (Cría, vínculo activo, Parto del ciclo 2)
└── Cría B  (Recría, vínculo finalizado)

Se registra la venta de M el 10/11:

M          estado_vital = vendido, estado_reproductivo = NULL, ubicación = NULL
Ciclo 2    fecha_fin = 10/11, resultado = parto      (esperaba el destete de A)
Ciclo 3    fecha_fin = 10/11, resultado = NULL
Cría A     vínculo finalizado, Cría → Recría
           DESTETE implícito { cierre_por_salida_madre: "venta" } en el ciclo 2
Cría B     sin cambios
```

---

# 10. Implementación vigente (evidencia)

## 10.1 Pasos

```text
UI — ficha del animal
  1. SeccionAcciones: "Registrar salida" (solo animales vivos)
  2. FormSalidaAnimal
       · motivo: venta / muerte
       · fecha (aparece al elegir motivo): entre la fecha mínima (getFechaMinimaSalida →
         fechaMinimaSalida) y hoy, con una nota que explica el límite
  3. AlertDialog de confirmación

Server Action — app/(main)/vacuno/animales/[id]/actions.ts
  4. submitVentaAnimal(animalId, fecha) · submitMuerteAnimal(animalId, fecha)

Use Case — modules/ganadero/animales/application/actions/registrarVentaAnimal.ts · registrarMuerteAnimal.ts
  5. getAnimalById + assertAnimalPuedeSalir (estado_vital = 'vivo')
  6. repository → supabase.rpc('registrar_salida_animal', { p_animal_id, p_motivo, p_fecha })

RPC — supabase/migrations/20261213000001_registrar_salida_animal_coherencia_fechas.sql
  7.  SELECT ... FROM animal FOR UPDATE                     ← bloqueo anti-concurrencia
  8.  valida estado_vital = 'vivo' y motivo (venta | muerte)
  8b. valida la fecha antes de cualquier escritura: no futura, ni anterior al nacimiento, a la
        entrada, al último evento del animal o al inicio de un ciclo abierto (§4)
  9.  INSERT eventos (SALIDA, motivo) + evento_animales
 10.  UPDATE animal: estado_vital, estado_reproductivo = NULL, fecha_prevista_parto = NULL,
        fecha_salida, ubicacion_actual_id = NULL
 11.  si tenía ubicación: CAMBIO_UBICACION (origen → NULL, contexto = motivo)
 12.  si es una cría con vínculo activo: vínculo finalizado + DESTETE implícito
        (cierre_por_salida_cria) + cierre del ciclo del Parto si no quedan vínculos activos
 13.  por cada cría propia viva con vínculo activo: DESTETE implícito (cierre_por_salida_madre)
        + vínculo finalizado + Cría → Recría
 14.  UPDATE ciclo_reproductivo SET fecha_fin = p_fecha para todos sus ciclos abiertos
        (el resultado no se toca)
```

Toda la operación es una única transacción.

## 10.2 Ficheros

| Capa | Fichero |
|---|---|
| RPC (vigente) | `supabase/migrations/20261213000001_registrar_salida_animal_coherencia_fechas.sql` |
| RPC (versiones anteriores) | `20260618000001_rpcs_transaccionales.sql` (original) → … → `20260928224734_fix_registrar_salida_animal_destete_implicito.sql` → `20261213000000_renombrar_claves_destete_implicito.sql` |
| Reglas de dominio | `modules/ganadero/animales/domain/rules.ts` → `assertAnimalPuedeSalir`, `fechaMinimaSalida` |
| Fecha mínima para el formulario | `modules/ganadero/animales/application/queries/getFechaMinimaSalida.ts` |
| Use Cases | `modules/ganadero/animales/application/actions/registrarVentaAnimal.ts`, `registrarMuerteAnimal.ts` |
| Repositorio y mappers | `modules/ganadero/animales/infrastructure/repository.ts`, `mapper.ts` |
| Server Actions | `app/(main)/vacuno/animales/[id]/actions.ts` → `submitVentaAnimal`, `submitMuerteAnimal` |
| UI | `modules/ganadero/animales/ui/salida/FormSalidaAnimal.tsx`, `modules/ganadero/animales/ui/ficha/SeccionAcciones.tsx` |
| Historial y carrusel | `modules/ganadero/animales/ui/ficha/EventosList.tsx`, `modules/ganadero/reproductivo/ui/HistorialCarousel.tsx` |
| Analítica | `modules/ganadero/reproductivo/application/queries/getDesenlacesCriasPeriodo.ts` (clasifica los destetes implícitos) |
| Evals | `evals/salida-animal.eval.ts` |
| Verificación del RPC contra BD | `supabase/tests/salida_animal.test.sql` (pgTAP: fechas y destete implícito) |

---

# 11. Discrepancias y huecos detectados

## ~~11.1 La fecha de la salida no se validaba~~ ✅ RESUELTO

El formulario solo impedía fechas futuras y la RPC no validaba la fecha. Por eso:

- una salida podía registrarse con una fecha anterior al nacimiento o a la entrada del animal, o anterior a hechos ya registrados;
- si era anterior al inicio de un ciclo abierto, el cierre del ciclo violaba `chk_fechas_ciclo` y la operación fallaba con un error genérico;
- el `DESTETE` implícito de una cría podía quedar con una fecha anterior a su nacimiento.

Ahora la RPC rechaza cualquier fecha anterior al último hecho registrado del animal, con un mensaje para cada caso, y el formulario limita el selector de fecha (§4).

## ~~11.2 Documento desfasado~~ ✅ RESUELTO

La versión anterior de este documento describía la RPC original: sin cambio de ubicación, sin `DESTETE` implícito, sin cierre de ciclos y con un rol `'sujeto'` que ya no existe. Se reescribió a partir de la versión vigente.

---

# 12. Invariantes del flujo

1. Solo un animal vivo puede salir de la explotación.
2. Toda salida genera un evento `SALIDA` real con su motivo.
3. El animal que sale queda sin estado reproductivo, sin fecha prevista de parto y sin ubicación.
4. Si tenía ubicación, se registra un `CAMBIO_UBICACION` hacia ninguna.
5. Toda dependencia materna activa que afecte al animal se finaliza y se deja constancia con un `DESTETE` implícito en el ciclo del Parto de la cría.
6. Cuando sale la madre, sus crías que todavía son `Cría` pasan a `Recría`. Cuando sale la cría, no cambia su tipo.
7. Todos los ciclos abiertos del animal se cierran con la fecha de la salida, conservando su resultado; la salida no asigna ningún resultado.
8. No se crea ningún ciclo nuevo para un animal que ha causado baja.
9. La genealogía se conserva siempre.
10. La salida no exige ningún tipo productivo.
11. La fecha de salida no es futura ni anterior a ningún hecho ya registrado del animal (nacimiento, entrada, último evento, inicio de un ciclo abierto).

---

# 13. Relación con otros flujos

- **Destete** — la salida finaliza vínculos sin ser un Destete explícito; deja un `DESTETE` implícito con la clave de §6. El Destete explícito exige que la cría sea `Cría`; la salida no.
- **Parto** — el ciclo del Parto puede cerrarse por la salida de su última cría dependiente o por la salida de la madre.
- **Cambio de tipo productivo** — también cierra el ciclo actual, pero con `cierre_manual`; la salida lo cierra sin resultado.
- **Instalaciones** — la salida libera la ubicación del animal con un `CAMBIO_UBICACION` final.

---

# 14. Cómo añadir un nuevo motivo de salida

1. Añadir el valor en `motivos_movimiento` (migración SQL).
2. Añadir el motivo y su estado vital resultante en `registrar_salida_animal` (hoy solo acepta `venta` y `muerte` y rechaza cualquier otro).
3. Añadir el valor en el schema Zod de `FormSalidaAnimal` y su etiqueta de fecha (`FECHA_LABEL`).
4. Crear el input en `domain/types.ts`, el use case y la server action.
5. Revisar las consecuencias reproductivas: la clave del `DESTETE` implícito guarda el motivo como valor, así que un motivo nuevo aparecería en la ficha y en la analítica.
6. Regenerar los tipos de Supabase.
