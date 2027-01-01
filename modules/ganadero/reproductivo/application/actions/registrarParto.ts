import { getAnimalById } from '../../../animales/infrastructure/repository'
import { getCicloAbierto } from '../../infrastructure/repository'
import { checkEligibility } from '../../domain/rules/ReproductiveEligibilityRules'
import { evalCycleRules } from '../../domain/rules/ReproductiveCycleRules'
import { createServerClient } from '../../../../shared/db'
import type { RegistrarPartoInput, RegistrarPartoResult, ReproductiveContext } from '../../domain/types'

// Registra un parto siguiendo el pipeline CRP:
//   Contexto → EligibilityRules → CycleRules → Projection → RPC transaccional
//
// El Parto actualiza el estado de la madre, crea la entrada en evento_parto y genera
// automáticamente un animal por cada cría viva, todo dentro de una única transacción.
//
// El ciclo del Parto permanece ABIERTO mientras haya crías vivas con vínculo materno
// activo (se cierra al finalizar el último: destete, venta o muerte de la cría).
// Si no nace ninguna cría viva, el RPC lo cierra en el propio Parto
// (ver shouldClosePartoCycleAtBirth).
//
// Padre y raza de las crías: los decide la RPC (PRD016, entrega C). Deduce el padre de los
// eventos del ciclo (macho de la cubrición o, si no hay, padre de la confirmación; decisions.md
// › "Inferencia del padre en el parto"), lo valida y calcula la raza de las crías con madre y
// padre bloqueados. La aplicación ya no los calcula ni los envía.
export async function registrarParto(input: RegistrarPartoInput): Promise<RegistrarPartoResult> {
  // 1. Cargar datos necesarios para el contexto
  const madre = await getAnimalById(input.animal_id)
  if (!madre) throw new Error(`Animal no encontrado: ${input.animal_id}`)

  const cicloAbierto = await getCicloAbierto(input.animal_id)

  // 2. Construir contexto (data bag, sin lógica)
  const ctx: ReproductiveContext = {
    animal: {
      id:                  madre.id,
      especie:             madre.especie,
      es_reproductora:     madre.es_reproductora,
      estado_reproductivo: madre.estado_reproductivo,
    },
    cicloAbierto,
    eventoSolicitado: 'PARTO',
    fechaEvento:       input.fecha_parto,
  }

  // 3. Elegibilidad: es_reproductora = true y estado_reproductivo ∈ {cubierta, gestante}
  const eligibility = checkEligibility(ctx)
  if (!eligibility.eligible) {
    throw new Error(`Parto no permitido: ${eligibility.errors.join('; ')}`)
  }

  // 4. Decisión de ciclo: siempre reutilizar — el ciclo debe existir previamente.
  // evalCycleRules lanza si no hay ciclo abierto.
  const decision = evalCycleRules(ctx)

  const supabase = await createServerClient()

  // 5. Persistir: RPC gestiona evento + evento_parto + snapshot madre + crías (padre y raza
  //    incluidos) en una transacción
  const { data, error } = await supabase.rpc('registrar_parto', {
    p_animal_id:      input.animal_id,
    p_fecha:          input.fecha_parto,
    p_ciclo_id:       decision.cicloId,
    p_numero_nacidos: input.numero_nacidos,
    p_numero_vivos:   input.numero_vivos,
    p_numero_muertos: input.numero_muertos,
    p_tipo_parto:     input.tipo_parto,
    p_observaciones:  input.observaciones ?? undefined,
  })
  if (error) throw error

  // El RPC devuelve JSONB, que Supabase tipifica como Json (unión amplia).
  // Pasamos por unknown porque sabemos la forma exacta del objeto en runtime
  // pero TypeScript no puede verificarlo sin un JSON schema o validador externo.
  return data as unknown as RegistrarPartoResult
}
