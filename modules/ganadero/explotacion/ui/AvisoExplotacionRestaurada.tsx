import Link from 'next/link'
import { AlertTriangle } from 'lucide-react'

// Aviso que se muestra cuando la fila de la explotación había desaparecido y se ha restaurado
// vacía (ver getExplotacion). Explica qué ha pasado y lleva directamente a completarla.
// Solo aparece en la petición en que se restaura: después los datos ya existen (vacíos) y el
// formulario de la explotación es donde se completan.
export function AvisoExplotacionRestaurada() {
  return (
    <div className="w-full max-w-content mx-auto px-6 pt-6">
      <div className="rounded-lg border border-warning bg-warning-soft px-4 py-3 flex items-start gap-3 text-sm text-warning">
        <AlertTriangle className="h-4 w-4 shrink-0 mt-0.5" />
        <div>
          <p className="font-medium">Los datos de la explotación se han restablecido</p>
          <p className="mt-0.5">
            No se encontraban en la base de datos, por lo que se han vuelto a crear vacíos.
            Revisa y completa los datos de la explotación (nombre, contacto, dirección, coordenadas y logo).
          </p>
          <Link
            href="/configuracion/explotacion"
            className="mt-1.5 inline-block font-medium underline underline-offset-2"
          >
            Ir a Datos de la explotación
          </Link>
        </div>
      </div>
    </div>
  )
}
