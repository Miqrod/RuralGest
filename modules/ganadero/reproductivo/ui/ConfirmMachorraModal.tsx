'use client'

import { useState } from 'react'
import { Button } from '@/components/ui/button'
import {
  Dialog,
  DialogContent,
  DialogHeader,
  DialogTitle,
  DialogFooter,
} from '@/components/ui/dialog'
import { submitRegistrarMachorra } from '@/app/(main)/vacuno/animales/[id]/actions'
import { formatFechaLarga } from '@/lib/format'
import { evaluarMachorraFrenteUmbral } from '@/modules/ganadero/reproductivo/domain/rules'

interface Props {
  open:      boolean
  onClose:   () => void
  animalId:  string
  crotal?:   string | null
  nombre?:   string | null
  // Días desde el inicio del ciclo actual y umbral de revisión de la especie (null = sin umbral).
  // Se informan desde el panel de acciones, donde la Machorra puede registrarse antes del umbral:
  // el modal muestra los días y, si no se ha superado el umbral, avisa y pide confirmación.
  // Sin diasEnCiclo (carrusel, que solo aparece con el umbral superado) el modal no cambia.
  diasEnCiclo?:        number
  umbralRevisionDias?: number | null
  onSuccess: () => void
}

export function ConfirmMachorraModal({ open, onClose, animalId, crotal, nombre, diasEnCiclo, umbralRevisionDias, onSuccess }: Props) {
  const [isSubmitting, setIsSubmitting] = useState(false)
  const [serverError,  setServerError]  = useState<string | null>(null)
  // Confirmación explícita, solo necesaria si la hembra aún no ha superado el umbral
  const [confirmadoAntesUmbral, setConfirmadoAntesUmbral] = useState(false)

  // La fecha se genera en el momento de renderizar el modal, igual que lo hará el RPC.
  // Se muestra para que el usuario sepa qué fecha quedará registrada.
  const fechaHoy = formatFechaLarga(new Date())

  const animalLabel = nombre && crotal
    ? `${nombre} (crotal: ${crotal})`
    : nombre ?? crotal ?? animalId

  const situacion = diasEnCiclo === undefined
    ? null
    : evaluarMachorraFrenteUmbral(diasEnCiclo, umbralRevisionDias ?? null)
  const requiereConfirmacion = situacion === 'antes_del_umbral'

  async function handleConfirm() {
    setIsSubmitting(true)
    setServerError(null)

    const result = await submitRegistrarMachorra(animalId)

    setIsSubmitting(false)

    if (result?.error) {
      setServerError(result.error)
      return
    }
    setConfirmadoAntesUmbral(false)
    onSuccess()
  }

  // Al cerrar se descarta la confirmación: cada apertura debe confirmarse de nuevo
  function cerrar() {
    setServerError(null)
    setConfirmadoAntesUmbral(false)
    onClose()
  }

  function handleOpenChange(nextOpen: boolean) {
    if (!nextOpen && !isSubmitting) cerrar()
  }

  return (
    <Dialog open={open} onOpenChange={handleOpenChange}>
      <DialogContent showCloseButton={false} className="ring-warning/40">
        <DialogHeader>
          <DialogTitle>¿Marcar como machorra?</DialogTitle>
        </DialogHeader>

        <div className="space-y-3 text-sm text-ink">
          <p>Se registrará que esta oportunidad reproductiva no ha dado resultado para:</p>
          <ul className="space-y-1 text-ink-muted pl-1">
            <li>Animal: <span className="text-ink font-medium">{animalLabel}</span></li>
            <li>Fecha: <span className="text-ink">{fechaHoy}</span></li>
            {diasEnCiclo !== undefined && (
              <li>Días en el ciclo actual: <span className="text-ink font-medium">{diasEnCiclo}</span></li>
            )}
          </ul>

          {/* Antes del umbral de revisión: puede ser un error. El aviso y su confirmación
              obligatoria van juntos en el mismo recuadro, para que se lean como una unidad. */}
          {requiereConfirmacion && (
            <div className="space-y-3 text-sm text-warning bg-warning-soft rounded-md px-3 py-2.5">
              <p>
                La hembra todavía no ha superado el umbral de revisión reproductiva de su especie
                ({umbralRevisionDias} días). Comprueba que no se trata de un error antes de continuar.
              </p>
              <label className="flex items-start gap-3 cursor-pointer select-none">
                <input
                  type="checkbox"
                  className="mt-0.5 h-4 w-4 flex-shrink-0 rounded border-warning"
                  // Mismo naranja que el texto del aviso al marcarla
                  style={{ accentColor: 'var(--color-warning)' }}
                  checked={confirmadoAntesUmbral}
                  onChange={e => setConfirmadoAntesUmbral(e.target.checked)}
                />
                <span className="leading-snug">
                  Entiendo que todavía no ha superado el umbral de revisión y quiero marcarla como machorra
                </span>
              </label>
            </div>
          )}

          {/* Especie sin umbral configurado: no hay referencia con la que comparar */}
          {situacion === 'sin_umbral' && (
            <p className="text-ink-muted text-xs">
              No hay un umbral de revisión reproductiva configurado para esta especie, así que no
              hay una referencia de días con la que comparar.
            </p>
          )}

          <p className="text-ink-muted text-xs pt-1">
            El ciclo reproductivo actual se cerrará.
            La hembra quedará de nuevo en estado <span className="font-medium">Vacía</span> y podrá comenzar una nueva oportunidad reproductiva.
          </p>
        </div>

        {serverError && (
          <p className="text-sm text-alert">{serverError}</p>
        )}

        <DialogFooter>
          <Button
            variant="outline"
            onClick={cerrar}
            disabled={isSubmitting}
          >
            Cancelar
          </Button>
          <Button
            onClick={handleConfirm}
            disabled={isSubmitting || (requiereConfirmacion && !confirmadoAntesUmbral)}
          >
            {isSubmitting ? 'Guardando…' : 'Marcar como machorra'}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}
