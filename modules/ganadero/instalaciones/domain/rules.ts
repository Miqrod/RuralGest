import type { AnimalParaReubicar } from './types'

// ─── Fecha mínima de una reubicación ──────────────────────────────────────────
//
// Una reubicación no puede tener fecha anterior, para ninguno de los animales que se mueven, a:
//   · su último cambio de ubicación (la historia de ubicaciones quedaría desordenada);
//   · su fecha de entrada (todavía no estaba en la explotación);
//   · su fecha de nacimiento, real o estimada (no existía).
//
// Devuelve la fecha mínima de la operación (la más reciente de todas las referencias de todos
// los animales), el animal que la impone y el motivo, para que el formulario pueda explicarlo.
// null si ningún animal tiene referencias. Las fechas son ISO 'YYYY-MM-DD' (slice(0, 10) por si
// llegan como TIMESTAMP), así que la comparación de texto es cronológica.
//
// El RPC registrar_reubicacion_animales aplica la misma regla (fuente de verdad); esta función
// sirve para limitar el selector de fecha y explicar el límite.
export type MotivoFechaMinimaReubicacion =
  | 'ultimo_cambio_ubicacion'
  | 'entrada'
  | 'nacimiento'
  | 'nacimiento_estimado'

export interface FechaMinimaReubicacion {
  fecha:  string
  animal: AnimalParaReubicar
  motivo: MotivoFechaMinimaReubicacion
}

export function fechaMinimaReubicacion(animales: AnimalParaReubicar[]): FechaMinimaReubicacion | null {
  let minima: FechaMinimaReubicacion | null = null

  for (const animal of animales) {
    const referencias: [string | null, MotivoFechaMinimaReubicacion][] = [
      [animal.fecha_ultimo_cambio_ubicacion, 'ultimo_cambio_ubicacion'],
      [animal.fecha_entrada,                 'entrada'],
      [animal.fecha_nacimiento,              'nacimiento'],
      [animal.fecha_nacimiento_estimada,     'nacimiento_estimado'],
    ]
    for (const [fechaRaw, motivo] of referencias) {
      if (!fechaRaw) continue
      const fecha = fechaRaw.slice(0, 10)
      // Estricto (>): ante un empate se conserva la primera referencia encontrada, en el orden
      // de la lista, que es el motivo más informativo para el usuario.
      if (!minima || fecha > minima.fecha) minima = { fecha, animal, motivo }
    }
  }

  return minima
}
