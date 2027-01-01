import { notFound } from 'next/navigation'
import Link from 'next/link'
import { PageContainer } from '@/components/layout/PageContainer'
import { getAnimalDetail } from '@/modules/ganadero/animales/application/queries/getAnimalDetail'
import { getMachosDisponibles } from '@/modules/ganadero/animales/application/queries/getMachosDisponibles'
import { getFechaMinimaSalida } from '@/modules/ganadero/animales/application/queries/getFechaMinimaSalida'
import { getTiposProductivosDisponibles } from '@/modules/ganadero/animales/application/queries/listarTiposProductivos'
import { AnimalHeader } from '@/modules/ganadero/animales/ui/ficha/AnimalHeader'
import { SeccionEstados } from '@/modules/ganadero/animales/ui/ficha/SeccionEstados'
import { SeccionOrigen } from '@/modules/ganadero/animales/ui/ficha/SeccionOrigen'
import { SeccionAcciones } from '@/modules/ganadero/animales/ui/ficha/SeccionAcciones'
import { SeccionEventos } from '@/modules/ganadero/animales/ui/ficha/SeccionEventos'
import { SeccionUsoProductivo } from '@/modules/ganadero/animales/ui/ficha/SeccionUsoProductivo'
import { AccionIdentificar } from '@/modules/ganadero/animales/ui/identificacion/AccionIdentificar'
import { AccionesDatosAnimal } from '@/modules/ganadero/animales/ui/ficha/AccionesDatosAnimal'
import { DatosAnimalProvider } from '@/modules/ganadero/animales/ui/ficha/DatosAnimalProvider'
import { getContextoEdicion } from '@/modules/ganadero/animales/application/queries/getContextoEdicion'
import { getHistoricoModificaciones } from '@/modules/ganadero/animales/application/queries/getHistoricoModificaciones'
import { listarRazas } from '@/modules/ganadero/animales/application/queries/listarRazas'
import { SeccionHistorialReproductivo } from '@/modules/ganadero/reproductivo/ui/SeccionHistorialReproductivo'
import { SeccionCriasDependientes } from '@/modules/ganadero/reproductivo/ui/SeccionCriasDependientes'
import { getCicloAbiertoParaFicha } from '@/modules/ganadero/reproductivo/application/queries/getCicloAbiertoParaFicha'
import { getCriasParaDestete } from '@/modules/ganadero/reproductivo/application/queries/getCriasParaDestete'
import { tieneCiclosReproductivos } from '@/modules/ganadero/reproductivo/application/queries/tieneCiclosReproductivos'
import { getAvailableActions } from '@/modules/ganadero/animales/domain/availableActions'
import { listarDestinosReubicacion } from '@/modules/ganadero/instalaciones/application/queries/listarDestinosReubicacion'
import { getHistorialUbicacionesAnimal } from '@/modules/ganadero/instalaciones/application/queries/getHistorialUbicacionesAnimal'
import { getParametrizacion } from '@/modules/ganadero/shared/application/getParametrizacion'
import { CODIGO_UMBRAL_REVISION, umbralRevisionDesdeParametro } from '@/modules/ganadero/reproductivo/application/queries/getRevisionReproductiva'
import { AnimatedPageContent } from './AnimatedPageContent'

interface Props {
  params: Promise<{ id: string }>
}

export default async function AnimalDetailPage({ params }: Props) {
  const { id } = await params
  const animal = await getAnimalDetail(id)

  if (!animal) notFound()

  const [machos, cicloAbierto, criasElegibles, tiposDisponibles, tieneHistorial, destinos, umbralParam, fechaMinSalida] = await Promise.all([
    animal.es_reproductora ? getMachosDisponibles(animal.especie) : Promise.resolve([]),
    // Fetch del ciclo siempre que el animal tenga módulo reproductivo activo (estado != null).
    // Un animal con es_reproductora=false puede tener ciclo abierto si fue retirada de
    // reproducción durante un ciclo en curso — ese ciclo debe poder completarse.
    // Incluye fechaUltimoEvento en la misma query para evitar una segunda consulta serial.
    animal.estado_reproductivo !== null
      ? getCicloAbiertoParaFicha(animal.id)
      : Promise.resolve(null),
    // Crías elegibles para destete: independiente de es_reproductora.
    // La query filtra tipo_productivo='Cría' + estado_vinculo_materno='activo'; devuelve []
    // si no hay crías, por lo que es seguro llamarla siempre.
    getCriasParaDestete(animal.id),
    // Tipos disponibles para el drawer de cambio. Solo tiene sentido para animales vivos;
    // en vendidos/muertos el drawer no se monta, pero pasamos [] por coherencia.
    animal.estado_vital === 'vivo'
      ? getTiposProductivosDisponibles(animal.especie, animal.sexo)
      : Promise.resolve([]),
    // Necesario para mostrar el carrusel incluso cuando estado_reproductivo=null
    // (animal que dejó de ser reproductora pero tiene historial de ciclos).
    tieneCiclosReproductivos(animal.id),
    // Destinos disponibles para reubicación desde la ficha individual.
    animal.estado_vital === 'vivo' ? listarDestinosReubicacion() : Promise.resolve([]),
    // Umbral para revisión reproductiva: solo necesario si el animal puede estar en revisión.
    animal.es_reproductora && animal.estado_reproductivo !== null
      ? getParametrizacion(CODIGO_UMBRAL_REVISION, animal.especie)
      : Promise.resolve(null),
    // Fecha mínima de la salida (último hecho registrado del animal): solo para animales vivos,
    // que son los únicos que pueden salir. Limita el selector de fecha del formulario de salida.
    animal.estado_vital === 'vivo' ? getFechaMinimaSalida(animal.id) : Promise.resolve(null),
  ])

  const fechaUltimoEvento = cicloAbierto?.fechaUltimoEvento ?? null

  // Revisión reproductiva: animal con ciclo abierto que supera el umbral de días sin gestar
  const diasEnCiclo = (() => {
    if (!cicloAbierto) return 0
    const hoy = new Date(); hoy.setHours(0, 0, 0, 0)
    const inicio = new Date(cicloAbierto.fecha_inicio); inicio.setHours(0, 0, 0, 0)
    return Math.floor((hoy.getTime() - inicio.getTime()) / 86_400_000)
  })()
  // Umbral de la especie del animal; sin umbral (null) no se sugiere revisión.
  // Misma regla que el listado de revisión (umbralRevisionDesdeParametro).
  const umbralRevision = umbralRevisionDesdeParametro(umbralParam)
  const enRevisionReproductiva =
    cicloAbierto !== null &&
    (animal.estado_reproductivo === 'vacia' || animal.estado_reproductivo === 'cubierta') &&
    umbralRevision !== null &&
    diasEnCiclo > umbralRevision

  const acciones = getAvailableActions({
    estadoVital:         animal.estado_vital,
    estadoReproductivo:  animal.estado_reproductivo,
    tieneCicloAbierto:   cicloAbierto !== null,
    esReproductora:      animal.es_reproductora,
    tieneCriasElegibles: criasElegibles.length > 0,
  })

  // Server action inline — fetch lazy del historial de ubicaciones del animal.
  // Se pasa al cliente como prop y solo se ejecuta cuando el usuario abre el drawer.
  async function fetchHistorialUbicacion() {
    'use server'
    return getHistorialUbicacionesAnimal(id)
  }

  // Server action inline — datos del drawer "Datos del animal" (PRD016): valores actuales,
  // dependencias que bloquean campos, razas e histórico. Se ejecuta al abrir el drawer.
  const especie = animal.especie
  async function fetchDatosEdicion() {
    'use server'
    const [contexto, historico, razas] = await Promise.all([
      getContextoEdicion(id),
      getHistoricoModificaciones(id),
      listarRazas(especie),
    ])
    return { ...contexto, historico, razas }
  }

  return (
    <PageContainer>
      {/* Drawer "Datos del animal" compartido: lo abren los botones del título y, cuando faltan
          datos, el cambio de tipo productivo ("Completar datos"). */}
      <DatosAnimalProvider animalId={animal.id} fetchDatos={fetchDatosEdicion}>
      <div className="flex items-center justify-between mb-6">
        {/* Título + acciones sobre los datos generales del animal (PRD016) */}
        <div className="flex items-center gap-5">
          <h1 className="text-2xl font-bold text-world">Ficha detalle animal</h1>
          <AccionesDatosAnimal />
        </div>
        <Link
          href="/vacuno/animales"
          className="inline-flex items-center gap-1 text-sm text-ink-muted hover:text-ink transition-colors"
        >
          ← Volver a animales
        </Link>
      </div>
      <AnimatedPageContent>
        <AnimalHeader animal={animal} fetchHistorial={fetchHistorialUbicacion} />
        {/* Identificación desde la propia ficha. Necesaria para crías ya destetadas:
            desaparecen de "Crías con vínculo activo" de la madre, que era la única vía.
            Se monta para todo animal sujeto al workflow (no solo 'pendiente') para que el
            banner de éxito del drawer siga visible tras el refresh; el aviso amarillo
            solo se muestra cuando está pendiente. */}
        {animal.estado_identificacion !== null && (
          <AccionIdentificar
            animalId={animal.id}
            crotal={animal.crotal}
            sexo={animal.sexo}
            estado_identificacion={animal.estado_identificacion}
            fecha_nacimiento={animal.fecha_nacimiento}
            madre_crotal={animal.madre_crotal}
            padre_crotal={animal.padre_crotal}
            raza_nombre={animal.raza_nombre}
            estado_vital={animal.estado_vital}
          />
        )}
        <SeccionAcciones
          animalId={animal.id}
          crotal={animal.crotal}
          nombre={animal.nombre}
          estadoVital={animal.estado_vital}
          esReproductora={animal.es_reproductora}
          estadoReproductivo={animal.estado_reproductivo}
          tieneCicloAbierto={cicloAbierto !== null}
          machos={machos}
          criasElegibles={criasElegibles}
          fechaUltimoEvento={fechaUltimoEvento}
          ubicacionActualId={animal.ubicacion_actual_id}
          ubicacionActualNombre={animal.ubicacion_actual_nombre}
          fechaUltimoMovimiento={animal.fecha_ultimo_cambio_ubicacion}
          destinos={destinos}
          diasEnCiclo={cicloAbierto ? diasEnCiclo : undefined}
          umbralRevisionDias={umbralRevision}
          fechaMinimaSalida={fechaMinSalida}
          fechaNacimiento={animal.fecha_nacimiento}
          fechaNacimientoEstimada={animal.fecha_nacimiento_estimada}
          fechaEntrada={animal.fecha_entrada}
        />
        {(animal.estado_reproductivo !== null || tieneHistorial) ? (
          <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4 items-start">
            <div className="flex flex-col gap-4 md:col-span-2 lg:col-span-1">
              <SeccionHistorialReproductivo
                animalId={animal.id}
                animalNombre={animal.nombre}
                madreCrotal={animal.crotal}
                fechaPrevistaParto={animal.fecha_prevista_parto}
                estadoVital={animal.estado_vital}
                fechaSalida={animal.fecha_salida}
                canMachorra={acciones.has('machorra')}
                enRevisionReproductiva={enRevisionReproductiva}
                diasEnCiclo={diasEnCiclo}
              />
              <SeccionCriasDependientes
                animalId={animal.id}
                madreCrotal={animal.crotal}
              />
            </div>
            <div className="flex flex-col gap-4">
              <SeccionUsoProductivo animal={animal} tiposDisponibles={tiposDisponibles} />
              <SeccionEstados animal={animal} numCriasActivas={criasElegibles.length} />
            </div>
            <SeccionOrigen animal={animal} />
          </div>
        ) : (
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div className="flex flex-col gap-4">
              <SeccionUsoProductivo animal={animal} tiposDisponibles={tiposDisponibles} />
              <SeccionEstados animal={animal} numCriasActivas={criasElegibles.length} />
            </div>
            <SeccionOrigen animal={animal} />
          </div>
        )}
        <SeccionEventos animalId={animal.id} />
      </AnimatedPageContent>
      </DatosAnimalProvider>
    </PageContainer>
  )
}
