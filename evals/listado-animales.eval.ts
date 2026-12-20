import { describe, it, expect } from 'vitest'
import { filtrarListadoAnimales } from '@/modules/ganadero/animales/domain/listado'
import type { EstadoVital } from '@/modules/ganadero/shared/domain/types'

// ── Listado de animales: estado vital y periodo de salida ────────────────────
//
// Opción A (decisión del usuario): los vivos siempre; vendidos y muertos solo si su fecha de
// salida cae en el periodo (por defecto, el último año).

const a = (id: string, estado_vital: EstadoVital, fecha_salida: string | null = null) => ({ id, estado_vital, fecha_salida })
const todos = new Set<EstadoVital>(['vivo', 'vendido', 'muerto'])
const anio2026 = { desde: '2026-01-01', hasta: '2026-12-31' }

describe('EVAL: Listado de animales — filtro por estado y periodo de salida', () => {

  it('los vivos se muestran siempre, sea cual sea el periodo', () => {
    const r = filtrarListadoAnimales([a('1', 'vivo')], todos, { desde: '2000-01-01', hasta: '2000-12-31' })
    expect(r.map(x => x.id)).toEqual(['1'])
  })

  it('vendidos y muertos solo si su salida cae en el periodo (extremos incluidos)', () => {
    const lista = [
      a('dentro-inicio', 'vendido', '2026-01-01'),
      a('dentro-fin', 'muerto', '2026-12-31'),
      a('antes', 'vendido', '2025-12-31'),
      a('despues', 'muerto', '2027-01-01'),
    ]
    expect(filtrarListadoAnimales(lista, todos, anio2026).map(x => x.id)).toEqual(['dentro-inicio', 'dentro-fin'])
  })

  it('respeta los chips de estado activos', () => {
    const lista = [a('v', 'vivo'), a('s', 'vendido', '2026-05-01'), a('m', 'muerto', '2026-05-01')]
    expect(filtrarListadoAnimales(lista, new Set<EstadoVital>(['vendido']), anio2026).map(x => x.id)).toEqual(['s'])
    expect(filtrarListadoAnimales(lista, new Set<EstadoVital>(['vivo']), anio2026).map(x => x.id)).toEqual(['v'])
  })

  it('un vendido o muerto sin fecha de salida no desaparece del listado', () => {
    expect(filtrarListadoAnimales([a('x', 'vendido', null)], todos, anio2026)).toHaveLength(1)
  })

  it('acepta la fecha de salida con hora (solo cuenta el día)', () => {
    expect(filtrarListadoAnimales([a('x', 'muerto', '2026-12-31T23:00:00+01:00')], todos, anio2026)).toHaveLength(1)
  })

})
