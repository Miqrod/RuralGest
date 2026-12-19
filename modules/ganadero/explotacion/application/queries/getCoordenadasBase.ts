import { resolverCoordenadasBase, type CoordenadasBase } from '@/lib/domain/coordenadas'
import { getExplotacion } from './getExplotacion'

// Único punto de lectura de las coordenadas base de la aplicación: las de la explotación si
// están fijadas; si no, las neutras (ver lib/domain/coordenadas.ts). Los mapas las reciben como
// prop desde la página que los monta.
export async function getCoordenadasBase(): Promise<CoordenadasBase> {
  const { explotacion } = await getExplotacion()
  return resolverCoordenadasBase(explotacion)
}
