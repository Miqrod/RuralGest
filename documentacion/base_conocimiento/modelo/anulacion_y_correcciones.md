# Anulación de operaciones y correcciones

> Documento de diseño de la Base de Conocimiento.
>
> Define cómo se corrigen los errores en RuralGest sin perder la trazabilidad: cómo se previenen, qué mecanismos tiene el usuario para corregirlos, cuándo puede usarlos y qué puede hacer un administrador cuando ninguno sirve.
>
> Recoge también las alternativas que se valoraron y se descartaron, con su motivo, para no volver a plantearlas.
>
> **Estado:** las anulaciones y las correcciones **todavía no están implementadas**. Este documento fija la base de la solución y las reglas que deben cumplir desde ya las operaciones nuevas (§7). La protección de los eventos en la base de datos sí está aplicada. La implementación se hará paso a paso y caso a caso (§13).
>
> Fuentes: decisión del usuario (`decisions.md` › "Anulación de operaciones y correcciones"), `eventos.md` (inmutabilidad), migración `20261221000000_eventos_inmutables.sql`.

---

# 1. Propósito y filosofía

Los errores ocurrirán aunque los formularios validen y pidan confirmación. Varias personas usarán la aplicación, y cada error que solo pueda corregir un perfil técnico genera dependencia y frustración. El usuario debe poder corregir por sí mismo los errores más frecuentes, **sin falsear la historia**: lo que se registró queda registrado, y la corrección también.

El equilibrio que se busca está entre dos extremos:

- **No hacer nada** y resolverlo todo por la vía administrativa.
- **Un motor** que corrija automáticamente cualquier cosa, en cualquier momento, rehaciendo todo lo que vino después. Requeriría una gran infraestructura y condicionales escondidos por todo el código, y cada cambio futuro sería un riesgo de estropear algo sin querer.

**La filosofía:**

- Se corrigen por la vía ordinaria los **errores próximos**: los que se detectan inmediatamente o poco después de registrarlos, antes de que otros hechos dependan de ellos.
- Se permiten **operaciones simples**, que tienen en cuenta el contexto del animal y **no repercuten en otros eventos**. La aplicación nunca hace un "viaje en el tiempo" para corregir varios eventos a la vez.
- Lo demás se resuelve con una **corrección administrativa quirúrgica**, con control de lo que se hace y de sus consecuencias.
- **No se busca una solución única y general.** Se sienta una base común y después cada caso se diseña a medida, con sus particularidades.

---

# 2. Los tres pilares

## 2.1 Prevención

Evitar el error es más barato que corregirlo:

- flujos y formularios lo más claros posible;
- validaciones en el backend que impiden estados incoherentes;
- un **resumen de confirmación** antes de guardar las operaciones con más consecuencias (parto, salida, destete…): qué se va a registrar y qué va a cambiar;
- un botón **"Deshacer"** justo después de registrar una operación (§4.6).

## 2.2 Anulación

Para el hecho que **no ocurrió** o que **no debe seguir considerándose válido**: no debería existir. Solo se puede anular lo que el sistema detecta que se puede anular (§4.1). La anulación es definitiva.

## 2.3 Corrección

Para el hecho que **sí ocurrió**, pero no se registró del todo bien. Dos formas:

- **Corrección de datos** (revisión): un parámetro del evento es erróneo (el padre, la fecha, el tipo de parto, una observación…). Se crea una nueva revisión del mismo evento, que sigue siendo el mismo evento (§5.1).
- **Acción correctora**: corregir el error tiene consecuencias que una simple revisión no resuelve, como crear o eliminar una cría. Es una operación específica, diseñada para ese caso (§5.3).

Las correcciones tampoco deben pisar hechos posteriores (§4.1).

## 2.4 Cuadro de mecanismos

| Mecanismo | Cuándo | Cómo |
|---|---|---|
| **Corrección de datos** | El hecho ocurrió; un parámetro es erróneo | Revisión inmutable del mismo evento (§5.1) |
| **Anulación** | El hecho no ocurrió | Registro de anulación vinculado al evento, que queda definitivamente excluido (§4) |
| **Acción correctora** | El hecho ocurrió; corregirlo tiene consecuencias propias | Operación específica de ese caso (§5.3) |
| **Corrección administrativa** | Ningún mecanismo ordinario es seguro, o hay una inconsistencia técnica | Fuera de la aplicación, por un administrador, con un protocolo (§6) |
| **Edición de datos del animal** | Información descriptiva del animal (nombre, número de hierro, raza…), que no es un evento | Se modifica el dato y el cambio queda en un historial de modificaciones (campo, valor anterior, valor nuevo, fecha, usuario, motivo) |

Los cuatro primeros afectan a eventos. Los tres primeros son para el uso normal de la aplicación; la corrección administrativa es excepcional.

---

# 3. Principios

1. **Lo registrado no se sobrescribe ni se elimina.** Los errores se corrigen **añadiendo** información: una revisión, un registro de anulación o una operación nueva.
2. **La identidad y la naturaleza de un evento no cambian nunca.** Una revisión corrige sus parámetros, no su tipo. Si el tipo es erróneo (era un aborto, no un parto), se anula y se registra el correcto.
3. **Lo vigente de un evento** es su registro original más su última revisión, siempre que no esté anulado.
4. **Solo se corrige o anula el último hecho** de todo lo que tocó el evento (§4.1). Lo que no cumpla esta regla va a la vía administrativa.
5. **No hay plazo.** La proximidad la da la regla del último hecho: un error detectado enseguida casi siempre la cumple; uno detectado meses después casi nunca.
6. **Cada tipo de operación define sus propias reglas:** si se puede anular, qué parámetros se pueden corregir y qué acciones correctoras admite. No existe un mecanismo genérico que deshaga o edite cualquier cosa sin entender sus consecuencias. La infraestructura es común; las reglas, no.
7. **Las operaciones masivas se anulan y corrigen animal por animal.** Una operación sobre diez animales se registra de forma atómica, pero cada animal tiene su propio evento.
8. **Lo anulado no cuenta.** Un evento anulado se conserva en el historial, señalado como anulado, pero queda fuera de los estados, los listados, la analítica y las validaciones.
9. **La autoridad es el backend.** La interfaz solo ofrece una corrección cuando es posible, pero la comprobación la hace siempre la RPC.

**Única excepción al principio 1:** al anular un evento que **creó animales** (un parto, una compra), se eliminan esos animales y sus participaciones en los eventos, dejando constancia en el registro de anulación (§4.4).

---

# 4. Anulación

## 4.1 Regla del último hecho

> Un evento se puede anular o corregir **solo si es el último hecho vigente de todo lo que tocó**:
> - los animales que participan en él;
> - su ciclo reproductivo;
> - su lote;
> - y las entidades que creó (por ejemplo, las crías de un parto).
>
> Si existe cualquier hecho posterior sobre alguno de ellos, la operación ordinaria se bloquea.

**Por qué funciona:** si nada ha pasado después, el estado actual del animal es exactamente el que dejó ese evento. Anularlo es devolver el estado que tenía justo antes (§4.3), y corregirlo es recalcular solo sus propias consecuencias. Nunca hay que rehacer otros eventos.

**Estricta al principio.** Cualquier hecho posterior sobre las mismas entidades bloquea, aunque no dependa realmente del evento. Más adelante se pueden declarar **excepciones**, una a una y por pares de tipos de evento, cuando se echen en falta y se compruebe que son independientes. Lo no declarado bloquea siempre: un tipo de evento nuevo nunca permite por defecto una corrección peligrosa.

Excepciones candidatas, para estudiar cuando se implemente cada caso:

| Evento a corregir | Hecho posterior que no debería bloquear | Por qué |
|---|---|---|
| Parto | Cambio de ubicación de la madre o de las crías | No afecta al parto ni a sus consecuencias |
| Cubrición | Cambio de ubicación de la hembra | No afecta a la cubrición |

**Cuando la regla bloquea**, la interfaz debe explicar por qué ("este parto ya tiene hechos posteriores: el destete del 12/03") y qué hacer después. Un bloqueo sin explicación frustra tanto como depender de un técnico.

## 4.2 La anulación es un registro, no un evento

La anulación **no es un evento ganadero**: es un registro vinculado al evento original.

```text
evento original (se conserva tal cual)
      ▲
      │ evento_id (clave primaria)
evento_anulacion: motivo, datos (foto de lo eliminado), autor, fecha
      │
      └── la RPC de anulación restaura el estado anterior de lo afectado
```

Esquema previsto:

| Columna | Contenido |
|---|---|
| `evento_id` | Clave primaria y FK al evento anulado |
| `motivo` | Obligatorio |
| `datos` | JSONB: foto de las entidades eliminadas (§4.4), si las hay |
| `created_at`, `created_by` | Fecha y autor, con sus valores por defecto (`now()`, `auth.uid()`) |

Por qué un registro y no un evento:

- La clave primaria sobre `evento_id` garantiza **por estructura** que un evento se anula una sola vez.
- **Una anulación no se puede anular**, porque no es un evento: no hay anulaciones de anulaciones.
- No aparecen eventos artificiales en el historial ni en las estadísticas. El historial muestra el evento original señalado como "Anulado", con su motivo, autor y fecha.
- La relación es explícita y no depende de convenciones sobre el tipo de evento.

La columna `eventos.evento_referencia_id`, prevista inicialmente para la anulación, queda sin uso para este fin.

## 4.3 Definitiva e irreversible

Anular un evento lo retira **definitivamente** de la actividad válida de la explotación, aunque su registro se conserve.

- No hay mecanismos ordinarios para reactivar un evento anulado.
- **Si la anulación fue un error**, el hecho real se registra de nuevo con un evento nuevo, con su propia identidad y sus datos, siempre que el estado y las dependencias lo permitan. Si una inconsistencia técnica lo impide, corrección administrativa.
- Un evento anulado no se puede revisar ni corregir.

Consecuencias:

- **Validaciones:** las RPC solo ven los eventos vigentes. Un evento anulado no cuenta como "último hecho" ni para validar fechas, así que el hecho real se puede volver a registrar.
- **Proyecciones:** la RPC de anulación restaura el estado anterior de lo afectado. Como la regla del último hecho garantiza que nada ha cambiado después, la restauración es exacta.

**Restaurar el estado anterior.** Los estados de los animales (estado reproductivo, ubicación, ciclo, vínculo materno, tipo productivo) **no se recalculan a partir de los eventos**: cada RPC los actualiza al registrar la operación. Para deshacerla hay que saber cómo estaba todo antes. Por eso cada operación guarda en su evento el estado anterior de lo que cambia, en la clave `estado_anterior` de `metadata_json` (§7).

## 4.4 Eventos que crearon animales: eliminación acotada

Un parto crea crías y una compra crea el animal comprado. Al anularlos, esos animales "no deberían existir".

**Se eliminan**, en lugar de marcarlos como anulados:

- Solo los animales **creados por esa misma operación**, y nunca otros.
- Se eliminan con ellos sus participaciones en los eventos (`evento_animales`) y lo que solo existía por ellos (por ejemplo, el ciclo 1 de una reproductora comprada).
- La regla del último hecho garantiza que no tienen ningún hecho propio. Si lo tuvieran, la anulación estaría bloqueada.
- **El registro de anulación guarda la foto de lo eliminado:** identificadores, crotal, nombre, sexo, fecha de nacimiento… ("los 2 animales creados por error se eliminaron al anular el parto").
- El evento original se conserva, señalado como anulado. Las participaciones de los animales que siguen existiendo (la madre) se mantienen, así que su historial muestra el evento anulado.
- Solo puede hacerlo la RPC de anulación de ese tipo de evento.

**Por qué eliminar y no marcar:** marcar los animales como "anulado" obligaría a excluirlos en todas las consultas de animales (listados, recuentos, selectores de madre, analítica, censo), que son muchas más que las de eventos. Un olvido mostraría un animal fantasma. Eliminándolos, ninguna consulta de animales tiene que cambiar.

## 4.5 Operaciones que generan varios eventos

Algunas operaciones registran más de un evento: el parto registra el propio parto y el cambio de ubicación de las crías; la salida de una madre registra un destete implícito por cría. Anular la operación anula juntos todos sus eventos, con un registro de anulación por evento.

Hoy no hay una forma explícita de saber qué eventos pertenecen a la misma operación. Se resolverá con la entidad `operacion`, prevista con la salida masiva (§13).

## 4.6 "Deshacer" justo después de una acción

Justo después de registrar una operación, su evento es siempre el último hecho. El botón "Deshacer" es simplemente un **atajo** a la misma anulación, ofrecido en ese momento. No es un mecanismo distinto ni borra nada.

---

# 5. Corrección

## 5.1 Corrección de datos: revisiones inmutables

El hecho ocurrió, pero alguno de sus parámetros se registró mal. **No se genera otro evento**: se crea una nueva revisión del mismo evento.

- **La fila original** de `eventos` y de su tabla específica (por ejemplo, `evento_parto`) **es la revisión 1**. Las RPC de registro no cambian.
- Las revisiones posteriores se guardan en `evento_revision`. Solo existen donde hubo un error.
- Cada revisión es una **foto completa de los parámetros corregibles** del evento, no solo del campo que cambió. Para conocer el valor vigente basta con leer la última; la diferencia con la anterior se obtiene comparando las dos.
- **La vigente es la de mayor número.** No hay columna "vigente": obligaría a modificar la revisión anterior.
- Una revisión nueva corrige a la anterior, aunque la anterior también tuviera un error (7 → 9 → 10 son las revisiones 1, 2 y 3).
- Las revisiones nunca se modifican ni se eliminan.
- No se revisa un evento anulado.

Esquema previsto:

| Columna | Contenido |
|---|---|
| `id` | Identificador |
| `evento_id` | FK al evento |
| `numero_revision` | 2 o más; `UNIQUE (evento_id, numero_revision)` |
| `datos` | JSONB: valores vigentes de los parámetros corregibles de ese tipo de evento |
| `motivo` | Obligatorio |
| `created_at`, `created_by` | Fecha y autor, con sus valores por defecto |

**La auditoría es el propio dato.** La única forma de cambiar un valor vigente es insertar una revisión, y la revisión lleva siempre autor, fecha y motivo. No hay ninguna vía para corregir sin dejar rastro, ni depende de que cada RPC recuerde escribir una auditoría.

**Validación del contenido.** Una RPC de corrección por tipo de evento (por ejemplo, `corregir_cubricion`), con sus parámetros corregibles escritos explícitamente en la propia función. No hay un motor genérico. Un test pgTAP por tipo comprueba que rechaza los parámetros no previstos.

**Concurrencia.** La RPC bloquea la fila del evento (`SELECT … FOR UPDATE`) y recibe la revisión que el usuario estaba viendo. Si mientras tanto otra persona ha corregido el evento, rechaza con un mensaje claro en lugar de pisar el cambio. El `UNIQUE` es la última red de seguridad.

**Historial.** Muestra el valor vigente con la marca "corregido" y da acceso a sus revisiones: valores, autor, fecha y motivo.

## 5.2 Qué parámetros se pueden corregir

Cada tipo de evento tiene una **lista explícita** de parámetros corregibles. Es más trabajo al definir cada operación, pero evita que una capacidad genérica de edición abra una puerta demasiado grande.

Un parámetro entra en la lista solo si:

1. Corregirlo **no crea, elimina ni reasigna** entidades o relaciones.
2. Sus efectos sobre las proyecciones se pueden **recalcular con certeza**.
3. **No genera inconsistencias** con hechos anteriores ni posteriores.
4. La corrección se ejecuta de forma **atómica**.

Ejemplos:

| Corrección | ¿Revisión? | Por qué |
|---|---|---|
| Observaciones | Sí | Descriptivo, sin efectos |
| Tipo de parto, nacidos muertos | Sí | No crean ni eliminan nada |
| Padre en una cubrición o confirmación | Sí | Con la regla del último hecho, todavía no hay parto: ninguna cría ha heredado ese padre |
| Fecha de un evento | Sí, con validación propia | Debe seguir siendo posterior al hecho anterior y no futura. Se actualiza lo que copia esa fecha: el inicio o cierre del ciclo, la fecha de nacimiento de las crías de un parto… Se diseña caso a caso |
| Número de vivos de un parto de vacuno | **No** | Cada cría es un animal: es una acción correctora (§8) |

## 5.3 Acciones correctoras

Cuando el hecho ocurrió pero corregirlo tiene consecuencias propias, se usa una **operación específica**, diseñada a medida para ese caso.

- Está ligada al **contexto**: el tipo de evento, el estado actual del animal y de las entidades afectadas. No existe un catálogo genérico de contraeventos.
- Cumple la regla del último hecho, como el resto de correcciones.
- Puede incluir una revisión de los parámetros del evento, además de sus consecuencias. Por ejemplo, añadir una cría a un parto revisa sus conteos (§8).
- La interfaz ofrece solo las correcciones que admite **ese** evento en **ese** contexto, con el mismo patrón con el que `availableActions.ts` decide hoy qué acciones ofrece la ficha según el estado del animal.

No se corrige con la operación inversa: una entrada errónea no se corrige con una salida, porque inventaría una venta o una muerte que no ocurrieron. Se anula la entrada.

---

# 6. Correcciones administrativas

## 6.1 Cuándo se usan

Son el **último recurso**, cuando no existe una operación ordinaria segura:
- una RPC con un fallo que generó datos incorrectos;
- un error en un evento que ya no cumple la regla del último hecho y para el que no hay acción correctora;
- una incoherencia detectada entre tablas.

La realidad que muestra el sistema no puede quedarse falsa por no tener un mecanismo previsto: alguien tiene que poder corregirla. Pero esta vía no se convierte en un mecanismo ordinario para corregir datos.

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
4. **Preferir siempre la corrección que conserva la historia:** si se puede expresar como una revisión, una anulación o una acción correctora, mejor que modificar datos. Modificar o borrar un evento es el último recurso.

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

**Después de corregir:** comprobar que los estados derivados (estado reproductivo, ciclos, ubicación, vínculos madre-cría, lotes…) son coherentes con los eventos corregidos.

## 6.5 Lo que no se hace

- Dar a `authenticated` permisos de escritura sobre los eventos "para poder corregir": abriría la puerta a cualquier usuario con sesión.
- Corregir sin dejar rastro.
- Corregir los datos sin corregir la causa.

## 6.6 Registro de correcciones administrativas

Toda corrección por las vías A o B se anota aquí. Además de dejar constancia, el registro muestra qué errores ocurren de verdad y con qué frecuencia, y ayuda a decidir qué caso ordinario conviene implementar después.

| Fecha | Vía | Qué se corrigió y por qué | Registros afectados | Migración / sentencia |
|---|---|---|---|---|
| — | — | (sin correcciones hasta la fecha) | — | — |

---

# 7. Preparación ya aplicada y reglas para lo nuevo

**Aplicado:**
- Los eventos son inmutables también en la base de datos: `authenticated` no puede crearlos, modificarlos ni borrarlos directamente (migración `20261221000000_eventos_inmutables.sql`). Lo comprueba `supabase/tests/permisos_catalogo.test.sql`.

**Reglas para toda operación (RPC) nueva:**
1. **Guardar en su evento el estado anterior de lo que cambia**, en la clave `estado_anterior` de `metadata_json`, separado de los parámetros de la operación. Debe contener lo necesario para restaurarlo si se anula: estado reproductivo, tipo productivo, ubicación, ciclo afectado… Un test pgTAP comprueba que el evento lo guarda.
2. **Documentar en su flujo** si se puede anular, qué habría que restaurar, qué parámetros se pueden corregir y qué acciones correctoras podría necesitar, y añadirla al catálogo (§12).
3. Si es masiva, **un evento por animal**, para poder anular o corregir cada uno por separado.
4. **Ubicar cada dato según la regla del modelo de datos** (§9).
5. **Nunca modificar ni borrar eventos.** Las correcciones de datos siguen el protocolo de correcciones administrativas.

Las RPC actuales no guardan todavía el estado anterior. Se adaptarán una a una cuando se implemente su anulación; los eventos registrados antes quedan para la vía administrativa.

---

# 8. Ejemplo de referencia: el parto

El parto es el caso que mejor muestra los tres mecanismos aplicados a un mismo evento. En todos los casos se aplica la regla del último hecho a **la madre y a todas sus crías**: si alguna tiene hechos posteriores (por ejemplo, ya se ha destetado a las demás crías), se bloquea.

**1. El parto se registró en la madre equivocada → anulación.**
- El parto no debió existir en esa madre. Se deshace todo:
  - se eliminan las crías y sus participaciones (§4.4);
  - la madre recupera su estado anterior;
  - el ciclo vuelve a como estaba.
- Después se registra el parto en la madre correcta.
- Igual si "fue un aborto, no un parto": se anula el parto y se registra el aborto.

**2. Faltan crías → acción correctora: añadirlas al parto existente.**
- Se crean las crías que faltan con los mismos datos que sus hermanas: madre, padre, raza, tipo Cría, fecha de nacimiento, ubicación y vínculo materno activo.
- Se unen al parto y al cambio de ubicación de las crías: es añadir participantes, no modificar ni borrar nada.
- Los conteos del parto se corrigen con una revisión.
- Si el parto se registró con 0 vivos, el ciclo se cerró en ese momento: al añadir la primera cría viva hay que reabrirlo.

**3. Sobran crías → acción correctora: eliminar las concretas que sobran.**
- El usuario elige **cuál** sobra (por crotal o sexo): no da igual cuál se elimina.
- Se aplica la eliminación acotada solo a esas crías. La madre, el resto de crías y el ciclo quedan intactos.
- Los nacidos muertos no son animales en el modelo, solo un número. Por eso hay dos situaciones:
  - "se registró viva, pero nació muerta": bajan los vivos, suben los muertos y el total no cambia;
  - "nunca existió": bajan los vivos y el total.
- Si quedan 0 vivos, el ciclo se cierra con la fecha del parto, como hace hoy el registro.

**4. Un parámetro sin consecuencias es erróneo → revisión.** Tipo de parto, nacidos muertos (con el total recalculado), observaciones.

En el historial, el parto aparece con la marca "corregido"; sus revisiones guardan los conteos anteriores y nuevos, y las crías añadidas o eliminadas con su foto.

**Porcino.** Los lechones no son animales individuales: forman parte de un lote. Corregir su número es ajustar la cantidad del lote, con consecuencias mucho menores. Se diseñará con el módulo porcino; con la regla del último hecho, si el lote ya tiene movimientos posteriores (división, venta, bajas), se bloquea.

---

# 9. Modelo de datos de los eventos

No hace falta un modelo distinto por evento. Cada evento tiene cuatro partes, y cada una tiene su sitio:

| Parte | Dónde | Ejemplo en el parto |
|---|---|---|
| **El hecho:** tipo, fecha, ciclo, ubicación | `eventos` (común a todos) | Fecha y ciclo |
| **Los participantes:** quién intervino y con qué papel | `evento_animales` (con rol) y `evento_lotes` | Madre y crías |
| **Los parámetros:** cómo fue | Tabla específica del tipo o `metadata_json` | Nacidos, vivos, muertos, tipo de parto |
| **Las consecuencias:** cómo cambia el estado | **No están en el evento:** proyecciones que actualiza la RPC | Ciclo, estado de la madre, crías creadas |

Un parto y una reubicación no se diferencian por la estructura de su evento, sino por **cuántos participantes tienen y cuántas consecuencias aplica su RPC**. Esa complejidad vive en la RPC, no en el modelo de datos.

**Regla para los parámetros.** Un parámetro va en una **columna o tabla específica del tipo** (como `evento_parto`) si cumple alguna de estas condiciones:
- referencia a otra entidad (FK);
- se usa en validaciones, filtros o agregados de la analítica;
- tiene invariantes (`CHECK`).

Si es descriptivo, va en `metadata_json`, con sus claves documentadas en el flujo de su tipo.

**Aplicada a lo que existe:**
- `evento_parto` es la **fuente canónica** de los datos del parto: sus conteos se agregan y tienen un invariante. Hoy están duplicados en `eventos.metadata_json`; esa copia sobra y se eliminará al tocar el parto.
- `macho_id` (cubrición) y `padre_id` (confirmación) son FK guardadas en JSON. Según la regla, deberían ser participantes (`evento_animales` con un rol para el macho, que hoy no existe). Se revisará cuando se implementen sus correcciones.

---

# 10. Lectura de eventos

## 10.1 Dos lecturas distintas

- **Lectura operativa:** los eventos que cuentan, con sus parámetros vigentes. La usan las reglas: RPC, consultas de la app, proyecciones y analítica.
- **Historial:** todo lo registrado: eventos originales, anulaciones y revisiones, con lo anulado y lo corregido señalado.

## 10.2 La vista `eventos_vigentes`

Una vista en la base de datos que resuelve en un único sitio:
- la exclusión de los eventos anulados (los que tienen registro en `evento_anulacion`);
- la superposición de la última revisión sobre los parámetros originales;
- los datos específicos de cada tipo (como los del parto, desde `evento_parto`).

Con `security_invoker`, respeta los permisos y el RLS de quien consulta.

Las reglas leen siempre de ella y no necesitan saber nada de anulaciones ni revisiones. Solo el historial lee las tablas originales.

**Cada hecho cuenta una vez:** cuenta todo lo vigente y lo anulado no cuenta. Las revisiones no son eventos, así que no se cuentan.

## 10.3 Que olvidarlo sea casi imposible

Un test fallará si algún código de la app o alguna función lee las tablas de eventos directamente sin estar en la lista de excepciones permitidas (el historial). Una consulta nueva que olvide la vista se detecta en el momento.

## 10.4 Pendiente de prueba técnica: PostgREST

Las consultas de la app usan relaciones incrustadas de PostgREST que nombran la FK (por ejemplo, `eventos!evento_animales_evento_id_fkey`). Antes de cambiar ninguna consulta hay que comprobar, en una prueba sin migración:

- la relación incrustada `evento_animales → eventos_vigentes` con la sugerencia de FK;
- filtros por tipo, orden por fecha y paginación (`range()`);
- el acceso como `authenticated` y como `anon`.

Si no funcionara, la alternativa sería exponer la lectura mediante funciones RPC.

---

# 11. Seguridad e inmutabilidad

Sin triggers. Las garantías son:

- **Permisos:** `authenticated` solo puede leer eventos, revisiones y anulaciones. Ya aplicado para los eventos; lo comprueba el test de permisos del catálogo.
- **Las escrituras solo por RPC:** las revisiones y anulaciones las crean exclusivamente sus RPC.
- **Test sobre el catálogo:** fallará si el código de cualquier función contiene `UPDATE` o `DELETE` sobre las tablas de eventos, revisiones o anulaciones. Únicas excepciones permitidas: la eliminación acotada de las RPC de anulación y corrección que eliminan animales (§4.4).

**Limitaciones que permanecen:**
- Las RPC `SECURITY DEFINER` se ejecutan como propietario de las tablas, así que los permisos no las frenan: la garantía frente a una RPC futura mal escrita es el test del catálogo.
- Una opción más fuerte sería que las RPC fueran propiedad de un rol específico sin `UPDATE` ni `DELETE` sobre esas tablas. Supondría cambiar el propietario y el RLS de todas las RPC, con riesgo propio; solo si se demuestra necesario.
- El administrador (`postgres`) siempre puede modificar. Es justamente la vía excepcional (§6), que queda en el registro de correcciones administrativas.

---

# 12. Catálogo de operaciones

Qué implicaría anular cada operación actual. Los parámetros corregibles y las acciones correctoras de cada una se definirán al implementar su caso.

| Operación | Qué habría que restaurar al anular | Qué guarda hoy el evento |
|---|---|---|
| Reubicación (`CAMBIO_UBICACION`) | Ubicación anterior | El origen (`ubicacion_origen_id`): suficiente |
| Cubrición | Estado reproductivo y fecha prevista de parto anteriores | Macho y tipo de cubrición; falta el estado anterior |
| Confirmación de gestación | Estado reproductivo, fecha prevista y padre anteriores | Padre y observaciones; falta el estado anterior |
| Aborto | Reabrir el ciclo cerrado y eliminar el ciclo nuevo; estado anterior | Observaciones |
| Machorra (individual o masiva) | Reabrir el ciclo cerrado y eliminar el ciclo nuevo; estado anterior | Nada específico |
| Cambio de tipo productivo | Tipo anterior; reabrir el ciclo cerrado con `cierre_manual` o eliminar el ciclo 1 creado | Tipo anterior y nuevo; falta lo relativo al ciclo |
| Compra (entrada) | Eliminar el animal comprado y lo que solo existía por él (§4.4) | — |
| Parto | Estado de la madre y su ciclo; eliminar las crías creadas (§4.4, §8) | Nacidos, vivos, muertos, tipo de parto |
| Destete (una o varias crías) | Vínculo y tipo (Recría → Cría) de cada cría; cierre del ciclo de la madre | Observaciones |
| Salida (venta/muerte) | Estado vital, ubicación y ciclos abiertos que cerró; si generó destetes implícitos, también los vínculos y tipos de las crías o de la madre | — |
| Venta facturada (futuro módulo financiero) | **No anulable** por la vía ordinaria | Se corrige con una acción correctora: en lo económico, factura rectificativa |

La **identificación** (asignar el crotal) no es un evento sino una actualización del animal: se corrige con la edición de datos del animal.

---

# 13. Plan por pasos

1. **Sentar la base** (este documento).
2. **Prueba técnica de PostgREST con vistas** (§10.4), sin migración.
3. **Infraestructura común:** tablas `evento_anulacion` y `evento_revision`, vista `eventos_vigentes`, migración de las lecturas a la vista y los tests (lecturas directas, permisos, ausencia de `UPDATE`/`DELETE`).
4. **Primer caso:** la cubrición (sencilla, frecuente y no crea animales): su anulación, sus correcciones de datos y el "Deshacer" inmediato.
5. **Cada caso siguiente, uno a uno**, con su propio análisis, empezando por los errores que más se repitan en el registro administrativo (§6.6).

En paralelo, cuando se decida, la **prevención** (§2.1): resúmenes de confirmación en las operaciones con más consecuencias.

**Pendiente de decidir al llegar a cada caso:**
- las excepciones a la regla del último hecho (§4.1);
- cómo identificar los eventos de una misma operación: entidad `operacion`, prevista con la salida masiva (§4.5);
- la eliminación de la copia de los datos del parto en `metadata_json` (§9);
- `macho_id` y `padre_id` como participantes (§9);
- la interfaz: acciones "Anular" y "Corregir" en el historial y la ficha cuando sean posibles, "Deshacer" tras registrar, eventos anulados y corregidos señalados en el historial.

---

# 14. Alternativas descartadas

Valoradas y descartadas por el usuario. No volver a plantearlas salvo que cambie algo de fondo.

| Alternativa | Motivo del descarte |
|---|---|
| **Motor general** que corrige cualquier error en cualquier momento, rehaciendo los eventos posteriores | Gran infraestructura, condicionales escondidos por todo el código y riesgo en cada cambio. Se corrigen los errores próximos (regla del último hecho) y el resto va a la vía administrativa |
| **Resolverlo todo por la vía administrativa** | Dependencia de un perfil técnico para errores frecuentes: frustra a los usuarios y acaba haciendo que abandonen la aplicación |
| **Acciones provisionales** que solo se hacen definitivas al confirmarlas o al registrar otra acción posterior | Ambigüedad en toda la app (¿la vaca está vendida o no?), confirmaciones que se olvidan y hechos "a medias" que contradicen que los eventos son hechos. La idea útil, que una operación se consolida con la siguiente, queda en la regla del último hecho |
| **Plazo máximo para anular** (p.ej. 7 días, configurable) | Lo que decide es la dependencia, no el tiempo. La proximidad la da la regla del último hecho |
| **Corregir con la operación inversa** (p.ej. una salida para corregir una entrada errónea) | Inventaría hechos que no ocurrieron: una venta o una muerte falsas. Se anula la operación errónea |
| **Mecanismo genérico** de anulación o de edición de cualquier parámetro | No entiende las consecuencias de cada tipo (crías, ciclos, vínculos, facturas). Cada tipo define sus reglas y su lista explícita de parámetros corregibles |
| **Anulación como evento nuevo** que apunta al original (`evento_referencia_id`) | Generaría eventos artificiales y permitiría, en teoría, anular una anulación. El registro vinculado lo impide por estructura (§4.2) |
| **Anulaciones de anulaciones** o reactivar eventos anulados | La anulación es definitiva. Si fue un error, se registra un evento nuevo (§4.3) |
| **Sustitución** de un evento por otro rectificativo | Equivale a anular y registrar de nuevo, y obligaría a controlar compatibilidad entre tipos, sustituciones múltiples y un segundo criterio de exclusión en la lectura |
| **Evento rectificativo para cualquier corrección** | Llena el historial y las estadísticas de eventos artificiales. Un dato erróneo se corrige con una revisión del mismo evento |
| **Editar la fila del evento y guardar el cambio en una tabla de auditoría** | Dos fuentes de verdad, la principal modificable, y la auditoría depende de que cada RPC la escriba. Las revisiones se añaden y nunca modifican nada (§5.1) |
| **Llevar todos los parámetros a las revisiones**, dejando en `eventos` solo la identidad | Obligaría a reescribir todas las RPC de registro y todas las lecturas. El registro original funciona como revisión 1 |
| **Marcar como "anulado" los animales creados por un evento anulado** | Todas las consultas de animales tendrían que excluirlos y un olvido mostraría animales fantasma. Se eliminan, con su foto en el registro de anulación (§4.4) |
| **Corregir el número de vivos de un parto anulando y registrándolo de nuevo** | Eliminaría y volvería a crear también las crías correctas, con lo ya asignado (crotal, nombre…). Se añaden o eliminan solo las crías concretas (§8) |
| **Columna "vigente" en las revisiones** | Obligaría a modificar la revisión anterior al crear la nueva. La vigente es la de mayor número |
| **Triggers para proteger la inmutabilidad** | Se prefiere no usarlos. Permisos, escrituras solo por RPC y test del catálogo (§11) |
| **Dar permisos de escritura sobre eventos a `authenticated`** para poder corregir | Cualquier usuario con sesión podría alterar el historial. El administrador ya tiene su vía (§6.2) |
