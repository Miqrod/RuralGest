import { createServerClient } from '../../../shared/db'
import type { Parametrizacion } from '../domain/types'

export async function fetchParametrizaciones(): Promise<Parametrizacion[]> {
  const supabase = await createServerClient()
  const { data, error } = await supabase
    .from('parametrizacion')
    .select('*')
    .order('categoria')
    .order('codigo')
  if (error) throw error
  return data ?? []
}

// Actualiza el valor de un parámetro mediante la RPC actualizar_valor_parametrizacion, única vía
// permitida: la aplicación no tiene UPDATE directo sobre la tabla. La RPC valida el valor contra
// tipo_valor y fija la auditoría en BD (updated_by = usuario de la sesión, updated_at = now()),
// así que el cliente no puede falsearla ni tocar la definición del parámetro.
export async function saveParametrizacion(id: string, valor: string): Promise<void> {
  const supabase = await createServerClient()
  const { error } = await supabase.rpc('actualizar_valor_parametrizacion', {
    p_id:    id,
    p_valor: valor,
  })
  if (error) throw error
}
