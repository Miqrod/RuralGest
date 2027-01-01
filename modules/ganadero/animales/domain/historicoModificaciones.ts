import { formatFecha, isoStringToDate } from '@/lib/format'

// ─── Histórico de modificaciones del animal (PRD016) ──────────────────────────
//
// Presentación de animal_modificacion (cabecera) + animal_modificacion_campo (detalle) para la
// pestaña "Histórico de cambios". Totalmente separado del historial de eventos.
//
// Una modificación = una operación de edición, con la fecha, el motivo y la lista de campos
// cambiados. Los valores se guardan como texto; aquí se traducen a algo legible (la raza por su
// nombre, el sexo con mayúscula, las fechas en formato local).

export interface FilaCampo {
  campo:          string
  valor_anterior: string | null
  valor_nuevo:    string | null
}

export interface FilaModificacion {
  id:         string
  created_at: string
  motivo:     string | null
  campos:     FilaCampo[]
}

export interface CambioPresentado {
  etiqueta: string
  anterior: string | null   // null = el campo estaba vacío
  nuevo:    string | null   // null = el campo queda vacío
}

export interface ModificacionPresentada {
  id:      string
  fecha:   string           // instante de la operación (ISO), para mostrar fecha y hora
  motivo:  string | null
  cambios: CambioPresentado[]
}

// Orden fijo de presentación, igual que el formulario.
const ORDEN: Array<{ campo: string; etiqueta: string }> = [
  { campo: 'crotal',     etiqueta: 'Crotal' },
  { campo: 'nombre',     etiqueta: 'Nombre' },
  { campo: 'num_hierro', etiqueta: 'Número de hierro' },
  { campo: 'sexo',       etiqueta: 'Sexo' },
  { campo: 'raza_id',    etiqueta: 'Raza' },
]

const fecha = (iso: string) => formatFecha(isoStringToDate(iso))

// La fecha de nacimiento es un único valor con su tipo, guardado en una de dos columnas que se
// excluyen. Pasar de estimada a real deja dos filas (una por columna): se muestran como un
// único cambio, p. ej. "01/03/2024 (estimada) → 01/03/2024 (real)".
function cambioFechaNacimiento(campos: FilaCampo[]): CambioPresentado | null {
  const real = campos.find((c) => c.campo === 'fecha_nacimiento')
  const est  = campos.find((c) => c.campo === 'fecha_nacimiento_estimada')
  if (!real && !est) return null
  const texto = (r: string | null | undefined, e: string | null | undefined) =>
    r ? `${fecha(r)} (real)` : e ? `${fecha(e)} (estimada)` : null
  return {
    etiqueta: 'Fecha de nacimiento',
    anterior: texto(real?.valor_anterior, est?.valor_anterior),
    nuevo:    texto(real?.valor_nuevo,    est?.valor_nuevo),
  }
}

function valorLegible(campo: string, valor: string | null, razas: Map<string, string>): string | null {
  if (valor === null) return null
  if (campo === 'sexo') return valor === 'macho' ? 'Macho' : valor === 'hembra' ? 'Hembra' : valor
  if (campo === 'raza_id') return razas.get(valor) ?? 'Raza desconocida'
  return valor
}

// razas: id → nombre (incluidas las desactivadas, para no perder el nombre de una raza antigua).
export function presentarModificaciones(
  filas: FilaModificacion[],
  razas: Map<string, string>,
): ModificacionPresentada[] {
  return filas.map((m) => {
    const cambios: CambioPresentado[] = []
    for (const { campo, etiqueta } of ORDEN) {
      const fila = m.campos.find((c) => c.campo === campo)
      if (fila) {
        cambios.push({
          etiqueta,
          anterior: valorLegible(campo, fila.valor_anterior, razas),
          nuevo:    valorLegible(campo, fila.valor_nuevo, razas),
        })
      }
    }
    const fechaNac = cambioFechaNacimiento(m.campos)
    if (fechaNac) cambios.push(fechaNac)
    return { id: m.id, fecha: m.created_at, motivo: m.motivo, cambios }
  })
}

// Ids de raza que aparecen en el histórico, para resolver sus nombres con una sola consulta.
export function razasReferenciadas(filas: FilaModificacion[]): string[] {
  const ids = new Set<string>()
  for (const m of filas) {
    for (const c of m.campos) {
      if (c.campo !== 'raza_id') continue
      if (c.valor_anterior) ids.add(c.valor_anterior)
      if (c.valor_nuevo) ids.add(c.valor_nuevo)
    }
  }
  return [...ids]
}
