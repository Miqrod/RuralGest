import { describe, it, expect } from 'vitest'
import { proponerMachosPorInstalacion } from '@/modules/ganadero/reproductivo/domain/rules'

// =============================================================================
// EVAL: Propuesta de macho en la Cubrición
//
// Reglas (decisión del usuario):
//   1. Se proponen los sementales que están en la instalación ACTUAL de la hembra.
//   2. Uno o varios: se proponen todos los de esa instalación.
//   3. Nunca se preselecciona ninguno (la función solo separa; no elige).
//   4. Sin instalación de la hembra no se propone ninguno.
//   5. El orden original se conserva dentro de cada grupo.
//
// Sin acceso a BD — lógica pura.
// =============================================================================

const macho = (id: string, ubicacion: string | null) => ({ id, ubicacion_actual_id: ubicacion })

const MACHOS = [
  macho('m1', 'cercado-norte'),
  macho('m2', 'cercado-sur'),
  macho('m3', 'cercado-norte'),
  macho('m4', null),
]

describe('EVAL: proponerMachosPorInstalacion', () => {

  it('un único semental en la instalación de la hembra → se propone ese', () => {
    const { propuestos, resto } = proponerMachosPorInstalacion(MACHOS, 'cercado-sur')
    expect(propuestos.map((m) => m.id)).toEqual(['m2'])
    expect(resto.map((m) => m.id)).toEqual(['m1', 'm3', 'm4'])
  })

  it('varios sementales en la instalación → se proponen todos, en su orden original', () => {
    const { propuestos, resto } = proponerMachosPorInstalacion(MACHOS, 'cercado-norte')
    expect(propuestos.map((m) => m.id)).toEqual(['m1', 'm3'])
    expect(resto.map((m) => m.id)).toEqual(['m2', 'm4'])
  })

  it('ningún semental en la instalación → no se propone ninguno', () => {
    const { propuestos, resto } = proponerMachosPorInstalacion(MACHOS, 'nave-1')
    expect(propuestos).toEqual([])
    expect(resto).toHaveLength(4)
  })

  it('hembra sin instalación → no se propone ninguno (ni los machos sin ubicación)', () => {
    const { propuestos, resto } = proponerMachosPorInstalacion(MACHOS, null)
    expect(propuestos).toEqual([])
    expect(resto).toEqual(MACHOS)
  })

  it('no se pierde ni se duplica ningún macho', () => {
    const { propuestos, resto } = proponerMachosPorInstalacion(MACHOS, 'cercado-norte')
    expect([...propuestos, ...resto].map((m) => m.id).sort()).toEqual(['m1', 'm2', 'm3', 'm4'])
  })

})
