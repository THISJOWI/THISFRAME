# THISFRAME — investigación de experiencia macOS

**Fecha:** 13 de diciembre de 2026  
**Estado:** diagnóstico estático; no se modificó código.  
**Límite:** no hay capturas actuales en `Docs/screenshots` (solo README), así que los hallazgos identifican causas verificables en SwiftUI/AppKit y riesgos probables. No afirman describir píxeles vistos en una ejecución concreta.

## Resumen

La interfaz Mac comparte el tema y muchos componentes de iPhone, pero la navegación lateral y varios grids están hechos con controles personalizados en vez de adoptar por completo los patrones nativos de macOS. El síntoma más claro —color de selección del navbar— tiene causa directa en `HomeView`: la fila activa se pinta con el rojo de marca como texto y `.buttonStyle(.plain)` elimina el tratamiento normal de selección del botón.

Las causas más probables de que el conjunto se vea poco alineado son:

1. **Sidebar híbrida y seleccionada manualmente:** estilo de lista nativo con botones plain, sin estado nativo de selección, y un encabezado fijo «Inicio».
2. **Identidad demasiado centrada en rojo + negro:** el tema define fondo oscuro puro y rojo como acento general; la sidebar usa el rojo también como texto de selección, en vez de dejar que AppKit exprese selección y reservar el rojo para acciones/progreso.
3. **Grids con métricas de teléfono:** `ExploreView` y `SearchView` usan tarjetas adaptativas mínimas de 120 pt; `LibraryGridView` sí abre a 170–230 pt en Mac. La densidad cambia abruptamente entre áreas.
4. **Ancho de contenido sin límites editoriales claros:** Home, búsqueda y exploración pueden extender contenido por toda la ventana. Grids/listas y detalles no mantienen un ancho de lectura consistente.
5. **Ventana Mac sin configuración explícita:** `Apps/macOS/App.swift` usa `WindowGroup` simple, sin tamaño inicial/mínimo ni escena documentada. Ventanas pequeñas o extremadamente anchas pueden producir composiciones pobres.
6. **Selección de área reinicia la vista detalle:** `.id(selectedTab)` en la columna detail fuerza reconstrucción al cambiar sidebar. Puede perder scroll, filtros o contexto y hacer que macOS se sienta menos persistente que una app de escritorio.

## Hallazgos con evidencia

### P0 — Navbar lateral no usa un contrato nativo de selección

En `Sources/ThisJellyFixFeature/HomeView.swift:119-154` la sidebar combina un `VStack`, un `List`, una sección y `Button` sin selección enlazada. La fila seleccionada recibe `MareaTheme.Colors.accentText`; todas se configuran con `.buttonStyle(.plain)`. No hay background/shape de selección, `NavigationLink(value:)`, `List(selection:)` ni `sidebarRow` que mantenga los estados nativos.

Consecuencias probables:

- El activo aparece como una etiqueta roja independiente, no como una fila seleccionada del sistema.
- El color cambia según la variante adaptativa (rojo más claro/oscuro), pero no existe superficie seleccionada que lo ancle.
- Hover, foco/teclado, selección y VoiceOver pueden no comunicar el mismo estado.
- La sidebar se percibe como una lista de botones dentro de un panel, no como navegación principal de Mac.

**Corrección recomendada:** modelar la navegación con una selección de `NavigationSplitView`/`List(selection:)` y etiquetas SF Symbols; dejar el material, highlight y estados de interacción al sistema. Aplicar Crimson Frame a acciones primarias/progreso, no como sustituto del estado de selección. Si se necesita una selección de marca, usar una superficie/tint discreta compatible con apariencia clara y oscura.

### P1 — Encabezado repetido y estado de cuenta/navegación ambiguo

El encabezado de sidebar siempre muestra logo + «Inicio» aunque la selección activa pueda ser Explorar, Buscar o Guardados (`HomeView.swift:121-133`). El perfil se abre como sheet desde el avatar integrado en la cabecera del hero; no es una fila de la sidebar. La marca, «Inicio» y acciones de Home compiten en jerarquía, mientras que las otras secciones no conservan ese encabezado contextual.

**Corrección recomendada:** mantener marca pequeña en la sidebar sin subtítulo fijo «Inicio»; poner título de área en toolbar/columna de contenido. Ubicar Cuenta como botón de toolbar consistente y visible en todas las áreas, o en el pie de la sidebar con patrón Mac, no solo dentro del hero de Home.

### P1 — El color de acento hace demasiado trabajo

`MareaTheme.swift` fija `crimsonFrame` para ambos modos, define además variantes de texto y `RootView` aplica `.tint(MareaTheme.Colors.accent)`. En Mac la sidebar consume `accentText` para indicar selección, y muchas tarjetas/links/controles también usan este tono. El propio tema describe fondos dark como `Color.black`; `surfaceDark` es gris muy oscuro. Esto puede producir una interfaz dramática con poco relieve: rojo en demasiados estados, fondos negros grandes y superficies que no siempre se aplican.

No se concluye que Crimson Frame tenga contraste insuficiente en toda la UI; la causa concreta es **uso no semántico y sin selección nativa**. Debe probarse modo claro/oscuro y acento del sistema.

**Corrección recomendada:** en Mac usar semantic roles y controles nativos; conservar rojo para CTA, progreso y estado de marca. Introducir selección del sistema para sidebar. Evaluar fondo `windowBackground`/superficies nativas de macOS en vez de cubrir toda el área con negro puro, especialmente en Cuenta, Buscar y Explorar.

### P1 — Densidad y tamaño de posters inconsistentes

- `MediaCardView.swift:33-41` fija en Mac 170 pt para posters y 320 pt para tarjetas landscape.
- `ExploreView.swift:97-100` usa columna adaptativa mínima de 120 pt sin rama macOS.
- `SearchView` también usa mínimo de 120 pt para sus resultados.
- `LibraryGridView.swift` sí diferencia Mac y usa 170–230 pt.
- Las tarjetas añaden sombra negra de opacidad 0.3/radio 6 (`MediaCardView.swift:112`), que no aporta separación visible sobre fondos negros.

El resultado es que Explorar/Buscar pueden llenar una ventana Mac de miniaturas pequeñas, mientras que Ver todo usa posters mayores. El tratamiento de sombras tampoco crea jerarquía en dark mode.

**Corrección recomendada:** crear una métrica común de grid de escritorio (ancho mínimo orientativo 170–210 pt, adaptado a contenido y tamaño de ventana); ordenar columnas por ancho disponible; alinear gutters. Reducir sombra oscura y usar separación por espacio/background nativo/foco.

### P1 — Home y tarjetas conservan decisiones de consumo móvil

`RowSection` cambia filas normales por `FlowLayoutRows` en macOS, pero comparte title scale, peek/shelf assumptions y tarjeta móvil; `MediaCardView` solo aumenta el ancho a 170 pt. El hero mantiene altura fija de 440 pt (`FeaturedHeroView`) y cabecera/acciones superpuestas. No hay un ancho máximo para un flujo editorial o un detalle de lectura, así que las ventanas grandes pueden expandir contenido de forma desproporcionada.

**Corrección recomendada:** composición Mac de ventana: hero más bajo/adaptativo, columna de contenido con maxWidth razonable, grid con más columnas y cards desktop, detalle con ancho de lectura, toolbar macOS y sidebar persistente. Mantener el arte cinematográfico sin extender títulos/sinopsis a toda la ventana.

### P2 — Persistencia de navegación y ventana

`macTabContent(selectedTab).id(selectedTab)` fuerza identidad nueva al alternar áreas (`HomeView.swift:150-153`). Esto puede resetear estado local, posición o filtros, aunque el `NavigationPath` de Home viva arriba. Cada destino puede sentirse como una pantalla relanzada, no como área persistente de escritorio.

`Apps/macOS/App.swift` crea solo `WindowGroup { ThisFrameRootView() }`, sin tamaño inicial/mínimo ni toolbar/commands de ventana declarados. La ventana se deja por completo al estado anterior del sistema.

**Corrección recomendada:** mantener stacks/estado por área (o restaurarlos explícitamente); retirar `.id` solo tras revisar navegación/Handoff; definir tamaño mínimo e ideal de ventana, toolbar, menú View/Show Sidebar y comandos de búsqueda/recarga automática según convención Mac.

## Causas que probablemente explican «colores del navbar»

1. La fila activa es **texto rojo sobre su fondo normal**, no una selección de sidebar.
2. La fila inactiva usa `.primary`, de modo que el contraste y peso difieren bruscamente al seleccionar.
3. `.buttonStyle(.plain)` suprime señales del sistema que normalmente incluyen hover/press/selección.
4. El encabezado «Inicio» no cambia, por lo que la barra no refleja el destino actual.
5. Los botones no declaran una selección accesible enlazada y no reciben de forma consistente foco/estado de selección del List.

Por eso la recomendación no es solo cambiar el rojo por otro color: el problema principal es el **modelo de selección personalizado**. Primero se adopta el patrón nativo; luego se decide cuánto rojo de marca conservar.

## Plan de corrección

### Fase 1 — Sidebar y estructura de ventana

- Rehacer sidebar con APIs nativas de selección de SwiftUI/AppKit y SF Symbols.
- Eliminar encabezado fijo «Inicio» o convertirlo en marca no contextual; mover título a toolbar.
- Hacer Cuenta accesible desde cualquier área Mac.
- Definir tamaño mínimo/ideal y comandos de ventana/sidebar/búsqueda.
- Mantener selección y estado de cada área al alternar navegación.

### Fase 2 — Color y superficies Mac

- Auditar dark/light en NSAppearance real, incluida alternancia «Sistema».
- Reservar rojo para acciones y progreso; seleccionar fila con estado del sistema.
- Sustituir negro puro como background de superficies de ventana cuando convenga; respetar material de sidebar/toolbar.
- Revisar contraste de texto, chips, badges y botones en ambos modos.

### Fase 3 — Geometría desktop

- Unificar sizing de poster grid en Buscar, Explorar, Guardados, solicitudes y Ver todo.
- Definir maxWidth para detalle, Home y texto; usar ancho de ventana para columnas, no solo `adaptive(minimum:)` móvil.
- Ajustar hero y jerarquía tipográfica a Mac; eliminar sombras negras que no separan.
- Revisar scroll horizontal, hover, trackpad, selección de texto y menú contextual.

### Fase 4 — Validación real

- Capturar Mac en ventana pequeña, estándar y amplia, en claro/oscuro, con sidebar visible/oculta.
- Probar mouse, trackpad, teclado completo, VoiceOver y retorno desde player.
- Comparar las mismas secciones en iPhone/iPad para asegurar que la corrección Mac no altera la identidad común.
- Ejecutar `xcodebuild -scheme thisjellyfix-macOS` tras cambios de ramas `#if os(macOS)`; SwiftPM host no verifica esas vistas.

## Resultado esperado

THISFRAME Mac debería sentirse como una aplicación de escritorio Apple: sidebar con selección nativa, toolbar contextual, ventanas que responden bien a su tamaño, grids proporcionados y color de marca usado con intención. La identidad Marea permanece, pero el sistema proporciona la estructura y los estados de interacción.

## Referencias

- [Apple HIG: Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars)
- [Apple HIG: Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection/)
- [Apple HIG: Layout](https://developer.apple.com/design/human-interface-guidelines/layout)
- [Apple HIG: Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)
