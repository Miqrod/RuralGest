# 1. Color Palette

## 1.1 Overview
El color base de la aplicación será #F9FAFB.
El color de fondo de header y footer será #F3F4F6.
El color principal de la aplicación será #166534.
El sidebar tendrá color de fondo #F9FAFB, y un margen de color dinámico según el mundo activo:
    - Vacuno: #800000
    - Porcino: #ff7700
    - Financiero: #3377aa
    - resto de secciones: #166534
El color activo y hover de las opciones de menú será dinámico según la sección:
    - Vacuno: #800000
    - Porcino: #ff7700
    - Financiero: #3377aa
    - resto de secciones: #166534
El título principal de la sección principal de la aplicación también será dinámico según la sección:
    - Vacuno: #800000
    - Porcino: #ff7700
    - Financiero: #3377aa
    - resto de secciones: #166534

## Colores de Identidad y Acentos:
- Verde Principal (#166534): color de marca (logo del menú) y color de mundo de las secciones sin color propio (inicio, instalaciones, analítica…). Los botones principales usan el `primary` de shadcn, un verde más oscuro (#004c22) en modo claro y #166534 en modo oscuro.
- Gris de Configuración (#9CA3AF): color de mundo de la sección de configuración.
- El borde decorativo de 6px en el lateral derecho del menú toma el color del mundo activo.
- Granate de Sección (#800000): El color específico para el "mundo" de Vacuno, aplicado en el título Principal (p.ej. "Listado de animales"), el borde lateral izquierdo del menú de navegación y el indicador triangular y opciones del submenú específico de esta sección.
- Naranja de Sección (#ff7700): El color específico para el "mundo" de Porcino, aplicado en el título Principal (p.ej "Listado de animales"), el borde lateral izquierdo del menú de navegación y el indicador triangular y opciones del submenú específico de esta sección.
- Azul de Sección (#3377aa): El color específico para el "mundo" de Financiero, aplicado en el título Principal, el borde lateral izquierdo del menú de navegación y el indicador triangular y opciones del submenú específico de esta sección.

## Colores de Datos y Estados
- Success:
    - main: #208f4aff (Texto e iconos)
    - soft: #DCFCE7 (Fondo) 
- Warning:
    - main: #c58312ff (Texto e iconos)
    - soft: #FEF3C7 (Fondo)
- Alert:
    - main: #ca1414ff (Texto e iconos)
    - soft: #FEE2E2 (Fondo) 
- Accent (Prioridad): #065F46 – Color de etiqueta para tareas con prioridad.

## Colores de Superficie y Fondo
- Fondo de Interfaz (Stone 50): #F9FAFB – El tono gris muy claro utilizado como fondo base para toda la aplicación.
- Gris de Contenedor (Stone 100): #F3F4F6 - Fondo del header superior y del footer, y superficies secundarias (áreas de control del listado...)
- Blanco Puro: #FFFFFF – Utilizado en widgets, tablas, el buscador superior y el fondo de las filas en las listas.

## Tipografía y Bordes
- Título principal: #166534
- Texto Principal: #111827 – Gris muy oscuro para títulos y cuerpo de texto principal, contenido de tablas, etc.
- Texto Secundario: #6B7280 – Gris medio para etiquetas, fechas, leyendas, placeholders y enlaces del footer.
- Bordes y Líneas: #E5E7EB – Gris claro para separadores y contornos de inputs.

## Modo oscuro
La aplicación tiene modo oscuro, que se activa desde la cabecera. Todos los colores anteriores están definidos como tokens en `styles/globals.css`, cada uno con su valor oscuro: superficies en tonos piedra (#0c0a09, #1c1917, #292524), texto claro (#f5f5f4 / #a8a29e) y colores de mundo más luminosos para mantener el contraste (verde #34d399, vacuno #f87171, porcino #fb923c, financiero #60a5fa).
