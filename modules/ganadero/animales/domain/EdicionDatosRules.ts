import type { Especie, Sexo, OrigenAnimal } from '../../shared/domain/types'
import { normalizeCrotal } from './IdentificationRules'

// ─── Edición de los datos generales del animal (PRD016) ───────────────────────
//
// Reglas puras para que la interfaz anticipe qué se puede editar y por qué no, antes de enviar.
// Fuente de verdad: la RPC editar_datos_animal (migración 20261227000001). Esta copia existe
// para explicar los bloqueos al usuario; mantener las reglas y los mensajes alineados con el SQL.
//
// Las reglas dependen de los hechos relacionados, no de si el animal está vivo, vendido o
// muerto: un animal que ya ha salido sigue las mismas reglas.

// Campos editables, con el mismo nombre que la columna de animal (salvo la fecha, que en la
// interfaz es un único valor con su tipo; en el histórico se guarda por columna).
export type CampoEditable = 'nombre' | 'num_hierro' | 'crotal' | 'raza_id' | 'sexo' | 'fecha_nacimiento'

// Datos del animal y sus dependencias que necesitan las reglas. Los recuentos los carga la
// aplicación con las mismas consultas que hace la RPC.
export interface ContextoEdicion {
  especie:                  Especie
  origen:                   OrigenAnimal
  tipoProductivo:           string | null   // nombre del tipo actual
  sexo:                     Sexo
  razaId:                   string | null
  crotal:                   string | null
  ciclos:                   number          // ciclos reproductivos del animal
  hijosComoMadre:           number          // animales con madre_id = animal
  hijosComoPadre:           number          // animales con padre_id = animal
  cubricionesComoMacho:     number          // CUBRICION con metadata_json.macho_id = animal
  confirmacionesComoPadre:  number          // CONFIRMACION_GESTACION con metadata_json.padre_id = animal
}

export interface EstadoCampo {
  editable:       boolean
  motivoBloqueo?: string        // por qué no es editable (para mostrarlo junto al campo)
}

export interface EdicionDatos {
  nombre:           EstadoCampo
  num_hierro:       EstadoCampo
  crotal:           EstadoCampo & { vaciable: boolean; motivoNoVaciable?: string }
  raza_id:          EstadoCampo
  sexo:             EstadoCampo & { valoresPermitidos: Array<'macho' | 'hembra'> }
  fecha_nacimiento: EstadoCampo
}

// Tipos de vacuno que exigen crotal, raza y sexo (PRD016 §5.3).
const TIPOS_CONSOLIDADOS_VACUNO = ['Engorde', 'Reproductora', 'Semental']

export function esTipoConsolidadoVacuno(especie: Especie, tipoNombre: string | null): boolean {
  return especie === 'vacuno' && tipoNombre !== null && TIPOS_CONSOLIDADOS_VACUNO.includes(tipoNombre)
}

const plural = (n: number, singular: string, plural: string) => `${n} ${n === 1 ? singular : plural}`

// Primera dependencia que impide que el animal sea macho (exige hembra), o null.
// Mismo orden y textos que la RPC.
function bloqueoParaMacho(ctx: ContextoEdicion): string | null {
  if (ctx.tipoProductivo === 'Reproductora') return 'su tipo productivo es Reproductora'
  if (ctx.ciclos > 0) return 'tiene ciclos reproductivos registrados'
  if (ctx.hijosComoMadre > 0) return `es madre de ${plural(ctx.hijosComoMadre, 'animal', 'animales')}`
  return null
}

// Primera dependencia que impide que el animal sea hembra (exige macho), o null.
function bloqueoParaHembra(ctx: ContextoEdicion): string | null {
  if (ctx.tipoProductivo === 'Semental' || ctx.tipoProductivo === 'Verraco') {
    return `su tipo productivo es ${ctx.tipoProductivo}`
  }
  if (ctx.hijosComoPadre > 0) return `es padre de ${plural(ctx.hijosComoPadre, 'animal', 'animales')}`
  if (ctx.cubricionesComoMacho > 0) {
    return `figura como macho en ${plural(ctx.cubricionesComoMacho, 'cubrición', 'cubriciones')}`
  }
  if (ctx.confirmacionesComoPadre > 0) {
    return `figura como padre en ${plural(ctx.confirmacionesComoPadre, 'confirmación', 'confirmaciones')} de gestación`
  }
  return null
}

// Estado de cada campo del formulario de edición.
export function evaluarEdicionDatos(ctx: ContextoEdicion): EdicionDatos {
  // ── Crotal: siempre editable; vaciarlo solo si el tipo no lo exige ──
  const crotalObligatorio = esTipoConsolidadoVacuno(ctx.especie, ctx.tipoProductivo)

  // ── Raza: desconocida → valor siempre; una raza informada no cambia si hay descendencia ──
  const descendientes = ctx.hijosComoMadre + ctx.hijosComoPadre
  const razaBloqueada = ctx.razaId !== null && descendientes > 0

  // ── Sexo: valores compatibles con todo lo registrado ──
  const motivoMacho  = bloqueoParaMacho(ctx)
  const motivoHembra = bloqueoParaHembra(ctx)
  const valoresPermitidos: Array<'macho' | 'hembra'> = []
  if (!motivoMacho)  valoresPermitidos.push('macho')
  if (!motivoHembra) valoresPermitidos.push('hembra')
  // El sexo no se vacía: si el valor actual es el único permitido, el campo queda bloqueado.
  const otroSexo = ctx.sexo === 'macho' ? 'hembra' : ctx.sexo === 'hembra' ? 'macho' : null
  const motivoOtro = otroSexo === 'macho' ? motivoMacho : otroSexo === 'hembra' ? motivoHembra : null
  const sexoBloqueado = ctx.sexo !== null ? motivoOtro !== null : valoresPermitidos.length === 0

  return {
    nombre:     { editable: true },
    num_hierro: { editable: true },
    crotal: {
      editable: true,
      vaciable: !crotalObligatorio,
      ...(crotalObligatorio && {
        motivoNoVaciable: `El crotal es obligatorio para el tipo productivo ${ctx.tipoProductivo}.`,
      }),
    },
    raza_id: razaBloqueada
      ? {
          editable: false,
          motivoBloqueo: `La raza no se puede cambiar: el animal tiene ${plural(descendientes, 'descendiente', 'descendientes')} y su raza pudo heredarse al registrar el parto.`,
        }
      : { editable: true },
    sexo: {
      editable: !sexoBloqueado,
      valoresPermitidos,
      ...(sexoBloqueado && {
        motivoBloqueo: ctx.sexo !== null
          ? `El sexo no se puede cambiar: ${motivoOtro}.`
          : `El sexo no se puede indicar: hay datos incompatibles (${motivoMacho}; ${motivoHembra}).`,
      }),
    },
    fecha_nacimiento: ctx.origen === 'compra'
      ? { editable: true }
      : {
          editable: false,
          motivoBloqueo: 'La fecha de nacimiento de un animal nacido en la explotación es la de su parto y no se puede editar.',
        },
  }
}

// ─── Construcción de la llamada a la RPC ──────────────────────────────────────
//
// Convención de editar_datos_animal: NULL (campo no enviado) = no tocar; en nombre, hierro y
// crotal, '' = vaciar. Solo se envía lo que el usuario ha cambiado, para que dos ediciones
// simultáneas de campos distintos no se pisen.

export interface DatosEditables {
  nombre:                  string | null
  num_hierro:              string | null
  crotal:                  string | null
  raza_id:                 string | null
  sexo:                    Sexo
  fecha_nacimiento:        string | null   // YYYY-MM-DD
  fecha_es_estimada:       boolean
}

// Datos editables a partir del animal guardado: la fecha de nacimiento es un único valor con su
// tipo (real o estimada), aunque en la base de datos ocupe una de dos columnas.
export function datosEditablesDe(animal: {
  nombre: string | null; num_hierro: string | null; crotal: string | null
  raza_id: string | null; sexo: Sexo
  fecha_nacimiento: string | null; fecha_nacimiento_estimada: string | null
}): DatosEditables {
  return {
    nombre:            animal.nombre,
    num_hierro:        animal.num_hierro,
    crotal:            animal.crotal,
    raza_id:           animal.raza_id,
    sexo:              animal.sexo,
    fecha_nacimiento:  animal.fecha_nacimiento ?? animal.fecha_nacimiento_estimada,
    fecha_es_estimada: animal.fecha_nacimiento === null && animal.fecha_nacimiento_estimada !== null,
  }
}

export interface ParametrosEdicion {
  p_nombre?:                       string
  p_num_hierro?:                   string
  p_crotal?:                       string
  p_raza_id?:                      string
  p_sexo?:                         'macho' | 'hembra'
  p_fecha_nacimiento?:             string
  p_fecha_nacimiento_es_estimada?: boolean
}

export interface CambioCampo {
  campo:    CampoEditable
  anterior: string | null
  nuevo:    string | null
}

// Normalización de los textos libres: vacío o solo espacios = sin valor.
const textoONull = (v: string | null | undefined) => {
  const t = (v ?? '').trim()
  return t === '' ? null : t
}
const crotalONull = (v: string | null | undefined) => {
  const t = normalizeCrotal(v ?? '')
  return t === '' ? null : t
}

// Compara el formulario con los datos actuales y devuelve los parámetros de la RPC (solo los
// campos cambiados) y la lista de cambios (para proponer el motivo).
export function construirEdicion(
  actual: DatosEditables,
  formulario: DatosEditables,
): { parametros: ParametrosEdicion; cambios: CambioCampo[] } {
  const parametros: ParametrosEdicion = {}
  const cambios: CambioCampo[] = []

  // Textos que se pueden vaciar: '' = vaciar.
  const nombre = textoONull(formulario.nombre)
  if (nombre !== textoONull(actual.nombre)) {
    parametros.p_nombre = nombre ?? ''
    cambios.push({ campo: 'nombre', anterior: textoONull(actual.nombre), nuevo: nombre })
  }
  const hierro = textoONull(formulario.num_hierro)
  if (hierro !== textoONull(actual.num_hierro)) {
    parametros.p_num_hierro = hierro ?? ''
    cambios.push({ campo: 'num_hierro', anterior: textoONull(actual.num_hierro), nuevo: hierro })
  }
  const crotal = crotalONull(formulario.crotal)
  if (crotal !== crotalONull(actual.crotal)) {
    parametros.p_crotal = crotal ?? ''
    cambios.push({ campo: 'crotal', anterior: crotalONull(actual.crotal), nuevo: crotal })
  }

  // Raza y sexo no se vacían: solo se envían si hay un valor nuevo.
  if (formulario.raza_id && formulario.raza_id !== actual.raza_id) {
    parametros.p_raza_id = formulario.raza_id
    cambios.push({ campo: 'raza_id', anterior: actual.raza_id, nuevo: formulario.raza_id })
  }
  if (formulario.sexo && formulario.sexo !== actual.sexo) {
    parametros.p_sexo = formulario.sexo
    cambios.push({ campo: 'sexo', anterior: actual.sexo, nuevo: formulario.sexo })
  }

  // Fecha: un único valor con su tipo. Si cambia la fecha o el tipo, se envían ambos.
  if (
    formulario.fecha_nacimiento &&
    (formulario.fecha_nacimiento !== actual.fecha_nacimiento || formulario.fecha_es_estimada !== actual.fecha_es_estimada)
  ) {
    parametros.p_fecha_nacimiento = formulario.fecha_nacimiento
    parametros.p_fecha_nacimiento_es_estimada = formulario.fecha_es_estimada
    cambios.push({
      campo: 'fecha_nacimiento',
      anterior: actual.fecha_nacimiento,
      nuevo: formulario.fecha_nacimiento,
    })
  }

  return { parametros, cambios }
}

// ─── Propuesta de motivo (PRD016 §5.7) ────────────────────────────────────────
//
// Determinista, a partir de los campos cambiados. El usuario puede conservarla, cambiarla o
// borrarla: el motivo es opcional.
const MOTIVO_POR_CAMPO: Record<CampoEditable, string> = {
  sexo:             'Corrección del sexo registrado',
  raza_id:          'Corrección de raza',
  crotal:           'Corrección de identificación',
  fecha_nacimiento: 'Corrección de fecha de nacimiento',
  nombre:           'Corrección de datos erróneos',
  num_hierro:       'Corrección de datos erróneos',
}

export function proponerMotivo(cambios: CambioCampo[]): string | null {
  if (cambios.length === 0) return null
  // Completar datos que faltaban no es una corrección.
  if (cambios.every((c) => c.anterior === null)) return 'Identificación del animal'
  if (cambios.length > 1) return 'Corrección de datos del animal'
  return MOTIVO_POR_CAMPO[cambios[0].campo]
}
