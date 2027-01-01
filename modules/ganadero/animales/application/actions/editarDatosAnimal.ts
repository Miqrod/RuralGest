import { getAnimalById } from '../../infrastructure/repository'
import { construirEdicion, datosEditablesDe, type DatosEditables } from '../../domain/EdicionDatosRules'
import { createServerClient } from '../../../../shared/db'
import type { UUID } from '../../../../shared/types'
import type { EstadoIdentificacion } from '../../../shared/domain/types'

export interface EditarDatosAnimalInput {
  animal_id:  UUID
  formulario: DatosEditables     // valores finales del formulario
  motivo:     string | null      // el que el usuario haya conservado, cambiado o borrado
}

// Tipo de error, para que la interfaz los distinga (PRD016 §8). Se deduce del SQLSTATE que
// devuelve editar_datos_animal.
export type TipoErrorEdicion = 'formato' | 'duplicado' | 'bloqueo'

export class ErrorEdicionDatos extends Error {
  constructor(message: string, readonly tipo: TipoErrorEdicion) {
    super(message)
  }
}

export type EditarDatosAnimalResult =
  | { sinCambios: true }
  | { sinCambios: false; estado_identificacion: EstadoIdentificacion | null }

// Edita los datos generales de un animal mediante la RPC editar_datos_animal.
//
// Los cambios se calculan contra el animal recién leído (no contra lo que tenía el formulario al
// abrirse) y solo se envían los campos cambiados: NULL = no tocar, '' = vaciar. Así dos ediciones
// simultáneas de campos distintos no se pisan. Las reglas y el histórico los aplica la RPC, en
// una transacción.
export async function editarDatosAnimal(input: EditarDatosAnimalInput): Promise<EditarDatosAnimalResult> {
  const animal = await getAnimalById(input.animal_id)
  if (!animal) throw new Error(`Animal no encontrado: ${input.animal_id}`)

  const { parametros, cambios } = construirEdicion(datosEditablesDe(animal), input.formulario)
  if (cambios.length === 0) return { sinCambios: true }

  const motivo = input.motivo?.trim() || undefined   // vacío = sin motivo

  const supabase = await createServerClient()
  const { data, error } = await supabase.rpc('editar_datos_animal', {
    p_animal_id: input.animal_id,
    ...parametros,
    p_motivo: motivo,
  })
  if (error) {
    const tipo: TipoErrorEdicion =
      error.code === '22023' ? 'formato' : error.code === '23505' ? 'duplicado' : 'bloqueo'
    throw new ErrorEdicionDatos(error.message, tipo)
  }
  return { sinCambios: false, estado_identificacion: data ?? null }
}
