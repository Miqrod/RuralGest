'use client'

import { useState } from 'react'
import { History, Pencil } from 'lucide-react'
import { toast } from 'sonner'

import { Button } from '@/components/ui/button'
import { Tooltip, TooltipContent, TooltipProvider, TooltipTrigger } from '@/components/ui/tooltip'
import { DrawerDatosAnimal, type PestanaDatos } from './DrawerDatosAnimal'
import type { ContextoEdicionAnimal } from '@/modules/ganadero/animales/application/queries/getContextoEdicion'
import type { ModificacionPresentada } from '@/modules/ganadero/animales/domain/historicoModificaciones'
import type { RazaOption } from '@/modules/ganadero/animales/application/queries/listarRazas'

export type DatosEdicionAnimal = ContextoEdicionAnimal & {
  razas:     RazaOption[]
  historico: ModificacionPresentada[]
}

// Acciones "Editar datos" e "Histórico de cambios" de la ficha (PRD016). Ambas abren el mismo
// drawer, cada una en su pestaña. No hay sección fija en la ficha: los cambios serán pocos y la
// historia del animal la cuenta el historial de eventos.
//
// Los datos (valores actuales, dependencias, razas, histórico) se cargan al abrir, con la server
// action que inyecta la página: siempre frescos y sin coste para quien solo consulta la ficha.
// Disponible también para animales vendidos o muertos: siguen las mismas reglas.
export function AccionesDatosAnimal({
  animalId,
  fetchDatos,
}: {
  animalId:   string
  fetchDatos: () => Promise<DatosEdicionAnimal>
}) {
  const [datos,   setDatos]   = useState<DatosEdicionAnimal | null>(null)
  const [open,    setOpen]    = useState(false)
  const [pestana, setPestana] = useState<PestanaDatos>('editar')
  const [loading, setLoading] = useState(false)

  async function abrir(p: PestanaDatos) {
    setPestana(p)
    setLoading(true)
    try {
      setDatos(await fetchDatos())
      setOpen(true)
    } catch {
      toast.error('No se han podido cargar los datos del animal')
    } finally {
      setLoading(false)
    }
  }

  // Colores del mundo activo (bg-world-soft / text-world): en vacuno, granate claro de fondo
  // (el de la cabecera de la ficha) y granate fuerte en el pictograma. En la ficha de porcino se
  // aplicarán sus colores sin tocar este componente (data-world, styles/globals.css).
  // Mismo formato que el botón de cambiar el tipo productivo: fondo plano, bordes redondeados y
  // sombra; tamaño proporcionado al título de la página. Al pasar el ratón, el fondo se oscurece
  // ligeramente y la sombra crece, como en ese botón.
  const estiloBoton =
    'size-8 rounded-md bg-world-soft text-world border border-world/15 shadow-sm transition-all hover:bg-world/20 hover:text-world hover:shadow'

  const acciones = [
    { pestana: 'editar' as const,    icono: Pencil,  texto: 'Editar datos del animal' },
    { pestana: 'historico' as const, icono: History, texto: 'Ver histórico de cambios' },
  ]

  return (
    <>
      <TooltipProvider>
        <div className="flex items-center gap-2">
          {acciones.map(({ pestana: p, icono: Icono, texto }) => (
            <Tooltip key={p}>
              <TooltipTrigger
                render={
                  <Button
                    variant="ghost"
                    size="icon"
                    aria-label={texto}
                    className={estiloBoton}
                    disabled={loading}
                    onClick={() => abrir(p)}
                  />
                }
              >
                <Icono className="size-4" />
              </TooltipTrigger>
              <TooltipContent side="bottom">{texto}</TooltipContent>
            </Tooltip>
          ))}
        </div>
      </TooltipProvider>

      {datos && (
        <DrawerDatosAnimal
          animalId={animalId}
          contexto={datos.contexto}
          datos={datos.datos}
          razas={datos.razas}
          razaActual={datos.razaActual}
          historico={datos.historico}
          pestana={pestana}
          onPestana={setPestana}
          open={open}
          onOpenChange={setOpen}
        />
      )}
    </>
  )
}
