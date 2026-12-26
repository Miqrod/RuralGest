# ⏳ Deferred

## ~~ENDURECER LAS RPC EXISTENTES ANTES DE DESPLEGAR~~ ✅ RESUELTO (2026-12-19)

Resuelto en `20261219000001_endurecer_permisos_rpc_y_tablas.sql` sin cambiar la lógica de ninguna
RPC: EXECUTE solo para `authenticated`, `search_path` fijo, sin TRUNCATE/REFERENCES/TRIGGER, `anon`
sin acceso a tablas y privilegios por defecto restringidos. Ver decisions.md › "Endurecimiento de
permisos y autoría (created_by)". No se añadió la comprobación de `auth.uid()` (se revisará con el
PRD de usuarios y permisos).

---

## ~~AUTORÍA DE LAS ACTUALIZACIONES (`updated_by`)~~ ✅ CERRADO (2026-12-19)

Decisión del usuario: no rellenar `updated_by` (habría que redefinir ~10 RPC o usar un trigger) porque
su objetivo ya lo cubren otras dos piezas:
- **Operaciones:** quién hizo cada una queda en su evento (`eventos.created_by`, con `DEFAULT auth.uid()`).
- **Ediciones de datos:** el futuro historial de modificaciones registrará usuario, campo, valor anterior
  y nuevo en cada cambio.

Pendiente para el PRD de usuarios y permisos: **mostrar en el historial de eventos qué usuario registró
cada evento.** Requiere una tabla de perfiles, porque la app no puede leer `auth.users`.

`modules/ganadero/eventos/application/registrarEvento.ts` (sin uso) escribe `created_by: null`
explícito, lo que anularía el DEFAULT si se llegara a usar.

---

## ANULACIÓN Y CORRECCIÓN DE EVENTOS — IMPLEMENTACIÓN

Base decidida (2026-12-21, revisada 2026-12-26): `documentacion/base_conocimiento/modelo/anulacion_y_correcciones.md`.
Plan por pasos (§13 del documento):
1. ~~Sentar la base~~ ✅ (documento de diseño).
2. Prueba técnica de PostgREST con la vista `eventos_vigentes` (relaciones incrustadas con sugerencia de
   FK, filtros, orden, paginación y permisos), sin migración.
3. Infraestructura común: `evento_anulacion`, `evento_revision`, vista, migración de las ~20 lecturas
   de eventos (app y RPC) y tests (lecturas directas, permisos, sin `UPDATE`/`DELETE`).
4. Primer caso: cubrición (anulación, correcciones de datos y "Deshacer" inmediato).
5. Cada caso siguiente uno a uno, guiado por los errores del registro administrativo.

Pendiente de decidir al llegar a cada caso: excepciones a la regla del último hecho, entidad
`operacion` para agrupar los eventos de una operación, interfaz ("Anular", "Corregir", "Deshacer",
marcas en el historial). Las RPC actuales se adaptan una a una (guardar `estado_anterior`) cuando se
implemente su caso.

Cuando: después del módulo financiero y del porcino, o antes si los errores lo hacen necesario
(decisión del usuario: no bloquear lo funcional por esto).

---

## PREVENCIÓN DE ERRORES EN LOS FLUJOS

Primer pilar del diseño de correcciones (`anulacion_y_correcciones.md` §2.1): resumen de confirmación
antes de guardar las operaciones con más consecuencias (parto, salida, destete…), con qué se va a
registrar y qué va a cambiar. El "Deshacer" inmediato llega con la anulación (§4.6).

Cuando: a decidir; independiente de la implementación de las anulaciones.

---

## LIMPIEZAS DEL MODELO DE DATOS DE LOS EVENTOS

Detectadas al aplicar la regla del modelo de datos (`anulacion_y_correcciones.md` §9):
- Los datos del parto están duplicados en `evento_parto` (fuente canónica) y en
  `eventos.metadata_json`. Eliminar la copia y pasar sus lectores a `evento_parto`.
- `macho_id` (cubrición) y `padre_id` (confirmación) son FK guardadas en JSON: deberían ser
  participantes (`evento_animales` con un rol para el macho, que hoy no existe).

Cuando: al implementar la corrección del parto y de la cubrición/confirmación, respectivamente.

---

## CORRECCIONES DE ADMINISTRADOR DENTRO DE LA APP (con el PRD de usuarios y permisos)

Vía C de las correcciones administrativas (`anulacion_y_correcciones.md` §6.3): que un usuario con rol de
administrador pueda corregir desde la interfaz, bajo su responsabilidad, con motivo obligatorio y registro
de quién y por qué. Requiere roles funcionales. Mientras tanto: editor SQL (vía A) o migración de
corrección (vía B), con el protocolo del §6.4.

Cuando: con el PRD de usuarios y permisos.

---

## PROYECTO CLOUD: CREAR UNO NUEVO AL DESPLEGAR (fallo de supautils en la imagen vieja)

En la imagen de Postgres de Supabase `17.6.1.104`, llamar a una función sin permiso de EXECUTE con
`anon`, `authenticated` o `service_role` tumbaba el servidor en lugar de devolver 42501. La causa era
la pista (HINT) que `supautils` añade a los errores de permiso de esos roles (`supautils.hint_roles`);
con otros roles el error era normal. Con funciones a las que se retira EXECUTE a `anon`
(`asegurar_explotacion`, `actualizar_valor_parametrizacion`), una llamada anónima a la API habría
tumbado la base de datos.

**Corregido en imágenes recientes:** con Postgres 17.12 (imagen por defecto del CLI 3.7.0) la misma
llamada devuelve 42501 y el test la comprueba con una llamada real como `anon`. Decisión del usuario:
mantener a `anon` sin EXECUTE (mínimo privilegio), sin el apaño de conceder y rechazar dentro.

**Por qué el local usaba la imagen vieja:** `supabase link` escribe la versión del proyecto remoto en
`supabase/.temp/postgres-version` (ignorado por git) y el CLI la usa en local. Se apartó ese fichero
para usar la imagen por defecto.

**Situación (2026-12-19):** el proyecto Cloud `RuralGest` (vacío, en `17.6.1.104`) está pausado por
inactividad y no tiene nada que recuperar.

**Decisión del usuario, a partir de la recomendación (2026-12-19):** no actualizarlo. El usuario lo
ha borrado y se ha hecho `supabase unlink` en local: hoy no hay ningún proyecto Cloud. Se creará un
**proyecto nuevo el día del despliegue**, que tendrá la imagen más reciente. Motivos: todo lo que define la BD está en las migraciones del repo (`supabase db push`
lo aplica a un proyecto nuevo); mantener un proyecto vacío solo obliga a reactivarlo y actualizarlo;
crearlo antes no aporta nada (en el plan gratuito se pausaría). `link`/`unlink` solo guardan o borran
en local (`supabase/.temp/`, ignorado por git) qué proyecto usar y su versión de Postgres; no tocan
Cloud. Desenlazar evita que un `supabase link` repetido vuelva a fijar en local la imagen vieja.
Al enlazar el proyecto nuevo, comprobar que `supabase/.temp/postgres-version` no es anterior a la
imagen con la que se han pasado los tests.

Cuando: al desplegar (ver "GUÍA DE DESPLIEGUE").

---

## GUÍA DE DESPLIEGUE — PROPONERLA CUANDO SE VAYA A DESPLEGAR

Decisión del usuario (2026-12-19): no escribir ahora una guía definitiva, porque hasta el despliegue
habrá cambios que la dejarían obsoleta. El día que se vaya a desplegar, proponer una guía actualizada
paso a paso, revisando antes el estado real del proyecto.

Puntos que debe cubrir como mínimo (comprobar que siguen vigentes):
- Proyecto Supabase Cloud nuevo, con la imagen más reciente; `supabase link` y comprobación de
  `postgres-version` (ver "PROYECTO CLOUD").
- Migraciones con `supabase db push` (solo en el despliegue; en desarrollo, nunca). **No** ejecutar
  `seed.sql`: es solo local. La explotación queda vacía y se rellena desde Datos de la explotación.
- Comprobaciones en el SQL Editor: versión de Postgres, `current_setting('timezone') = 'Europe/Madrid'`
  y permisos de `anon` sobre las funciones (`has_function_privilege`).
- Configuración de Auth (no la suben las migraciones) y creación de los usuarios.
- Netlify: variables de Supabase y `TZ=Europe/Madrid` (ver "DESPLIEGUE — ZONA HORARIA").
- Requisitos previos: endurecer las RPC (ver "ENDURECER LAS RPC EXISTENTES") y la carga inicial de
  datos reales (ver "CARGA INICIAL DE DATOS REALES").
- Plan de Supabase: en el gratuito, los proyectos inactivos se pausan; para una app de uso ocasional
  puede no ser aceptable. Confirmar las condiciones vigentes.
- Copias de seguridad y cómo restaurarlas.

Cuando: el día que se vaya a desplegar.

---

## CARGA INICIAL DE DATOS REALES DE LA EXPLOTACIÓN

Petición del usuario (2026-12-19): definir cómo cargar los animales reales de la explotación al poner
la aplicación en marcha (CSV u otro formato) y cómo deben ser esos ficheros. Pendiente de diseñar; no
se ha decidido nada.

Preguntas de dominio a resolver antes de diseñar el formato:
- **Origen del animal.** Hoy `animal.origen` solo admite `interno` (nacido en un parto registrado) o
  `compra`. Los animales que ya están en la explotación no tienen ni parto ni compra registrados en la
  aplicación. Registrarlos como compras sería inventar hechos (mismo principio que "no fake invoices").
  ¿Hace falta un origen o un evento de "alta inicial"?
- **Hasta dónde llega la historia.** ¿Solo el estado actual (quién está, dónde, en qué estado
  reproductivo) o también historia pasada (partos, cubriciones, ciclos)? Cuanta más historia, más
  eventos que deben pasar por las reglas de las RPC.
- **Estado reproductivo actual de las reproductoras.** Una vaca gestante necesita un ciclo abierto
  coherente (fecha de inicio, cubrición o confirmación, fecha prevista de parto) sin inventar eventos.
- **Genealogía.** `madre_id` / `padre_id` exigen que la madre y el padre existan: orden de carga o
  referencias por crotal. ¿Y madres que ya no están en la explotación?
- **Vínculos maternos (obligatorio).** Aunque al inicio no haya compras ni ventas, sí habrá crías
  con sus madres. La carga debe crear el vínculo materno activo de las crías no destetadas (y el
  estado de la madre que eso implica), y relacionar cría y madre aunque el parto no esté registrado
  en la aplicación. Decidir también qué se hace con crías ya destetadas cuya madre sigue en la
  explotación (genealogía sin vínculo activo).
- **Datos mínimos y catálogos.** Crotal, nombre, sexo, raza, tipo productivo, fecha de nacimiento
  (real o estimada), ubicación. Validación contra los catálogos (razas, tipos productivos,
  instalaciones) y crotales únicos.
- **Ejecución.** Carga atómica (todo o nada) mediante una RPC o script que use las reglas existentes,
  con informe de errores por fila y posibilidad de repetirla sin duplicar.

Entregables: especificación del formato (columnas, obligatoriedad, formatos de fecha, ejemplo),
validación previa y mecanismo de carga, con tests.

Cuando: antes del despliegue en producción, como requisito previo.

---

## UMBRAL DE REVISIÓN REPRODUCTIVA DE PORCINO

El umbral de revisión reproductiva es por especie y no hay valor global ni préstamo entre especies
(`reproductivo.md` §8.2). Hoy solo existe el de vacuno (240 días). Sin parámetro, no se sugiere
revisión para esa especie.

Cuando: al desarrollar el modelo porcino, dar de alta `umbral_revision_reproductiva_dias` para
`porcino` mediante migración, con el valor que se decida.

---

## AVISO DE DATOS DE LA EXPLOTACIÓN SIN COMPLETAR

Una instalación nueva arranca con la explotación vacía (sin nombre ni coordenadas). Se valoró mostrar
un aviso tipo "Completa los datos de tu explotación" y el usuario decidió no hacerlo por ahora.
Forma parte de preparar la aplicación para otros clientes.

Cuando: si la aplicación se ofrece a terceros.

---

## INDICADORES REPRODUCTIVOS — QUÉ SE MIDE (sustituye a las tasas por cohorte de cubriciones)

Decisión del usuario (2026-12-19): las tasas basadas en **cubriciones** no serían realistas, porque en
extensivo muchas cubriciones no se ven ni se registran. Se descartan. Las tasas actuales
(`tasaGestacion`, `tasaFertilidad`, `tasaAborto` en `MetricasReproductivas`) siguen ocultas en la UI
(`SeccionActividadHistorica`) porque su cálculo no es válido: se cuentan eventos sueltos del periodo sin
correlacionar cada inicio con su desenlace.

**Indicadores acordados:**
- **Tasa de partos y tasa de aborto, medidas a partir de los propios desenlaces** (decisión del usuario,
  2026-12-20): partos y abortos registrados, que son hechos firmes, en lugar de partir de la confirmación
  de gestación, que puede no registrarse. Base: gestaciones con desenlace conocido en el periodo
  (partos + abortos); las salidas (venta/muerte) durante la gestación son un desenlace aparte, no un
  aborto. Por tanto, % de partos y % de abortos sobre esa base.
- **Intervalo entre partos:** días entre partos consecutivos de cada vaca, y su media.
- **Tasa de parición anual:** vacas que han parido en el año ÷ reproductoras del año (a definir:
  reproductoras al inicio, al final o media del año).
- **Edad al primer parto.**

**Comparativas:** entre años y por grupos de edad. No solo primer parto frente a adultas: también tramos de
edad más finos (p.ej. 2-3, 3-4, 4-5 años…; los tramos concretos se decidirán al implementar, si tienen
sentido con los datos).

**Tamaño del rebaño (dato del usuario):** unas 60 reproductoras y 4 sementales. Con tramos de edad finos,
cada tramo puede tener solo unas pocas vacas: mostrar siempre el número de casos junto al porcentaje y
valorar agrupar tramos con muy pocos casos.

Cuando: en el bloque de analítica (junto a "años naturales y comparación de periodos" y el historial de
machorras).

---

## BUCKET `documentos` EN SUPABASE STORAGE

Cuando se implemente la gestión de documentos (facturas PDF, certificados veterinarios, etc.)
crear un bucket `documentos` separado con `public: false` y políticas RLS de lectura privada.

El bucket `images` (creado en PRD015) es público y solo para imágenes. Mezclar tipos con
necesidades de acceso distintas en el mismo bucket complica las políticas RLS.

Cuando: al diseñar el módulo de gestión documental / facturas.

---

## ~~DESTETE DE CRÍAS DE MADRE CON es_reproductora=false~~ ✅ RESUELTO

El gate `esReproductora &&` fue eliminado de `getAvailableActions` y de la llamada a `getCriasParaDestete` en `page.tsx`. El destete ahora depende solo de `tieneCriasElegibles` (tipo='Cría', vínculo='activo'), independiente de `es_reproductora`. Eval actualizado.

---

## ~~PAGE.TSX IMPORTA DIRECTAMENTE DE INFRASTRUCTURE/REPOSITORY — PRD013~~ ✅ RESUELTO

Resuelto creando `getCicloAbiertoParaFicha(animalId)` en `reproductivo/application/queries/`.
La nueva query combina ciclo + fecha del último evento en una sola round-trip (join interno),
eliminando la consulta serial que había en `page.tsx` y las dos importaciones directas de infrastructure.

---

## ANALÍTICA HISTÓRICA — ALTAS Y BAJAS DEL REBAÑO Y CENSO EN UNA FECHA PASADA

**Filtro del listado: ✅ resuelto (2026-12-20).** Decisión del usuario: el listado es para el día a
día. Solo vivos por defecto; los chips de vendidos y muertos los añaden, pero **solo los del último año
contado desde hoy**, sin selector de periodo (el análisis por periodos va a la vista de altas y bajas).
Columna "F. Salida". Regla pura `filtrarListadoAnimales` (`modules/ganadero/animales/domain/listado.ts`,
`evals/listado-animales.eval.ts`).

**Pendiente — vista "Altas y bajas del rebaño"** (propuesta del usuario, 2026-12-20): en un periodo
elegido, entradas (nacidos, por fecha de nacimiento; comprados, por fecha de compra) y salidas (vendidos y
muertos, por fecha de salida). Resumen arriba (p.ej. "Nacidos 38 · Comprados 2 · Vendidos 31 · Muertos 3
· Saldo +6") y lista con pocas columnas: fecha, tipo de movimiento, crotal, nombre, sexo, tipo productivo
y madre en los nacidos (sin estado sanitario ni reproductivo). Construida a partir de los eventos (PARTO,
ENTRADA por compra, SALIDA), para poder excluir eventos anulados en el futuro. Los animales de la carga
inicial no tendrán evento de nacimiento ni de compra: tercer tipo de entrada "alta inicial" (ver "CARGA
INICIAL DE DATOS REALES"). Esfuerzo M. Va junto al censo histórico.

**Pendiente — analítica histórica / censo temporal** (módulo separado futuro): responder preguntas como
"¿cuántos vivos había el 01/01/2016?" o "¿cuántos se vendieron en 2024?". Requiere reconstruir el
estado en un instante pasado recorriendo `eventos` (entradas, nacimientos y salidas): no es un filtro
sobre `animal`, sino una consulta analítica que produce series temporales (censos en fecha, evolución
del rebaño, ventas por periodo).

Cuando: al diseñar el área de informes/estadísticas.

---

## ~~TRANSACCIONALIDAD EN OPERACIONES DE ESCRITURA MULTI-TABLA~~ ✅ RESUELTO EN PRD006

Resuelto mediante RPCs transaccionales en `supabase/migrations/20260618000001_rpcs_transaccionales.sql`:
- `registrar_compra_animal` — reemplaza las 3 inserciones secuenciales de compra
- `registrar_salida_animal` — flujo de venta y muerte
Patrón documentado en `documentacion/arquitectura/rpc-transaccional.md`.

## ~~TOAST DE CONFIRMACIÓN TRAS EVENTOS DE ESCRITURA~~ ✅ RESUELTO EN PRD006

Resuelto con Sonner: `toast.success` / `toast.error` en Server Actions + Client Components.
`<Toaster position="top-center" richColors />` añadido en `app/layout.tsx`.
Patrón documentado en `patterns.md` — sección "Toasts con sonner".

## ~~PADRE AUSENTE EN CONFIRMACIÓN DE GESTACIÓN DIRECTA~~ ✅ RESUELTO

Implementado en `FormConfirmacionGestacion.tsx` (PRD-correctivo, 2026-08-20):
- Campo `padre_id` obligatorio cuando `estadoReproductivo === 'vacia'` (sin cubrición previa).
- "Desconocido" como primera opción del selector (sentinel `__desconocido__` → `undefined` al enviar).
- Campo siempre visible dentro del bloque `sinCubricionPrevia`, sin dependencia de `machos.length`.
- Validación en `onSubmit` antes de `setIsSubmitting` para evitar botón bloqueado en error.
- El RPC y `getPadreIdFromCiclo` (repository) ya gestionaban `padre_id` desde PRD008.

## LADO FINANCIERO DE LA COMPRA DE ANIMAL (precio_compra, proveedor)

`RegistrarCompraAnimalInput` no incluye `precio_compra` ni `proveedor_nombre` porque no
existe puente GANADERO ↔ FINANCIERO para la dirección de compras. El esquema actual conecta
`transaccion` con `venta_id` y `factura_id`, pero no con `evento_id`. Crear una `transaccion`
desvinculada del evento de ENTRADA rompe la trazabilidad.

Antes de implementarlo hay que diseñar el enlace: un campo `evento_id` en `transaccion`,
una tabla `compra_linea` análoga a `venta_linea`, u otro mecanismo explícito.
Cuando: al diseñar el módulo financiero de gastos / compras.

## SELECTOR DE MOTIVO EN EL FLUJO DE ENTRADA

La ruta `/vacuno/animales/entrada` va directamente al formulario de compra sin pedir motivo.
Decisión consciente: con un solo motivo implementado (COMPRA), añadir un selector sería
una pantalla vacía sin valor real para el usuario.

Nota: nacimiento ya está resuelto por el flujo de PARTO (crea crías atómicamente).
Cuando exista un segundo motivo real (adopción, compra de recría…), habrá que resolver el punto de
elección. Las dos opciones posibles:

  A) Pantalla intermedia en `/vacuno/animales/entrada` que muestra los motivos disponibles
     y redirige a `/vacuno/animales/entrada/compra`, `/vacuno/animales/entrada/nacimiento`, etc.
  B) El botón "Registrar entrada" del listado abre directamente un selector de motivo
     antes de navegar al formulario específico.

Cuándo: al implementar el segundo motivo de entrada.

## BASE TYPE PARA INPUTS DE ENTRADA DE ANIMAL

Idea a recuperar cuando se implemente el segundo motivo de entrada (nacimiento descartado — ya cubierto por PARTO; pensar en adopción u otro):
usar un `BaseEntradaAnimalInput` no exportado con los campos comunes, y extenderlo
en un tipo específico por operación (`RegistrarCompraAnimalInput`, `RegistrarNacimientoAnimalInput`…).
Así cada use case recibe exactamente su tipo sin ifs ni switches, y no se repiten campos.
Decidido no implementarlo ahora porque aún no sabemos qué campos tendrán los otros motivos.

## GESTIÓN DE RAZAS POR USUARIO

Pendiente: interfaz para que el usuario pueda añadir, renombrar y desactivar razas por especie.
La tabla `raza` ya existe con columna `activa`. La desactivación oculta la raza del selector sin borrarla (ON DELETE RESTRICT protege animales existentes).
Cuando: al construir el módulo de configuración.

## SERVER-SIDE SEARCH + DEBOUNCE — POSIBILIDAD REMOTA

> Posibilidad remota (decisión del usuario, 2026-12-19): solo se valorará si surge una necesidad real.

Pending: `useDebounce` for DataTable search once queries hit Supabase.
When: implementing server-side filtering.

## ~~SUPABASE GENERATED TYPES~~ ✅ RESUELTO EN PRD006

Generados con `supabase gen types typescript --local > types/supabase.ts` (1197 líneas).
Conectados al cliente en `lib/supabase/server.ts` y `lib/supabase/client.ts` mediante `createServerClient<Database>` / `createBrowserClient<Database>`.
A partir de ahora: regenerar con `supabase gen types typescript --local > types/supabase.ts` cada vez que se añada una migración que cambie el schema.

## NEW WORLDS (equino, ovino…) — POSIBILIDAD REMOTA

> Posibilidad remota (decisión del usuario, 2026-12-19): solo se valorará si surge una necesidad real.

Pending: adding a world requires defining full business processes for that species.
Not a data change — it is a product decision. Deferred indefinitely.

## VIRTUALIZATION (react-window) — POSIBILIDAD REMOTA

> Posibilidad remota (decisión del usuario, 2026-12-19): solo se valorará si surge una necesidad real.

Cancelled: unnecessary with server-side pagination. Revisit only if a real 1000+ row
unpaginated table appears.

## ~~HOVER EN NUEVOS ELEMENTOS DE FORMULARIO~~ ✅ RESUELTO

Input, select, textarea, checkbox y date-picker ya tienen el hover. Solo le falta a `radio-group`, que no
se usa en ninguna pantalla: añadirlo si se llega a usar.

---

## LOGIN PAGE — LOGO Y NOMBRE
Pendiente: mostrar el logo subido por el usuario y el nombre "Hermanos Rodríguez" con el
mismo estilo tipográfico que en el sidebar (font-black tracking-tight text-brand).
Cuando: cuando se implemente la subida de logo / configuración de marca.

## ~~USER MENU — POSICIÓN Y ANIMACIÓN~~ ✅ RESUELTO (2026-12-20)

La posición se mantiene (al usuario le gusta como está). Se añadió animación de entrada y salida
(fundido + leve desplazamiento y escala desde la esquina superior derecha, `AnimatePresence`).

---

## ~~REFINAMIENTO — COMPORTAMIENTO DEL CICLO SEGÚN ESTADO AL CAMBIAR A NO-REPRODUCTORA~~ ✅ RESUELTO

Implementado en `cambiar_tipo_productivo` (migration 20260819000000) y UI (PRD-correctivo):

- `gestante`: **cambio BLOQUEADO**. El drawer muestra mensaje de bloqueo en rojo sin formulario.
  El RPC lanza `RAISE EXCEPTION` como red de seguridad a nivel DB.
  Regla de dominio: una gestación en curso no puede interrumpirse cambiando el tipo productivo.
- `cubierta`: cambio permitido con aviso + checkbox de confirmación obligatoria.
  El ciclo se cierra con `resultado = 'cierre_manual'`.
- `vacía`: cambio permitido con aviso informativo. El ciclo se cierra con `resultado = 'cierre_manual'`.
- El carrusel muestra el evento `CAMBIO_TIPO_PRODUCTIVO` en rojo en el slide del ciclo afectado.
- Compatibilidad hacia atrás: ciclos con `cierre_manual` anteriores a esta implementación
  (sin evento vinculado) muestran una entrada sintética "Paso a no reproductora".

---

## ~~REGLA 2 PRD011 — REACTIVACIÓN REPRODUCTIVA (sin ciclo → REPRODUCTORA → nuevo ciclo VACÍA)~~ ✅ RESUELTO

Implementado en `cambiar_tipo_productivo` (migration 20260819000000):
al cambiar a Reproductora se crea SIEMPRE un nuevo ciclo en estado VACÍA,
independientemente de si existen ciclos anteriores abiertos o cerrados.

## ~~REPRODUCTIVEENGINE — INTÉRPRETE DEL DOMINIO REPRODUCTIVO~~ CANCELADO POR AHORA

Tras la consolidación del dominio reproductivo en PRD013, no se ha identificado una responsabilidad
compartida de suficiente complejidad que justifique una capa adicional. Los Use Cases actuales
presentan una orquestación simple y auditable, mientras que las garantías críticas se resuelven
en las operaciones transaccionales correspondientes.

El Engine podrá reconsiderarse únicamente ante una necesidad concreta, como múltiples consumidores
del mismo pipeline reproductivo, lógica de proyección sustancialmente reutilizada o nuevos módulos
que requieran coordinar el dominio reproductivo de forma transversal. No existe actualmente un
problema que el Engine resuelva. Cuando exista, volveremos a evaluar la abstracción con evidencia.

## ~~INFERENCIA DE PADRE Y RAZA EN ALTA DE CRÍAS (PARTO)~~ ✅ OBSOLETO

El padre se selecciona explícitamente en cubrición o confirmación de gestación, y está disponible
desde `getPadreIdFromCiclo()` en el momento del parto. La raza se determina a partir del padre
en ese mismo instante. No hay nada que "inferir": el dato ya existe y el usuario lo introdujo
conscientemente antes. No se necesita lógica adicional.

## TRAZABILIDAD GENÉTICA — DONANTE / REGISTRO GENÉTICO

Identificado durante PRD007 al diseñar `RegistrarCubricionInput`.

`macho_id` (FK a `animal`) cubre el caso del macho interno (cubrición natural o IA con semen propio).
Para inseminación con semen externo, la información genética relevante es distinta:
referencia de pajuela, casa genética (Semex, CRI...), número de registro del donante, raza de la
línea paterna, valoración genética (ICO, TPI...). Estos datos no corresponden a un animal del sistema.

**Posible solución cuando sea necesario:**
Una entidad `donante_genetico` (o `registro_genetico`) independiente de `animal`:
- id, nombre, raza, especie
- referencia_externa (número de catálogo del proveedor)
- proveedor (casa genética)
- valoracion_genetica (JSONB libre para índices específicos por especie)
La cubrición entonces tendría `donante_id UUID NULL REFERENCES donante_genetico(id)`
en paralelo (no en lugar) a `macho_id`, ya que ambos son conceptos distintos.

Por ahora: el campo `observaciones` de `RegistrarCubricionInput` absorbe la referencia libre
de semen externo sin estructura formal.

Cuando: al detectar necesidad real de consultas o métricas por línea genética.

## ~~T162 — Renderizado de EventoVirtual y etiquetas CX en historial + carrusel~~ ✅ COMPLETADO

Implementado: `listarEventosDeAnimal` inyecta `EventoVirtual` para ciclos C2+, `EventosList.tsx` los renderiza con opacidad reducida e itálica, `HistorialCarousel.tsx` muestra "Ciclo X" como pill gris y navegación dinámica `<< CX / CX >>`.

## ~~T161 — Refactorizar AvailableActions~~ ✅ COMPLETADO

Implementado: `modules/ganadero/animales/domain/availableActions.ts` con `getAvailableActions()`. `SeccionAcciones.tsx` usa `acciones.has('X')`. Eval en `evals/available-actions.eval.ts` (10 casos).

## ~~WIDGET DE CRÍAS DEPENDIENTES~~ ✅ COMPLETADO

Implementado: `getCriasConVinculoActivo.ts` + `SeccionCriasDependientes.tsx` (server) + `CriasDependientesWidget.tsx` (client con DrawerIdentificacion). Se renderiza debajo del carrusel en col 1 de la ficha. Grid con `items-start` para que cols 2 y 3 no se estiren. Desaparece automáticamente cuando no hay vínculos activos.

## ~~PAGINACIÓN EN TABLA CUSTOM DE REUBICACIONES (paso 1)~~ ❌ DESCARTADO (2026-12-19)

Decisión del usuario: no hace falta.

---

## FECHA SELECCIONABLE EN CAMBIO DE TIPO PRODUCTIVO

Decisión vigente (usuario, 2026-11-06): **no se permite elegir la fecha**. El cambio de tipo
productivo se registra con la fecha del momento en que se aplica (`cambiar_tipo_productivo` no
recibe `p_fecha`). Se considera una decisión de gestión que se registra al tomarla. Lo mismo
aplica hoy a `registrar_machorra`.

Efecto aceptado: si el ganadero registra el cambio días después de decidirlo, el evento
`CAMBIO_TIPO_PRODUCTIVO`, el `fecha_fin` del ciclo cerrado (`cierre_manual`) y el `fecha_inicio`
del ciclo nuevo quedan con la fecha del registro, no con la de la decisión.

Si se reabre, habrá que definir antes:
- Al cerrar ciclo: fecha ≥ último evento reproductivo del ciclo (como Aborto).
- Al abrir ciclo: fecha ≥ `fecha_fin` del ciclo anterior.
- Si se permite una fecha anterior a `animal.fecha_entrada`.
- Si Machorra adopta el mismo criterio, para mantener la coherencia entre ambos flujos.

Independiente del problema de zona horaria (`CURRENT_DATE` en UTC), que es un bug y no una decisión.

Cuándo: si en la práctica se detectan cambios de tipo registrados con retraso.

## DESPLIEGUE — ZONA HORARIA DEL SERVIDOR NEXT.JS (`TZ=Europe/Madrid`)

La BD ya trabaja en `Europe/Madrid` (migration `20261106000000`), pero el servidor Node también
calcula "hoy" con `new Date()` en unos 10 sitios. Entre ellos:
- `getRevisionReproductiva`: días en ciclo.
- `getOffspringFollowUp`, `getCurrentReproductiveSituation`, `domain/periodo.ts`: periodos de analítica.
- `ReproductiveProjection`: días hasta el parto.
- `SeccionOrigen`, `vacuno/animales/[id]/page.tsx:68`: edad y fechas de la ficha.
- `registrarMachorra`, `registrarReubicacionAnimales`: "hoy" para validar (ya usan fecha local, no `toISOString()`).

Las plataformas de despliegue suelen correr en UTC. Sin `TZ`, entre la medianoche de Madrid y la
UTC el servidor calcularía el día anterior. No se guardan datos erróneos: las fechas persistidas las
calcula la BD o el navegador. El efecto son cálculos y validaciones de servidor desfasados un día en
esa franja.

**Salvaguarda ya implementada (2026-11-06): `instrumentation.ts`.** En producción y runtime
Node.js, si la zona del servidor no es `Europe/Madrid`, `register()` lanza un error. Verificado con
`next build` + `next start`:
- `TZ=UTC` → el proceso sigue vivo, pero **todas las peticiones devuelven HTTP 500** y el log
  muestra "Zona horaria del servidor: "UTC". Debe ser "Europe/Madrid". Define la variable de
  entorno TZ=Europe/Madrid en el despliegue."
- `TZ=Europe/Madrid` → HTTP 200.
- `next build` en UTC funciona: la comprobación solo actúa en tiempo de ejecución.
El olvido no puede pasar desapercibido. Corregirlo después es definir `TZ` y redesplegar, sin
reparar datos.

**Plataforma decidida: Netlify** (ver `decisions.md` → "Despliegue — Netlify como plataforma").

Pasos para el primer despliegue en Netlify, en este orden:
1. **Comprobar que la salvaguarda se ejecuta en Netlify.** Desplegar una vista previa (no producción)
   **sin** definir `TZ`. Resultado esperado: HTTP 500 y en el log de la función el mensaje
   "Zona horaria del servidor: "UTC". Debe ser "Europe/Madrid"…".
   - Si responde 200, el adaptador de Netlify no ejecuta `instrumentation.ts` y la salvaguarda no
     protege. Pasar al plan B.
2. **Definir `TZ=Europe/Madrid`** en Netlify (Site configuration → Environment variables, todos los
   ámbitos) y volver a desplegar la vista previa. Resultado esperado: HTTP 200.
   - Si sigue dando 500 con "UTC", `TZ` no llega a las funciones. Pasar al plan B.
3. Comprobar la BD de destino: `SHOW timezone` en Supabase Cloud debe devolver `Europe/Madrid`
   (lo fija la migration `20261106000000` al aplicarse con `supabase db push`).
4. Solo entonces, primer despliegue a producción, desde la rama dedicada (ver `decisions.md`).

**Plan B** (si falla el paso 1 o el 2): no depender de la zona del servidor. Crear una función
`hoyExplotacion()` que calcule la fecha con `Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Madrid' })`,
usarla en los ~10 sitios anteriores y retirar la comprobación de `instrumentation.ts` (o dejarla solo como
aviso). Hay una alternativa rápida, pero menos explícita: asignar `process.env.TZ = 'Europe/Madrid'` al
principio de `register()`, ya que Node aplica el cambio en caliente. Solo sirve si el paso 1 confirma que
`register()` se ejecuta.

**Opcional:** `scripts/predeploy-check.sh` enganchado a `prebuild` para comprobar las variables
obligatorias, `evals` y `tsc` antes de cada compilación. No sustituye a los pasos 1–2: la compilación de
Netlify corre en otro entorno que las funciones.

Cuándo: al preparar el primer despliegue.

## ~~ORDEN DEL HISTORIAL EN LA HORA REPETIDA DEL CAMBIO DE HORARIO~~ ✅ RESUELTO (2026-12-19)

`listarEventosDeAnimal` y el último cambio de ubicación (`animales/infrastructure/repository.ts`)
desempatan con `compararInstantes` (`lib/domain/instantes.ts`): segundos UTC + microsegundos, así que
ordena bien en la hora repetida y conserva la precisión de menos de 1 ms entre el evento y el ciclo
que crea la misma RPC (por eso no se usó `Date.parse`). Evals en `evals/historial-eventos.eval.ts`.

---

## ~~MOTOR DE TAREAS PENDIENTES (`PendingTask`)~~ ❌ DESCARTADO

Idea de PRD010: una infraestructura transversal que generara y persistiera "tareas pendientes"
derivadas de hechos registrados (identificar crías, asignar ubicación, adjuntar documentos…).

Descartado (decisión del usuario): la necesidad se ha cubierto con widgets derivados de consultas de
lectura, sin persistir tareas: revisión reproductiva, pendientes de identificar y pendientes de
ubicar. Cada widget calcula su lista a partir del estado del dominio, así que no hay ciclo de vida de
tareas que mantener ni riesgo de que una tarea quede desincronizada de los hechos.

**Línea a seguir:** añadir nuevas "tareas" como widgets o consultas derivadas, y mejorar la usabilidad
y el diseño de los existentes (por ejemplo, un resumen común en el inicio con el número de pendientes
de cada tipo). Solo reconsiderar un motor si aparece una tarea que no se pueda derivar del estado
(p.ej. con asignación a una persona, plazos o resolución manual sin un hecho que la cierre).

---

## ~~TESTS CONTRA LA BASE DE DATOS: COBERTURA Y AUTOMATIZACIÓN~~ ✅ RESUELTO (2026-12-20)

Toda la verificación contra la BD está en pgTAP (`supabase/tests/`, `supabase test db`), con datos
creados con las RPC reales (no dependen del seed), y `scripts/verify-all.sh` la ejecuta (reset + pgTAP +
evals) como parte del protocolo de revisión previa (CLAUDE.md §4b).

Los 5 scripts antiguos `scripts/verify-*.sql` se migraron y se eliminaron:

| Script antiguo | Test pgTAP |
|---|---|
| `verify-cambiar-tipo.sql` | `cambiar_tipo_productivo.test.sql` (26) |
| `verify-registrar-parto.sql` | `registrar_parto.test.sql` (6) |
| `verify-fechas-ciclo.sql` | `coherencia_fechas_ciclo.test.sql` (10) |
| `verify-destete-implicito.sql` + `verify-salida-fechas.sql` | `salida_animal.test.sql` (13) |

Del script de destete implícito no se migró la comprobación del *backfill* (reproducía las sentencias de
una migración ya aplicada, sin valor como test de regresión); sí que ningún evento lleve las claves
antiguas. Se eliminaron también los 25 `it.todo` de `tests/machorra.test.ts`, cubiertos por
`machorra.test.sql`.

---

## ~~FECHAS SIN VALIDAR EN COMPRA Y REUBICACIÓN~~ ✅ RESUELTO

Resuelto en `20261215000001_coherencia_fechas_compra_y_reubicacion.sql` (decisión del usuario: mismo
criterio que la salida). Ver decisions.md. Se conserva el detalle original:

Detectado al escribir los tests pgTAP. Mismo tipo de hueco que se corrigió en la salida
(`20261213000001`):
- ~~**`registrar_compra_animal`**: fecha de compra anterior al nacimiento~~ ✅ RESUELTO en
  `20261215000000` (decisión del usuario: no puede ser anterior a la fecha de nacimiento, real o
  estimada). Sigue sin validarse en el RPC que **no sea futura** (el formulario sí lo impide con
  `maxDate`); no se ha decidido.
- **`registrar_reubicacion_animales`** valida la fecha contra el último cambio de ubicación del
  animal, pero no contra su entrada, su nacimiento ni otros hechos registrados.

La fecha futura de la compra y la reubicación quedaron resueltas en la misma migración.

---

## ~~FICHA — TRANSICIÓN AL CAMBIAR DE CICLO EN EL CARRUSEL REPRODUCTIVO~~ ✅ RESUELTO (2026-12-20)

Fundido (`AnimatePresence mode="wait"`, clave = id del ciclo) del contenido del ciclo; la navegación queda fija.
Instantáneo con `prefers-reduced-motion` (`useReducedMotion`).

---

## ~~FICHA — HISTORIAL DE EVENTOS: PAGINACIÓN Y FILTRO POR TIPO~~ ✅ RESUELTO (2026-12-19)

Paginación (10/20/50, mismo pie que DataTable) y chips de filtro por categoría (solo las presentes;
sin selección = todas), ambos en cliente: la ficha ya carga todos los eventos. Reglas puras en
`modules/ganadero/animales/domain/historialEventos.ts` (`evals/historial-eventos.eval.ts`); el badge y
el filtro usan la misma categoría (`categoriaDeEvento`). La preferencia de filas no se recuerda.

---

## ANALÍTICA — AÑOS NATURALES Y COMPARACIÓN DE PERIODOS

Petición del usuario para la analítica reproductiva:
- **Años naturales**: poder elegir fácilmente un año completo (1 de enero a 31 de diciembre) como
  periodo, además de los presets actuales (`domain/periodo.ts`, `calcularPeriodo`).
- **Comparar periodos**: ver dos periodos uno junto a otro (por ejemplo, un año frente al anterior)
  para las métricas de actividad histórica y de seguimiento de crías.

La situación actual no depende del periodo y no entra en la comparación (§8.5 de `reproductivo.md`).

Cuando: al retomar la analítica reproductiva (junto a las tasas por cohorte de este mismo archivo).

---

## HISTORIAL DE MACHORRAS POR HEMBRA

Evolutivo propuesto por el usuario: mostrar las hembras que han sido marcadas alguna vez como machorra
y cuántas veces. Criterio del usuario: 1 vez puede ser un accidente; 2, empezar a evaluar si conviene
mantener la hembra; 3 o más, preocupante.

Dato: número de ciclos con `resultado = 'machorra'` por hembra (los ciclos conservan su resultado, así
que se obtiene con una consulta de lectura; no requiere cambios de modelo).

Decisión del usuario (propuesta aceptada):
- **Analítica (sitio principal):** lista de hembras ordenada por número de machorras, con la fecha de
  la última y un indicador por nivel (1 informativo, 2 "evaluar", 3 o más "preocupante"). Encaja en la
  "Situación actual", porque es la foto del rebaño hoy y no depende del periodo.
- **Ficha de la hembra:** distintivo "Machorra ×N" en la cabecera del historial reproductivo, con el
  mismo color por nivel, porque ahí se decide qué hacer con ese animal.
- **Inicio: no.** El inicio muestra tareas inmediatas; si más adelante se quiere un aviso, solo para el
  nivel "preocupante" (3 o más).
- **Umbrales 1 / 2 / 3+:** empezar fijos y documentados; más adelante, parametrizables por especie en
  `parametrizacion`, como el umbral de revisión.

Cuando: como evolutivo, tras cerrar la revisión de los flujos reproductivos.

---

## ~~RENOMBRAR CLAVES DEL DESTETE IMPLÍCITO: `cierre_por_salida_madre` / `cierre_por_salida_cria`~~ ✅ RESUELTO

Aplicado en la migración `20261213000000_renombrar_claves_destete_implicito.sql` (función + backfill de los
eventos existentes), en el código, las evals y la documentación. Ver decisions.md.

Decisión del usuario: renombrar las claves de `metadata_json` del `DESTETE` implícito que genera
`registrar_salida_animal`, porque las actuales no son simétricas (una nombra la causa y la otra
quién sale):

| Quién sale | Clave actual         | Clave nueva               | Valor              |
|------------|----------------------|---------------------------|--------------------|
| La madre   | `cierre_por_salida`  | `cierre_por_salida_madre` | `venta` / `muerte` |
| La cría    | `cierre_por_cria`    | `cierre_por_salida_cria`  | `venta` / `muerte` |

Alcance:
- Migración que redefine `registrar_salida_animal` (base: la más reciente según
  `scripts/check-rpc.sh`) + backfill que renombra la clave en los eventos DESTETE existentes.
- `modules/ganadero/animales/ui/ficha/EventosList.tsx` y
  `modules/ganadero/reproductivo/application/queries/getDesenlacesCriasPeriodo.ts`.
- Evals: `salida-animal.eval.ts` y `analitica-reproductiva.eval.ts`.
- Documentación: CLAUDE.md (§12, metadatos que guían la UI), `reproductivo.md`,
  `modelo_reproductivo.md`, `flujos/reproductivos/destete.md`, los flujos nuevos que las
  mencionen, `decisions.md`, `evals/README.md`.


---

## MAPA VISUAL DEL PROYECTO — PLUGIN `floorplan` (haydenschmitty) — POSIBILIDAD REMOTA

> Posibilidad remota (decisión del usuario, 2026-12-19): solo se valorará si surge una necesidad real.

Interés del usuario (2026-11-15): tener un mapa visual del proyecto, más amigable que el grafo
de graphify (`graphify-out/`), para seguir de cerca su estructura. El plugin `floorplan`
(github.com/haydenschmitty/floorplan, MIT) genera un mapa HTML interactivo en lenguaje llano,
servido en localhost.

No se instala por ahora. Motivos:
- Muy reciente: ~2,5 semanas de vida y 10 versiones en ese tiempo (v0.10.0 a 2026-11-15).
- Se solapa en parte con graphify, que ya da a Claude el mapa del código.
- La generación inicial del mapa consume bastantes tokens (sin cifras publicadas).
- Lo dicho sobre seguridad (sin hooks, sin MCP, sin dependencias, sin telemetría) sale de su
  documentación; no se ha verificado en el código.

Cuando: revisar más adelante si ha madurado (versiones estables, más historial, issues de
seguridad resueltos). Si se prueba: antes, revisar `SKILL.md` y sus scripts; probarlo en una
copia o rama aparte (escribe `floorplan/`, una sección en `CLAUDE.local.md` y una entrada en
`.git/info/exclude`) y dejar desactivadas las actualizaciones automáticas.

---

## DISCARDED HOOKS — POSIBILIDAD REMOTA

> Posibilidad remota (decisión del usuario, 2026-12-19): solo se valorará si surge una necesidad real.

Not needed: `useLocalStorage`, `usePrevious`, `useAsync`, `useMediaQuery`.
Reason: speculative, no concrete use case in this project.
