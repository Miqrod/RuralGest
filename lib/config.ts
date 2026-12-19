import type { LucideIcon } from 'lucide-react'
import { Sprout } from 'lucide-react'

// Nombre del producto: se muestra cuando la explotación aún no tiene nombre configurado
// (instalación nueva de la aplicación), para no mostrar el de ninguna explotación concreta.
export const NOMBRE_PRODUCTO = 'RuralGest'

export interface SiteConfig {
  logoUrl?: string     // imagen subida por el usuario desde configuración
  logoFallback: LucideIcon  // placeholder si logoUrl no está definido
}

export const siteConfig: SiteConfig = {
  logoFallback: Sprout,
}

// Nombre que se muestra en la interfaz (menú, login, pie, título de la pestaña): el de la
// explotación si el usuario lo ha configurado; si no, el del producto. Única regla para todos
// esos sitios.
export function nombreVisible(nombreExplotacion: string | null | undefined): string {
  const nombre = nombreExplotacion?.trim()
  return nombre ? nombre : NOMBRE_PRODUCTO
}
