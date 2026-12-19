## 1. Filosofía de la visualización de eventos

Los eventos son el hilo narrativo del sistema.

La visualización de eventos debe comunicar:

- la cronología
- la causalidad
- el grado de certeza
- la reversibilidad
- el impacto operativo

---

## 2. Categorías de eventos

### Eventos biológicos

Ejemplos:

- nacimiento
- inseminación
- confirmación de gestación
- enfermedad
- tratamiento
- muerte

Características visuales:

- colores orgánicos
- iconografía biológica
- protagonismo en la línea temporal

---

### Eventos operativos

Ejemplos:

- movimiento
- reubicación
- agrupación
- pesaje
- operaciones de inventario

Características visuales:

- disposición estructurada
- colores operativos neutros
- alta legibilidad

---

### Eventos financieros

Ejemplos:

- compra
- venta
- factura
- compensación

Características visuales:

- claridad contable
- estructura más marcada
- tono transaccional

---

### Eventos del sistema

Ejemplos:

- recálculos automáticos
- sincronización
- alertas generadas

Características visuales:

- visualmente secundarios
- estilo discreto
- claramente generados por el sistema

---

## 3. Estados de un evento

### Evento confirmado

Características:

- sólido
- alto contraste
- permanente
- visualmente anclado

---

### Evento pendiente

Características:

- tono más claro
- menor énfasis
- sensación de provisionalidad

---

### Evento corregido

Características:

- se conserva en el historial
- vinculado a su evento de compensación
- nunca se oculta

---

### Evento crítico

Características:

- contraste fuerte
- tratamiento de alerta
- explicación contextual

---

## 4. Reglas de la línea temporal

Las líneas temporales deben:

- transmitir orden cronológico
- resaltar la causalidad
- evitar la saturación visual
- facilitar el repaso operativo rápido

Las líneas temporales nunca deben:

- ocultar las fechas
- aplanar la jerarquía de eventos
- tratar todos los eventos por igual

Los eventos importantes deben dominar visualmente.

---

## 5. Eventos registrados frente a entradas de presentación

El historial que ve el usuario mezcla dos tipos de entradas que nunca deben confundirse.

- **Evento registrado:** un hecho guardado en la tabla `eventos`, creado por un RPC a partir de una acción real del usuario (o como consecuencia de ella). Forma parte de la historia y es la fuente de verdad.
- **Entrada de presentación:** una ayuda visual que se construye al consultar o al pintar, a partir de datos ya guardados. Explica al usuario un punto de inflexión, pero no es un hecho y nunca se guarda.

### Principio rector

> **Si hay una acción real del usuario, se registra como evento real desde el principio.** Las entradas de presentación solo valen para estado derivado.

Ejemplo de por qué: los ciclos cerrados por un cambio de tipo productivo no tenían evento, así que el carrusel necesitaba una entrada sintética para explicar el cierre. El cambio de tipo es una decisión real del ganadero, por lo que ahora genera un evento `CAMBIO_TIPO_PRODUCTIVO`. La entrada sintética solo se mantiene para los ciclos cerrados antes de que existiera ese evento.

### Dónde aparece cada tipo

| Superficie | Entrada | ¿Se guarda? | Cómo se distingue |
|---|---|---|---|
| Historial de eventos (`EventosList`, consulta `listarEventosDeAnimal`) | Evento registrado (`EventoReal`) | Sí | `virtual: false`, UUID real |
| Historial de eventos | Hito "Nuevo ciclo · Vacía" (`EventoVirtual`, `NUEVO_CICLO`) | No | `virtual: true`, id sintético `virtual-ciclo-{ciclo_id}` |
| Carrusel reproductivo (`HistorialCarousel`) | Evento registrado del ciclo | Sí | `EntradaCiclo.tipo = 'real'` |
| Carrusel reproductivo | "Animal vendido / fallecido · Historia reproductiva finalizada" | No | `EntradaCiclo.tipo = 'salida'` |
| Carrusel reproductivo | "Paso a no reproductora" en ciclos antiguos cerrados con `cierre_manual` sin evento | No | `EntradaCiclo.tipo = 'cierre_manual'` |

Cuándo aparece cada entrada de presentación:

- **"Nuevo ciclo · Vacía":** una por ciclo reproductivo, también el primero (C1). Marca dónde empieza cada ciclo, ya que abrir un ciclo nunca es un evento. La etiqueta siempre es correcta porque todo ciclo se abre en VACÍA.
- **Entrada de salida (`salida`):** al final de un ciclo cerrado por la venta o la muerte del animal. La señal es un ciclo con `fecha_fin`, sin `resultado` y un animal que ya no está vivo (convención de `registrar_salida_animal`).
- **Entrada `cierre_manual` antigua:** solo en ciclos cerrados con `resultado = 'cierre_manual'` que no contienen un evento `CAMBIO_TIPO_PRODUCTIVO`.

Otras ayudas de presentación siguen la misma regla:

- **Etiqueta de ciclo (C1, C2…):** se deriva de `ciclo_reproductivo.numero_ciclo` al leer. Nunca se guarda en el evento. Los eventos no reproductivos no tienen etiqueta.
- **Agrupación de destetes en el carrusel:** varios `DESTETE` del mismo día se muestran juntos. La agrupación es visual; cada destete sigue siendo un evento registrado independiente.

### Qué NO es una entrada de presentación

El **`DESTETE` implícito** que se genera cuando una venta o una muerte rompe una dependencia materna es un **evento registrado**, aunque el usuario no haya registrado un destete. Se guarda, queda vinculado a la madre y a la cría, y se identifica por `metadata_json.cierre_por_salida_madre` o `cierre_por_salida_cria`. El hecho real, la venta o la muerte, se registra también como evento propio (ver `documentacion/flujos/salida-animal.md`).

### Reglas

Las entradas de presentación:

- **nunca se guardan** y no existe `tipo_evento` para ellas (ni `NUEVO_CICLO`, ni `INICIO_CICLO`, ni `CIERRE_CICLO`);
- **se derivan de forma determinista** de datos guardados: los mismos datos producen siempre las mismas entradas;
- **nunca cuentan como hechos:** quedan fuera de la analítica, de los recuentos y de cualquier regla de negocio;
- deben **distinguirse visualmente** de los eventos registrados cuando eso importe al usuario.

Implementación: `EventoEnHistorial = EventoReal | EventoVirtual` y `generarHitosNuevoCiclo` en `modules/ganadero/animales/application/queries/listarEventosDeAnimal.ts`; `EntradaCiclo` en `modules/ganadero/reproductivo/ui/HistorialCarousel.tsx`; la decisión sobre qué entrada sintética de cierre corresponde es la regla pura `tipoEntradaSinteticaCierre` en `modules/ganadero/reproductivo/domain/rules.ts`, protegida por `evals/cambio-tipo-productivo.eval.ts`.

---
