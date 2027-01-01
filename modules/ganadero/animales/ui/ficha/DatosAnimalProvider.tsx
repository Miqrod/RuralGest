'use client'

import { createContext, useContext, useState } from 'react'
import { toast } from 'sonner'

import { DrawerDatosAnimal, type PestanaDatos } from './DrawerDatosAnimal'
import type { ContextoEdicionAnimal } from '@/modules/ganadero/animales/application/queries/getContextoEdicion'
import type { ModificacionPresentada } from '@/modules/ganadero/animales/domain/historicoModificaciones'
import type { RazaOption } from '@/modules/ganadero/animales/application/queries/listarRazas'

export type DatosEdicionAnimal = ContextoEdicionAnimal & {
  razas:     RazaOption[]
  historico: ModificacionPresentada[]
}

interface DatosAnimalContexto {
  // Abre el drawer "Datos del animal" en la pestaña indicada (por defecto, edición).
  // trasOtroDrawer: se abre justo después de cerrar otro drawer; ver abrir().
  abrir:    (pestana?: PestanaDatos, opciones?: { trasOtroDrawer?: boolean }) => void
  cargando: boolean
}

const Contexto = createContext<DatosAnimalContexto | null>(null)

// Pausa entre el cierre de un drawer y la entrada de este: el cierre dura 200 ms, así que queda
// un breve momento sin drawer antes de que entre el siguiente.
const PAUSA_TRAS_OTRO_DRAWER_MS = 450

// Drawer "Datos del animal" compartido por toda la ficha (PRD016). Lo abren los botones del
// título (AccionesDatosAnimal) y también otros flujos que necesitan datos que faltan, como el
// cambio de tipo productivo ("Completar datos", entrega B). Vive aquí, y no en cada botón, para
// que haya un único drawer y una única carga de datos.
//
// Los datos (valores actuales, dependencias, razas, histórico) se cargan al abrir, con la server
// action que inyecta la página: siempre frescos y sin coste para quien solo consulta la ficha.
export function DatosAnimalProvider({
  animalId,
  fetchDatos,
  children,
}: {
  animalId:   string
  fetchDatos: () => Promise<DatosEdicionAnimal>
  children:   React.ReactNode
}) {
  const [datos,    setDatos]    = useState<DatosEdicionAnimal | null>(null)
  const [open,     setOpen]     = useState(false)
  const [pestana,  setPestana]  = useState<PestanaDatos>('editar')
  const [cargando, setCargando] = useState(false)
  const [entradaSuave, setEntradaSuave] = useState(false)

  // Si viene de otro drawer, la carga de datos y la pausa corren a la vez: se espera lo que tarde
  // más, y la entrada es más lenta. Así la transición entre los dos no resulta brusca.
  async function abrir(p: PestanaDatos = 'editar', { trasOtroDrawer = false } = {}) {
    setPestana(p)
    setEntradaSuave(trasOtroDrawer)
    setCargando(true)
    try {
      const pausa = new Promise((r) => setTimeout(r, trasOtroDrawer ? PAUSA_TRAS_OTRO_DRAWER_MS : 0))
      const [nuevos] = await Promise.all([fetchDatos(), pausa])
      setDatos(nuevos)
      setOpen(true)
    } catch {
      toast.error('No se han podido cargar los datos del animal')
    } finally {
      setCargando(false)
    }
  }

  return (
    <Contexto.Provider value={{ abrir, cargando }}>
      {children}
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
          entradaSuave={entradaSuave}
        />
      )}
    </Contexto.Provider>
  )
}

// Acceso al drawer "Datos del animal" desde cualquier componente de la ficha.
export function useDatosAnimal(): DatosAnimalContexto {
  const ctx = useContext(Contexto)
  if (!ctx) throw new Error('useDatosAnimal debe usarse dentro de DatosAnimalProvider')
  return ctx
}
