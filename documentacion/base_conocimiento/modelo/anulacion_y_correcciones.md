# Anulación de operaciones y correcciones

> Documento de diseño de la Base de Conocimiento.
>
> Define cómo se corrigen los errores en RuralGest sin perder la trazabilidad: qué mecanismos existen, cuándo se puede anular una operación, qué ocurre cuando no se puede y qué puede hacer un administrador cuando los datos están mal por cualquier otro motivo.
>
> Recoge también las alternativas que se valoraron y se descartaron, con su motivo, para no volver a plantearlas.
>
> **Estado:** las anulaciones **todavía no están implementadas**. Este documento fija el diseño y las reglas que deben cumplir desde ya todas las operaciones nuevas, para que nazcan preparadas (§7). La protección de los eventos en la base de datos sí está aplicada.
>
> Fuentes: decisión del usuario (`decisions.md` › "Anulación de operaciones y correcciones"), `eventos.md` (inmutabilidad), migración `20261221000000_eventos_inmutables.sql`.

---

# 1. Propósito

Los errores ocurrirán aunque los formularios validen y pidan confirmación. El sistema debe permitir corregirlos **sin falsear la historia**: lo que se registró queda registrado, y la corrección también.

El ganadero no debe necesitar conocer las reglas internas del sistema para corregir un error que acaba de cometer.

---

# 2. Mecanismos de corrección

| Mecanismo | Para qué | Cómo |
|---|---|---|
| **Edición de datos** | Corregir información descriptiva del animal (nombre, número de hierro, raza…) | Se modifica el dato y el cambio queda en un historial de modificaciones (campo, valor anterior, valor nuevo, fecha, usuario, motivo). No genera eventos |
| **Anulación** | Deshacer una operación (un hecho registrado) mientras ningún hecho posterior dependa de ella | Evento nuevo de anulación que apunta al original (§4) |
| **Acción correctora** | Corregir una operación que ya no se puede anular: tiene hechos posteriores o consecuencias externas | Operación específica para cada caso, que respeta todas sus consecuencias |
| **Corrección administrativa** | Datos incorrectos que ninguno de los mecanismos anteriores puede corregir: un fallo de una RPC, un dato que se escapó… | Fuera de la aplicación, por un administrador, con un protocolo (§6) |

Los tres primeros son para el uso normal de la aplicación. El cuarto es excepcional.

---

# 3. Principios

1. **Un evento nunca se borra ni se modifica.** Tampoco para anularlo.
2. **Anular es registrar un hecho nuevo:** "esta operación se anuló", con su motivo, su fecha y su autor.
3. **Una operación se puede anular mientras no haya ocurrido después ningún hecho que dependa de ella.** En cuanto se registra algo posterior sobre los mismos animales, la operación queda **consolidada**: ya no se anula, se corrige con una acción correctora.
4. **No hay plazo.** Si se puede anular, se puede anular aunque hayan pasado días; si no se puede, no se puede aunque haya pasado un minuto. Lo que decide es la dependencia, no el tiempo.
5. **Cada tipo de operación define sus propias reglas de anulación.** No existe un mecanismo genérico que intente deshacer cualquier cosa sin entender sus consecuencias. La infraestructura puede ser común; las reglas, no.
6. **Las operaciones masivas se anulan animal por animal.** Una operación sobre diez animales se registra de forma atómica, pero cada animal tiene su propio evento y su anulación se decide individualmente.
7. **Lo anulado no cuenta.** Un evento anulado se conserva en el historial (señalado como anulado), pero queda fuera de los estados, los listados, la analítica y las validaciones de fechas.

---

# 4. Anulación

## 4.1 Mecanismo

```text
evento original (nunca cambia)
      ▲
      │ evento_referencia_id
evento ANULACION: motivo, fecha, autor (created_by)
      │
      └── la RPC de anulación restaura el estado anterior de los animales afectados
```

- La columna `eventos.evento_referencia_id` ya existe para este fin, aún sin uso.
- Habrá un tipo de evento nuevo para la anulación.
- Una operación ya anulada no se puede anular de nuevo. Una anulación no se anula: si fue un error, se vuelve a registrar la operación.

## 4.2 Por qué hace falta guardar el estado anterior

Los estados de los animales (estado reproductivo, ubicación, ciclo, vínculo materno, tipo productivo) **no se recalculan a partir de los eventos**: cada RPC los actualiza al registrar la operación. Para deshacer una operación hay que saber cómo estaba todo antes. Por eso cada operación debe guardar en su evento el estado anterior de lo que cambia (§7).

## 4.3 Criterio de anulabilidad

Una operación se puede anular si se cumplen todas estas condiciones:

1. Su tipo admite anulación (§5).
2. No está ya anulada.
3. **No hay hechos posteriores** sobre ninguno de los animales afectados, incluidos los relacionados: la madre y sus crías en un parto, las crías destetadas implícitamente en una salida…
4. No tiene consecuencias externas que lo impidan: por ejemplo, una venta ya facturada.
5. El estado anterior se puede restaurar con lo guardado en el evento.
6. El usuario tiene permiso (hasta que existan roles funcionales: cualquier usuario autenticado).

La comprobación la hace siempre el backend. La interfaz puede ofrecer la acción solo cuando se cumplen las condiciones, pero la autoridad es la RPC.

## 4.4 "Deshacer" justo después de una acción

Un botón "Deshacer" tras registrar una operación es simplemente un **atajo** a la misma anulación, cuando se cumplen las condiciones. No es un mecanismo distinto ni borra nada.

---

# 5. Catálogo de operaciones

Nivel de anulabilidad de cada operación actual:

- **Simple:** solo afecta a ese animal.
- **Compuesta:** afecta también a otros animales.
- **No anulable:** tiene consecuencias externas.

| Operación | Nivel | Qué habría que restaurar | Qué guarda hoy el evento |
|---|---|---|---|
| Reubicación (`CAMBIO_UBICACION`) | Simple | Ubicación anterior | El origen (`ubicacion_origen_id`): suficiente |
| Cubrición | Simple | Estado reproductivo y fecha prevista de parto anteriores | Macho y tipo de cubrición; falta el estado anterior |
| Confirmación de gestación | Simple | Estado reproductivo, fecha prevista y padre anteriores | Semanas de gestación; falta el estado anterior |
| Aborto | Simple | Reabrir el ciclo cerrado y anular el ciclo nuevo; estado anterior | Nada específico |
| Machorra (individual o masiva) | Simple, por animal | Reabrir el ciclo cerrado y anular el ciclo nuevo; estado anterior | Nada específico |
| Cambio de tipo productivo | Simple | Tipo anterior; reabrir el ciclo cerrado con `cierre_manual` o anular el ciclo 1 creado | Tipo anterior y nuevo; falta lo relativo al ciclo |
| Compra (entrada) | Simple | El animal deja de constar en la explotación (falta definir cómo queda un animal cuyo alta se anula) | — |
| Parto | **Compuesta** | Estado de la madre y su ciclo; anular las crías creadas y sus vínculos | Número de nacidos, vivos y muertos, tipo de parto |
| Destete (una o varias crías) | **Compuesta** | Vínculo y tipo (Recría → Cría) de cada cría; cierre del ciclo de la madre | Nada específico |
| Salida (venta/muerte) sin dependencias maternas | Simple | Estado vital, ubicación y ciclos abiertos que cerró | — |
| Salida que genera destetes implícitos | **Compuesta** | Además, los vínculos y tipos de las crías o de la madre | — |
| Venta facturada (futuro módulo financiero) | **No anulable** | — | Se corrige con una acción correctora: en lo económico, factura rectificativa |

La **identificación** (asignar el crotal) no es un evento sino una actualización del animal: se corregirá con la edición de datos, no con la anulación.

---

# 6. Correcciones administrativas

## 6.1 Cuándo se usan

Cuando los datos están mal y ningún mecanismo de la aplicación lo puede corregir. Por ejemplo:
- una RPC con un fallo que generó datos incorrectos;
- un dato erróneo en una operación ya consolidada para la que aún no existe acción correctora;
- una incoherencia detectada entre tablas.

La realidad que muestra el sistema no puede quedarse falsa por no tener un mecanismo previsto: alguien tiene que poder corregirla.

## 6.2 Quién puede

La aplicación usa el rol `authenticated`, que **solo puede leer los eventos** (migración `20261221000000`) y no puede alterar el historial ni llamando directamente a la API.

El **administrador** conserva todos los permisos a través de:
- el **rol `postgres`**: editor SQL del panel de Supabase, `psql`, `supabase db query`;
- la clave **`service_role`**, que la aplicación no usa.

La protección cierra la puerta a manipular el historial desde la aplicación; la puerta de emergencia del administrador queda abierta.

## 6.3 Las tres vías

| Vía | Cuándo | Ventajas | Inconvenientes |
|---|---|---|---|
| **A. Editor SQL como administrador** | Corrección puntual y urgente que afecta a pocos registros | Disponible siempre; control total | No deja rastro en la aplicación; requiere saber lo que se hace; un error se paga caro |
| **B. Migración de corrección de datos** | Error sistemático, sobre todo si viene de un fallo de una RPC y afecta a varios registros | Queda versionada en git con su explicación; se prueba antes en local; es repetible | Requiere prepararla; no es inmediata |
| **C. Correcciones de administrador dentro de la app** (futuro) | Que un usuario con rol de administrador corrija desde la interfaz, bajo su responsabilidad | Con interfaz, motivo obligatorio y registro de quién y por qué | Necesita roles funcionales: PRD de usuarios y permisos (`deferred.md`) |

**Hoy se usan la A y la B. La C llegará con el PRD de usuarios y permisos.**

## 6.4 Protocolo

**Antes de corregir:**
1. **Entender la causa.** Si es un fallo de una RPC, se corrige primero la RPC (migración nueva, partiendo de su versión más reciente; CLAUDE.md §11) y se añade un test pgTAP que reproduzca el fallo. Si no, el error se seguirá produciendo.
2. **Delimitar el alcance:** qué registros están mal, por qué y cuáles deberían ser los valores correctos. Consultarlo antes con un `SELECT`.
3. **Elegir la vía:** pocos registros y urgente → A; error sistemático o derivado de una RPC → B.
4. **Preferir siempre la corrección que conserva la historia:** si se puede expresar como un hecho nuevo (anulación o acción correctora), mejor que modificar datos. Modificar o borrar un evento es el último recurso.

**Vía A (editor SQL):**
1. Probar la sentencia antes en local, si es posible, con los mismos datos.
2. Ejecutarla dentro de una transacción (`BEGIN; … SELECT de comprobación …; COMMIT;`), comprobando el resultado antes del `COMMIT`.
3. Anotar la corrección en el registro (§6.6).

**Vía B (migración de corrección):**
1. Nombre descriptivo: `AAAAMMDDHHMMSS_correccion_<qué>.sql`.
2. Cabecera de comentario con el motivo, el alcance (qué registros y por qué) y la causa, con referencia a la migración que corrigió la RPC si la hay.
3. Sentencias acotadas: `WHERE` que identifique exactamente los registros afectados. Nunca un `UPDATE` sin `WHERE`.
4. Idempotente si es posible: aplicarla dos veces no debe estropear nada.
5. Probarla en local (`./scripts/verify-all.sh`) y comprobar con un `SELECT` que los datos quedan como deben.
6. Anotarla en el registro (§6.6) con el nombre de la migración.

**Después de corregir:** comprobar que los estados derivados (estado reproductivo, ciclos, ubicación…) son coherentes con los eventos corregidos.

## 6.5 Lo que no se hace

- Dar a `authenticated` permisos de escritura sobre los eventos "para poder corregir": abriría la puerta a cualquier usuario con sesión.
- Corregir sin dejar rastro.
- Corregir los datos sin corregir la causa.

## 6.6 Registro de correcciones administrativas

Toda corrección por las vías A o B se anota aquí:

| Fecha | Vía | Qué se corrigió y por qué | Registros afectados | Migración / sentencia |
|---|---|---|---|---|
| — | — | (sin correcciones hasta la fecha) | — | — |

---

# 7. Preparación ya aplicada y reglas para lo nuevo

**Aplicado:**
- Los eventos son inmutables también en la base de datos: `authenticated` no puede crearlos, modificarlos ni borrarlos directamente (migración `20261221000000_eventos_inmutables.sql`). Lo comprueba `supabase/tests/permisos_catalogo.test.sql`.

**Reglas para toda operación (RPC) nueva:**
1. **Guardar en su evento el estado anterior de lo que cambia** (en `metadata_json`), lo necesario para restaurarlo si se anula: estado reproductivo, tipo productivo, ubicación, ciclo afectado…
2. **Documentar en su flujo su nivel de anulabilidad** (simple, compuesta o no anulable) y qué habría que restaurar, y añadirla al catálogo (§5).
3. Si es masiva, **un evento por animal**, para poder anular cada uno por separado.

Las RPC actuales se adaptarán una a una cuando se implemente su anulación.

---

# 8. Pendiente para cuando se implemente

- Tipo de evento de anulación y RPC de anulación por tipo de operación, empezando por las simples.
- **Excluir los eventos anulados** en todas las lecturas. Hoy leen eventos:
  - las consultas `getFechaMinimaSalida`, `ubicacionHistoricaEnFecha`, `listarEventosDeAnimal`, `getHistorialReproductivo`, `getHistoricalReproductiveActivity`, `getDesenlacesCriasPeriodo` y `getCicloAbiertoParaFicha`;
  - los repositorios de animales, reproductivo e instalaciones;
  - y las RPC `registrar_aborto`, `registrar_confirmacion_gestacion`, `registrar_cubricion`, `registrar_destete_crias`, `registrar_parto` y `registrar_salida_animal`, en sus validaciones de "último hecho registrado".
- Decidir cómo se marca un evento anulado para las consultas: deducirlo de la existencia del evento de anulación, o una marca en el original que solo pueda escribir la RPC de anulación.
- Agrupación de operaciones masivas (entidad `operacion`, prevista con la salida masiva), para mostrar una operación y anular sus animales individualmente.
- Interfaz: acción "Anular" en el historial y la ficha cuando se cumplan las condiciones; atajo "Deshacer" tras registrar una operación; evento anulado señalado en el historial.

---

# 9. Alternativas descartadas

Valoradas y descartadas por el usuario. No volver a plantearlas salvo que cambie algo de fondo.

| Alternativa | Motivo del descarte |
|---|---|
| **Acciones provisionales** que solo se hacen definitivas al confirmarlas o al registrar otra acción posterior | Ambigüedad en toda la app (¿la vaca está vendida o no?), confirmaciones que se olvidan y hechos "a medias" que contradicen que los eventos son hechos. La idea útil, que una operación se consolida con la siguiente, queda recogida en el criterio de anulabilidad (§4.3) |
| **Plazo máximo para anular** (p.ej. 7 días, configurable) | Lo que decide si una operación se puede deshacer es la dependencia, no el tiempo. Si se puede anular, se puede; si no, hay que ir a la acción correctora |
| **Corregir con la operación inversa** (p.ej. una salida para corregir una entrada errónea) | Inventaría hechos que no ocurrieron: una venta o una muerte falsas. Se anula la operación errónea |
| **Mecanismo genérico** que deshace cualquier operación | No entiende las consecuencias de cada tipo (crías, ciclos, vínculos, facturas). Cada tipo define sus reglas |
| **Borrar o modificar el evento** para corregirlo desde la aplicación | Rompe la trazabilidad. Solo como último recurso administrativo (§6.4) |
| **Dar permisos de escritura sobre eventos a `authenticated`** para poder corregir | Cualquier usuario con sesión podría alterar el historial. El administrador ya tiene su vía (§6.2) |
