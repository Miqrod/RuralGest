// ─── Comparación de instantes (timestamptz) con precisión de microsegundos ────
//
// PostgREST devuelve los timestamptz como texto en la zona de la BD (Europe/Madrid) con su desfase:
// '2026-10-25T02:15:00.123456+01:00'. Ordenarlos como texto falla en la hora que se repite al pasar
// al horario de invierno: '02:15+01:00' (posterior) queda antes que '02:30+02:00' (anterior).
//
// Tampoco sirve Date.parse: trunca a milisegundos, y un evento (now()) y el ciclo que crea la misma
// RPC (clock_timestamp()) pueden diferir en menos de 1 ms. Al truncar empatarían y el hito
// "Nuevo ciclo" podría quedar por debajo del evento que lo causa.
//
// Solución: segundos UTC (Date.parse de la parte sin fracción, con su desfase) + microsegundos de
// la fracción, comparados por separado. Acepta desfase '+HH:MM', '-HH:MM', '+HH' o 'Z', y fracción
// de 0 a 6 dígitos.

const RE_INSTANTE = /^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})(?:\.(\d{1,6}))?(Z|[+-]\d{2}(?::?\d{2})?)?$/

interface Instante {
  segundosUtc: number
  microsegundos: number
}

function parsearInstante(texto: string): Instante | null {
  const m = RE_INSTANTE.exec(texto.trim())
  if (!m) return null
  const [, fecha, hora, fraccion = '', desfaseRaw = 'Z'] = m
  // Normaliza el desfase a '+HH:MM' para Date.parse
  const desfase = desfaseRaw === 'Z'
    ? 'Z'
    : desfaseRaw.length === 3 ? `${desfaseRaw}:00` : desfaseRaw.replace(/^([+-]\d{2})(\d{2})$/, '$1:$2')
  const ms = Date.parse(`${fecha}T${hora}${desfase}`)
  if (Number.isNaN(ms)) return null
  return {
    segundosUtc:   ms / 1000,
    microsegundos: Number(fraccion.padEnd(6, '0')),
  }
}

// Negativo si a es anterior a b, positivo si es posterior, 0 si son el mismo instante.
// Si alguno no se puede interpretar, recurre a la comparación de texto (comportamiento anterior).
export function compararInstantes(a: string, b: string): number {
  const ia = parsearInstante(a)
  const ib = parsearInstante(b)
  if (!ia || !ib) return a.localeCompare(b)
  if (ia.segundosUtc !== ib.segundosUtc) return ia.segundosUtc - ib.segundosUtc
  return ia.microsegundos - ib.microsegundos
}
