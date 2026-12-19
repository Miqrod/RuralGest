import { describe, it, expect } from 'vitest'
import {
  resolverCoordenadasBase,
  COORDENADAS_NEUTRAS,
  ZOOM_NEUTRO,
  ZOOM_EXPLOTACION,
} from '@/lib/domain/coordenadas'

// ── Coordenadas base de la aplicación ────────────────────────────────────────
//
// Prioridad: coordenadas de la explotación (si están completas) → coordenadas neutras
// (centro peninsular, zoom amplio). Las de cada instalación las aplica el propio mapa.
// Una instalación nueva de la aplicación nunca debe arrancar en una explotación concreta.

describe('EVAL: Explotación — coordenadas base (resolverCoordenadasBase)', () => {

  it('con coordenadas de la explotación → se usan, con zoom de finca', () => {
    expect(resolverCoordenadasBase({ latitud: 40.91874, longitud: -6.198609 })).toEqual({
      centro: [40.91874, -6.198609], zoom: ZOOM_EXPLOTACION, origen: 'explotacion',
    })
  })

  it('sin coordenadas → neutras, con zoom que muestra toda España', () => {
    expect(resolverCoordenadasBase({ latitud: null, longitud: null })).toEqual({
      centro: COORDENADAS_NEUTRAS, zoom: ZOOM_NEUTRO, origen: 'neutras',
    })
  })

  it('sin explotación → neutras', () => {
    expect(resolverCoordenadasBase(null).origen).toBe('neutras')
  })

  it('coordenadas incompletas (solo una) → neutras: un punto a medias no sirve', () => {
    expect(resolverCoordenadasBase({ latitud: 40.9, longitud: null }).origen).toBe('neutras')
    expect(resolverCoordenadasBase({ latitud: null, longitud: -6.1 }).origen).toBe('neutras')
  })

  it('la latitud 0 o la longitud 0 son coordenadas válidas (no se tratan como vacías)', () => {
    expect(resolverCoordenadasBase({ latitud: 0, longitud: 0 }).origen).toBe('explotacion')
  })

  it('las coordenadas neutras están en la península, no en la explotación del seed', () => {
    const [lat, lng] = COORDENADAS_NEUTRAS
    expect(lat).toBeGreaterThan(36); expect(lat).toBeLessThan(44)
    expect(lng).toBeGreaterThan(-10); expect(lng).toBeLessThan(4)
    expect(COORDENADAS_NEUTRAS).not.toEqual([40.91874, -6.198609])
  })

})
