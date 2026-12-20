import { describe, it, expect } from 'vitest'
import { compararInstantes } from '@/lib/domain/instantes'
import {
  categoriaDeEvento, categoriasPresentes, filtrarPorCategorias, paginar,
} from '@/modules/ganadero/animales/domain/historialEventos'

// ── Orden por instante (created_at) ──────────────────────────────────────────
//
// El historial desempata eventos del mismo día por created_at. Debe comparar instantes reales:
// el texto falla en la hora repetida del cambio de horario y Date.parse pierde los microsegundos.

describe('EVAL: Historial — compararInstantes', () => {

  it('hora repetida del cambio de horario: 02:15+01:00 es POSTERIOR a 02:30+02:00', () => {
    // Último domingo de octubre: a las 03:00+02:00 se vuelve a las 02:00+01:00.
    const antes   = '2026-10-25T02:30:00.000000+02:00'  // 00:30 UTC
    const despues = '2026-10-25T02:15:00.000000+01:00'  // 01:15 UTC
    expect(compararInstantes(despues, antes)).toBeGreaterThan(0)
    expect('2026-10-25T02:15:00+01:00'.localeCompare('2026-10-25T02:30:00+02:00')).toBeLessThan(0) // el texto se equivoca
  })

  it('distingue instantes separados por menos de 1 ms (evento y ciclo de la misma RPC)', () => {
    const evento = '2026-12-19T10:00:00.123456+01:00'
    const ciclo  = '2026-12-19T10:00:00.123789+01:00'
    expect(compararInstantes(ciclo, evento)).toBeGreaterThan(0)
    expect(Date.parse(ciclo)).toBe(Date.parse(evento)) // Date.parse empataría
  })

  it('mismo instante con desfases distintos → 0', () => {
    expect(compararInstantes('2026-07-01T12:00:00+02:00', '2026-07-01T10:00:00Z')).toBe(0)
  })

  it('acepta fracciones de longitud variable y desfase sin minutos', () => {
    expect(compararInstantes('2026-01-01T00:00:00.5+01', '2026-01-01T00:00:00.4+01:00')).toBeGreaterThan(0)
  })

  it('texto no interpretable → comparación de texto (no lanza)', () => {
    expect(() => compararInstantes('x', 'y')).not.toThrow()
  })

})

// ── Categorías, filtro y paginación ──────────────────────────────────────────

const ev = (tipo_codigo: string, virtual = false) => ({ virtual, tipo_codigo, tipo_label: tipo_codigo })

describe('EVAL: Historial — categorías y filtro', () => {

  it('los eventos reproductivos y el hito virtual "Nuevo ciclo" son Reproductivo', () => {
    expect(categoriaDeEvento(ev('PARTO'))).toBe('Reproductivo')
    expect(categoriaDeEvento(ev('NUEVO_CICLO', true))).toBe('Reproductivo')
  })

  it('un tipo sin categoría conocida usa su etiqueta (nunca queda fuera del filtro)', () => {
    expect(categoriaDeEvento({ virtual: false, tipo_codigo: 'AJUSTE', tipo_label: 'Ajuste' })).toBe('Ajuste')
  })

  it('solo se ofrecen las categorías presentes, en orden de ciclo de vida', () => {
    expect(categoriasPresentes([ev('SALIDA'), ev('CAMBIO_UBICACION'), ev('ENTRADA'), ev('PARTO')]))
      .toEqual(['Entrada', 'Reproductivo', 'Ubicación', 'Salida'])
  })

  it('sin categorías seleccionadas se muestran todos los eventos', () => {
    const eventos = [ev('ENTRADA'), ev('PARTO')]
    expect(filtrarPorCategorias(eventos, new Set())).toHaveLength(2)
  })

  it('con categorías seleccionadas se muestran solo esas', () => {
    const eventos = [ev('ENTRADA'), ev('PARTO'), ev('CUBRICION'), ev('CAMBIO_UBICACION')]
    expect(filtrarPorCategorias(eventos, new Set(['Reproductivo'])).map(e => e.tipo_codigo))
      .toEqual(['PARTO', 'CUBRICION'])
  })

})

describe('EVAL: Historial — paginación', () => {

  const lista = Array.from({ length: 23 }, (_, i) => i + 1)

  it('primera página de 10', () => {
    const p = paginar(lista, 1, 10)
    expect(p.elementos).toEqual([1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
    expect([p.totalPaginas, p.desde, p.hasta, p.total]).toEqual([3, 1, 10, 23])
  })

  it('última página incompleta', () => {
    const p = paginar(lista, 3, 10)
    expect(p.elementos).toEqual([21, 22, 23])
    expect([p.desde, p.hasta]).toEqual([21, 23])
  })

  it('una página que ya no existe (p.ej. tras filtrar) se ajusta a la última', () => {
    expect(paginar([1, 2, 3], 5, 10).paginaActual).toBe(1)
  })

  it('lista vacía: una página, sin elementos, desde = 0', () => {
    expect(paginar([], 1, 10)).toMatchObject({ elementos: [], totalPaginas: 1, desde: 0, hasta: 0, total: 0 })
  })

})
