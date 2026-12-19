# Estrategia del sistema de diseño: RuralGest

## 1. Visión general
RuralGest se aleja de la estética de "hoja de cálculo cargada de datos" habitual en la agricultura. La interfaz busca una experiencia cuidada, serena y fiable: los datos no solo se muestran, se presentan como una narración de la situación del rebaño y de la operativa de la explotación.

La base técnica es **shadcn/ui sobre Tailwind CSS**, con una capa de tokens propios en `styles/globals.css`. Los iconos son de **lucide-react**, los mapas de **Leaflet**, los gráficos de **Recharts** y las notificaciones de **sonner**.

## 2. Colores y superficies
La paleta completa y su significado están en `color-scheme.md`. Este apartado resume cómo se usan.

*   **Usar siempre tokens, nunca hexadecimales sueltos.** Las clases de Tailwind se apoyan en los tokens de `globals.css` (`bg-canvas`, `text-ink`, `border-divider`, `bg-warning-soft`…), lo que permite el modo oscuro sin duplicar estilos.
*   **Color de mundo.** Cada sección ("mundo") tiene su color: vacuno, porcino, financiero, configuración y el resto. Se aplica con `text-world`, `bg-world`, `border-world` y `bg-world-gradient` en títulos de página, navegación activa, el borde lateral del menú y los banners de inicio. El color lo fija la ruta activa.
*   **Verde de marca** (`brand`, #166534) para la identidad (logo del menú). Los botones principales usan el `primary` de shadcn (#004c22 en modo claro, #166534 en oscuro).
*   **Jerarquía de superficies:**
    *   **Base de la aplicación:** `surface-base` (#F9FAFB)
    *   **Cabeceras de sección y de tabla, superficies secundarias:** `surface-alt` (#F3F4F6)
    *   **Tarjetas, tablas, modales y paneles:** `canvas` (#FFFFFF)
*   **Estados:** `success`, `warning` y `alert`, cada uno con su versión `-soft` para fondos. Las filas de animales con alerta usan `alert-row`.
*   **Modo oscuro:** disponible desde la cabecera (`next-themes`). Todos los tokens tienen su valor oscuro; el color de mundo pasa a tonos más claros para mantener el contraste.

## 3. Tipografía
Usamos **Geist** (`next/font`) como única familia (`font-sans`, también para títulos).

*   **Título de página:** `text-2xl font-bold text-world`.
*   **Cifras destacadas** (banners y KPI de inicio): grandes y en negrita, sobre el degradado del mundo.
*   **Títulos de sección en formularios y paneles:** `SectionTitle`, en mayúsculas pequeñas (`text-[11px] font-bold uppercase tracking-widest text-ink-muted`) seguido de una línea fina.
*   **Texto principal:** `text-ink`. **Etiquetas, fechas y texto secundario:** `text-ink-muted`.

La jerarquía debe permitir ver el estado de un vistazo y encontrar los matices en el texto secundario.

## 4. Elevación y bordes
La separación combina **borde fino, sombra suave y cambio de fondo**.

*   **Tarjeta o sección estándar:** `rounded-lg border border-divider bg-canvas shadow-sm`, con cabecera en `bg-surface-alt`.
*   **Tablas de datos (`DataTable`):** `rounded-xl` con `border border-divider/30` y `shadow-sm`; cabecera en `bg-surface-alt`.
*   **Sombras:** suaves por defecto (`shadow-sm`). Las más marcadas (`shadow-md` o superiores) se reservan para banners de inicio y elementos flotantes.
*   **Efecto cristal:** la cabecera y el pie son semitransparentes con desenfoque (`backdrop-blur-md`), y las tarjetas sobre los banners de inicio usan `bg-white/10` con desenfoque. Los fondos de modales y paneles laterales aplican un desenfoque ligero.

## 5. Componentes

### Botones
Componente `Button` de shadcn (`components/ui/button.tsx`), con redondeo `rounded-lg` y `cursor-pointer` incluido en la clase base.
*   **Principal (`default`):** fondo `primary`, texto blanco.
*   **Contorno (`outline`) y secundario (`secondary`):** acciones complementarias.
*   **Fantasma (`ghost`):** acciones de baja prioridad.
*   **Destructivo (`destructive`):** fondo rojo suave y texto rojo.
*   **Acciones en tablas y fichas** (editar, activar, desactivar): botón icono con `bg-surface-alt`, borde `divider` y sombra suave; el color del estado aparece al pasar el ratón.

### Campos de entrada
Componente `Input` de shadcn: caja completa con borde (`border-input`) y `rounded-lg`. Al recibir el foco, el borde y un anillo marcan el campo; en error, pasan a `destructive`. Las fechas se eligen con `DatePicker`, que respeta los límites `minDate`/`maxDate` de cada regla de dominio.

### Tarjetas y listas
Los elementos de una lista o tabla se separan con bordes finos y cambio de fondo al pasar el ratón (`surface-row-hover`). Las secciones se agrupan en tarjetas con el patrón de §4.

### Ayudas contextuales
*   **`InfoPopover`:** icono de información junto al campo que necesita explicación. Usa `Popover`, no `Tooltip`, para que funcione en pantallas táctiles.
*   **Avisos dentro de formularios:** caja con borde y fondo del estado (`border-warning bg-warning-soft text-warning`), icono y texto que explica el motivo y qué hacer.
*   **Chips y etiquetas de estado:** `rounded-full` (`px-2 py-0.5 text-xs`), para contrastar con el redondeo de las tarjetas.

## 6. Qué hacer y qué no

### Hacer
*   **SÍ** reutilizar los patrones existentes (tarjeta estándar, `DataTable`, `SectionTitle`, `InfoPopover`, botones de acción) antes de crear uno nuevo.
*   **SÍ** usar el espacio en blanco como herramienta funcional: si una pantalla parece saturada, aumentar el espaciado entre bloques.
*   **SÍ** comprobar cada pantalla en modo claro y oscuro.

### No hacer
*   **NO** usar colores en hexadecimal ni grises de Tailwind para texto o superficies cuando existe un token (`ink`, `ink-muted`, `canvas`, `divider`…).
*   **NO** usar negro puro (#000000) para el texto: el texto principal es `ink` (#111827).
*   **NO** usar sombras duras: si se ve claramente el borde de la sombra, es demasiado oscura.
*   **NO** usar verdes muy saturados fuera de los tokens definidos.
