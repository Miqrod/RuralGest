import { cache } from 'react'
import { fetchFilasExplotacion, rpcAsegurarExplotacion } from '../../infrastructure/repository'
import type { Explotacion } from '../../domain/types'

// La explotación es un singleton: siempre hay exactamente una fila.
//
// · Más de una fila es imposible en la práctica (índice único uq_explotacion_singleton, que
//   aplica incluso al administrador). Si ocurriera, se lanza un error explícito en vez de
//   elegir una fila al azar.
// · Cero filas solo puede ocurrir si alguien la borra directamente en la base de datos. En ese
//   caso se restaura automáticamente vacía (asegurar_explotacion) y se devuelve
//   restaurada = true para que la interfaz avise al usuario de que debe volver a completarla.
//   Así el problema se resuelve sin depender de una persona con conocimientos técnicos.
export interface ResultadoExplotacion {
  explotacion: Explotacion
  restaurada:  boolean
}

// cache(): el layout, la página y getCoordenadasBase la piden en la misma petición; así se
// consulta (y, si hiciera falta, se restaura) una sola vez por petición.
export const getExplotacion = cache(async function getExplotacion(): Promise<ResultadoExplotacion> {
  let filas = await fetchFilasExplotacion()
  let restaurada = false

  if (filas.length === 0) {
    // Si otra petición la restaura a la vez, esta devuelve false; en ambos casos se relee.
    restaurada = await rpcAsegurarExplotacion()
    filas = await fetchFilasExplotacion()
  }

  if (filas.length !== 1) {
    throw new Error(
      `Los datos de la explotación son inconsistentes: se esperaba una fila y hay ${filas.length}.`,
    )
  }

  return { explotacion: filas[0], restaurada }
})
