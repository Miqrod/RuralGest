'use client'

import { useMemo, useState } from 'react'
import { motion } from 'framer-motion'
import { ChevronLeft, ChevronRight } from 'lucide-react'
import type { EventoEnHistorial } from '@/modules/ganadero/animales/application/queries/listarEventosDeAnimal'
import {
  categoriaDeEvento, categoriasPresentes, filtrarPorCategorias, paginar, TAMANOS_PAGINA,
} from '@/modules/ganadero/animales/domain/historialEventos'
import { getPaginationRange } from '@/components/data-table/DataTable'
import { formatFecha } from '@/lib/format'
import { cn } from '@/lib/utils'

// La etiqueta del badge es la categoría del evento (categoriaDeEvento, domain/historialEventos.ts):
// la misma que usa el filtro, para que badge y chip digan siempre lo mismo.

// Color de cada categoría: lo usan la etiqueta del evento y el chip del filtro cuando está activo,
// para que ambos se reconozcan a simple vista. Cada categoría tiene un color distinto; los de
// estado (entrada, salida, sanitario) usan los tokens de estado de la app.
const COLOR_CATEGORIA: Record<string, string> = {
  Entrada:      'bg-success-soft text-success',
  Salida:       'bg-alert-soft text-alert',
  Sanitario:    'bg-warning-soft text-warning',
  Reproductivo: 'bg-blue-50 text-blue-600 dark:bg-blue-950/50 dark:text-blue-300',
  Ubicación:    'bg-violet-50 text-violet-600 dark:bg-violet-950/50 dark:text-violet-300',
  Gestión:      'bg-teal-50 text-teal-700 dark:bg-teal-950/50 dark:text-teal-300',
}
const COLOR_SIN_CATEGORIA = 'bg-surface-alt text-ink-muted'

function colorCategoria(categoria: string): string {
  return COLOR_CATEGORIA[categoria] ?? COLOR_SIN_CATEGORIA
}

// Coletilla para CAMBIO_UBICACION automáticos: indica qué evento del ciclo de vida
// originó el movimiento. Se lee de metadata_json.contexto del evento.
const CONTEXTO_UBICACION_LABEL: Record<string, string> = {
  parto:  'nacimiento',  // desde la ficha de la cría, el contexto es su nacimiento, no el parto de la madre
  compra: 'compra',
  venta:  'venta',
  muerte: 'muerte',
}

// Descripción específica del evento (complementa al badge de categoría).
// Para movimientos (ENTRADA/SALIDA) la descripción viene del campo motivo.
// CAMBIO_TIPO_PRODUCTIVO: la descripción se compone en el renderer usando metadata_json.
const EVENTO_DESCRIPCION: Record<string, string> = {
  CUBRICION:              'Cubrición',
  CONFIRMACION_GESTACION: 'Confirmación gestación',
  PARTO:                  'Parto',
  DESTETE:                'Destete',
  ABORTO:                 'Aborto',
  MACHORRA:               'Machorra',
}

const container = {
  hidden: {},
  show: { transition: { staggerChildren: 0.07 } },
}

const item = {
  hidden: { opacity: 0, x: -6 },
  show:   { opacity: 1, x: 0, transition: { duration: 0.2 } },
}

const SEXO_SYMBOL: Record<string, string> = { macho: '♂', hembra: '♀' }

export function EventosList({ eventos }: { eventos: EventoEnHistorial[] }) {
  // Filtro por categoría (vacío = todas) y paginación, ambos en cliente: la ficha ya carga todos
  // los eventos del animal.
  const [categorias, setCategorias] = useState<Set<string>>(new Set())
  const [pagina, setPagina] = useState(1)
  const [tamano, setTamano] = useState<number>(TAMANOS_PAGINA[0])

  const disponibles = useMemo(() => categoriasPresentes(eventos), [eventos])
  const filtrados = useMemo(() => filtrarPorCategorias(eventos, categorias), [eventos, categorias])
  const pag = paginar(filtrados, pagina, tamano)

  function toggleCategoria(c: string) {
    setCategorias(prev => {
      const next = new Set(prev)
      if (next.has(c)) next.delete(c)
      else next.add(c)
      return next
    })
    setPagina(1)  // al cambiar el filtro se vuelve a la primera página
  }

  return (
    <div className="space-y-4">
      {/* Chips de filtro: solo si hay más de una categoría (con una sola no filtran nada) */}
      {disponibles.length > 1 && (
        <div className="flex flex-wrap gap-1.5">
          {disponibles.map(c => (
            <button
              key={c}
              type="button"
              onClick={() => toggleCategoria(c)}
              aria-pressed={categorias.has(c)}
              className={cn(
                'inline-flex items-center rounded-full px-3 py-1 text-xs font-medium border transition-colors duration-150 cursor-pointer',
                // Activo: mismo color que la etiqueta de los eventos de esa categoría.
                // En reposo: gris, como el resto de filtros de la app.
                categorias.has(c)
                  ? cn(colorCategoria(c), 'border-current/30')
                  : 'bg-surface-alt text-ink-muted hover:bg-surface-base border-divider/60',
              )}
            >
              {c}
            </button>
          ))}
        </div>
      )}

      {pag.total === 0 ? (
        <p className="text-sm text-ink-muted">No hay eventos de las categorías seleccionadas.</p>
      ) : (
    <motion.ol
      // key: al cambiar de página o de filtro se repite la animación de entrada de las filas
      key={`${pag.paginaActual}-${tamano}-${[...categorias].join(',')}`}
      variants={container}
      initial="hidden"
      animate="show"
      className="space-y-3"
    >
      {pag.elementos.map((evento) => {
        // Entrada virtual: opacidad reducida e itálica para diferenciarse de hechos reales.
        // Layout: Badge → fecha → CX pill → descripción
        if (evento.virtual) {
          return (
            <motion.li key={evento.id} variants={item} className="flex items-center gap-3 text-sm opacity-70">
              <span className={cn('inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-medium', colorCategoria('Reproductivo'))}>
                Reproductivo
              </span>
              <span className="text-xs text-ink-muted/60">{formatFecha(evento.fecha)}</span>
              <span
                title={`Ciclo reproductivo ${evento.ciclo_numero}`}
                className="inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium bg-success-soft text-success cursor-default"
              >
                C{evento.ciclo_numero}
              </span>
              <span className="text-ink-muted/60">Nuevo ciclo · Vacía</span>
            </motion.li>
          )
        }

        const badgeLabel  = categoriaDeEvento(evento)
        const badgeClass  = colorCategoria(badgeLabel)
        // Descripción del evento: varía según el código
        const descripcion = evento.tipo_codigo === 'PARTO' && evento.rol === 'cria'
          ? 'Nacimiento'
          : evento.tipo_codigo === 'CAMBIO_TIPO_PRODUCTIVO'
            ? `Cambio productivo: ${String(evento.metadata_json?.tipo_nuevo ?? '—')}`
            : evento.tipo_codigo === 'CAMBIO_UBICACION'
              ? evento.ubicacion_origen_nombre && evento.ubicacion_destino_nombre
                ? `${evento.ubicacion_origen_nombre} → ${evento.ubicacion_destino_nombre}`
                : evento.ubicacion_origen_nombre
                  ? `${evento.ubicacion_origen_nombre} → (Baja)`
                  : evento.ubicacion_destino_nombre
                    ? `(Alta) → ${evento.ubicacion_destino_nombre}`
                    : null
              : EVENTO_DESCRIPCION[evento.tipo_codigo] ?? evento.motivo

        // Etiqueta de ciclo solo para eventos con badge Reproductivo.
        // CAMBIO_TIPO_PRODUCTIVO tiene badge Gestión y puede tener ciclo_numero;
        // mostrarlo junto a un evento de gestión genera confusión semántica.
        const cicloLabel = evento.ciclo_numero !== null && badgeLabel === 'Reproductivo'
          ? `C${evento.ciclo_numero}`
          : null

        // Para DESTETE cuando este animal es la madre: mostrar crías destetadas con ♂/♀
        const criasLabel = evento.tipo_codigo === 'DESTETE' && evento.rol === 'madre' && evento.crias_destetadas.length > 0
          ? evento.crias_destetadas.map(c => {
              const sexo  = c.sexo ? (SEXO_SYMBOL[c.sexo] ?? null) : null
              const base  = c.crotal ?? c.nombre ?? 'sin crotal'
              return sexo ? `${sexo} - ${base}` : base
            }).join(', ')
          : null

        // Layout: Badge → fecha → [CX pill si reproductivo] → descripción → [crías] → hash
        return (
          <motion.li key={evento.id} variants={item} className="flex items-center gap-3 text-sm">
            <span className={`inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-medium ${badgeClass}`}>
              {badgeLabel}
            </span>
            <span className="text-xs text-ink-muted/60">{formatFecha(evento.fecha)}</span>
            {cicloLabel && (
              <span
                title={`Ciclo reproductivo ${evento.ciclo_numero}`}
                className="inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium bg-surface-alt text-ink-muted cursor-default"
              >
                {cicloLabel}
              </span>
            )}
            {descripcion && (
              <span className="text-ink-muted capitalize">{descripcion}</span>
            )}
            {/* Contexto del CAMBIO_UBICACION automático: parto, compra, venta o muerte */}
            {evento.tipo_codigo === 'CAMBIO_UBICACION' && !!evento.metadata_json?.contexto && (
              <span className="text-xs text-ink-muted">
                ({CONTEXTO_UBICACION_LABEL[String(evento.metadata_json.contexto)] ?? String(evento.metadata_json.contexto)})
              </span>
            )}
            {/* Causa del destete implícito desde la ficha de la cría: madre vendida/muerta */}
            {evento.tipo_codigo === 'DESTETE' && evento.rol !== 'madre' && !!evento.metadata_json?.cierre_por_salida_madre && (
              <span className="text-xs text-ink-muted">
                ({evento.metadata_json.cierre_por_salida_madre === 'muerte' ? 'muerte madre' : 'venta madre'})
              </span>
            )}
            {/* Causa del destete implícito desde la ficha de la madre: cría vendida/muerta */}
            {evento.tipo_codigo === 'DESTETE' && evento.rol === 'madre' && !!evento.metadata_json?.cierre_por_salida_cria && (
              <span className="text-xs text-ink-muted">
                ({evento.metadata_json.cierre_por_salida_cria === 'muerte' ? 'muerte cría' : 'venta cría'})
              </span>
            )}
            {criasLabel && (
              <span className="text-ink-muted">{criasLabel}</span>
            )}
            <span className="ml-auto font-mono text-xs text-ink-muted" title={evento.id}>
              #{evento.id.slice(0, 8)}
            </span>
          </motion.li>
        )
      })}
    </motion.ol>
      )}

      {/* Pie de paginación: mismo estilo que el de DataTable. Solo si hay más de una página posible. */}
      {pag.total > TAMANOS_PAGINA[0] && (
        <div className="flex items-center justify-between pt-3 border-t border-divider/40">
          <div className="flex items-center gap-3">
            <div className="flex items-center gap-1.5">
              <span className="text-xs text-ink-muted dark:text-ink">Filas</span>
              <select
                value={tamano}
                onChange={(e) => { setTamano(Number(e.target.value)); setPagina(1) }}
                className="rounded-md border border-divider bg-canvas px-2 py-0.5 text-xs font-medium text-ink cursor-pointer focus:outline-none focus:ring-1 focus:ring-world/50"
              >
                {TAMANOS_PAGINA.map(n => <option key={n} value={n}>{n}</option>)}
              </select>
            </div>
            <span className="text-xs text-ink-muted dark:text-ink font-medium">
              Mostrando {pag.desde}–{pag.hasta} de {pag.total}
            </span>
          </div>
          <div className="flex items-center gap-1">
            <button
              type="button"
              onClick={() => setPagina(pag.paginaActual - 1)}
              disabled={pag.paginaActual <= 1}
              aria-label="Página anterior"
              className="w-8 h-8 flex items-center justify-center rounded-lg text-ink-muted dark:text-ink hover:bg-surface-alt transition-colors disabled:opacity-40 disabled:cursor-not-allowed cursor-pointer"
            >
              <ChevronLeft className="w-4 h-4" />
            </button>
            {getPaginationRange(pag.paginaActual, pag.totalPaginas).map((p, i) =>
              p === '...' ? (
                <span key={`elipsis-${i}`} className="text-ink-muted dark:text-ink px-1 text-xs">...</span>
              ) : (
                <button
                  key={p}
                  type="button"
                  onClick={() => setPagina(p)}
                  className={cn(
                    'w-8 h-8 flex items-center justify-center rounded-lg text-xs font-bold transition-colors cursor-pointer',
                    p === pag.paginaActual ? 'bg-world text-white shadow-sm' : 'text-ink-muted dark:text-ink hover:bg-surface-alt',
                  )}
                >
                  {p}
                </button>
              ),
            )}
            <button
              type="button"
              onClick={() => setPagina(pag.paginaActual + 1)}
              disabled={pag.paginaActual >= pag.totalPaginas}
              aria-label="Página siguiente"
              className="w-8 h-8 flex items-center justify-center rounded-lg text-ink-muted dark:text-ink hover:bg-surface-alt transition-colors disabled:opacity-40 disabled:cursor-not-allowed cursor-pointer"
            >
              <ChevronRight className="w-4 h-4" />
            </button>
          </div>
        </div>
      )}
    </div>
  )
}
