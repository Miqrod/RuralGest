import type { ReactNode } from 'react'
import Link from 'next/link'
import { FichaSection } from './FichaSection'
import { format } from 'date-fns'
import { formatFecha } from '@/lib/format'
import { calcularEdad } from '@/modules/ganadero/animales/domain/rules'
import type { AnimalDetail } from '@/modules/ganadero/animales/application/queries/getAnimalDetail'

const ORIGEN_LABEL: Record<string, string> = {
  interno: 'Nacido en la explotación',
  compra:  'Compra externa',
}

function FilaDato({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-center justify-between gap-4 py-2.5 border-b border-divider last:border-0">
      <span className="text-sm text-ink-muted shrink-0">{label}</span>
      <span className="text-sm text-ink text-right">{children}</span>
    </div>
  )
}

function ProgenitorLink({ id, crotal }: { id: string; crotal: string | null }) {
  const label = crotal ?? `#${id.slice(0, 8)}`
  return (
    <Link
      href={`/vacuno/animales/${id}`}
      className="text-world hover:underline underline-offset-2"
    >
      {label}
    </Link>
  )
}

export function SeccionOrigen({ animal }: { animal: AnimalDetail }) {
  const fecha = animal.fecha_nacimiento ?? animal.fecha_nacimiento_estimada
  const esEstimada = !animal.fecha_nacimiento && !!animal.fecha_nacimiento_estimada
  // Un animal vendido o muerto deja de cumplir años: su edad se calcula hasta la fecha de salida.
  // format (no toISOString) para que "hoy" sea el día local y no el UTC.
  const haSalido = animal.estado_vital !== 'vivo' && !!animal.fecha_salida
  const hasta = haSalido ? animal.fecha_salida! : format(new Date(), 'yyyy-MM-dd')

  return (
    <FichaSection title="Origen">
      <FilaDato label="Procedencia">
        {ORIGEN_LABEL[animal.origen] ?? animal.origen}
      </FilaDato>

      {fecha && (
        <FilaDato label={esEstimada ? 'F. nac. estimada' : 'F. nac. real'}>
          {formatFecha(fecha)}
        </FilaDato>
      )}

      {/* Edad en su propia fila: con la coletilla "a la salida" no cabía junto a la fecha */}
      {fecha && (
        <FilaDato label="Edad">
          {calcularEdad(fecha, hasta)}
          {haSalido && <span className="text-ink-muted ml-1.5">(a la salida)</span>}
        </FilaDato>
      )}

      <FilaDato label="Madre">
        {animal.madre_id
          ? <ProgenitorLink id={animal.madre_id} crotal={animal.madre_crotal} />
          : <span className="text-ink-muted">Desconocida</span>
        }
      </FilaDato>

      <FilaDato label="Padre">
        {animal.padre_id
          ? <ProgenitorLink id={animal.padre_id} crotal={animal.padre_crotal} />
          : <span className="text-ink-muted">Desconocido</span>
        }
      </FilaDato>
    </FichaSection>
  )
}
