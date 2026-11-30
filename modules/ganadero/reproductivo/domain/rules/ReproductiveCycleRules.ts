import type { ReproductiveContext, ReproductiveCycleDecision } from '../types'

// Responde a: ¿qué ciclo_id debe usarse para registrar este evento?
// Opera exclusivamente sobre el contexto (datos ya cargados por el Use Case).
// No accede a la DB, no crea ni cierra ciclos — eso lo hace el Use Case o el RPC.
//
// Regla fundamental: el ciclo debe existir previamente.
// Se crea al convertirse el animal en REPRODUCTORA (o tras un desenlace: Parto, Aborto,
// Machorra). Ni CUBRICION ni CONFIRMACION crean ciclos.
//
// El PARTO fija resultado='parto' en el ciclo actual, pero el ciclo NO queda bloqueado:
// puede seguir recibiendo eventos históricos (destetes). En paralelo, si la madre sigue
// siendo reproductora, el RPC abre un nuevo ciclo_id en 'vacia'.
//
// DESTETE se gestiona en su propio Use Case; no pasa por evalCycleRules.
export function evalCycleRules(ctx: ReproductiveContext): ReproductiveCycleDecision {
  switch (ctx.eventoSolicitado) {
    case 'CUBRICION':
    case 'CONFIRMACION_GESTACION':
    case 'PARTO':
    case 'ABORTO':
      if (ctx.cicloAbierto === null) {
        throw new Error(
          `${ctx.eventoSolicitado} requiere un ciclo reproductivo existente. ` +
          `El ciclo se crea al convertirse el animal en REPRODUCTORA.`
        )
      }
      return { accion: 'reutilizar', cicloId: ctx.cicloAbierto.id }

    default:
      throw new Error(
        `ReproductiveCycleRules: evento '${ctx.eventoSolicitado}' no gestionado aquí`,
      )
  }
}

// Regla de dominio: tras un desenlace (Parto, Aborto, Machorra), ¿debe abrirse un nuevo ciclo VACÍA?
// La decisión depende exclusivamente de es_reproductora en el momento del desenlace.
// El RPC implementa esta misma lógica atómicamente; esta función la expresa y permite testearla.
export function shouldCreateNewCycleAfterDesenlace(esReproductora: boolean): boolean {
  return esReproductora
}

// Regla de dominio: ¿se cierra el ciclo del Parto en el mismo momento del Parto?
// El ciclo del Parto sigue abierto mientras haya alguna cría viva con vínculo materno
// activo. Las crías nacidas muertas no generan vínculo activo, así que sin crías vivas
// no queda ninguna dependencia que pueda cerrarlo más tarde: se cierra ya, con la
// fecha del Parto. Si no, quedaría abierto para siempre.
// El RPC registrar_parto aplica esta misma lógica de forma atómica; esta función la
// expresa y permite testearla.
export function shouldClosePartoCycleAtBirth(numeroVivos: number): boolean {
  return numeroVivos === 0
}
