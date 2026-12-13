# Dominio reproductivo

## 1. Objetivo

El dominio reproductivo es responsable de interpretar y gestionar los procesos biológicos relacionados con la reproducción de los animales de una explotación ganadera.

Su responsabilidad no se limita a registrar eventos reproductivos. Debe mantener la coherencia entre los hechos biológicos registrados, los ciclos reproductivos, los estados derivados y las dependencias funcionales que se generan entre los animales.

El dominio debe permitir:

- Registrar e interpretar eventos reproductivos.
- Gestionar la continuidad y finalización de los ciclos reproductivos.
- Determinar la elegibilidad de los animales para realizar operaciones reproductivas.
- Mantener la coherencia entre el historial reproductivo y el estado reproductivo actual.
- Gestionar los vínculos funcionales entre madres y crías.
- Generar información derivada para su consulta por el resto de la aplicación.
- Proporcionar información para la revisión y el análisis de la actividad reproductiva.

El objetivo es mantener las reglas biológicas y funcionales centralizadas, evitando que cada caso de uso tenga que interpretar por su cuenta las consecuencias de un evento.

El dominio reproductivo debe poder evolucionar incorporando nuevos eventos y reglas sin trasladar ese conocimiento a los casos de uso, la interfaz o la capa de persistencia.

---

## 2. Alcance del dominio

El dominio reproductivo gestiona los procesos relacionados con la reproducción de los animales cuya finalidad productiva es la reproducción.

Su ámbito incluye:

- Ciclos reproductivos.
- Estados reproductivos.
- Eventos de Cubrición.
- Confirmación de Gestación.
- Parto.
- Aborto.
- Machorra.
- Dependencia funcional madre-cría.
- Finalización de los vínculos maternos mediante Destete u otras circunstancias.
- Proyección del estado reproductivo.
- Revisión reproductiva.
- Consulta y analítica reproductiva.

El dominio también debe interpretar las consecuencias reproductivas de determinados hechos que se originan en otros ámbitos del sistema, cuando estos afectan a la continuidad de los procesos reproductivos o a los vínculos entre animales.

No es responsabilidad de este dominio:

- Definir la clasificación productiva general de los animales.
- Gestionar el ciclo de vida general del animal.
- Definir el catálogo general de eventos del dominio ganadero.
- Gestionar instalaciones y ubicaciones.
- Gestionar las operaciones económicas derivadas de los eventos.
- Resolver directamente la persistencia de los datos.

Estas responsabilidades corresponden a otros dominios o capas de la aplicación.

---

## 3. Conceptos fundamentales

### 3.1. Animal reproductor

Un animal puede participar en el dominio reproductivo cuando su finalidad productiva es la reproducción.

La clasificación productiva pertenece al dominio ganadero y se representa mediante `tipo_productivo`.

El dominio reproductivo utiliza la propiedad derivada `es_reproductora` como condición de elegibilidad para iniciar nuevos procesos reproductivos.

Esta propiedad:

- Es de uso interno del backend.
- Se deriva de `tipo_productivo = REPRODUCTORA`.
- Solo puede ser verdadera para animales hembra.
- No constituye un dato independiente que el usuario pueda modificar.

Un ciclo reproductivo únicamente puede iniciarse para animales cuya finalidad productiva sea la reproducción.

Sin embargo, un animal que deja de ser reproductor puede conservar un proceso reproductivo histórico pendiente de completar. En ese caso, podrá seguir participando en las operaciones necesarias para finalizarlo, aunque ya no cumpla la condición de reproductora.

### 3.2. Ciclo reproductivo

El ciclo reproductivo representa una unidad de seguimiento de la actividad reproductiva de un animal.

Agrupa los eventos relacionados con un mismo proceso y permite conocer su evolución y desenlace.

Un ciclo puede contener, entre otros:

- Cubriciones.
- Confirmaciones de gestación.
- Partos.
- Abortos.
- Otros eventos relacionados con el proceso reproductivo.

El ciclo no debe confundirse con el estado reproductivo actual del animal.

Un animal puede encontrarse en un nuevo ciclo reproductivo mientras todavía mantiene dependencias maternas procedentes de un parto anterior.

Por tanto, el historial de los ciclos y la situación reproductiva actual son dimensiones relacionadas, pero no equivalentes.

### 3.3. Estado reproductivo

El estado reproductivo representa la situación actual del animal dentro del proceso reproductivo.

Los estados contemplados son:

| Estado | Significado |
|---|---|
| `VACÍA` | Hembra reproductora sin gestación confirmada ni cubrición pendiente de resolución. |
| `CUBIERTA` | Hembra con una cubrición registrada cuya gestación todavía no ha sido confirmada. |
| `GESTANTE` | Hembra con gestación confirmada. |

El estado reproductivo es una representación de la situación actual, no un sustituto del historial de eventos ni del ciclo reproductivo.

**No existe un estado reproductivo `LACTANTE`.**

La lactancia y la dependencia funcional de las crías se representan mediante los vínculos maternos, sin alterar el estado reproductivo de la madre.

Después de un parto, la madre puede encontrarse en estado `VACÍA` y comenzar un nuevo ciclo reproductivo mientras conserva vínculos maternos activos procedentes del ciclo anterior.

### 3.4. Resultado del ciclo

El resultado representa el desenlace reproductivo o el motivo de finalización de un ciclo.

Los valores contemplados en `resultado_ciclo_enum` son:

- `parto`
- `aborto`
- `machorra`
- `cierre_manual`

Los tres primeros representan desenlaces reproductivos:

- `parto`: el proceso reproductivo ha llegado al nacimiento.
- `aborto`: el proceso reproductivo ha finalizado por una pérdida de gestación.
- `machorra`: el proceso se ha dado por finalizado sin haber producido una gestación viable, mediante una decisión explícita del usuario.

`cierre_manual` representa una situación diferente: el animal ha dejado de tener finalidad productiva reproductora y su ciclo actual se ha finalizado como consecuencia del cambio de tipo productivo.

Por tanto, no todos los valores de `resultado` representan desenlaces biológicos.

El resultado es un dato histórico del ciclo.

Una vez establecido, es inmutable. La evolución posterior del animal o de sus crías no debe modificar retrospectivamente el resultado registrado.

El cierre del ciclo y su resultado son conceptos distintos:

- `resultado` identifica el desenlace reproductivo o el motivo de finalización, cuando existe.
- `fecha_fin` indica cuándo ha finalizado el ciclo.

Un ciclo puede tener `resultado = 'parto'` y continuar abierto mientras existan vínculos maternos activos asociados a ese nacimiento.

También puede existir un ciclo cerrado con `resultado = NULL`. Este caso se produce cuando la salida de un animal de la explotación finaliza su seguimiento reproductivo sin asignarle un nuevo desenlace reproductivo.

En particular, cuando una madre sale de la explotación, los ciclos abiertos se cierran informando `fecha_fin`, pero se conserva el resultado que ya tuviera cada uno. El ciclo actual sin desenlace permanece con `resultado = NULL`, mientras que un ciclo histórico que ya tuviera `resultado = 'parto'` conserva dicho resultado.

### 3.5. Vínculo funcional madre-cría

El vínculo funcional madre-cría representa la dependencia de una cría respecto a su madre dentro del seguimiento reproductivo.

Debe distinguirse de la genealogía.

La genealogía es una relación histórica permanente que identifica quién es la madre de un animal.

El vínculo funcional representa una dependencia operativa que puede finalizar a lo largo de la vida de la cría.

Se utilizan conceptos distintos:

- `madre_id`: identifica la madre biológica y conserva la relación genealógica.
- `estado_vinculo_materno`: representa la situación funcional del vínculo.

El vínculo funcional puede finalizar por diferentes circunstancias, entre ellas:

- Destete.
- Venta de la cría.
- Muerte de la cría.
- Venta de la madre.
- Muerte de la madre.

La finalización del vínculo no elimina ni modifica la genealogía.

---

## 4. Principios del dominio

### 4.1. Los eventos representan los hechos

Los eventos son la fuente de verdad del sistema.

El dominio reproductivo interpreta los hechos registrados y determina sus consecuencias sobre los ciclos, los estados y las dependencias funcionales.

No debe existir una modificación del estado reproductivo sin un hecho que justifique dicha modificación.

### 4.2. Estado y proyección son información derivada

Los estados y snapshots permiten consultar de forma eficiente la situación actual del animal.

No sustituyen a los eventos.

La información proyectada debe poder reproducirse a partir de los hechos registrados y de reglas de dominio deterministas.

Una proyección no debe introducir información que no esté justificada por los hechos disponibles o por las reglas que los interpretan.

### 4.3. Separación entre historial reproductivo y situación actual

El historial reproductivo y la situación actual del animal deben mantenerse separados.

Un evento puede pertenecer a un ciclo histórico aunque el animal ya se encuentre en otro ciclo.

Esta separación es especialmente importante después del parto y durante el seguimiento de las crías.

### 4.4. Los vínculos maternos tienen ciclo de vida propio

La finalización de un vínculo materno no implica necesariamente que finalice el ciclo reproductivo actual de la madre.

Del mismo modo, la apertura de un nuevo ciclo de la madre no finaliza automáticamente los vínculos maternos anteriores.

Cada vínculo debe gestionarse de acuerdo con su propio hecho de finalización.

### 4.5. No existen cierres temporales automáticos

El cierre de un ciclo debe responder a condiciones funcionales y biológicas verificables.

No se utilizarán mecanismos de cierre basados exclusivamente en el tiempo transcurrido.

No existe un `TIMEOUT` que cierre automáticamente un ciclo por antigüedad.

### 4.6. Las operaciones deben ser transaccionales

Las operaciones que modifican el estado reproductivo deben ejecutarse de forma atómica.

El evento, sus relaciones y las proyecciones afectadas deben persistirse de forma coherente.

Si una operación no puede completarse íntegramente, no debe dejar modificaciones parciales.

### 4.7. El dominio reproductivo no sustituye al dominio ganadero

El dominio ganadero determina la clasificación productiva y gestiona el ciclo de vida general del animal.

El dominio reproductivo interpreta los procesos biológicos y funcionales relacionados con la reproducción.

Ambos dominios colaboran, pero mantienen responsabilidades diferenciadas.

---

## 5. Organización interna

El dominio reproductivo se organiza conceptualmente siguiendo el patrón Context → Rules → Projection (CRP).

Este patrón permite separar la información necesaria para interpretar una operación, las reglas que determinan su validez y comportamiento, y la información derivada que se ofrece al resto del sistema.

La organización conceptual es:

```text
Reproductive
│
├── Context
│   └── ReproductiveContext
│
├── Rules
│   ├── ReproductiveEligibilityRules
│   ├── ReproductiveCycleRules
│   └── ReproductiveProjection
│
├── Types
│
└── Events
```

Esta estructura representa la distribución de responsabilidades del dominio. No obliga a que todas las operaciones recorran exactamente los mismos componentes ni determina necesariamente la organización física de todos los archivos.

El patrón CRP es una referencia para mantener el conocimiento reproductivo centralizado y separado de la orquestación de los casos de uso.

### 5.1. Flujo conceptual

Cuando una operación utiliza el patrón completo, su recorrido conceptual es:

```text
Evento solicitado
      ↓
ReproductiveContext
      ↓
ReproductiveEligibilityRules
      ↓
ReproductiveCycleRules
      ↓
ReproductiveProjection
      ↓
Operación transaccional (RPC)
      ↓
Persistencia
```

No todas las operaciones utilizan todos estos pasos.

Algunas operaciones tienen reglas específicas y una persistencia transaccional propia. Destete y Machorra son ejemplos de operaciones cuyo comportamiento no debe forzarse dentro de una secuencia CRP uniforme.

El Use Case mantiene la responsabilidad de orquestar la operación, mientras que el conocimiento biológico y las reglas de dominio permanecen centralizados.

---

## 6. Componentes del dominio

### 6.1. ReproductiveContext

El contexto representa la información necesaria para interpretar una operación reproductiva.

Su responsabilidad consiste en agrupar el conocimiento disponible en el momento de ejecutar la operación.

No calcula resultados, no modifica estados y no contiene reglas de negocio.

Conceptualmente, la información necesaria para interpretar un evento puede incluir:

- Animal afectado.
- Ciclo reproductivo activo o ciclo histórico relacionado.
- Último evento biológico relevante.
- Evento que se desea registrar.
- Crías relacionadas con el proceso.
- Relaciones genealógicas relevantes.
- Estado actual de los vínculos maternos.

Parte de esta información puede obtenerse mediante consultas específicas y no tiene por qué formar parte de una única estructura materializada en todas las operaciones.

El contexto implementado puede ser más reducido que este modelo conceptual. Cada operación debe construir el contexto con la información que realmente necesita, sin introducir consultas o dependencias innecesarias.

El contexto describe la realidad disponible para una operación. No decide qué debe suceder con ella.

### 6.2. ReproductiveEligibilityRules

Este componente determina si un animal puede participar en una operación reproductiva concreta.

Responde a la pregunta:

```text
¿Puede realizarse esta operación
sobre este animal en su situación actual?
```

Entre sus responsabilidades se encuentran:

- Comprobar la elegibilidad del animal.
- Validar la compatibilidad entre el estado reproductivo actual y el evento solicitado.
- Detectar incompatibilidades biológicas.
- Evitar operaciones que contradigan la situación del animal.

Debe distinguirse entre iniciar un nuevo proceso reproductivo y completar un proceso histórico.

**Entrada al dominio reproductivo:**

La entrada se produce cuando un animal adquiere finalidad productiva reproductora mediante una operación del dominio ganadero, como un cambio de tipo productivo o una compra.

Esa operación crea el ciclo reproductivo inicial en estado `VACÍA`.

La Cubrición y la Confirmación de Gestación no crean ciclos ni constituyen mecanismos de entrada al dominio.

Si no existe un ciclo reproductivo abierto, no es posible registrar una operación reproductiva convencional. La ausencia de ciclo no se resuelve creando uno desde el evento solicitado.

**Continuación de un proceso histórico:**

Las operaciones reproductivas gestionadas mediante las reglas generales requieren un ciclo previamente existente y un estado reproductivo compatible con el evento.

La condición `es_reproductora` se utiliza para determinar si el animal puede participar en el dominio reproductivo cuando no existe un ciclo previo.

Si ya existe un proceso reproductivo que debe completarse, la condición `es_reproductora = true` no constituye por sí sola un requisito para interpretar su historia. Sin embargo, la operación debe seguir siendo compatible con el estado reproductivo y con las demás reglas aplicables.

La elegibilidad para Destete se valida mediante reglas específicas y se evalúa sobre las crías, no sobre la madre.

En el modelo actual, una cría es elegible para Destete cuando cumple simultáneamente:

- `tipo_productivo_nombre = 'Cría'`
- `estado_vital = 'vivo'`
- `estado_vinculo_materno = 'activo'`
- `madre_id` no es nulo.

La validación de Destete se realiza mediante `canWean` y `getWeaningBlockers`, separadamente de la validación general de elegibilidad.

Las reglas de elegibilidad no modifican estados, no crean ciclos y no persisten información.

### 6.3. ReproductiveCycleRules

Este componente interpreta cómo un evento reproductivo afecta al ciclo correspondiente.

Su responsabilidad consiste en determinar qué ciclo debe utilizarse como contexto de una operación reproductiva y comprobar que la asociación es coherente con el proceso existente.

En la implementación actual, `evalCycleRules` contempla:

- Cubrición.
- Confirmación de Gestación.
- Parto.
- Aborto.

Para estas operaciones, el ciclo debe existir previamente.

`evalCycleRules` siempre reutiliza el ciclo abierto recibido en el contexto. No crea ciclos ni accede a la base de datos.

La apertura y finalización efectiva de ciclos se ejecuta mediante las operaciones transaccionales correspondientes.

Machorra y Destete utilizan operaciones específicas y no pasan por `evalCycleRules`.

#### Creación de ciclos

Los ciclos reproductivos se crean como consecuencia de operaciones que incorporan un animal al dominio reproductivo o que inician un nuevo periodo reproductivo después de un desenlace.

Los escenarios contemplados son:

- Entrada de un animal en la explotación con finalidad productiva `Reproductora`.
- Cambio de tipo productivo hacia `Reproductora`.
- Parto, cuando la madre continúa siendo reproductora.
- Aborto, cuando la madre continúa siendo reproductora.
- Machorra, que únicamente puede registrarse sobre una reproductora.

En estos casos, el nuevo ciclo se crea en estado reproductivo `VACÍA`.

#### Continuidad del ciclo después del Parto

El parto establece el resultado biológico del ciclo:

```text
resultado = 'parto'
```

Sin embargo, el ciclo no se cierra necesariamente en ese momento.

La continuidad del ciclo está vinculada a la existencia de crías que mantienen una dependencia funcional activa respecto a la madre.

El ciclo permanece abierto mientras exista al menos una cría asociada que cumpla simultáneamente:

- `estado_vital = vivo`
- `estado_vinculo_materno = activo`

La comprobación debe realizarse exclusivamente sobre las crías originadas por el Parto perteneciente al ciclo evaluado.

Cuando ninguna cría asociada cumple estas condiciones, ya no se mantiene una dependencia funcional activa y por tanto el ciclo puede cerrarse.

Cuando el Parto no genera ninguna cría viva, esta situación se produce desde el propio nacimiento. Las crías nacidas muertas no generan una dependencia funcional activa, por lo que no existe ningún vínculo que deba mantenerse hasta el Destete.

En ese caso, el ciclo se cierra directamente en la operación de Parto y su `fecha_fin` se establece con la fecha del propio Parto.

Si no se cerrara en ese momento, el ciclo permanecería abierto indefinidamente, ya que ninguna operación posterior finalizaría un vínculo que permitiera evaluar su cierre.

El cierre es una consecuencia derivada de la finalización de las dependencias maternas, no un evento biológico independiente.

No se necesita registrar un evento `CIERRE_CICLO` para representar esta circunstancia.

**Nota de implementación:** las RPC actuales que evalúan la continuidad cuentan las crías con `estado_vinculo_materno = 'activo'` y `estado_vital = 'vivo'`. No añaden una condición SQL explícita sobre el tipo productivo. La coherencia entre tipo `Cría` y vínculo activo se mantiene mediante las operaciones que modifican conjuntamente ambos datos. Conviene conservar esta relación como invariante y asegurarla mediante pruebas.

#### Relación entre Parto y nuevo ciclo

Cuando la madre continúa siendo reproductora, el registro del parto produce dos consecuencias diferenciadas:

1. El ciclo del nacimiento conserva el resultado `parto` y permanece abierto mientras existan vínculos maternos activos.
2. La madre pasa a estado reproductivo `VACÍA` y comienza un nuevo ciclo reproductivo.

Por tanto, pueden coexistir:

- Un ciclo histórico con resultado `parto`, todavía abierto por dependencias maternas.
- Un nuevo ciclo reproductivo de la madre, sin resultado y en estado `VACÍA`.

El ciclo histórico no se convierte en el ciclo actual de la madre.

La creación del nuevo ciclo no depende de que nazcan crías vivas. Aunque el ciclo del Parto se cierre en el propio nacimiento, si la madre continúa siendo reproductora se crea igualmente un nuevo ciclo en estado `VACÍA`.

Si la madre ya no es reproductora, el Parto no crea un nuevo ciclo y el estado reproductivo de la madre queda en `NULL`.

#### Destete y finalización de vínculos

El Destete es una operación específica que finaliza uno o varios vínculos maternos.

No utiliza `evalCycleRules` como una operación reproductiva convencional.

El evento de Destete debe asociarse al ciclo histórico al que pertenece el nacimiento de la cría.

Esta relación se obtiene mediante:

```text
cria.parto_evento_id
        ↓
evento.ciclo_id
```

El Destete no debe asociarse al ciclo reproductivo actual de la madre, que puede ser posterior al parto.

La finalización del vínculo produce:

- `estado_vinculo_materno`: `activo` → `finalizado`.
- `tipo_productivo`: `Cría` → `Recría`.

Ambos cambios deben producirse de forma atómica.

Por este motivo, el Destete exige que la cría tenga tipo productivo `Cría`. Es una condición necesaria para ejecutar la transición productiva correspondiente y finalizar su vínculo materno.

El Destete puede registrarse para una cría, varias crías o todas las crías de una madre.

La operación múltiple se ejecuta mediante `registrar_destete_crias`.

La operación debe ser completamente atómica: si alguna de las crías incluidas no cumple las condiciones necesarias, se revierte el conjunto de la operación.

La evaluación del cierre del ciclo histórico debe realizarse después de procesar el conjunto completo de crías de la operación, no después de cada cría individual.

Cuando ninguna cría mantiene un vínculo activo, el ciclo histórico puede cerrarse informando `fecha_fin`. Su resultado continúa siendo `parto`.

Los vínculos ya finalizados no intervienen en la continuidad de ciclos posteriores.

#### Otras causas de finalización de vínculos

El vínculo materno también puede finalizar por Venta o Muerte de la cría, o por Venta o Muerte de la madre.

Estas operaciones pertenecen al proceso de salida del dominio ganadero, pero deben aplicar las consecuencias necesarias sobre los vínculos maternos y los ciclos históricos afectados.

A diferencia del Destete, la Salida no exige que el animal sea de tipo `Cría`, porque puede salir cualquier animal de la explotación.

La lógica reproductiva adicional se aplica cuando la salida afecta a una dependencia materna activa, pero la operación de salida no está restringida a las crías.

La RPC `registrar_salida_animal` genera automáticamente eventos `DESTETE` para dejar constancia de estas finalizaciones en el historial reproductivo.

No se crea un evento independiente de «fin de vínculo». Se utiliza el evento `DESTETE` con metadatos que identifican el motivo por el que se ha generado.

**Salida de una cría con vínculo activo**

Cuando sale una cría que mantiene un vínculo materno activo:

- Se registra el evento real `SALIDA` sobre la cría.
- El vínculo materno pasa a `finalizado`.
- Se genera un evento `DESTETE` implícito en el historial de la madre.
- El evento se asocia al ciclo histórico que originó la cría, obtenido mediante `parto_evento_id`.
- El evento incorpora `metadata_json.cierre_por_salida_cria`, cuyo valor identifica el motivo de salida (`venta` o `muerte`).

La operación evalúa si quedan otras crías dependientes del mismo ciclo. Si no queda ninguna, informa `fecha_fin` en el ciclo histórico, conservando `resultado = 'parto'`.

La salida de la cría no realiza por sí misma la transición productiva `Cría` → `Recría`.

**Salida de la madre con crías dependientes**

Cuando sale una madre que mantiene vínculos maternos activos:

- Se registra el evento real `SALIDA` sobre la madre.
- Se genera un evento `DESTETE` implícito por cada cría viva que mantiene un vínculo activo.
- Cada evento se asocia al ciclo histórico que originó la cría correspondiente.
- Cada evento incorpora `metadata_json.cierre_por_salida_madre`, cuyo valor identifica el motivo de salida (`venta` o `muerte`).
- Los vínculos maternos pasan a `finalizado`.
- Las crías que todavía tienen tipo productivo `Cría` pasan a `Recría`.

Finalmente, la operación informa `fecha_fin` en todos los ciclos que permanezcan abiertos para la madre.

Los resultados ya establecidos se conservan. Un ciclo histórico con resultado `parto` continúa conservando ese resultado; el ciclo actual sin desenlace permanece con `resultado = NULL`.

La genealogía se conserva en todos los casos.

#### Aborto

El aborto establece el resultado:

```text
resultado = 'aborto'
```

El ciclo correspondiente se finaliza dentro de la operación transaccional, informando `fecha_fin` y el resultado.

Si el animal continúa siendo reproductora, se crea un nuevo ciclo en estado `VACÍA`, con la fecha del Aborto como fecha de inicio.

Si deja de ser reproductora, no se abre un nuevo ciclo y el estado reproductivo queda en `NULL`.

La operación de Aborto puede completar un proceso reproductivo existente aunque el animal ya no sea reproductora, siempre que mantenga un estado compatible y un ciclo abierto.

#### Machorra

Machorra representa un desenlace reproductivo registrado explícitamente por el usuario.

No constituye un diagnóstico automático de infertilidad.

Puede registrarse desde los estados `VACÍA` o `CUBIERTA`, pero no desde `GESTANTE`.

El ciclo se finaliza con:

```text
resultado = 'machorra'
```

La fecha de finalización corresponde a la fecha de ejecución de la acción por parte del usuario.

Machorra exige que el animal continúe siendo reproductora. Por este motivo, la operación siempre crea un nuevo ciclo en estado `VACÍA`.

Machorra tiene una operación transaccional específica y no se procesa mediante `evalCycleRules`.

#### Cierre manual por cambio de finalidad productiva

Cuando un animal deja de tener finalidad productiva reproductora, puede ser necesario finalizar su ciclo actual.

Si el animal está en estado `GESTANTE`, no puede abandonar la condición de reproductora mediante este cambio.

Si se encuentra en estado `VACÍA` o `CUBIERTA`, puede dejar de ser reproductora y el ciclo se finaliza con:

```text
resultado = 'cierre_manual'
```

La operación registra también un evento `CAMBIO_TIPO_PRODUCTIVO` asociado al ciclo que se está finalizando.

Este cierre no representa un desenlace biológico como Parto, Aborto o Machorra. Es una consecuencia del cambio de finalidad productiva del animal.

Los ciclos históricos que ya tengan un resultado reproductivo, como `parto`, no se cierran mediante esta transición y conservan sus dependencias funcionales pendientes.

Los vínculos maternos existentes deben conservarse y gestionarse independientemente del cambio productivo.

Si el animal vuelve a adquirir finalidad reproductora, se abre un nuevo ciclo en estado `VACÍA`. No se reabre el ciclo histórico finalizado.

La reactivación se realiza mediante un nuevo cambio de tipo productivo y registra el correspondiente evento `CAMBIO_TIPO_PRODUCTIVO`.

#### Criterio general de cierre

El cierre de un ciclo es una consecuencia del estado de sus dependencias y de las reglas aplicables.

No constituye un evento independiente.

El ciclo puede finalizar:

- Por un desenlace reproductivo como Aborto o Machorra.
- Por la finalización de las dependencias maternas de un ciclo cuyo resultado es Parto.
- En el propio Parto, cuando no nace ninguna cría viva y, por tanto, no existe ninguna dependencia materna que mantener.
- Por un cambio de finalidad productiva que produzca un `cierre_manual`.
- Por la salida definitiva del animal de la explotación, mediante el registro de `fecha_fin` y conservando el resultado que ya tuviera.

No se deben introducir eventos artificiales de inicio o cierre de ciclo para representar transiciones que pueden derivarse de los hechos biológicos y funcionales registrados.

Tampoco se utilizarán mecanismos temporales automáticos para cerrar ciclos.

### 6.4. ReproductiveProjection

Este componente transforma la interpretación del dominio en información derivada que puede utilizar el resto de la aplicación.

Su responsabilidad consiste en construir una representación coherente y optimizada para lectura.

No decide la elegibilidad de una operación.

No interpreta por sí mismo la historia de eventos.

No modifica directamente la persistencia.

La proyección puede producir información como:

- Estado reproductivo.
- Identificador del ciclo activo.
- Fecha prevista de parto.
- Días restantes hasta la fecha prevista.
- Otros datos derivados que resulten necesarios para la consulta.

La información obtenida puede utilizarse para actualizar el estado proyectado del animal mediante la correspondiente operación transaccional.

La proyección no persiste por sí misma. La persistencia corresponde a la capa transaccional.

En la implementación actual, los valores de duración de gestación contemplados son:

| Especie | Duración estimada |
|---|---:|
| Vacuno | 283 días |
| Porcino | 114 días |

Estos valores se utilizan para calcular la fecha prevista de parto. No deben confundirse con parámetros configurables de la explotación.

La proyección debe mantener una separación clara entre el conocimiento biológico y la estrategia utilizada para almacenarlo o consultarlo.

---

## 7. Operaciones reproductivas

Las operaciones reproductivas representan los hechos y procesos mediante los cuales evoluciona la situación reproductiva de los animales.

No todas las operaciones tienen el mismo comportamiento ni afectan de la misma manera al ciclo.

### 7.1. Cubrición

La Cubrición registra el hecho de que una hembra ha sido cubierta.

La operación requiere que el animal disponga previamente de un ciclo reproductivo abierto y que su estado actual permita registrar una nueva Cubrición.

La Cubrición reutiliza siempre el ciclo existente. No crea un nuevo ciclo.

La operación utiliza el contexto reproductivo, las reglas de elegibilidad, las reglas del ciclo y la proyección necesaria para actualizar la información reproductiva.

El registro de Cubrición sitúa al animal en estado `CUBIERTA`.

La fecha prevista de Parto se calcula a partir de la fecha de Cubrición y de la duración estimada de gestación correspondiente a la especie.

La fecha de la Cubrición no puede ser futura, ni anterior al último evento del ciclo, ni anterior a la fecha de inicio del ciclo. El ciclo debe ser el ciclo actual, sin resultado: un ciclo de Parto que espera destetes no admite nuevas Cubriciones.

El ciclo de una reproductora comprada empieza en la fecha de compra. Una cubrición ocurrida antes de que la hembra llegara a la explotación no se registra como Cubrición.

En una cubrición natural, el sistema propone los sementales que se encuentran en la misma instalación que la hembra, porque en la mayoría de los casos son los responsables de la cubrición. La propuesta solo destaca esos sementales y explica el motivo: nunca se preselecciona ninguno, y el macho registrado es siempre el que elige el usuario.

### 7.2. Confirmación de Gestación

La Confirmación de Gestación registra el resultado positivo de una comprobación de gestación.

La operación requiere que el animal disponga previamente de un ciclo reproductivo abierto y que su estado actual permita registrar la Confirmación.

La Confirmación reutiliza siempre el ciclo existente. No crea un nuevo ciclo.

Puede registrarse desde:

- `CUBIERTA`, cuando existe una Cubrición previa registrada;
- `VACÍA`, cuando se confirma una gestación sin disponer de una Cubrición registrada previamente (la ausencia de un evento de Cubrición previo no debe impedir poder registrar una gestación confirmada)

En el segundo caso, el ganadero proporciona los meses de gestación estimados para calcular una fecha prevista de Parto.

Este dato auxiliar se utiliza durante el procesamiento de la operación y no se persiste como un evento de Cubrición ni como una fecha histórica reconstruida.

La Confirmación sitúa al animal en estado `GESTANTE`.

La fecha de la Confirmación no puede ser futura, ni anterior al último evento del ciclo, ni anterior a la fecha de inicio del ciclo. Como en la Cubrición, el ciclo debe ser el ciclo actual, sin resultado.

Si se compra una hembra ya gestante, su gestación se registra mediante una Confirmación desde `VACÍA` cuando se confirme, con una fecha igual o posterior a la compra.

### 7.3. Parto

El Parto registra el nacimiento de una o varias crías y consolida el desenlace del ciclo reproductivo correspondiente.

La operación puede generar:

- Evento de Parto.
- Información específica del parto.
- Registros de los animales nacidos.
- Relaciones genealógicas con la madre.
- Vínculos funcionales madre-cría.
- Actualización del estado reproductivo de la madre.
- Apertura de un nuevo ciclo cuando la madre continúa siendo reproductora.

La operación transaccional debe garantizar que todas estas consecuencias se persistan de forma coherente.

El ciclo del nacimiento conserva `resultado = 'parto'` y permanece abierto mientras existan vínculos maternos activos.

Si no nace ninguna cría viva, no se genera ninguna dependencia materna y el ciclo del nacimiento se cierra en la propia operación, con la fecha del Parto como `fecha_fin`.

La fecha del Parto no puede ser anterior a la fecha de inicio de su ciclo.

La madre pasa a `VACÍA` y dispone de un nuevo ciclo si continúa siendo reproductora, haya nacido o no alguna cría viva.

No se utiliza `LACTANTE` como estado reproductivo.

### 7.4. Destete

El Destete registra la finalización de la dependencia funcional de una cría respecto a su madre.

La operación afecta a la cría y al ciclo histórico del nacimiento, no al ciclo reproductivo actual de la madre.

Al registrar el Destete:

- Se finaliza el vínculo materno.
- La cría pasa de `CRÍA` a `RECRÍA`.
- Se conserva la genealogía.
- Se evalúa si el ciclo histórico del parto puede cerrarse.

La operación admite el registro individual o múltiple de crías.

El registro múltiple se ejecuta de forma atómica mediante `registrar_destete_crias`.

### 7.5. Aborto

El Aborto registra la pérdida de una gestación.

Finaliza el ciclo correspondiente con resultado `aborto`.

La fecha del Aborto no puede ser futura, ni anterior al último evento reproductivo del ciclo, ni anterior a la fecha de inicio del ciclo.

Si la hembra continúa siendo reproductora, se abre un nuevo ciclo en estado `VACÍA`.

### 7.6. Machorra

Machorra registra explícitamente que el proceso reproductivo se considera finalizado sin haber producido una gestación viable.

No es una detección automática ni una conclusión basada exclusivamente en el tiempo transcurrido.

Puede registrarse desde `VACÍA` o `CUBIERTA`, nunca desde `GESTANTE`.

Exige que el animal sea reproductora. Finaliza el ciclo con resultado `machorra` y abre siempre un nuevo ciclo en estado `VACÍA`.

Puede registrarse desde la ficha del animal, en cualquier momento del ciclo, o a partir de la revisión reproductiva. Si la hembra todavía no ha superado el umbral de revisión de su especie, la confirmación informa de los días que lleva en el ciclo, avisa de que puede tratarse de un error y exige una confirmación explícita del usuario.

### 7.7. Cambio de finalidad productiva

El cambio de finalidad productiva puede afectar a la continuidad del ciclo reproductivo.

Cuando un animal deja de ser reproductora, su ciclo puede finalizar mediante `cierre_manual`, siempre que no se encuentre en estado `GESTANTE`.

Los vínculos maternos activos no se eliminan por este cambio.

Si posteriormente vuelve a adquirir finalidad reproductora, se inicia un ciclo nuevo.

---

## 8. Consultas y capacidades de lectura

El dominio reproductivo no se limita a las operaciones de escritura.

También proporciona información derivada que permite conocer la situación actual, consultar el historial y detectar situaciones que requieren atención.

Estas capacidades deben mantener la separación entre consultas y operaciones de modificación.

### 8.1. Situación reproductiva actual

La situación actual permite consultar el estado reproductivo de las hembras reproductoras en un momento determinado.

Entre los indicadores contemplados se encuentran:

- Número de reproductoras.
- Reproductoras vacías.
- Reproductoras cubiertas.
- Reproductoras gestantes.
- Animales que requieren revisión reproductiva.

Esta información representa la situación actual de la explotación y no debe depender del periodo seleccionado para consultar la actividad histórica.

### 8.2. Revisión reproductiva

La revisión reproductiva permite identificar hembras que podrían requerir una comprobación de su situación reproductiva.

La detección se realiza mediante una consulta de lectura. No genera eventos ni modifica el estado de los animales.

La regla actual identifica animales que cumplen simultáneamente:

- Son hembras.
- Están vivas.
- Tienen `es_reproductora = true`.
- Tienen un ciclo reproductivo abierto.
- El ciclo no tiene resultado.
- Se encuentran en estado `VACÍA` o `CUBIERTA`.
- Han superado, desde el inicio del ciclo, el umbral de días establecido para su especie.

La condición temporal se expresa conceptualmente como:

```text
CURRENT_DATE - fecha_inicio
    > umbral_revision_reproductiva_dias
```

El umbral se obtiene de la parametrización de la explotación (tabla `parametrizacion`) y no debe quedar hardcodeado en la lógica de la consulta.

Cada especie tiene su propio umbral. Un animal solo se evalúa con el umbral de su especie: no existe un umbral global ni se utiliza el de otra especie.

Si una especie no tiene umbral configurado, no se sugiere revisión para sus animales. La revisión se omite para esa especie sin producir un error. Un valor que no sea un número entero positivo se trata igual que la ausencia de umbral.

Al incorporar una nueva especie, debe establecerse su umbral para que la revisión reproductiva se aplique a sus animales.

El valor inicial establecido para vacuno es de 240 días. Actualmente no existe umbral para porcino.

La consulta `getRevisionReproductiva` recibe la especie, se limita a los animales de esa especie y aplica su umbral. La ficha del animal utiliza la misma regla con la especie del animal, de modo que ambas pantallas muestran siempre el mismo resultado.

La detección no significa que el animal sea infértil ni que deba registrarse automáticamente como Machorra.

Es una indicación para que el usuario valore si necesita realizar una revisión y registrar posteriormente el hecho que corresponda.

### 8.3. Actividad reproductiva histórica

La actividad histórica permite analizar los eventos reproductivos registrados durante un periodo.

Entre los indicadores contemplados se encuentran:

- Cubriciones registradas.
- Gestaciones confirmadas.
- Partos.
- Abortos.
- Crías nacidas vivas.
- Crías nacidas muertas.
- Ciclos finalizados como Machorra.

El periodo seleccionado determina el conjunto de actividad histórica que se consulta.

Cuando la actividad se atribuye a una instalación, debe utilizarse la instalación correspondiente al evento en el momento en que ocurrió, no la ubicación actual del animal.

### 8.4. Seguimiento de cohortes de crías

El seguimiento de crías permite analizar el resultado de los partos del periodo y seguir las crías nacidas hasta que finaliza su dependencia funcional.

El Destete constituye el final objetivo del seguimiento.

El análisis debe distinguir, entre otras situaciones:

- Crías destetadas.
- Crías fallecidas antes del Destete.
- Crías cuyo vínculo materno finalizó por otra circunstancia.
- Crías cuyo vínculo continúa activo.

El seguimiento puede incluir eventos posteriores al periodo original de los partos.

Por ejemplo, una cría nacida dentro del periodo consultado puede ser destetada meses después. Ese Destete debe seguir contabilizándose en el seguimiento de su cohorte.

El seguimiento de crías no debe filtrarse por la instalación actual, ya que una cría puede cambiar de instalación durante la lactancia. Atribuir el resultado del seguimiento a una instalación concreta podría producir una interpretación incorrecta.

### 8.5. Separación entre situación actual y actividad histórica

La situación actual y la actividad histórica responden a preguntas diferentes.

- La situación actual responde a cómo se encuentra la explotación en el momento de la consulta.
- La actividad histórica responde a qué ha ocurrido durante un periodo determinado.
- El seguimiento de cohortes responde a qué ha sucedido con los animales nacidos dentro de un periodo, hasta el final de su dependencia funcional.

Estas perspectivas deben mantenerse diferenciadas en las consultas y en la interfaz.

---

## 9. Relación con los casos de uso

Los casos de uso son responsables de orquestar las operaciones del dominio reproductivo.

Su misión consiste en coordinar la obtención de información, la ejecución de las reglas necesarias y la persistencia transaccional.

No deben convertirse en el lugar donde se acumula el conocimiento biológico.

Cuando una operación utiliza el patrón CRP completo, el caso de uso coordina:

1. Construcción del contexto.
2. Validación de elegibilidad.
3. Interpretación del ciclo.
4. Construcción de la proyección.
5. Persistencia transaccional.

Sin embargo, el flujo debe adaptarse a la naturaleza de cada operación.

Por ejemplo:

- Cubrición y Confirmación de Gestación utilizan el patrón CRP para interpretar el proceso y construir información derivada.
- Parto utiliza las validaciones y la interpretación del ciclo necesarias, mientras que la RPC gestiona transaccionalmente la creación de crías, los vínculos maternos y las consecuencias sobre la madre. No debe asumirse que utiliza `ReproductiveProjection` si la operación no la invoca.
- Destete utiliza reglas específicas sobre las crías y una operación transaccional propia.
- Machorra utiliza su validación específica y una operación transaccional que gestiona el desenlace del ciclo.

La arquitectura debe permitir que los casos de uso compartan reglas y conocimiento sin imponer una secuencia artificial idéntica a todas las operaciones.

### 9.1. Persistencia

La persistencia de las operaciones reproductivas debe realizarse mediante operaciones transaccionales centralizadas en el backend.

La operación transaccional es responsable de aplicar conjuntamente los cambios necesarios sobre:

- Eventos.
- Ciclos reproductivos.
- Estado proyectado del animal.
- Relaciones genealógicas, cuando corresponda.
- Vínculos maternos.
- Registros específicos del evento.

La persistencia debe mantener la atomicidad y la coherencia entre el hecho registrado y sus consecuencias.

La proyección no debe realizar escrituras por su cuenta ni sustituir a la operación transaccional.

---

## 10. Relación con otros dominios

### 10.1. Dominio ganadero

El dominio ganadero es responsable de la gestión general del animal y de su finalidad productiva.

Determina `tipo_productivo` y proporciona al dominio reproductivo la información necesaria para conocer si un animal puede iniciar un proceso reproductivo.

El dominio reproductivo gestiona los ciclos y estados relacionados con la reproducción.

La propiedad `es_reproductora` se deriva en backend y no debe convertirse en una segunda clasificación independiente.

El cambio de finalidad productiva puede tener consecuencias sobre el ciclo reproductivo, pero la decisión de clasificación pertenece al dominio ganadero.

### 10.2. Dominio de eventos

El catálogo general de eventos y su clasificación pertenecen al modelo ganadero y a la arquitectura general de eventos.

El dominio reproductivo consume los tipos de evento definidos por ese modelo y determina cuáles tienen significado dentro de sus operaciones y reglas.

No debe definir un catálogo general de eventos paralelo ni duplicar la clasificación transversal del sistema.

Su responsabilidad consiste en interpretar el significado reproductivo de los eventos que recibe.

### 10.3. Dominio de instalaciones

Las instalaciones proporcionan una dimensión operativa para contextualizar dónde se producen determinados hechos.

El dominio reproductivo puede utilizar la instalación asociada a un evento para consultas y analítica histórica.

La atribución histórica debe respetar la instalación que correspondía al evento cuando se produjo, sin sustituirla por la ubicación actual del animal.

### 10.4. Otros dominios

Los eventos reproductivos pueden generar consecuencias en otros ámbitos de la aplicación.

Por ejemplo, el nacimiento de animales puede afectar a la gestión ganadera, a la genealogía, a la ubicación y a otras capacidades operativas.

Estas consecuencias deben coordinarse mediante las operaciones correspondientes, manteniendo la responsabilidad de cada dominio.

---

## 11. Estado actual del dominio

El dominio reproductivo dispone de una base funcional consolidada para gestionar el flujo reproductivo principal.

Actualmente contempla:



- Entrada al dominio reproductivo mediante compra o cambio de tipo productivo a `Reproductora`.
- Creación del ciclo reproductivo inicial en estado `VACÍA`.
- Registro de Cubrición sobre un ciclo existente.
- Confirmación de Gestación sobre un ciclo existente, con o sin Cubrición previa.
- Registro de Parto y creación de crías.
- Genealogía materna.
- Vínculos funcionales madre-cría.
- Apertura inmediata de un nuevo ciclo tras el Parto cuando la madre continúa siendo reproductora.
- Registro de Destete individual y múltiple mediante una operación atómica.
- Finalización de vínculos y ciclos históricos por Destete.
- Finalización implícita de vínculos mediante eventos `DESTETE` generados durante la salida de una cría o de su madre.
- Transición automática de `Cría` a `Recría` durante el Destete y durante la salida de una madre cuando existen crías dependientes.
- Finalización de ciclos mediante Aborto.
- Registro de Machorra y creación de un nuevo ciclo.
- Cambio de finalidad productiva y cierre manual de ciclos.
- Reactivación de animales como reproductores mediante la creación de un nuevo ciclo.
- Separación entre ciclos históricos y ciclo actual de la madre.
- Proyección del estado reproductivo.
- Consulta de revisión reproductiva.
- Analítica reproductiva de situación actual, actividad histórica y seguimiento de cohortes.

El patrón CRP se mantiene como estructura conceptual del dominio, pero su aplicación depende de las necesidades de cada operación.

No existe actualmente una necesidad suficiente para introducir un `ReproductiveEngine` que centralice la ejecución de todas las operaciones reproductivas.

La consolidación realizada en PRD013 concluyó que ese componente añadiría complejidad sin aportar un beneficio proporcional en el estado actual del proyecto.

Solo debería reconsiderarse si la evolución del dominio demuestra una necesidad real de coordinación adicional.

---

## 12. Evolución futura

El dominio debe poder evolucionar sin comprometer los principios y responsabilidades establecidos.

Entre las posibles líneas de evolución se encuentran:

- Incorporación de nuevos eventos reproductivos.
- Ampliación de las reglas biológicas.
- Mejora de las proyecciones de lectura.
- Sincronización de información reproductiva con otros sistemas o fuentes externas.
- Alertas y recordatorios relacionados con la actividad reproductiva.
- Planificación de calendarios reproductivos.
- Detección de discontinuidades o inconsistencias temporales.
- Ampliación de la analítica reproductiva.
- Incorporación de nuevas especies y particularidades biológicas.

Estas posibilidades no representan funcionalidades comprometidas ni justifican anticipar complejidad en la implementación actual.

Cualquier ampliación deberá mantener la separación entre hechos, reglas, proyecciones y persistencia.

---

## 13. Referencias

### Modelo de dominio

- `documentacion/base_conocimiento/modelo/modelo_reproductivo.md`
- `documentacion/base_conocimiento/modelo/modelo_ganadero.md`
- `documentacion/base_conocimiento/dominios/ganadero.md`
- `documentacion/base_conocimiento/modelo/eventos.md`

### Arquitectura

- `documentacion/base_conocimiento/arquitectura/overview.md`
- `documentacion/base_conocimiento/arquitectura/patterns/context-rules-projection-pattern.md`
- `documentacion/base_conocimiento/arquitectura/patterns/action-usecase-event.md`
- `documentacion/base_conocimiento/arquitectura/patterns/rpc-transaccional.md`

### Flujos reproductivos

- `documentacion/flujos/reproductivos/cubricion.md`
- `documentacion/flujos/reproductivos/confirmacion_gestacion.md`
- `documentacion/flujos/reproductivos/parto.md`
- `documentacion/flujos/reproductivos/destete.md`
- `documentacion/flujos/reproductivos/aborto.md`
- `documentacion/flujos/reproductivos/machorra.md`
- `documentacion/flujos/reproductivos/cambio_tipo_productivo.md`
- `documentacion/flujos/salida-animal.md`

### Decisiones y evolución

- PRD007: Inicio del dominio reproductivo y registro de Cubrición.
- PRD008: Confirmación de Gestación.
- PRD009: Registro de Parto y consolidación del nacimiento.
- PRD010: Finalización del ciclo reproductivo y dependencia madre-cría.
- PRD011: Aborto y pérdida de gestación.
- PRD012: Consolidación del flujo reproductivo y registro de Machorra.
- PRD013: Consolidación del dominio reproductivo e integración QA.
- PRD014: Instalaciones y reubicación de animales.
- PRD015: Revisión reproductiva, Machorra y analítica reproductiva.

Los PRD constituyen el contexto histórico de las decisiones y de su implementación. La documentación permanente de la base de conocimiento es la referencia principal para describir el comportamiento consolidado del dominio.