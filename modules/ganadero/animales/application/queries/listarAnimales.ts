import type { UUID, ISODate } from '../../../../shared/types'
import type { Especie, Sexo, OrigenAnimal, EstadoVital, EstadoReproductivo, EstadoSanitario } from '../../../shared/domain/types'
import { listAnimales } from '../../infrastructure/repository'

// Proyección para la UI del listado — subconjunto de Animal.
// La UI trabaja con este tipo, nunca con DbRow ni con Animal completo.
export interface AnimalListItem {
  id: UUID
  crotal: string | null
  nombre: string | null
  sexo: Sexo
  especie: Especie
  tipo_productivo_nombre: string | null
  raza_nombre: string | null
  origen: OrigenAnimal
  fecha_nacimiento: ISODate | null
  fecha_nacimiento_estimada: ISODate | null
  estado_vital: EstadoVital
  // Fecha de venta o muerte: el listado filtra vendidos y muertos por periodo de salida
  fecha_salida: ISODate | null
  estado_reproductivo: EstadoReproductivo | null
  estado_sanitario: EstadoSanitario
}

export async function listarAnimales(): Promise<AnimalListItem[]> {
  const animales = await listAnimales()
  return animales.map((a) => ({
    id:                        a.id,
    crotal:                    a.crotal,
    nombre:                    a.nombre,
    sexo:                      a.sexo,
    especie:                   a.especie,
    tipo_productivo_nombre:    a.tipo_productivo_nombre,
    raza_nombre:               a.raza_nombre,
    origen:                    a.origen,
    fecha_nacimiento:          a.fecha_nacimiento,
    fecha_nacimiento_estimada: a.fecha_nacimiento_estimada,
    estado_vital:              a.estado_vital,
    fecha_salida:              a.fecha_salida,
    estado_reproductivo:       a.estado_reproductivo,
    estado_sanitario:          a.estado_sanitario,
  }))
}
