import { cache } from 'react'
import { nombreVisible } from '@/lib/config'
import { createServerClient } from '../../../../shared/db'

// Nombre para mostrar fuera de la aplicación autenticada (login, título de la pestaña).
// Usa la RPC nombre_explotacion(), la única vía de lectura permitida sin sesión: anon no tiene
// acceso a la tabla explotacion. Si la consulta falla, se muestra el nombre del producto en vez
// de romper la página de login. cache(): una sola consulta por petición.
export const getNombreVisible = cache(async function getNombreVisible(): Promise<string> {
  try {
    const supabase = await createServerClient()
    const { data, error } = await supabase.rpc('nombre_explotacion')
    if (error) throw error
    return nombreVisible(data)
  } catch (err) {
    console.error('[getNombreVisible]', err)
    return nombreVisible(null)
  }
})
