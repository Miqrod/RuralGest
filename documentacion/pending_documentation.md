# Pending Documentation

## Objetivo

Este documento recopila todas las decisiones de dominio, arquitectura, UX y modelo de datos que han quedado consolidadas durante el desarrollo de los distintos PRD, pero que todavía no han sido incorporadas a la documentación permanente del proyecto.

No pretende sustituir la documentación oficial.

Su finalidad es servir como backlog documental para que, en futuras revisiones de la Base de Conocimiento, todas las decisiones relevantes puedan trasladarse a los documentos correspondientes sin necesidad de revisar nuevamente todos los PRD.

Una vez una decisión haya sido incorporada a la documentación permanente, deberá eliminarse de este documento.

---
# Pendiente de documentar

| Origen | Estado | Documentación pendiente | Destino previsto |
|--------|--------|-------------------------|------------------|
| PRD-correctivo §6 | ⏳ | Eventos reales frente a entradas de presentación (`EventoVirtual`, hitos y entradas sintéticas) | `base_conocimiento/interfaz/event-visualization.md` |
| PRD014 §5-6 | ⏳ | Flujo de reubicación de animales (RPC `registrar_reubicacion_animales`, modos global e instalación) | `flujos/reubicacion-animales.md` (nuevo) |
| PRD015 §3 | ⏳ | Parametrización de la explotación (`explotacion` y `parametrizacion`) | `base_conocimiento/modelo/modelo_ganadero.md` |

El resto de PRD (PRD008 a PRD015) ya está incorporado a la documentación permanente: dominio y modelo reproductivo, flujos reproductivos, `salida-animal.md`, modelo de instalaciones y ubicaciones, `eventos.md` y la memoria del proyecto (`decisions.md`, `mistakes.md`, `patterns.md`). Se eliminó de este documento siguiendo su propia regla.

---

## PRD-correctivo — Eventos reales vs entradas de presentación


El sistema diferencia con precisión lo que es un **hecho registrado** de lo que es un **hito de presentación**. Esta distinción es crítica para no confundir la historia real de la explotación con ayudas visuales construidas en tiempo de render.

#### Log de historial completo (`listarEventosDeAnimal`)

Devuelve una lista mezclada de dos tipos, distinguidos por la unión discriminada `EventoEnHistorial`:

```typescript
type EventoEnHistorial = EventoReal | EventoVirtual
```

- **`EventoReal` (`virtual: false`)**: fila persistida en la tabla `eventos`, creada por un RPC a partir de una acción real del usuario. Tiene UUID real.
- **`EventoVirtual` (`virtual: true`)**: hito de presentación inyectado en la propia función de query. Nunca persiste en la DB. El `id` es un string sintético (`'virtual-ciclo-{ciclo_id}'`), nunca un UUID.

Tipo virtual actualmente existente:
- `NUEVO_CICLO`: marca el inicio de un nuevo ciclo reproductivo (C2, C3...) en el log cronológico. Se inyecta para que el usuario entienda el punto de inflexión sin que exista un evento real de "inicio de ciclo".

**Regla de dominio explícita en el código:** nunca crear un `tipo_evento = 'INICIO_CICLO'` en la DB. Estos hitos viven exclusivamente en la capa de presentación.

#### Carrusel reproductivo (`HistorialCarousel`)

Usa su propia unión discriminada `EntradaCiclo`:

```typescript
type EntradaCiclo =
  | { tipo: 'real';          evento: EventoHistorial }
  | { tipo: 'cierre_manual'; fecha: string }
  | { tipo: 'salida';        fecha: string; motivo: 'vendido' | 'muerto' }
```

- **`tipo: 'real'`**: evento real leído de `getHistorialReproductivo` (tabla `eventos`). Renderizado por `EventoRow`.
- **`tipo: 'cierre_manual'`**: entrada sintética de compatibilidad hacia atrás. Solo existe para ciclos ANTERIORES a la implementación del evento `CAMBIO_TIPO_PRODUCTIVO`, que tienen `resultado = 'cierre_manual'` pero ningún evento vinculado. Renderiza "Paso a no reproductora".
- **`tipo: 'salida'`**: entrada sintética para ciclos cerrados por venta/muerte del animal. Renderiza "Animal vendido/fallecido · Historia reproductiva finalizada" con la fecha de `ciclo.fecha_fin`.

Para ciclos NUEVOS (creados a partir del PRD-correctivo), "Paso a no reproductora" es un `EventoReal` (`CAMBIO_TIPO_PRODUCTIVO`) persisitido en `eventos` con `ciclo_id`. Aparece como `tipo: 'real'` y lo renderiza `EventoRow` con dot y label en rojo (`text-alert`).

La lógica de `buildEntradasOrdenadas()` (recibe `estadoVital` como segundo parámetro):

```typescript
// Cierre por salida: fecha_fin existe pero resultado es NULL (señal intencional)
if (ciclo.fecha_fin && !ciclo.resultado && estadoVital !== 'vivo') {
  entradas.push({ tipo: 'salida', fecha: ciclo.fecha_fin, motivo: estadoVital })
} else {
  // Compatibilidad ciclos antiguos: cierre_manual sin evento real vinculado
  const tieneEventoCambioTipo = ciclo.eventos.some(e => e.codigo === 'CAMBIO_TIPO_PRODUCTIVO')
  if (ciclo.resultado === 'cierre_manual' && ciclo.fecha_fin && !tieneEventoCambioTipo) {
    entradas.push({ tipo: 'cierre_manual', fecha: ciclo.fecha_fin })
  }
}
```

#### Anotación "Animal vendido/fallecido" — entrada en la timeline

Cuando un animal es vendido o muere, `registrar_salida_animal` cierra el ciclo reproductivo propio con **solo `fecha_fin`** — el campo `resultado` queda `NULL` intencionalmente. Esta combinación (`fecha_fin IS NOT NULL AND resultado IS NULL`) es la señal que distingue el cierre por salida de cualquier cierre reproductivo (que siempre tiene resultado: `'parto' | 'aborto' | 'machorra' | 'cierre_manual'`).

`buildEntradasOrdenadas` detecta esta señal e inyecta una entrada `tipo: 'salida'` en el timeline del ciclo, igual que "Paso a no reproductora":

```
● Animal vendido · Historia reproductiva finalizada    23/08/2026
```

El badge de resultado (`ResultadoBadge`) se oculta para estos ciclos — no hay resultado reproductivo que mostrar.

Solo se aplica a animales reproductores (el carrusel únicamente aparece para ellos).

#### Resumen del patrón

| Superficie | Tipo de entrada | ¿Persiste? | Mecanismo de distinción |
|---|---|---|---|
| Log historial | `EventoReal` | Sí (`eventos`) | `virtual: false` |
| Log historial | `EventoVirtual` (`NUEVO_CICLO`) | No | `virtual: true`, id sintético |
| Carrusel | `EventoHistorial` real | Sí (`eventos`) | `EntradaCiclo.tipo === 'real'` |
| Carrusel | Entrada `cierre_manual` (ciclos antiguos) | No | `EntradaCiclo.tipo === 'cierre_manual'` |
| Carrusel | Entrada `salida` (venta/muerte) | No | `EntradaCiclo.tipo === 'salida'`; señal: `fecha_fin && !resultado && estadoVital !== 'vivo'` |

---

#### Por qué las entradas virtuales no deben persistirse

La pregunta natural es: si ya diferenciamos eventos reales de virtuales, ¿no sería más simple persistirlos todos y consultarlos uniformemente?

No. El criterio de persistencia no es la uniformidad de consulta — es la naturaleza del dato.

**El test que decide:**

> ¿Ocurrió algo que alguien hizo explícitamente?

- Sí → evento real → persiste en `eventos`.
- No, es una consecuencia derivada de otros hechos ya persistidos → no persiste. Vive en la query layer o en el render.

`NUEVO_CICLO` no lo originó ninguna acción del usuario. Lo originan el parto, el aborto, el último destete. Esos sí están persistidos. El inicio de un ciclo es estado derivado que ya existe en `ciclo_reproductivo.fecha_inicio`. Persistir adicionalmente un evento `NUEVO_CICLO` duplicaría la misma verdad en dos sitios.

**El riesgo concreto de persistir estado derivado:**

Dos fuentes del mismo dato divergen con el tiempo. Si una migración corrige la `fecha_inicio` de un ciclo, ¿qué actualiza el evento `NUEVO_CICLO` persistido? Si el RPC lo olvida, hay inconsistencia silenciosa e indetectable sin auditoría manual. Este tipo de duplicidad es exactamente lo que los dashboards futuros tendrían que filtrar activamente para no contaminar resultados.

**La lección del caso `cierre_manual`:**

La entrada sintética de compatibilidad hacia atrás existe precisamente porque en su día no se persistió `CAMBIO_TIPO_PRODUCTIVO` cuando se debía. La acción "el usuario cambió el tipo productivo" era un hecho real y no se capturó como evento. El resultado fue deuda técnica y lógica de retrocompatibilidad.

La lección no es "persistamos los virtuales". La lección es: **si hay una acción real del usuario, crea un evento real desde el principio**. Los virtuales son correctos únicamente cuando representan estado derivado.

**Regla para este proyecto:**

| Qué es | ¿Persiste? |
|---|---|
| Acción explícita del usuario | Sí, en `eventos` con tipo real |
| Consecuencia derivada de hechos ya persistidos | No — query layer o render layer |
| Ayuda visual sin semántica de dominio | No — nunca en la DB |

---

## PRD014 — Flujo de reubicación de animales

### 5. RPC `registrar_reubicacion_animales`

Reubica uno o varios animales de forma atómica en una única transacción:

```sql
registrar_reubicacion_animales(
  p_animal_ids UUID[],
  p_destino_id UUID,
  p_fecha DATE
)
```

Para cada animal:
1. Lee `ubicacion_actual_id` como origen (puede ser `NULL` si no tenía ubicación).
2. Crea un evento `CAMBIO_UBICACION` en `eventos`.
3. Actualiza `animal.ubicacion_actual_id`.

Los animales sin ubicación previa son válidos: el origen queda `NULL` y el evento registra únicamente el destino.

### 6. Flujo de reubicación (UI)

El componente `ReubicacionFlow` implementa un flujo de dos pasos:

**Paso 1:** selección de animales (tabla con filtros).

**Paso 2:** selección de fecha y destino. Distingue entre:
- `animalesEfectivos`: animales que no están ya en esa instalación → se moverán.
- `animalesNoOp`: animales ya en esa instalación → se omiten con aviso.

El componente funciona en dos modos:
- `modo="global"`: pantalla completa (`/instalaciones/reubicar-animales`), contenedor ancho.
- `modo="instalacion"`: drawer lateral desde la ficha de una instalación, contenedor estrecho (≈472px).

---

## PRD015 — Parametrización de la explotación

> **Corrección pendiente al documentar.** El texto original de PRD015 situaba
> `umbral_revision_reproductiva_dias` en la tabla `explotacion`. En la implementación vigente el umbral
> está en la tabla `parametrizacion`, por código y especie (migración
> `20260923000000_explotacion_parametrizacion.sql`), y cada especie tiene su propio umbral (ver
> `reproductivo.md` §8.2). Verificar el resto contra esa migración antes de trasladarlo.

### 3. Parametrización de la explotación

Nueva tabla `explotacion` como singleton (una sola fila por base de datos) que centraliza los parámetros configurables de la explotación.

Parámetros iniciales:
- `nombre` — nombre de la explotación
- `umbral_revision_reproductiva_dias` (INT, default 240) — umbral para detección de revisión
- Coordenadas base (`lat_base`, `lng_base`) — punto de centrado inicial de los mapas de instalaciones

**Invariante:** siempre existe exactamente una fila. No se puede insertar una segunda fila ni borrar la existente. La fila se crea en seed.
