## 1. Filosofía de interacción

Las interacciones deben sentirse:

- deliberadas
- trazables
- contextuales
- serenas
- fiables

Nunca:

- ruidosas
- exageradamente animadas
- hiperreactivas
- gamificadas

---

## 2. Leyes de interacción

### Ley 1: la intención por encima de la mecánica

La interfaz representa:

- la intención operativa

NO:

- la implementación técnica
- el funcionamiento interno de los eventos
- la estructura de la base de datos

Ejemplo:

BIEN:
"Registrar tratamiento"

MAL:
"Crear treatment_event"

---

### Ley 2: los eventos son inmutables

Los usuarios no editan eventos históricos.

Las correcciones se hacen mediante:

- compensaciones
- anulaciones
- eventos posteriores

Nunca permitir reescribir en línea, de forma silenciosa, la historia operativa.

---

### Ley 3: la trazabilidad tiene prioridad

El sistema debe conservar:

- la cronología
- el origen
- la causalidad
- la responsabilidad operativa

El minimalismo nunca debe destruir la trazabilidad.

---

### Ley 4: el estado derivado es secundario

El estado actual es útil.

Pero la cadena histórica que explica ese estado es más importante.

La interfaz debe permitir siempre descubrir el camino hasta la explicación.

---

### Ley 5: las acciones críticas requieren contexto

Antes de ejecutar una acción crítica, la interfaz debe explicar:

- las consecuencias operativas
- las consecuencias biológicas
- las consecuencias financieras
- las entidades afectadas

El sistema debe reducir las operaciones irreversibles accidentales.

---

### Ley 6: la densidad operativa es buena

El espacio en blanco es valioso.

Pero la simplificación excesiva es peligrosa.

La interfaz debe optimizar:

- la lectura rápida
- la comprensión
- el ritmo operativo

NO el vacío estético.

---

### Ley 7: la prioridad visual refleja la prioridad operativa

La información crítica debe dominar visualmente.

La jerarquía de la interfaz debe seguir este orden:

1. alertas
2. bloqueos operativos
3. flujos de trabajo activos
4. estado biológico
5. contexto histórico
6. metadatos secundarios

---
