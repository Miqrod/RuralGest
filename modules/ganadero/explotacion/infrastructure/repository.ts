import { createServerClient } from '../../../shared/db'
import type { Explotacion, ActualizarExplotacionInput } from '../domain/types'

// Devuelve TODAS las filas de explotacion, sin limit(1): la tabla es un singleton y quien llama
// debe poder detectar si falta la fila o hay más de una, en lugar de ocultarlo.
export async function fetchFilasExplotacion(): Promise<Explotacion[]> {
  const supabase = await createServerClient()
  const { data, error } = await supabase
    .from('explotacion')
    .select('*')
  if (error) throw error
  return data ?? []
}

// Crea la fila de la explotación si no existe (RPC asegurar_explotacion). Devuelve true si la
// ha creado. La aplicación no tiene permiso de INSERT sobre la tabla: es la única vía.
export async function rpcAsegurarExplotacion(): Promise<boolean> {
  const supabase = await createServerClient()
  const { data, error } = await supabase.rpc('asegurar_explotacion')
  if (error) throw error
  return data === true
}

export async function saveExplotacion(input: ActualizarExplotacionInput): Promise<void> {
  const supabase = await createServerClient()
  const { id, ...fields } = input
  const { error } = await supabase
    .from('explotacion')
    .update({ ...fields, updated_at: new Date().toISOString() })
    .eq('id', id)
  if (error) throw error
}
