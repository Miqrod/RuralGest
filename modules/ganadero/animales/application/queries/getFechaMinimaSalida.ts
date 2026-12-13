import { createServerClient } from '../../../../shared/db'
import { fechaMinimaSalida } from '../../domain/rules'
import type { UUID } from '../../../../shared/types'

// Fecha mínima (YYYY-MM-DD) que admite la salida del animal, o null si no hay referencias.
// Reúne las fechas de los hechos ya registrados del animal y aplica fechaMinimaSalida
// (domain/rules.ts). Solo sirve para limitar el selector de fecha del formulario de salida:
// el RPC registrar_salida_animal aplica la misma regla y es la fuente de verdad.
export async function getFechaMinimaSalida(animalId: UUID): Promise<string | null> {
  const supabase = await createServerClient()

  const [animal, eventos, ciclos] = await Promise.all([
    supabase
      .from('animal')
      .select('fecha_nacimiento, fecha_entrada')
      .eq('id', animalId)
      .maybeSingle(),
    // Cualquier evento vinculado al animal, sea cual sea su rol (madre, cría, self, sin rol)
    supabase
      .from('evento_animales')
      .select('eventos!evento_animales_evento_id_fkey ( fecha )')
      .eq('animal_id', animalId),
    // Ciclos abiertos: la salida los cierra con su fecha (chk_fechas_ciclo)
    supabase
      .from('ciclo_reproductivo')
      .select('fecha_inicio')
      .eq('animal_id', animalId)
      .is('fecha_fin', null),
  ])
  if (animal.error)  throw animal.error
  if (eventos.error) throw eventos.error
  if (ciclos.error)  throw ciclos.error

  const fechasEventos = (eventos.data as unknown as Array<{ eventos: { fecha: string } | null }>)
    .map((row) => row.eventos?.fecha?.slice(0, 10))
    .filter((f): f is string => !!f)

  return fechaMinimaSalida({
    fechaNacimiento:      animal.data?.fecha_nacimiento ?? null,
    fechaEntrada:         animal.data?.fecha_entrada ?? null,
    fechaUltimoEvento:    fechasEventos.length ? fechasEventos.reduce((a, b) => (b > a ? b : a)) : null,
    inicioCiclosAbiertos: (ciclos.data ?? []).map((c) => c.fecha_inicio),
  })
}
