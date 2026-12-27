import { createServerClient } from '../../../../shared/db'
import type { UUID } from '../../../../shared/types'
import {
  presentarModificaciones,
  razasReferenciadas,
  type FilaModificacion,
  type ModificacionPresentada,
} from '../../domain/historicoModificaciones'

// Histórico de modificaciones de los datos generales de un animal (PRD016), de la más reciente
// a la más antigua, listo para mostrar. Sin modificaciones devuelve [] (la interfaz muestra
// "Sin cambios registrados").
//
// Todavía no muestra el usuario: requiere la tabla de perfiles del PRD de usuarios y permisos
// (la app no puede leer auth.users). created_by queda guardado para entonces.
export async function getHistoricoModificaciones(animalId: UUID): Promise<ModificacionPresentada[]> {
  const supabase = await createServerClient()
  const { data, error } = await supabase
    .from('animal_modificacion')
    .select('id, created_at, motivo, animal_modificacion_campo(campo, valor_anterior, valor_nuevo)')
    .eq('animal_id', animalId)
    .order('created_at', { ascending: false })
  if (error) throw error

  const filas: FilaModificacion[] = (data ?? []).map((m) => ({
    id:         m.id,
    created_at: m.created_at,
    motivo:     m.motivo,
    campos:     m.animal_modificacion_campo,
  }))

  // Nombres de las razas que aparecen (también desactivadas: es histórico).
  const ids = razasReferenciadas(filas)
  const razas = new Map<string, string>()
  if (ids.length > 0) {
    const { data: rs, error: errRazas } = await supabase.from('raza').select('id, nombre').in('id', ids)
    if (errRazas) throw errRazas
    for (const r of rs ?? []) razas.set(r.id, r.nombre)
  }

  return presentarModificaciones(filas, razas)
}
