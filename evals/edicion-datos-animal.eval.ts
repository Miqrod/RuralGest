import { describe, it, expect } from 'vitest'

import {
  evaluarEdicionDatos,
  construirEdicion,
  proponerMotivo,
  type ContextoEdicion,
  type DatosEditables,
} from '@/modules/ganadero/animales/domain/EdicionDatosRules'
import { normalizeCrotal, isValidCrotalFormat } from '@/modules/ganadero/animales/domain/IdentificationRules'
import { datosMinimosFaltantes, formatearDatosFaltantes } from '@/modules/ganadero/animales/domain/rules'
import { presentarModificaciones, razasReferenciadas } from '@/modules/ganadero/animales/domain/historicoModificaciones'

// =============================================================================
// EVAL: Edición de los datos generales del animal (PRD016)
//
// Reglas puras con las que la interfaz anticipa lo que validará la RPC editar_datos_animal:
//   1. Qué campos se pueden editar y por qué no (dependencias reales del dominio).
//   2. Construcción de la llamada: solo los campos cambiados; '' = vaciar.
//   3. Propuesta de motivo determinista.
//   4. Normalización del crotal (la misma que la RPC).
//   5. Datos mínimos por tipo productivo consolidado (vacuno).
//   6. Presentación del histórico de modificaciones.
// =============================================================================

// Animal sin ninguna dependencia: el caso base.
const base: ContextoEdicion = {
  especie: 'vacuno', origen: 'compra', tipoProductivo: 'Recría',
  sexo: null, razaId: null, crotal: null,
  ciclos: 0, hijosComoMadre: 0, hijosComoPadre: 0, cubricionesComoMacho: 0, confirmacionesComoPadre: 0,
}

describe('EVAL: Edición de datos — editabilidad por campo', () => {

  it('sin dependencias: todo editable y el sexo admite ambos valores', () => {
    const e = evaluarEdicionDatos(base)
    expect(e.nombre.editable && e.num_hierro.editable && e.crotal.editable && e.raza_id.editable).toBe(true)
    expect(e.sexo).toEqual({ editable: true, valoresPermitidos: ['macho', 'hembra'] })
    expect(e.fecha_nacimiento.editable).toBe(true)
  })

  // ── Raza ──
  it('raza desconocida en una madre con crías: editable (ninguna cría pudo heredarla)', () => {
    expect(evaluarEdicionDatos({ ...base, sexo: 'hembra', hijosComoMadre: 3 }).raza_id.editable).toBe(true)
  })

  it('raza informada con descendencia: bloqueada con el número de descendientes', () => {
    const r = evaluarEdicionDatos({ ...base, razaId: 'r1', hijosComoMadre: 2, hijosComoPadre: 1 }).raza_id
    expect(r.editable).toBe(false)
    expect(r.motivoBloqueo).toContain('3 descendientes')
  })

  it('raza informada sin descendencia: editable', () => {
    expect(evaluarEdicionDatos({ ...base, razaId: 'r1' }).raza_id.editable).toBe(true)
  })

  // ── Sexo ──
  it('Reproductora: el sexo queda fijado en hembra', () => {
    const s = evaluarEdicionDatos({ ...base, tipoProductivo: 'Reproductora', sexo: 'hembra' }).sexo
    expect(s.editable).toBe(false)
    expect(s.valoresPermitidos).toEqual(['hembra'])
    expect(s.motivoBloqueo).toContain('Reproductora')
  })

  it('con ciclos reproductivos (ya no Reproductora): no puede pasar a macho', () => {
    const s = evaluarEdicionDatos({ ...base, tipoProductivo: 'Engorde', sexo: 'hembra', ciclos: 2 }).sexo
    expect(s.editable).toBe(false)
    expect(s.motivoBloqueo).toContain('ciclos reproductivos')
  })

  it('padre de una cría: no puede pasar a hembra', () => {
    const s = evaluarEdicionDatos({ ...base, tipoProductivo: 'Engorde', sexo: 'macho', hijosComoPadre: 1 }).sexo
    expect(s.editable).toBe(false)
    expect(s.motivoBloqueo).toContain('es padre de 1 animal')
  })

  it('macho de una cubrición (dato del JSON del evento): no puede pasar a hembra', () => {
    const s = evaluarEdicionDatos({ ...base, sexo: 'macho', cubricionesComoMacho: 2 }).sexo
    expect(s.motivoBloqueo).toContain('macho en 2 cubriciones')
  })

  it('padre de una confirmación: no puede pasar a hembra', () => {
    const s = evaluarEdicionDatos({ ...base, sexo: 'macho', confirmacionesComoPadre: 1 }).sexo
    expect(s.motivoBloqueo).toContain('padre en 1 confirmación')
  })

  it('sexo desconocido con una dependencia: solo se ofrece el valor compatible', () => {
    // Una cubrición registró como macho a un animal sin sexo: solo puede ser macho.
    const s = evaluarEdicionDatos({ ...base, cubricionesComoMacho: 1 }).sexo
    expect(s).toEqual({ editable: true, valoresPermitidos: ['macho'] })
  })

  it('sexo desconocido con dependencias contradictorias: bloqueado', () => {
    const s = evaluarEdicionDatos({ ...base, ciclos: 1, hijosComoPadre: 1 }).sexo
    expect(s.editable).toBe(false)
    expect(s.valoresPermitidos).toEqual([])
  })

  // ── Crotal ──
  it('crotal en Engorde de vacuno: editable pero no se puede quitar', () => {
    const c = evaluarEdicionDatos({ ...base, tipoProductivo: 'Engorde', sexo: 'macho' }).crotal
    expect(c.editable).toBe(true)
    expect(c.vaciable).toBe(false)
    expect(c.motivoNoVaciable).toContain('Engorde')
  })

  it('crotal en Recría o en porcino: se puede quitar', () => {
    expect(evaluarEdicionDatos(base).crotal.vaciable).toBe(true)
    expect(evaluarEdicionDatos({ ...base, especie: 'porcino', tipoProductivo: 'Cebo' }).crotal.vaciable).toBe(true)
  })

  // ── Fecha ──
  it('fecha de nacimiento: solo en animales comprados', () => {
    const f = evaluarEdicionDatos({ ...base, origen: 'interno' }).fecha_nacimiento
    expect(f.editable).toBe(false)
    expect(f.motivoBloqueo).toContain('nacido en la explotación')
  })

  it('un animal vendido o muerto sigue las mismas reglas (el estado vital no interviene)', () => {
    // ContextoEdicion no incluye el estado vital: las reglas dependen solo de los hechos.
    expect(Object.keys(base)).not.toContain('estado_vital')
  })
})

const actual: DatosEditables = {
  nombre: 'Lucera', num_hierro: 'H-1', crotal: 'ES000000000001',
  raza_id: 'r1', sexo: 'hembra', fecha_nacimiento: '2024-03-01', fecha_es_estimada: true,
}

describe('EVAL: Edición de datos — construcción de la llamada', () => {

  it('sin cambios: no se envía nada', () => {
    expect(construirEdicion(actual, { ...actual })).toEqual({ parametros: {}, cambios: [] })
  })

  it('solo se envían los campos cambiados', () => {
    const { parametros } = construirEdicion(actual, { ...actual, nombre: 'Lucerita' })
    expect(parametros).toEqual({ p_nombre: 'Lucerita' })
  })

  it("vaciar un texto se envía como '' (la RPC lo interpreta como vaciar)", () => {
    const { parametros, cambios } = construirEdicion(actual, { ...actual, num_hierro: '   ', crotal: '' })
    expect(parametros).toEqual({ p_num_hierro: '', p_crotal: '' })
    expect(cambios.map((c) => c.nuevo)).toEqual([null, null])
  })

  it('el crotal se compara normalizado: espacios o minúsculas no son un cambio', () => {
    expect(construirEdicion(actual, { ...actual, crotal: ' es 0000 0000 0001 ' }).parametros).toEqual({})
  })

  it('raza y sexo nunca se envían vacíos', () => {
    expect(construirEdicion(actual, { ...actual, raza_id: null, sexo: null }).parametros).toEqual({})
  })

  it('cambiar solo el tipo de fecha envía la fecha y el tipo', () => {
    const { parametros } = construirEdicion(actual, { ...actual, fecha_es_estimada: false })
    expect(parametros).toEqual({ p_fecha_nacimiento: '2024-03-01', p_fecha_nacimiento_es_estimada: false })
  })
})

describe('EVAL: Edición de datos — propuesta de motivo', () => {
  const cambio = (campo: 'nombre' | 'crotal' | 'sexo' | 'raza_id' | 'fecha_nacimiento', anterior: string | null) =>
    ({ campo, anterior, nuevo: 'x' })

  it('sin cambios: sin propuesta', () => {
    expect(proponerMotivo([])).toBeNull()
  })

  it('completar datos vacíos es identificación, no corrección', () => {
    expect(proponerMotivo([cambio('crotal', null), cambio('sexo', null)])).toBe('Identificación del animal')
  })

  it('un campo: texto específico', () => {
    expect(proponerMotivo([cambio('sexo', 'macho')])).toBe('Corrección del sexo registrado')
    expect(proponerMotivo([cambio('raza_id', 'r1')])).toBe('Corrección de raza')
    expect(proponerMotivo([cambio('crotal', 'ES000000000001')])).toBe('Corrección de identificación')
    expect(proponerMotivo([cambio('fecha_nacimiento', '2024-01-01')])).toBe('Corrección de fecha de nacimiento')
    expect(proponerMotivo([cambio('nombre', 'Lucera')])).toBe('Corrección de datos erróneos')
  })

  it('varios campos con alguna corrección: texto general', () => {
    expect(proponerMotivo([cambio('crotal', null), cambio('sexo', 'macho')])).toBe('Corrección de datos del animal')
  })
})

describe('EVAL: Crotal — normalización común con la RPC', () => {
  it('quita todos los espacios y pasa a mayúsculas', () => {
    expect(normalizeCrotal(' es 0012 3456 7890 ')).toBe('ES001234567890')
    expect(isValidCrotalFormat('es 0012 3456 7890')).toBe(true)
  })
})

describe('EVAL: Datos mínimos por tipo productivo (vacuno)', () => {
  const animal = { especie: 'vacuno' as const, sexo: null, raza_id: null, crotal: null }

  it('Engorde, Reproductora y Semental exigen sexo, raza y crotal', () => {
    for (const tipo of ['Engorde', 'Reproductora', 'Semental']) {
      expect(datosMinimosFaltantes(animal, tipo)).toEqual(['sexo', 'raza', 'crotal'])
    }
  })

  it('con todos los datos no falta nada', () => {
    expect(datosMinimosFaltantes({ ...animal, sexo: 'macho', raza_id: 'r1', crotal: 'ES000000000001' }, 'Engorde')).toEqual([])
  })

  it('Recría no exige nada: el destete nunca se bloquea por datos pendientes', () => {
    expect(datosMinimosFaltantes(animal, 'Recría')).toEqual([])
  })

  it('porcino: sin exigencias de crotal ni raza (pendiente de definir)', () => {
    expect(datosMinimosFaltantes({ ...animal, especie: 'porcino' }, 'Reproductora')).toEqual([])
  })

  it('el texto de lo que falta coincide con el de la RPC ("raza y crotal")', () => {
    expect(formatearDatosFaltantes([])).toBe('')
    expect(formatearDatosFaltantes(['crotal'])).toBe('crotal')
    expect(formatearDatosFaltantes(['raza', 'crotal'])).toBe('raza y crotal')
    expect(formatearDatosFaltantes(['sexo', 'raza', 'crotal'])).toBe('sexo, raza y crotal')
  })
})

describe('EVAL: Histórico de modificaciones — presentación', () => {
  const razas = new Map([['r1', 'Morucha'], ['r2', 'Cruzada']])
  const mod = (campos: Array<[string, string | null, string | null]>) => ({
    id: 'm1', created_at: '2026-12-27T10:00:00+00:00', motivo: 'Corrección de datos del animal',
    campos: campos.map(([campo, valor_anterior, valor_nuevo]) => ({ campo, valor_anterior, valor_nuevo })),
  })

  it('una edición de varios campos es una sola modificación con todos sus cambios', () => {
    const [m] = presentarModificaciones([mod([['sexo', 'macho', 'hembra'], ['raza_id', 'r1', 'r2'], ['crotal', null, 'ES000000000001']])], razas)
    expect(m.motivo).toBe('Corrección de datos del animal')
    expect(m.cambios).toEqual([
      { etiqueta: 'Crotal', anterior: null, nuevo: 'ES000000000001' },
      { etiqueta: 'Sexo',   anterior: 'Macho', nuevo: 'Hembra' },
      { etiqueta: 'Raza',   anterior: 'Morucha', nuevo: 'Cruzada' },
    ])
  })

  it('fecha estimada → real (dos filas) se muestra como un único cambio', () => {
    const [m] = presentarModificaciones([mod([
      ['fecha_nacimiento_estimada', '2024-03-01', null],
      ['fecha_nacimiento', null, '2024-03-01'],
    ])], razas)
    expect(m.cambios).toEqual([
      { etiqueta: 'Fecha de nacimiento', anterior: '01/03/2024 (estimada)', nuevo: '01/03/2024 (real)' },
    ])
  })

  it('una raza que ya no existe en el catálogo no rompe la presentación', () => {
    const [m] = presentarModificaciones([mod([['raza_id', null, 'r9']])], razas)
    expect(m.cambios[0].nuevo).toBe('Raza desconocida')
  })

  it('razasReferenciadas recoge las razas anteriores y nuevas, sin repetir', () => {
    expect(razasReferenciadas([mod([['raza_id', 'r1', 'r2']]), mod([['raza_id', 'r2', 'r1']])]).sort()).toEqual(['r1', 'r2'])
  })
})
