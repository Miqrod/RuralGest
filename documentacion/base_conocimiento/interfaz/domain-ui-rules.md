## 1. Filosofía central

Cada elemento de la interfaz debe representar un significado de dominio.

La interfaz nunca debe parecer:

- hojas de cálculo con colores
- paneles de administración genéricos
- paneles de control de un SaaS
- pantallas CRUD de un ERP

La interfaz debe sentirse como:

- un centro de control operativo ganadero
- una línea temporal biológica
- un sistema narrativo
- una plataforma donde la trazabilidad es lo primero

---

## 2. Representación de las entidades de dominio

### Animal

Un animal NO es una fila.

Un animal es:

- una entidad viva
- una entidad temporal
- una entidad operativa
- una narración biológica
- una secuencia de eventos inmutables

La representación de un animal en la interfaz debe conservar siempre:

- la identidad
- la cronología
- la claridad del estado
- el contexto biológico
- la relevancia operativa

La interfaz debe priorizar:

1. la relevancia operativa actual
2. el estado biológico
3. los eventos recientes
4. la trazabilidad
5. los metadatos

Nunca priorizar la información decorativa sobre el significado operativo.

---

### Lote

Un lote es:

- una agrupación operativa
- una abstracción contextual
- una unidad organizativa dinámica

Un lote NO es:

- una simple tabla de elementos
- una agrupación estática

Las pantallas de lote deben destacar:

- el estado colectivo
- las acciones operativas
- el historial de movimientos
- la salud agregada
- los eventos de la línea temporal
- las alertas y desviaciones

---

### Evento

Los eventos son la fuente de verdad.

Los eventos son:

- inmutables
- fechados
- causales
- trazables

Los eventos NUNCA son:

- editables de forma silenciosa
- ocultos visualmente
- secundarios respecto al estado derivado

Todo estado importante que muestre la interfaz debe poder explicarse mediante eventos.

---

### Estado derivado

Los estados derivados se calculan.

Ejemplos:

- activo
- gestante
- vendido
- en cuarentena
- en tratamiento

El estado derivado debe:

- aparecer como secundario respecto a los eventos
- no comportarse nunca como una verdad editable
- indicar visualmente su naturaleza calculada cuando sea relevante

La interfaz debe evitar dar la impresión de que los estados derivados se controlan manualmente.

---

### Acción operativa

Una acción operativa es:

- una intención del usuario
- una interacción de alto nivel
- una operación orientada al dominio

El usuario nunca debe manipular directamente los eventos técnicos.

La interfaz traduce:

intención del usuario -> acción de dominio -> generación de eventos en backend

---
