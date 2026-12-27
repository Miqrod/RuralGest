import { getAnimalById } from '../../infrastructure/repository'
import { datosEditablesDe, type ContextoEdicion, type DatosEditables } from '../../domain/EdicionDatosRules'
import { createServerClient } from '../../../../shared/db'
import type { UUID } from '../../../../shared/types'

export interface ContextoEdicionAnimal {
  contexto: ContextoEdicion   // para evaluarEdicionDatos: qué se puede editar y por qué no
  datos:    DatosEditables    // valores actuales con los que se rellena el formulario
  razaActual: { id: UUID; nombre: string } | null   // puede estar desactivada: se muestra igual
}

// Carga lo que necesita el formulario de edición de datos (PRD016): los valores actuales y las
// dependencias que bloquean campos. Son los mismos recuentos que hace la RPC
// editar_datos_animal; aquí solo sirven para anticipar el bloqueo, la RPC decide.
export async function getContextoEdicion(animalId: UUID): Promise<ContextoEdicionAnimal> {
  const animal = await getAnimalById(animalId)
  if (!animal) throw new Error(`Animal no encontrado: ${animalId}`)

  const supabase = await createServerClient()
  // Solo el número de filas (head: true): no se traen datos.
  const contar = { count: 'exact' as const, head: true }

  const [ciclos, comoMadre, comoPadre, cubriciones, confirmaciones] = await Promise.all([
    supabase.from('ciclo_reproductivo').select('id', contar).eq('animal_id', animalId),
    supabase.from('animal').select('id', contar).eq('madre_id', animalId),
    supabase.from('animal').select('id', contar).eq('padre_id', animalId),
    // macho_id y padre_id viven en metadata_json de sus eventos (decisions.md › "Inferencia del
    // padre en el parto"), no como participantes.
    supabase.from('eventos').select('id, tipo_evento!inner(codigo)', contar)
      .eq('tipo_evento.codigo', 'CUBRICION').eq('metadata_json->>macho_id', animalId),
    supabase.from('eventos').select('id, tipo_evento!inner(codigo)', contar)
      .eq('tipo_evento.codigo', 'CONFIRMACION_GESTACION').eq('metadata_json->>padre_id', animalId),
  ])
  for (const r of [ciclos, comoMadre, comoPadre, cubriciones, confirmaciones]) {
    if (r.error) throw r.error
  }

  return {
    contexto: {
      especie:                 animal.especie,
      origen:                  animal.origen,
      tipoProductivo:          animal.tipo_productivo_nombre,
      sexo:                    animal.sexo,
      razaId:                  animal.raza_id,
      crotal:                  animal.crotal,
      ciclos:                  ciclos.count ?? 0,
      hijosComoMadre:          comoMadre.count ?? 0,
      hijosComoPadre:          comoPadre.count ?? 0,
      cubricionesComoMacho:    cubriciones.count ?? 0,
      confirmacionesComoPadre: confirmaciones.count ?? 0,
    },
    datos: datosEditablesDe(animal),
    razaActual: animal.raza_id && animal.raza_nombre ? { id: animal.raza_id, nombre: animal.raza_nombre } : null,
  }
}
