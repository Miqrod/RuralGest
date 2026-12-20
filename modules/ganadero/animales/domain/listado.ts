import type { EstadoVital } from '../../shared/domain/types'

// ─── Filtro del listado de animales por estado vital y periodo de salida ──────
//
// Decisión del usuario (2026-12-20):
//   · Los vivos se muestran siempre (si su chip está activo): están hoy en la explotación y no
//     tienen fecha de salida a la que aplicar un periodo.
//   · Vendidos y muertos solo si su fecha de salida cae dentro del periodo [desde, hasta], ambos
//     incluidos. El listado usa siempre el último año contado desde hoy, sin selector: el análisis
//     por periodos es de la futura vista de altas y bajas.
// Un vendido o muerto sin fecha de salida (dato incompleto) se muestra igualmente, para que
// nunca desaparezca del listado sin explicación.
// Fechas 'YYYY-MM-DD': la comparación de texto es cronológica.

interface AnimalFiltrable {
  estado_vital: EstadoVital
  fecha_salida: string | null
}

export function filtrarListadoAnimales<T extends AnimalFiltrable>(
  animales: T[],
  estados: Set<EstadoVital>,
  periodoSalida: { desde: string; hasta: string },
): T[] {
  return animales.filter(a => {
    if (!estados.has(a.estado_vital)) return false
    if (a.estado_vital === 'vivo') return true
    if (!a.fecha_salida) return true
    const salida = a.fecha_salida.slice(0, 10)
    return salida >= periodoSalida.desde && salida <= periodoSalida.hasta
  })
}
