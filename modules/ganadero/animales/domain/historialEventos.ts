// ─── Historial de eventos de la ficha: categorías, filtro y paginación ────────
//
// Reglas puras (sin React ni Supabase) para el historial de la ficha del animal. Todos los eventos
// del animal ya se cargan para la ficha, así que el filtro y la paginación se hacen en el cliente.

// Categoría visible de cada tipo de evento. Es la etiqueta del badge del historial y la base del
// filtro. Los eventos reproductivos comparten "Reproductivo"; los movimientos usan su nombre.
export const CATEGORIA_EVENTO: Record<string, string> = {
  ENTRADA:                'Entrada',
  SALIDA:                 'Salida',
  SANITARIO:              'Sanitario',
  CUBRICION:              'Reproductivo',
  CONFIRMACION_GESTACION: 'Reproductivo',
  PARTO:                  'Reproductivo',
  DESTETE:                'Reproductivo',
  ABORTO:                 'Reproductivo',
  MACHORRA:               'Reproductivo',
  CAMBIO_TIPO_PRODUCTIVO: 'Gestión',
  CAMBIO_UBICACION:       'Ubicación',
}

// Orden fijo de los chips del filtro: el ciclo de vida del animal primero.
const ORDEN_CATEGORIAS = ['Entrada', 'Reproductivo', 'Ubicación', 'Gestión', 'Sanitario', 'Salida']

export const TAMANOS_PAGINA = [10, 20, 50] as const

// Estructural (no EventoEnHistorial) para no acoplar el dominio a la capa de queries.
interface EventoClasificable {
  virtual:     boolean
  tipo_codigo: string
  tipo_label?: string
}

// Categoría de un evento. El hito virtual "Nuevo ciclo" es reproductivo. Un tipo sin categoría
// conocida usa su etiqueta de catálogo, para que nunca quede fuera del filtro.
export function categoriaDeEvento(evento: EventoClasificable): string {
  if (evento.virtual) return 'Reproductivo'
  return CATEGORIA_EVENTO[evento.tipo_codigo] ?? evento.tipo_label ?? 'Otros'
}

// Categorías presentes en los eventos del animal, en el orden de los chips. Solo se ofrecen las
// que tienen algún evento: un chip que no filtra nada solo añade ruido.
export function categoriasPresentes(eventos: EventoClasificable[]): string[] {
  const presentes = new Set(eventos.map(categoriaDeEvento))
  const conocidas = ORDEN_CATEGORIAS.filter(c => presentes.has(c))
  const otras = [...presentes].filter(c => !ORDEN_CATEGORIAS.includes(c)).sort()
  return [...conocidas, ...otras]
}

// Filtra por categorías seleccionadas. Sin ninguna seleccionada se muestran todas (no hay filtro):
// es el estado inicial y evita un historial vacío "por error".
export function filtrarPorCategorias<T extends EventoClasificable>(eventos: T[], seleccionadas: Set<string>): T[] {
  if (seleccionadas.size === 0) return eventos
  return eventos.filter(e => seleccionadas.has(categoriaDeEvento(e)))
}

export interface Pagina<T> {
  elementos:     T[]
  paginaActual:  number   // 1-based, ajustada al rango válido
  totalPaginas:  number   // al menos 1
  desde:         number   // posición (1-based) del primer elemento; 0 si no hay elementos
  hasta:         number
  total:         number
}

// Devuelve la página pedida. Si la página ya no existe (p.ej. tras filtrar), se ajusta a la última.
export function paginar<T>(elementos: T[], pagina: number, tamano: number): Pagina<T> {
  const total = elementos.length
  const totalPaginas = Math.max(1, Math.ceil(total / tamano))
  const paginaActual = Math.min(Math.max(1, pagina), totalPaginas)
  const inicio = (paginaActual - 1) * tamano
  const trozo = elementos.slice(inicio, inicio + tamano)
  return {
    elementos: trozo,
    paginaActual,
    totalPaginas,
    desde: total === 0 ? 0 : inicio + 1,
    hasta: inicio + trozo.length,
    total,
  }
}
