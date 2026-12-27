import { getAnimalById } from '../infrastructure/repository'
import { buildIdentificationStatus, isValidCrotalFormat, normalizeCrotal } from '../domain/IdentificationRules'
import { construirEdicion, proponerMotivo, type DatosEditables } from '../domain/EdicionDatosRules'
import type { AnimalIdentificationStatus } from '../domain/IdentificationRules'
import { createServerClient } from '../../../shared/db'
import type { UUID } from '../../../shared/types'
import type { Sexo } from '../../shared/domain/types'

export interface IdentificarAnimalInput {
  animal_id:   UUID
  crotal?:     string
  sexo?:       NonNullable<Sexo>    // macho | hembra — el usuario lo selecciona explícitamente
  num_hierro?: string
  nombre?:     string
  // fecha_nacimiento NO se expone: la establece el sistema al registrar el parto
  // y no debe modificarse manualmente para evitar inconsistencias con el evento origen
}

// Actualiza los datos de identificación de una cría y recalcula su estado.
// Solo aplica a animales nacidos de un parto registrado (estado_identificacion !== null).
//
// Escribe mediante la RPC editar_datos_animal (PRD016): valida en backend, recalcula
// estado_identificacion y deja el cambio en el histórico, todo en una transacción. La aplicación
// ya no escribe directamente en la tabla animal. Los campos no enviados (undefined) llegan a la
// RPC como NULL y no se tocan.
export async function identificarAnimal(
  input: IdentificarAnimalInput,
): Promise<AnimalIdentificationStatus> {
  const animal = await getAnimalById(input.animal_id)
  if (!animal) throw new Error(`Animal no encontrado: ${input.animal_id}`)

  // Identificación solo aplica a crías originadas por un parto registrado
  if (animal.estado_identificacion === null) {
    throw new Error('Este animal no está sujeto al workflow de identificación')
  }

  // Primera línea de defensa (la RPC vuelve a validarlo): si se proporciona crotal,
  // debe tener el formato correcto.
  if (input.crotal && !isValidCrotalFormat(input.crotal)) {
    throw new Error('Formato de crotal inválido. Usa 2 letras de país + 12 dígitos (ej. ES123456789012)')
  }

  // Motivo del histórico: la misma propuesta determinista que la edición de datos.
  // Completar un crotal o sexo vacíos → "Identificación del animal"; cambiar uno ya
  // informado → corrección. DrawerIdentificacion no tiene campo de motivo.
  const actual: DatosEditables = {
    nombre: animal.nombre, num_hierro: animal.num_hierro, crotal: animal.crotal,
    raza_id: animal.raza_id, sexo: animal.sexo,
    fecha_nacimiento: animal.fecha_nacimiento ?? animal.fecha_nacimiento_estimada,
    fecha_es_estimada: animal.fecha_nacimiento === null,
  }
  const { cambios } = construirEdicion(actual, {
    ...actual,
    ...(input.crotal     !== undefined && { crotal:     input.crotal }),
    ...(input.sexo       !== undefined && { sexo:       input.sexo }),
    ...(input.num_hierro !== undefined && { num_hierro: input.num_hierro }),
    ...(input.nombre     !== undefined && { nombre:     input.nombre }),
  })

  const supabase = await createServerClient()
  const { data: estado, error } = await supabase.rpc('editar_datos_animal', {
    p_animal_id:  input.animal_id,
    p_crotal:     input.crotal,
    p_sexo:       input.sexo,
    p_num_hierro: input.num_hierro,
    p_nombre:     input.nombre,
    p_motivo:     proponerMotivo(cambios) ?? undefined,
  })
  // La RPC devuelve mensajes ya comprensibles (formato 22023, crotal duplicado 23505,
  // bloqueo por dependencia P0001): se propagan tal cual.
  if (error) throw new Error(error.message)

  // El estado lo decide la RPC; los criterios faltantes se derivan de los datos resultantes
  // con las mismas reglas del dominio, para que el drawer muestre qué falta.
  const datosActualizados = {
    crotal: input.crotal ? normalizeCrotal(input.crotal) : animal.crotal,
    sexo:   input.sexo ?? animal.sexo,
  }
  const status = buildIdentificationStatus(datosActualizados)
  return { ...status, estado: estado ?? status.estado }
}
