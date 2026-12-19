import { cache } from 'react'
import { unstable_rethrow } from 'next/navigation'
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
    // Deja pasar los errores internos de Next.js (p.ej. el aviso de uso de cookies que marca la
    // página como dinámica al generar el build): no son fallos de la consulta y tragárselos
    // podría dejar la página generada como estática con el nombre por defecto.
    unstable_rethrow(err)
    console.error('[getNombreVisible]', err)
    return nombreVisible(null)
  }
})
