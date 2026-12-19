// ─── Coordenadas base de la aplicación ───────────────────────────────────────
//
// Punto de partida de los mapas cuando no hay una posición más concreta. Prioridad:
//
//   1. Coordenadas de la propia instalación (las aplica cada mapa, no esta función).
//   2. Coordenadas base de la explotación (explotacion.latitud / longitud), fijadas por el
//      usuario en Configuración → Datos de la explotación.
//   3. Coordenadas neutras: centro geográfico de la España peninsular (Cerro de los Ángeles,
//      Getafe), con zoom amplio. Una instalación nueva de la aplicación arranca aquí y no en
//      la posición de ninguna explotación concreta.
//
// Constantes globales: cualquier componente o script que necesite un punto de partida
// geográfico debe usar estas constantes o resolverCoordenadasBase, nunca coordenadas propias.
// La consulta que lee las de la explotación es getCoordenadasBase
// (modules/ganadero/explotacion/application/queries/getCoordenadasBase.ts).

export type Coordenada = [lat: number, lng: number]

// Centro geográfico peninsular. A zoom 6 se ve toda la península, así que la precisión
// del punto no es relevante.
export const COORDENADAS_NEUTRAS: Coordenada = [40.3456, -3.7106]

// Zoom con las coordenadas neutras: toda España visible para que el usuario se desplace
// hasta su explotación.
export const ZOOM_NEUTRO = 6

// Zoom con las coordenadas de la explotación: nivel de finca.
export const ZOOM_EXPLOTACION = 17

export interface CoordenadasBase {
  centro: Coordenada
  zoom:   number
  // Origen del punto, por si la interfaz quiere invitar a fijar las coordenadas de la explotación.
  origen: 'explotacion' | 'neutras'
}

// Resuelve las coordenadas base: las de la explotación si están completas; si no, las neutras.
// Solo se aceptan si ambas existen y son números finitos (una sola coordenada no sirve).
export function resolverCoordenadasBase(
  explotacion: { latitud: number | null; longitud: number | null } | null,
): CoordenadasBase {
  const lat = explotacion?.latitud
  const lng = explotacion?.longitud
  if (lat != null && lng != null && Number.isFinite(lat) && Number.isFinite(lng)) {
    return { centro: [lat, lng], zoom: ZOOM_EXPLOTACION, origen: 'explotacion' }
  }
  return { centro: COORDENADAS_NEUTRAS, zoom: ZOOM_NEUTRO, origen: 'neutras' }
}
