import { createServerClient } from '../../../shared/db'
import type { DbRow } from '../../../shared/db/helpers'
import type { UUID } from '../../../shared/types'
import type { CicloReproductivo } from '../domain/types'

function mapCicloRow(row: DbRow<'ciclo_reproductivo'>): CicloReproductivo {
  return {
    id:           row.id,
    animal_id:    row.animal_id,
    numero_ciclo: row.numero_ciclo,
    fecha_inicio: row.fecha_inicio,
    fecha_fin:    row.fecha_fin  ?? null,
    resultado:    row.resultado  ?? null,
    created_at:   row.created_at,
    created_by:   row.created_by ?? null,
  }
}

export async function getCicloAbierto(animalId: UUID): Promise<CicloReproductivo | null> {
  const supabase = await createServerClient()
  // ORDER BY numero_ciclo DESC + limit(1): puede haber múltiples ciclos sin fecha_fin
  // (p.ej. un ciclo gestante interrumpido por cambio de tipo + un nuevo ciclo vacía).
  // Siempre devolvemos el más reciente para que la UI opere sobre el ciclo activo correcto.
  const { data, error } = await supabase
    .from('ciclo_reproductivo')
    .select('*')
    .eq('animal_id', animalId)
    .is('fecha_fin', null)
    .is('resultado', null)
    .order('numero_ciclo', { ascending: false })
    .limit(1)
    .maybeSingle()
  if (error) throw error
  if (!data) return null
  return mapCicloRow(data)
}

// El padre de las crías ya no se resuelve aquí: lo deduce la RPC registrar_parto de los eventos
// del ciclo (PRD016, entrega C; decisions.md › "Inferencia del padre en el parto").

// Devuelve la fecha del evento más reciente del ciclo, para limitar el DatePicker en frontend.
// Null si el ciclo todavía no tiene eventos (recién iniciado).
export async function getLastEventoFechaForCiclo(cicloId: UUID): Promise<string | null> {
  const supabase = await createServerClient()
  const { data, error } = await supabase
    .from('eventos')
    .select('fecha')
    .eq('ciclo_id', cicloId)
    .order('fecha', { ascending: false })
    .limit(1)
    .maybeSingle()
  if (error) throw error
  return data?.fecha ?? null
}
