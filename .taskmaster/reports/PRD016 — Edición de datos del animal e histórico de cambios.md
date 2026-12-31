# PRD016 — Edición de datos del animal e histórico de cambios

**Estado:** Revisado, pendiente de pasar a Taskmaster
**Fase:** 16
**Dominio:** Ganadero / Animales
**Especies:** Vacuno. Las reglas de crotal y raza son solo de vacuno; el porcino queda pendiente (§13)
**Dependencias principales:** PRD004 (ficha del animal), PRD009/PRD010 (identificación de crías), PRD011 (cambio de tipo productivo), endurecimiento de permisos (`20261219000001`), eventos inmutables (`20261221000000`)
**Documentación permanente asociada:** `anulacion_y_correcciones.md` §2.4 (edición de datos del animal), `rpc-transaccional.md`

---

# 1. Objetivo

Permitir que el usuario corrija y complete los **datos generales** de un animal (los que no son consecuencia de un evento) desde su ficha, sin recurrir a una intervención administrativa, con un **histórico de cambios** que registre qué se cambió, cuándo, quién y por qué.

La regla general:

* Se permiten las correcciones locales que pueden hacerse con seguridad.
* Se bloquean las que entran en conflicto con dependencias reales del dominio (no con cualquier evento posterior).
* No se reconstruyen cadenas de eventos ni se modifican otros animales o eventos como consecuencia de una corrección.
* Todo cambio queda en el histórico.

Junto con la edición, el PRD asegura que los datos mínimos (crotal, raza y sexo) estén completos cuando un animal se **consolida** en un tipo productivo o se **vende**, y cierra varios huecos detectados al revisar el modelo:

* `authenticated` puede escribir directamente en `animal` (cualquier columna, incluidas las proyecciones).
* La cubrición, la confirmación y el parto no validan ni bloquean al macho o padre que reciben.
* La raza de la cría se calcula en TypeScript, fuera de la transacción del parto.
* La unicidad del crotal depende de una normalización que solo hace la interfaz.

No es una corrección de eventos: lo que proviene de un evento se corrige con su propia operación o con el diseño de anulaciones y correcciones, todavía no implementado.

---

# 2. Documentación obligatoria

* `CLAUDE.md` §4b, §11 y §11b
* `documentacion/base_conocimiento/modelo/anulacion_y_correcciones.md` (§2.4 y principios)
* `documentacion/base_conocimiento/modelo/modelo_ganadero.md`
* `documentacion/base_conocimiento/arquitectura/patterns/rpc-transaccional.md`
* `documentacion/flujos/reproductivos/` › `parto.md`, `cubricion.md`, `confirmacion_gestacion.md`, `cambio_tipo_productivo.md`, `destete.md`
* `documentacion/flujos/salida-animal.md`
* `documentacion/agentes/claude/memory/decisions.md` › "Razas: catálogo por especie", "`es_reproductora`: flag interno, solo backend", "Cambio de tipo productivo — validación del tipo destino en backend", "`tipo_productivo` de crías: Cría → Recría en el destete", "Inferencia del padre en el parto: `macho_id` vs `padre_id`", "Identificación de animales — tres vías de acceso al mismo drawer", "Endurecimiento de permisos y autoría (created_by)"
* `documentacion/agentes/claude/memory/deferred.md` › `updated_by` (cerrado: lo sustituye este histórico), "Limpiezas del modelo de datos de los eventos" (`macho_id` / `padre_id` como participantes)

---

# 3. Situación actual

Contrastada con las migraciones y las RPC vigentes:

| Aspecto | Situación | Consecuencia |
|---|---|---|
| Escritura en `animal` | `identificarAnimal.ts` hace un `.update()` directo como `authenticated` (crotal, sexo, hierro, nombre), solo para crías en el flujo de identificación. `authenticated` conserva `INSERT`, `UPDATE` y `DELETE` sobre `animal` | Cualquier usuario con sesión puede modificar por la API cualquier columna. No queda constancia de ningún cambio. No hay forma de editar un animal comprado |
| Macho / padre | `registrar_cubricion` guarda `metadata_json.macho_id`; `registrar_confirmacion_gestacion`, `metadata_json.padre_id`; `registrar_parto` recibe `p_padre_id`. Ninguna comprueba que el animal exista ni que sea macho, y ninguna lo bloquea | Se puede registrar una hembra como macho. Un cambio de sexo simultáneo no queda coordinado |
| Raza de la cría | `calcularRazaCria` (en `registrarParto.ts`) la calcula antes de la RPC y la pasa como `p_raza_cria_id`: misma raza de ambos → esa; distinta → Cruzada; falta alguna → NULL | El backend no es la autoridad. Si la raza de la madre cambia entre la lectura y la RPC, la cría hereda la antigua |
| Catálogo de razas | Vacuno: Morucha, Charolesa, Limusina, **Cruzada**. No hay categoría "Sin determinar" | "Cruzada" es el valor para mestizo/cruzado. No hay categoría de escape |
| Tipo productivo | `cambiar_tipo_productivo` exige sexo coincidente para Reproductora, Semental y Verraco. No exige crotal ni raza, ni sexo para Engorde | Un animal puede consolidarse sin identificación |
| Compra | `registrar_compra_animal` permite entrar directamente como Engorde, Reproductora o Semental sin crotal ni raza | La compra es una segunda puerta de entrada a los tipos consolidados |
| Destete | `registrar_destete_crias` cambia Cría → Recría sin mirar sexo, raza ni crotal | Ya cumple lo decidido (§5.4): solo hay que fijarlo con un test |
| Crotal | `UNIQUE` sobre el texto tal cual, sin `CHECK` de formato. Normalización (`CROTAL_REGEX`) solo en TypeScript | Una diferencia de mayúsculas o espacios permitiría duplicados |
| Fecha de nacimiento | Dos columnas; `chk_fecha_nacimiento` exige al menos una. La compra usa un campo con selector real/estimada y TypeScript impide que lleguen las dos; la RPC lo aceptaría | Que solo exista una depende de la interfaz |
| Salida | `registrar_salida_animal` no exige ningún dato del animal | Se puede vender un animal sin identificar |

---

# 4. Alcance

El PRD se ejecuta en **cuatro entregas**, en este orden. Cada una se cierra por separado (tests pgTAP, `verify-all.sh` en verde, commit propio) antes de empezar la siguiente.

| Entrega | Contenido | RPC |
|---|---|---|
| **A. Edición e histórico** | Tablas del histórico, RPC de edición, retirada de la escritura directa, `identificarAnimal` a la RPC, drawer con dos pestañas | `editar_datos_animal` (nueva) |
| **C. Dependencias reproductivas** | Bloqueo y validación del macho o padre; raza de la cría calculada en la RPC del parto | `registrar_cubricion`, `registrar_confirmacion_gestacion`, `registrar_parto` |
| **B. Datos mínimos por tipo productivo** | Crotal, raza y sexo obligatorios para los tipos consolidados (vacuno), en el cambio de tipo y en la compra; `CHECK` de crotal y de fecha de nacimiento | `cambiar_tipo_productivo`, `registrar_compra_animal` |
| **D. Venta y muerte** | Crotal y sexo obligatorios en la venta; aviso de datos incompletos en venta y muerte | `registrar_salida_animal` |

**Por qué este orden:** B y D exigen datos que solo se pueden completar con A; sin A, el usuario quedaría bloqueado. C protege las reglas de sexo y raza de A frente a las operaciones que crean dependencias, por eso va justo después. Si C resultara más costoso de lo previsto (cambio de firma de `registrar_parto`), puede separarse en ese momento sin afectar a A.

## Fuera de alcance

* Corrección de eventos y de lo que derivan (anulaciones, revisiones, acciones correctoras): ver `anulacion_y_correcciones.md`.
* Edición de especie, origen, fechas de entrada y salida, estados, tipo productivo (tiene su flujo), ubicación, lote, madre y padre.
* Fecha de nacimiento de las crías nacidas en la explotación: es la fecha del parto y se corregirá con la revisión del parto.
* Recalcular la raza de los descendientes.
* Mostrar el nombre del usuario que hizo cada cambio: requiere la tabla de perfiles del PRD de usuarios y permisos. De momento se guarda `created_by`.
* Genealogía de los animales comprados (madre y padre externos).
* Paso de `macho_id` / `padre_id` a participantes del evento (`deferred.md`).
* La entidad `venta` del dominio financiero: la "venta" de este PRD es la salida ganadera.
* Reglas de crotal y raza en porcino (§13).

---

# 5. Reglas de negocio

Las condiciones dependen de los **hechos relacionados**, no de si el animal está vivo, vendido o muerto: un animal que ya ha salido sigue las mismas reglas de edición.

## 5.1 Campos editables

| Campo | Editable | Condiciones |
|---|---|---|
| **Nombre** | Siempre | Vacío o solo espacios → NULL |
| **Número de hierro** | Siempre | Igual tratamiento del vacío |
| **Crotal** | Siempre | Normalizado (mayúsculas, sin espacios) y con formato oficial (`CROTAL_REGEX`: 2 letras + 12 dígitos); único. **Vaciarlo** solo si el tipo productivo actual no lo exige (§5.3). El sistema referencia a los animales por su identificador interno: cambiar el crotal no repercute en otros datos |
| **Raza** | Ver §5.2 | Del catálogo, activa y de la especie del animal. **No se puede vaciar** |
| **Sexo** | Ver §5.2 | **No se puede vaciar** una vez indicado |
| **Fecha de nacimiento** (real o estimada) | Solo animales comprados (`origen = 'compra'`) | Un único valor con su tipo (§5.5) |

## 5.2 Sexo y raza: dependencias que bloquean

**Sexo.** El nuevo valor (también al pasar de desconocido a conocido) debe ser compatible con **todo** lo registrado del animal:

| Dependencia | Exige |
|---|---|
| Tiene ciclos reproductivos (`ciclo_reproductivo`) — cubre cubrición, confirmación, aborto, parto y machorra como hembra | Hembra |
| Es madre de algún animal (`animal.madre_id`) | Hembra |
| Es padre de algún animal (`animal.padre_id`) | Macho |
| Figura como macho de una cubrición (`eventos.metadata_json->>'macho_id'`, tipo CUBRICION) | Macho |
| Figura como padre de una confirmación (`eventos.metadata_json->>'padre_id'`, tipo CONFIRMACION_GESTACION) | Macho |
| Tipo productivo Reproductora | Hembra |
| Tipo productivo Semental (Verraco en porcino) | Macho |

`macho_id` y `padre_id` se leen del JSON porque así están almacenados hoy: son claves distintas a propósito (momento y certeza distintos, ver `decisions.md`). `es_reproductora` sigue siendo derivado y solo de backend: como Reproductora fija el sexo, la edición nunca lo altera.

**Raza.**

* **Desconocida → valor:** siempre permitido, también en madres y padres. Es seguro: con una raza de progenitor desconocida, la raza de la cría se calcula como NULL, de modo que ninguna cría heredó nada de ella.
* **Cambio de una raza ya informada:** bloqueado si el animal tiene descendencia (`madre_id` o `padre_id` de algún animal). La raza de la cría se guarda como copia y no se recalcula.
* La herencia no cambia: misma raza de ambos progenitores → esa raza; distinta → Cruzada; falta alguna → NULL. Mestizo/cruzado se identifica con **Cruzada**; no se necesitan porcentajes.

## 5.3 Datos mínimos por tipo productivo (vacuno)

Sexo, raza y crotal pueden estar pendientes en las primeras etapas (Cría, Recría). Son obligatorios para pasar a un tipo **consolidado**:

| Tipo destino | Sexo | Raza | Crotal |
|---|---|---|---|
| Engorde | Obligatorio (macho o hembra) | Obligatoria | Obligatorio |
| Reproductora | Hembra | Obligatoria | Obligatorio |
| Semental | Macho | Obligatoria | Obligatorio |

* Se valida en backend en las dos puertas de entrada: `cambiar_tipo_productivo` y `registrar_compra_animal`. La interfaz lo anticipa, sin sustituir a la RPC.
* No existe categoría "Sin determinar" que permita superar la validación.
* Solo vacuno. En porcino se mantiene la regla de sexo existente (Reproductora hembra, Verraco macho); crotal y raza quedan pendientes (§13).
* **Datos existentes:** los animales que ya estén en un tipo consolidado sin estos datos no se modifican. No podrán pasar a otro tipo consolidado hasta completarlos, y la edición no permite vaciarlos.
* En el drawer de cambio de tipo, si faltan datos, se indica cuáles y se ofrece "Completar datos", que abre el drawer de edición.

## 5.4 Destete

El destete registra un hecho ganadero, no consolida la ficha. El cambio Cría → Recría asociado (individual, por varias crías o implícito en la salida de la madre) **no exige** sexo, raza ni crotal. Las validaciones se aplican después, al pasar a Engorde, Reproductora o Semental. Hoy ya funciona así; se fija con un test para que no cambie.

## 5.5 Fecha de nacimiento (animales comprados)

* El usuario trabaja con **un único valor** y su tipo (real o estimada), con la misma mecánica que el formulario de compra: se muestra la fecha guardada con su tipo preseleccionado; si el usuario cambia el tipo, ese valor pasa a representar el otro tipo.
* Se almacena en las dos columnas existentes, **mutuamente excluyentes**: la RPC escribe en la del tipo elegido y vacía la otra. Un `CHECK` en base de datos garantiza que haya exactamente una (`num_nonnulls(fecha_nacimiento, fecha_nacimiento_estimada) = 1`), en sustitución de `chk_fecha_nacimiento`.
* Al pasar de real a estimada, la fecha real deja de estar en el animal pero queda en el histórico.
* Validación: no futura y no posterior a la fecha de entrada. No se usa la fecha mínima de todos los eventos: en un animal comprado la compra es su primer hecho y la coherencia de fechas existente garantiza que todo lo demás es posterior.
* En las crías nacidas en la explotación no es editable (es la fecha del parto).

## 5.6 Venta y muerte (vacuno)

| Dato | Venta | Muerte |
|---|---|---|
| Crotal | **Obligatorio** (un bovino no sale de la explotación sin identificar) | Recordatorio no bloqueante |
| Sexo | **Obligatorio** | Recordatorio no bloqueante |
| Raza | Recordatorio no bloqueante | Recordatorio no bloqueante |

* La muerte es un hecho real: nunca se bloquea por datos incompletos.
* El recordatorio en la muerte incluye el crotal: un animal muy joven puede no haberlo tenido nunca, pero uno que ya lo tenía existió legalmente, y completarlo permite cotejar los datos oficiales con los de la explotación. El texto lo deja claro sin presuponer: "Si el animal tenía crotal, conviene informarlo".
* El recordatorio es un aviso en el drawer de salida con el botón **"Completar datos"**, que abre el drawer de edición. El formulario de salida **no** incluye campos de sexo, raza o crotal: los datos del animal solo se escriben con `editar_datos_animal` y quedan en el histórico. Como un animal muerto o vendido sigue siendo editable, también pueden completarse después.
* Los obligatorios los valida `registrar_salida_animal` (rama de venta) y su espejo en TypeScript.

## 5.7 Motivo

* Opcional. Al abrir la edición se propone un texto que el usuario puede conservar, cambiar o borrar; el backend recibe el texto final.
* La propuesta se genera en TypeScript, de forma determinista, a partir de los campos cambiados. Sin IA.

| Cambio | Propuesta |
|---|---|
| Solo datos que pasan de vacío a un valor | «Identificación del animal» |
| Sexo | «Corrección del sexo registrado» |
| Raza | «Corrección de raza» |
| Crotal | «Corrección de identificación» |
| Fecha de nacimiento | «Corrección de fecha de nacimiento» |
| Nombre o número de hierro | «Corrección de datos erróneos» |
| Varios campos | «Corrección de datos del animal» |

* `DrawerIdentificacion` no tiene campo de motivo: envía la propuesta correspondiente.

## 5.8 Identificación de crías

Para los animales en el flujo de identificación (`estado_identificacion` no nulo), al cambiar el crotal o el sexo la RPC recalcula `estado_identificacion` con los mismos criterios que hoy (crotal válido y sexo conocido).

---

# 6. Modelo de datos

## 6.1 Histórico: cabecera y detalle

Una edición es una **modificación** con uno o varios campos cambiados. La fecha, el autor y el motivo son de la operación y se guardan una sola vez (mismo esquema que `eventos` / `evento_animales`).

**`animal_modificacion`** (cabecera; su `id` es el identificador común de la operación):

| Columna | Contenido |
|---|---|
| `id` | UUID |
| `animal_id` | FK a `animal` |
| `motivo` | Texto opcional |
| `created_at`, `created_by` | `DEFAULT now()` y `DEFAULT auth.uid()` |

**`animal_modificacion_campo`** (detalle; una fila por campo cambiado):

| Columna | Contenido |
|---|---|
| `modificacion_id` | FK a `animal_modificacion` |
| `campo` | `nombre`, `num_hierro`, `crotal`, `raza_id`, `sexo`, `fecha_nacimiento`, `fecha_nacimiento_estimada`, con `CHECK` sobre la lista; `UNIQUE (modificacion_id, campo)` |
| `valor_anterior`, `valor_nuevo` | TEXT; NULL cuando el campo estaba o queda vacío. La raza guarda su identificador y la interfaz muestra el nombre |

* Valores en TEXT: el NULL de SQL representa el vacío y la interfaz conoce el tipo de cada campo. JSONB no aporta nada en este caso.
* Solo se escriben desde la RPC. `authenticated` solo puede leerlas; nadie las modifica ni las borra. RLS habilitado. Índice por `(animal_id, created_at DESC)` en la cabecera.
* Un campo que no cambia de valor no genera fila. Una edición sin ningún cambio real no genera cabecera.
* El paso de fecha estimada a real genera dos filas (una por columna) en la misma modificación; la interfaz las muestra como un único cambio.

## 6.2 Restricciones nuevas en `animal`

* **Crotal (vacuno):** `CHECK (especie <> 'vacuno' OR crotal IS NULL OR crotal ~ '^[A-Z]{2}[0-9]{12}$')`. Con el valor normalizado, el `UNIQUE` existente impide duplicados por mayúsculas o espacios.
* **Fecha de nacimiento:** `CHECK (num_nonnulls(fecha_nacimiento, fecha_nacimiento_estimada) = 1)`, en lugar de `chk_fecha_nacimiento`.
* **Antes de crear las restricciones** (entrega B), comprobar los datos existentes: crotales sin el formato, animales con las dos fechas. Si hay alguno, se trata antes con el protocolo administrativo (`anulacion_y_correcciones.md` §6).

---

# 7. RPC

## 7.1 `editar_datos_animal` (nueva, entrega A)

* Un parámetro por campo (`p_nombre`, `p_num_hierro`, `p_crotal`, `p_raza_id`, `p_sexo`, `p_fecha_nacimiento`, `p_fecha_nacimiento_es_estimada`) más `p_motivo`.
* **Campo omitido o vacío:**
  * `NULL` significa **no tocar** el campo.
  * En los campos de texto que se pueden vaciar (nombre, hierro, crotal), la cadena vacía `''` (o solo espacios) significa **vaciar**.
  * Raza, sexo y fecha no se pueden vaciar, así que en ellos NULL solo puede significar "no tocar".
  * La acción de servidor construye la llamada desde el formulario: el campo que el usuario no toca no se envía; el que borra llega como `''`. La convención se documenta en la RPC y se cubre con tests.
* `SECURITY DEFINER`, `SET search_path`, `REVOKE ALL FROM PUBLIC, anon`, `GRANT EXECUTE TO authenticated` (CLAUDE.md §11b).
* En una sola transacción: bloquea el animal (`FOR UPDATE`), valida cada campo pedido (§5), actualiza el animal, recalcula `estado_identificacion` si procede y escribe la cabecera y el detalle del histórico.
* Si un campo no cumple sus condiciones, se rechaza **toda** la edición; no se aplica a medias.
* Errores con mensaje claro y distinguible: formato (crotal inválido), duplicado (crotal ya asignado, código 23505) y bloqueo por dependencia (indica cuál). Sin detalles técnicos para el usuario.
* Devuelve el estado de identificación resultante, para que `DrawerIdentificacion` siga funcionando igual.
* No es un evento: no inserta en `eventos`. La preparación para anulación de §11b no aplica.

## 7.2 Protocolo de dependencias reproductivas (entrega C)

Las RPC que hacen que un animal desempeñe un papel ligado al sexo deben coordinarse con la edición:

| RPC | Cambio |
|---|---|
| `registrar_cubricion` | Si hay `p_macho_id`: lo bloquea con `FOR SHARE` y valida que existe, es de la misma especie y es macho |
| `registrar_confirmacion_gestacion` | Igual con `p_padre_id` |
| `registrar_parto` | **Deduce el padre** de los eventos del ciclo (macho de la última cubrición o, si no hay, padre de la confirmación) y lo valida igual; **calcula la raza de la cría** con las razas de la madre (ya bloqueada) y del padre (bloqueado), con la misma regla de §5.2 ("Cruzada" de la especie de la madre). Se retiran `p_padre_id` y `p_raza_cria_id`; `getPadreIdFromCiclo` y `calcularRazaCria` salen de TypeScript |

* **Orden de bloqueo**, siempre el mismo: hembra o madre (como ya hacen) → ciclo → macho o padre.
* La validación vive en una única función interna, `_bloquear_macho`. Solo impide lo imposible (que no exista, sea de otra especie o no sea macho): no exige que esté vivo ni que sea Semental, porque eso ya lo filtra el selector de la aplicación. Un padre fuera del selector (semental ya vendido, macho de engorde) se registra, si hace falta, por la vía administrativa.
* La edición bloquea con `FOR UPDATE` solo su propio animal. `registrar_reubicacion_animales` bloquea varios animales en orden de id: si coincidiera en el mismo instante con un parto de esa madre y ese padre, PostgreSQL detecta la espera cruzada y cancela una de las dos operaciones con un error (basta con repetirla; no se corrompe ningún dato). Es muy improbable y se acepta.
* `FOR SHARE` es compatible consigo mismo: varias operaciones pueden usar el mismo semental a la vez sin esperarse; solo esperan a una edición en curso de ese animal (y la edición a ellas).
* `cambiar_tipo_productivo` y las RPC de destete y salida ya bloquean con `FOR UPDATE` el animal que modifican: quedan coordinadas con la edición sin cambios.
* **Riesgo:** retirar `p_padre_id` y `p_raza_cria_id` cambia la firma de `registrar_parto`. Requiere `DROP FUNCTION` de la firma anterior, `CREATE` de la nueva y repetir `SET search_path` y permisos (§11, §11b). Se parte de su migración más reciente (`check-rpc.sh`).

## 7.3 Datos mínimos (entrega B)

* `cambiar_tipo_productivo`: en vacuno, para Engorde, Reproductora y Semental, exige sexo (y su valor cuando corresponde), raza y crotal (§5.3).
* `registrar_compra_animal`: las mismas exigencias según el tipo de entrada. Además normaliza el crotal (mayúsculas, sin espacios, vacío → NULL).

## 7.4 Venta (entrega D)

* `registrar_salida_animal`, motivo `venta`, vacuno: exige crotal y sexo. La muerte no exige nada.

## 7.5 Permisos

* Se retiran a `authenticated` `INSERT`, `UPDATE` y `DELETE` sobre `animal`. Las RPC existentes no se ven afectadas (`SECURITY DEFINER`). Comprobar antes que la aplicación no hace ninguna otra escritura directa sobre `animal`.
* `identificarAnimal.ts` pasa a llamar a la RPC. El drawer de identificación y sus tres vías de acceso no cambian para el usuario.
* `authenticated` solo lee `animal_modificacion` y `animal_modificacion_campo`.
* `permisos_catalogo.test.sql` se amplía para comprobarlo.

---

# 8. Interfaz

* **Ficha del animal:** dos acciones, **"Editar datos"** e **"Histórico de cambios"**. Ambas abren el **mismo drawer**, con dos pestañas; cada acción lo abre en la suya. **No** se añade una sección fija en la ficha. Las modificaciones están **totalmente separadas** del historial de eventos.
* **Pestaña "Editar datos":**
  * Campos de §5.1 con su valor actual; varios campos en una sola operación.
  * Fecha de nacimiento: un campo con el selector real/estimada, como en la compra (§5.5).
  * Los campos bloqueados aparecen deshabilitados con el motivo concreto y la dependencia que lo impide ("El sexo no se puede cambiar: es madre de 3 animales").
  * Errores diferenciados: formato, crotal duplicado, bloqueo por dependencia.
  * Motivo con la propuesta de §5.7, editable y borrable.
  * Al guardar: aviso de éxito y refresco de la ficha.
* **Pestaña "Histórico de cambios":** una entrada por modificación, de la más reciente a la más antigua: fecha y hora, motivo y la lista de campos con valor anterior → valor nuevo (raza por su nombre, sexo y fechas legibles). Sin cambios: "Sin cambios registrados".
* **`DrawerIdentificacion`:** se mantiene tal cual (decisión de las tres vías de acceso); solo cambia la llamada a la RPC.
* **Drawer de cambio de tipo productivo:** si faltan datos mínimos, los indica y ofrece "Completar datos".
* **Drawers de venta y muerte:** aviso de datos incompletos con "Completar datos" (§5.6). En la venta, la falta de crotal o sexo impide registrarla.
* La interfaz anticipa los bloqueos con las mismas reglas puras de dominio (TypeScript); la autoridad es siempre la RPC.
* Patrones existentes: drawer como `DrawerIdentificacion`, `crotalZodField`, `DESIGN.md`.

---

# 9. Invariantes

* Ningún campo derivado de un evento se modifica por esta vía.
* Todo cambio de un dato editable queda en el histórico, en la misma transacción.
* La raza ya informada de un animal con descendencia no cambia; la de los descendientes nunca se recalcula.
* El sexo de un animal es compatible con su tipo productivo y con todos sus papeles reproductivos registrados.
* Un macho o padre referenciado en una cubrición, confirmación o parto existe, es de la misma especie y es macho.
* Un animal de vacuno que pasa a Engorde, Reproductora o Semental tiene sexo, raza y crotal.
* Un animal de vacuno vendido tiene crotal y sexo.
* El destete nunca se bloquea por datos incompletos; la muerte tampoco.
* Un animal tiene exactamente una fecha de nacimiento, real o estimada.
* El crotal de vacuno está normalizado y es único.
* `authenticated` no puede escribir directamente en `animal` ni en el histórico.

---

# 10. Testing

pgTAP con fixtures creados con las RPC reales (`BEGIN … ROLLBACK`). Cada test se comprueba también rompiendo la regla que protege (debe fallar).

## Entrega A — `supabase/tests/editar_datos_animal.test.sql`

* **General:** un campo; varios campos en una operación (una cabecera, varias filas de detalle); NULL no toca el campo; `''` vacía nombre, hierro y crotal; un valor igual al actual no genera fila, y una edición sin cambios no genera cabecera; atomicidad (si falla un campo, no cambia ninguno ni queda histórico); `created_by` = usuario autenticado; motivo NULL aceptado.
* **Sexo:** desconocido → valor aceptado sin dependencias; rechazado si es incompatible con ciclos, madre, padre, macho de cubrición, padre de confirmación o tipo productivo; cambio aceptado sin dependencias; vaciado rechazado.
* **Raza:** desconocida → valor aceptado en una madre con crías; cambio de raza informada rechazado con descendencia y aceptado sin ella; vaciado rechazado; raza de otra especie o desactivada rechazada.
* **Crotal:** asignación y cambio; formato inválido; duplicado (también con otra capitalización o espacios); vaciado aceptado en Recría y rechazado en Engorde.
* **Fecha de nacimiento:** rechazada en una cría nacida en la explotación; estimada → real (una sola columna informada después); real → estimada; futura y posterior a la entrada rechazadas.
* **Otros:** edición de un animal vendido o muerto con las mismas reglas; `estado_identificacion` recalculado al completar crotal y sexo.

## Entrega C

* `registrar_cubricion`, `registrar_confirmacion_gestacion`, `registrar_parto`: macho o padre inexistente, de otra especie o hembra, rechazado (en sus ficheros de test existentes).
* `registrar_parto`: raza de la cría calculada en la RPC (misma raza; distinta → Cruzada; falta alguna → NULL).
* La concurrencia real no se prueba en pgTAP (una sola sesión); se comprueba que las RPC bloquean al macho o padre y validan su sexo.

## Entrega B

* `cambiar_tipo_productivo`: a Engorde, Reproductora y Semental rechazado si falta sexo, raza o crotal, o si el sexo no corresponde; aceptado con todos los datos.
* `registrar_compra_animal`: mismas reglas al entrar como tipo consolidado; entrada como Recría sin datos aceptada; crotal normalizado.
* `registrar_destete_crias`: destete de varias crías sin sexo, raza ni crotal aceptado.
* Restricciones: crotal de vacuno sin formato rechazado; dos fechas de nacimiento rechazadas; ninguna fecha rechazada.

## Entrega D

* `registrar_salida_animal`: venta rechazada sin crotal o sin sexo; venta aceptada sin raza; muerte aceptada sin ningún dato.

## Permisos (`permisos_catalogo.test.sql`)

* `authenticated` no tiene `INSERT`, `UPDATE` ni `DELETE` sobre `animal`.
* `authenticated` solo lee las tablas del histórico.
* Las RPC nuevas y redefinidas cumplen §11b.

## Evals

* Reglas puras de editabilidad por campo (qué se puede editar y con qué motivo de bloqueo), compartidas por el formulario.
* Normalización: vacío → NULL, crotal normalizado, construcción de la llamada (no enviado / `''`).
* Propuesta de motivo según los campos cambiados.
* Datos mínimos por tipo destino y por motivo de salida (venta / muerte), incluidos los recordatorios.
* Raza de la cría (la regla que pasa a la RPC del parto).

---

# 11. Criterios de aceptación

* El usuario puede editar nombre, número de hierro y crotal de cualquier animal, y raza, sexo y fecha de nacimiento cuando las condiciones lo permiten, varios a la vez.
* Los campos bloqueados se muestran deshabilitados con su motivo, y la RPC los rechaza aunque se llame directamente.
* Cada edición aparece en el histórico como una única modificación, con fecha, motivo y el detalle de cada campo.
* La identificación de crías funciona igual que antes y sus cambios aparecen en el histórico.
* La aplicación ya no puede escribir directamente en `animal`.
* No se puede registrar una hembra como macho o padre.
* Un animal de vacuno no pasa a Engorde, Reproductora o Semental (por cambio de tipo o por compra) sin sexo, raza y crotal; el destete no lo exige.
* Un animal de vacuno no se vende sin crotal y sexo; la muerte no exige nada; ambas invitan a completar sexo, raza y crotal si faltan.
* En cada entrega: `./scripts/verify-all.sh`, `npm run test`, `tsc` y `npm run build` en verde; `graphify update .` tras los cambios de código.

---

# 12. Desglose orientativo de tareas

**Entrega A — Edición e histórico**
1. Migración: tablas del histórico, RPC `editar_datos_animal`, retirada de la escritura directa sobre `animal`, tipos regenerados.
2. Tests pgTAP de la RPC y ampliación del test de permisos.
3. Dominio: reglas de editabilidad, normalización, propuesta de motivo y evals.
4. Aplicación: acción de servidor de edición; `identificarAnimal` a la RPC; consulta del histórico.
5. Interfaz: drawer con pestañas "Editar datos" e "Histórico de cambios" y las dos acciones en la ficha.

**Entrega C — Dependencias reproductivas**
6. Migraciones de `registrar_cubricion`, `registrar_confirmacion_gestacion` y `registrar_parto` (bloqueo y validación del macho o padre; raza de la cría en la RPC, nueva firma); `registrarParto.ts` sin `calcularRazaCria`; tests y evals.

**Entrega B — Datos mínimos por tipo productivo**
7. Comprobación de datos existentes; migración de `cambiar_tipo_productivo`, `registrar_compra_animal` y las restricciones de crotal y fecha; tests.
8. Dominio e interfaz: reglas de datos mínimos en el cambio de tipo y en la compra, "Completar datos"; evals.

**Entrega D — Venta y muerte**
9. Migración de `registrar_salida_animal`; reglas en TypeScript; avisos en los drawers de venta y muerte; tests y evals.

**Cierre**
10. Documentación: `modelo_ganadero.md` (datos editables y datos mínimos), flujos afectados (`cubricion.md`, `confirmacion_gestacion.md`, `parto.md`, `cambio_tipo_productivo.md`, `destete.md`, `salida-animal.md`), `anulacion_y_correcciones.md` §2.4, `decisions.md`, `deferred.md`.

---

# 13. Cuestiones pendientes

* **Porcino:** las reglas de crotal y raza no se aplican. Cuando se defina, el `CHECK` de identificación deberá ampliarse a los animales que pasen a tener identidad individual (por ejemplo, reproductores que dejan de ser animales anónimos de un lote), con el formato que corresponda.
* **Datos existentes** que no cumplan las nuevas restricciones (crotal sin formato, dos fechas de nacimiento): se conocerán al comprobarlos en la entrega B.
* **`macho_id` / `padre_id` como participantes:** cuando se haga esa limpieza (`deferred.md`), las comprobaciones de sexo dejarán de leer el JSON.
