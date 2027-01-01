'use client'

import { useMemo, useState } from 'react'
import { useRouter } from 'next/navigation'
import { Controller, useForm } from 'react-hook-form'
import { zodResolver } from '@hookform/resolvers/zod'
import * as z from 'zod'
import { toast } from 'sonner'
import { CalendarDays, ClipboardList, MessageSquareText, Tag, type LucideIcon } from 'lucide-react'

import { Sheet, SheetContent, SheetHeader, SheetTitle, SheetFooter } from '@/components/ui/sheet'
import { Button } from '@/components/ui/button'
import { Input } from '@/components/ui/input'
import { Textarea } from '@/components/ui/textarea'
import { DatePicker } from '@/components/ui/date-picker'
import { Field, FieldLabel, FieldError, FieldDescription } from '@/components/ui/field'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import { formatFecha, formatFechaHora, isoStringToDate } from '@/lib/format'
import { submitEditarDatosAnimal } from '@/app/(main)/vacuno/animales/[id]/actions'
import { crotalZodField, normalizeCrotal } from '@/modules/ganadero/animales/domain/IdentificationRules'
import {
  evaluarEdicionDatos,
  construirEdicion,
  proponerMotivo,
  type ContextoEdicion,
  type DatosEditables,
} from '@/modules/ganadero/animales/domain/EdicionDatosRules'
import type { ModificacionPresentada } from '@/modules/ganadero/animales/domain/historicoModificaciones'
import type { RazaOption } from '@/modules/ganadero/animales/application/queries/listarRazas'

// ─── Drawer "Datos del animal" (PRD016) ───────────────────────────────────────
//
// Un mismo drawer con dos pestañas: "Editar datos" (formulario) e "Histórico de cambios"
// (lista). Las dos acciones de la ficha lo abren, cada una en su pestaña. El histórico está
// totalmente separado del historial de eventos.
//
// La interfaz anticipa los bloqueos con evaluarEdicionDatos (mismas reglas que la RPC); la
// autoridad es siempre editar_datos_animal.

export type PestanaDatos = 'editar' | 'historico'

interface Props {
  animalId:    string
  contexto:    ContextoEdicion
  datos:       DatosEditables
  razas:       RazaOption[]                        // activas de la especie
  razaActual:  RazaOption | null                   // puede estar desactivada: se muestra igual
  historico:   ModificacionPresentada[]
  pestana:     PestanaDatos
  onPestana:   (p: PestanaDatos) => void
  open:        boolean
  onOpenChange: (open: boolean) => void
  // Entrada más pausada (500 ms en lugar de 200 ms), para cuando se abre justo después de cerrar
  // otro drawer ("Completar datos"): evita que el cambio de uno a otro resulte brusco.
  entradaSuave?: boolean
}

// ── Formulario ────────────────────────────────────────────────────────────────

const schema = z.object({
  crotal:            crotalZodField,
  nombre:            z.string().optional(),
  num_hierro:        z.string().optional(),
  sexo:              z.enum(['macho', 'hembra', '']),
  raza_id:           z.string(),
  fecha_nacimiento:  z.string(),
  fecha_es_estimada: z.boolean(),
  motivo:            z.string(),
})
type FormValues = z.infer<typeof schema>

const aDatos = (v: FormValues): DatosEditables => ({
  nombre:            v.nombre ?? null,
  num_hierro:        v.num_hierro ?? null,
  crotal:            v.crotal ?? null,
  raza_id:           v.raza_id || null,
  sexo:              v.sexo || null,
  fecha_nacimiento:  v.fecha_nacimiento || null,
  fecha_es_estimada: v.fecha_es_estimada,
})

// Bloque tipo tarjeta: borde fino y redondeado, con su título e icono dentro.
function Bloque({ icono: Icono, titulo, children }: { icono: LucideIcon; titulo: string; children: React.ReactNode }) {
  return (
    <section className="rounded-lg border border-divider bg-canvas shadow-sm">
      <h3 className="flex items-center gap-2 px-3 pt-2.5 pb-1.5 text-sm font-semibold text-ink">
        <Icono className="size-4 text-ink-muted" />
        {titulo}
      </h3>
      {/* Etiqueta más pegada a su campo que en el resto de la app (Field usa gap-2): solo aquí */}
      <div className="space-y-3 px-3 pb-3 [&_[data-slot=field]]:gap-1.5">{children}</div>
    </section>
  )
}

// Texto explicativo bajo un campo: un poco más pequeño y compacto que el texto normal.
const claseExplicacion = 'text-xs leading-snug text-ink-muted'

// Dato que ya no se puede modificar: se muestra como texto (no como campo deshabilitado), con
// el motivo concreto que lo impide.
function ValorFijo({ etiqueta, valor, motivo }: { etiqueta: string; valor: string; motivo?: string }) {
  return (
    <Field>
      {/* Etiqueta a la izquierda y valor a la derecha, en una sola línea; el motivo debajo */}
      <div className="flex items-baseline justify-between gap-3">
        <FieldLabel>{etiqueta}</FieldLabel>
        <span className="text-sm font-medium text-ink text-right">{valor}</span>
      </div>
      {motivo && <FieldDescription className={claseExplicacion}>{motivo}</FieldDescription>}
    </Field>
  )
}

// Control segmentado (mismo estilo que el tipo de fecha del formulario de compra).
function Segmentado<T extends string>({
  opciones, valor, onChange, disabled, role,
}: {
  opciones: ReadonlyArray<{ value: T; label: string }>
  valor: T
  onChange: (v: T) => void
  disabled?: boolean
  role?: 'tablist'
}) {
  return (
    <div role={role} className="flex rounded-lg border border-input overflow-hidden">
      {opciones.map(({ value, label }) => (
        <button
          key={value}
          type="button"
          role={role ? 'tab' : undefined}
          aria-selected={role ? valor === value : undefined}
          disabled={disabled}
          onClick={() => onChange(value)}
          className={[
            'flex-1 py-2 px-3 text-sm font-medium transition-colors cursor-pointer disabled:cursor-default disabled:opacity-60',
            valor === value ? 'bg-primary text-primary-foreground' : 'bg-canvas text-ink-muted hover:bg-surface-alt',
          ].join(' ')}
        >
          {label}
        </button>
      ))}
    </div>
  )
}

// ── Componente ────────────────────────────────────────────────────────────────

export function DrawerDatosAnimal({
  animalId, contexto, datos, razas, razaActual, historico, pestana, onPestana, open, onOpenChange,
  entradaSuave = false,
}: Props) {
  const router = useRouter()
  const reglas = useMemo(() => evaluarEdicionDatos(contexto), [contexto])

  const [serverError,  setServerError]  = useState<string | null>(null)
  const [isSubmitting, setIsSubmitting] = useState(false)
  // Mientras el usuario no escriba en el motivo, se le propone uno según lo que ha cambiado.
  const [motivoEditado, setMotivoEditado] = useState(false)

  const valoresIniciales: FormValues = {
    crotal:            datos.crotal ?? '',
    nombre:            datos.nombre ?? '',
    num_hierro:        datos.num_hierro ?? '',
    sexo:              datos.sexo ?? '',
    raza_id:           datos.raza_id ?? '',
    fecha_nacimiento:  datos.fecha_nacimiento ?? '',
    fecha_es_estimada: datos.fecha_es_estimada,
    motivo:            '',
  }
  const form = useForm<FormValues>({ resolver: zodResolver(schema), values: valoresIniciales })

  // Cambios respecto a lo guardado: activan el botón y alimentan la propuesta de motivo.
  const valores = form.watch()
  const { cambios } = construirEdicion(datos, aDatos(valores))
  const motivoPropuesto = proponerMotivo(cambios) ?? ''
  const motivo = motivoEditado ? valores.motivo : motivoPropuesto

  // Razas del selector: las activas y, si la actual está desactivada, también la actual.
  const opcionesRaza = razaActual && !razas.some((r) => r.id === razaActual.id) ? [razaActual, ...razas] : razas

  function cerrar() {
    setServerError(null)
    setMotivoEditado(false)
    form.reset(valoresIniciales)
    onOpenChange(false)
  }

  async function onSubmit(values: FormValues) {
    setServerError(null)
    // El crotal no se puede quitar en un tipo que lo exige (la RPC también lo rechaza).
    if (!reglas.crotal.vaciable && datos.crotal && !values.crotal) {
      form.setError('crotal', { message: reglas.crotal.motivoNoVaciable })
      return
    }

    setIsSubmitting(true)
    const res = await submitEditarDatosAnimal(animalId, aDatos(values), motivo || null)
    setIsSubmitting(false)

    if ('error' in res) {
      // El crotal duplicado se muestra junto al campo; el resto, al pie del formulario.
      if (res.tipo === 'duplicado') form.setError('crotal', { message: res.error })
      else setServerError(res.error)
      return
    }
    toast.success('Datos del animal guardados')
    cerrar()
    router.refresh()
  }

  return (
    <Sheet open={open} onOpenChange={(o) => (o ? onOpenChange(true) : cerrar())}>
      <SheetContent className={entradaSuave ? 'data-open:duration-500 data-open:ease-out' : undefined}>
        <SheetHeader>
          <SheetTitle>Datos del animal</SheetTitle>
        </SheetHeader>

        {/* Pestañas: mismo margen por encima (línea del título) y por debajo (contenido) */}
        <div className="px-5 py-3">
          <Segmentado
            role="tablist"
            opciones={[
              { value: 'editar',    label: 'Editar datos' },
              { value: 'historico', label: 'Histórico de cambios' },
            ] as const}
            valor={pestana}
            onChange={onPestana}
          />
        </div>

        {/* Cabecera, pestañas y pie de acciones fijos: solo el contenido hace scroll */}
        <div className="flex flex-col flex-1 min-h-0">
          {pestana === 'editar' ? (
            <>
              <form
                id="form-datos-animal"
                onSubmit={form.handleSubmit(onSubmit)}
                noValidate
                className="flex-1 min-h-0 overflow-y-auto space-y-3 px-5 pb-5"
              >
                <Bloque icono={Tag} titulo="Identificación">
                <Controller name="crotal" control={form.control} render={({ field, fieldState }) => (
                  <Field data-invalid={fieldState.invalid}>
                    <FieldLabel htmlFor="crotal">Crotal</FieldLabel>
                    <Input
                      {...field}
                      id="crotal"
                      onChange={(e) => field.onChange(normalizeCrotal(e.target.value))}
                      placeholder="Ej. ES123456789012"
                      aria-invalid={fieldState.invalid}
                    />
                    {!reglas.crotal.vaciable && <FieldDescription className={claseExplicacion}>{reglas.crotal.motivoNoVaciable}</FieldDescription>}
                    {fieldState.invalid && <FieldError errors={[fieldState.error]} />}
                  </Field>
                )} />

                <div className="grid grid-cols-2 gap-3">
                  <Controller name="nombre" control={form.control} render={({ field }) => (
                    <Field>
                      <FieldLabel htmlFor="nombre">Nombre</FieldLabel>
                      <Input {...field} id="nombre" />
                    </Field>
                  )} />
                  <Controller name="num_hierro" control={form.control} render={({ field }) => (
                    <Field>
                      <FieldLabel htmlFor="num_hierro">Número de hierro</FieldLabel>
                      <Input {...field} id="num_hierro" />
                    </Field>
                  )} />
                </div>
                </Bloque>

                <Bloque icono={ClipboardList} titulo="Características">
                {!reglas.sexo.editable ? (
                  <ValorFijo
                    etiqueta="Sexo"
                    valor={datos.sexo === 'macho' ? 'Macho' : datos.sexo === 'hembra' ? 'Hembra' : 'Sin determinar'}
                    motivo={reglas.sexo.motivoBloqueo}
                  />
                ) : (
                <Controller name="sexo" control={form.control} render={({ field }) => (
                  <Field>
                    <FieldLabel>Sexo</FieldLabel>
                    <Select value={field.value} onValueChange={(v) => field.onChange(v ?? '')}>
                      <SelectTrigger className="w-full">
                        {/* El Select muestra el valor interno si no se le da el texto (patrón de la compra) */}
                        <SelectValue>
                          {(v: string | null) => (v === 'macho' ? 'Macho' : v === 'hembra' ? 'Hembra' : 'Sin determinar')}
                        </SelectValue>
                      </SelectTrigger>
                      <SelectContent>
                        {/* Solo los valores compatibles con lo registrado; el actual siempre se ve. */}
                        {(['macho', 'hembra'] as const)
                          .filter((s) => reglas.sexo.valoresPermitidos.includes(s) || s === datos.sexo)
                          .map((s) => (
                            <SelectItem key={s} value={s}>{s === 'macho' ? 'Macho' : 'Hembra'}</SelectItem>
                          ))}
                      </SelectContent>
                    </Select>
                  </Field>
                )} />
                )}

                {!reglas.raza_id.editable ? (
                  <ValorFijo etiqueta="Raza" valor={razaActual?.nombre ?? 'Sin indicar'} motivo={reglas.raza_id.motivoBloqueo} />
                ) : (
                <Controller name="raza_id" control={form.control} render={({ field }) => (
                  <Field>
                    <FieldLabel>Raza</FieldLabel>
                    <Select value={field.value} onValueChange={(v) => field.onChange(v ?? '')}>
                      <SelectTrigger className="w-full">
                        {/* Nombre de la raza, no su id (incluida la actual aunque esté desactivada) */}
                        <SelectValue>
                          {(v: string | null) => (v ? opcionesRaza.find((r) => r.id === v)?.nombre ?? 'Raza desconocida' : 'Sin indicar')}
                        </SelectValue>
                      </SelectTrigger>
                      <SelectContent>
                        {opcionesRaza.map((r) => (
                          <SelectItem key={r.id} value={r.id}>{r.nombre}</SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                  </Field>
                )} />
                )}
                </Bloque>

                {/* Fecha de nacimiento: un único valor con su tipo, como en la compra. Cambiar el
                    tipo no cambia la fecha: el mismo valor pasa a ser real o estimado. */}
                <Bloque icono={CalendarDays} titulo="Fecha de nacimiento">
                  {!reglas.fecha_nacimiento.editable ? (
                    <ValorFijo
                      etiqueta="Fecha"
                      valor={datos.fecha_nacimiento
                        ? `${formatFecha(isoStringToDate(datos.fecha_nacimiento))} (${datos.fecha_es_estimada ? 'estimada' : 'real'})`
                        : 'Sin indicar'}
                      motivo={reglas.fecha_nacimiento.motivoBloqueo}
                    />
                  ) : (
                  <div className="grid grid-cols-2 gap-3">
                    <Field>
                      <FieldLabel>Fecha</FieldLabel>
                      <Controller name="fecha_nacimiento" control={form.control} render={({ field }) => (
                        <DatePicker
                          value={field.value || undefined}
                          onChange={(v) => field.onChange(v ?? datos.fecha_nacimiento ?? '')}
                          maxDate={new Date()}
                          placeholder="dd/mm/aaaa"
                        />
                      )} />
                    </Field>
                    <Field>
                      <FieldLabel>Tipo de fecha</FieldLabel>
                      <Segmentado
                        opciones={[
                          { value: 'real',     label: 'Real' },
                          { value: 'estimada', label: 'Estimada' },
                        ] as const}
                        valor={valores.fecha_es_estimada ? 'estimada' : 'real'}
                        onChange={(v) => form.setValue('fecha_es_estimada', v === 'estimada')}
                      />
                    </Field>
                  </div>
                  )}
                </Bloque>

                <Bloque icono={MessageSquareText} titulo="Motivo">
                  <Field>
                    <FieldLabel htmlFor="motivo" className="sr-only">Motivo del cambio</FieldLabel>
                    <Textarea
                      id="motivo"
                      rows={2}
                      value={motivo}
                      onChange={(e) => {
                        setMotivoEditado(true)
                        form.setValue('motivo', e.target.value)
                      }}
                      placeholder="Sin motivo"
                    />
                    <FieldDescription className={claseExplicacion}>Opcional. Se propone según los datos que cambies.</FieldDescription>
                  </Field>
                </Bloque>
              </form>

              <SheetFooter>
                {serverError && <p className="text-sm text-alert mr-auto">{serverError}</p>}
                <Button type="button" variant="ghost" onClick={cerrar} disabled={isSubmitting}>
                  Cancelar
                </Button>
                <Button type="submit" form="form-datos-animal" disabled={isSubmitting || cambios.length === 0}>
                  {isSubmitting ? 'Guardando…' : 'Guardar'}
                </Button>
              </SheetFooter>
            </>
          ) : (
            <Historico historico={historico} />
          )}
        </div>
      </SheetContent>
    </Sheet>
  )
}

// ── Pestaña "Histórico de cambios" ────────────────────────────────────────────

function Historico({ historico }: { historico: ModificacionPresentada[] }) {
  if (historico.length === 0) {
    return <p className="px-5 pt-5 pb-8 text-sm text-ink-muted text-center">Sin cambios registrados</p>
  }
  return (
    <ul className="flex-1 min-h-0 overflow-y-auto space-y-3 px-5 pb-5">
      {historico.map((m) => (
        <li key={m.id} className="rounded-lg border border-divider bg-canvas shadow-sm overflow-hidden">
          <div className="bg-surface-alt px-4 py-2 flex items-baseline justify-between gap-3">
            <span className="text-sm font-medium text-ink">{formatFechaHora(m.fecha)}</span>
            {m.motivo && <span className="text-xs text-ink-muted text-right">{m.motivo}</span>}
          </div>
          <ul className="px-4 py-3 space-y-1.5">
            {m.cambios.map((c) => (
              <li key={c.etiqueta} className="text-sm">
                <span className="text-ink-muted">{c.etiqueta}: </span>
                <span className="text-ink">{c.anterior ?? '—'}</span>
                <span className="text-ink-muted"> → </span>
                <span className="text-ink font-medium">{c.nuevo ?? '—'}</span>
              </li>
            ))}
          </ul>
        </li>
      ))}
    </ul>
  )
}
