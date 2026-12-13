# THISFRAME — plan de mejora minimalista de UX y diseño

**Fecha:** 12 de diciembre de 2026  
**Estado:** propuesta para revisión; no se ha modificado código.  
**Alcance:** experiencia de Ajustes, Perfil, actualización/recarga, Buscar y una revisión breve del resto de la interfaz. Auditoría basada en código; las decisiones visuales finales deben contrastarse con capturas y uso en dispositivos.

**Plataformas cubiertas:** iPhone/iPad mediante el target iOS, Mac, Apple TV y Apple Vision Pro. El proyecto no tiene target watchOS; no se presenta watchOS como una plataforma ya disponible. Las funciones compartidas como Handoff, Spotlight, PiP, AirPlay y App Intents se consideran cuando el código/OS las soporta.

## 1. Objetivo

Hacer que THISFRAME se sienta más simple y coherente en el uso diario. La meta no es reducir funciones, sino hacer que las funciones importantes sean fáciles de encontrar y sacar las menos frecuentes del camino.

El usuario debería poder:

1. Abrir la app y continuar o encontrar algo que ver.
2. Buscar sin recorrer filtros y secciones innecesarias.
3. Llegar a cuenta y preferencias desde un único lugar predecible.
4. Confiar en que Home se actualiza sin aprender un gesto secreto.

## 2. Hallazgos sobre la implementación actual

### Ajustes y Perfil están repartidos

- `RootView.swift` muestra **Ajustes** como tab de primer nivel en los destinos iOS actuales. Los tabs cambian según la versión de iOS: iOS 26 muestra Inicio, Buscar y Ajustes; iOS 17–25 añade Listas en la barra flotante.
- Ese `SettingsView` contiene principalmente Diagnóstico e Integraciones. Apariencia, reproducción y audio/subtítulos se encuentran en `ProfileSettingsView`, alcanzable al tocar el avatar en `HomeActionPill`.
- `ProfileView` también existe en la navegación macOS y abre otra hoja titulada «Configuración del perfil», con preferencias, listas y cerrar sesión.
- Resultado: «Perfil», «Configuración del perfil» y «Ajustes» son rutas conceptualmente solapadas, pero con contenido distinto. Además, el perfil puede estar oculto detrás del avatar mientras Ajustes consume un tab.

### Buscar empieza como formulario y mezcla dos ámbitos

- `SearchView.swift` implementa un campo personalizado dentro de un `ScrollView`, no el patrón de búsqueda del sistema.
- La búsqueda comienza a partir de dos caracteres con espera de 300 ms; el foco no se activa al abrir Buscar y la pantalla inicial solo muestra «Busca tu contenido favorito».
- Los resultados Jellyfin aparecen primero; luego se busca en catálogo externo si TMDB está configurado. Filtros Todo/Películas/Series y Género solo aparecen tras resultados locales.
- Si no hay resultados, biblioteca y catálogo comparten un estado vacío. Eso puede ocultar si la búsqueda externa no estaba configurada o si devolvió cero resultados.

### La recarga por gesto existe, pero hace demasiado

- `HomeView.swift` aplica `.refreshable` al scroll general. Ejecuta `libraryModel.load()` y, cuando existe, `discovery.loadRows()` en paralelo.
- También hay actualizaciones en `onAppear` y en otros flujos, por ejemplo tras volver de reproducción y en cambios de escena. El gesto queda como control manual adicional, pero no comunica cuándo se actualizó ni si hace falta usarlo.
- Si el gesto no resulta natural, la mejor solución no es trasladar el mismo gesto a otro icono: hay que definir una política automática de frescura y reservar una acción manual visible como respaldo.

### Otras señales de densidad

- Home mezcla hero, controles superpuestos en la portada, chips de categorías, estanterías del servidor, picks locales y catálogo externo. Cada elemento puede ser útil; juntos pueden crear demasiadas capas y jerarquías.
- Varios grupos de ajustes usan tarjetas redondeadas separadas, subtítulos explicativos y controles dentro de contenedores, lo que añade superficie visual y altura.
- La barra flotante personalizada anterior a iOS 26 usa material, borde, cápsula seleccionada y sombra. Es una pieza de alta presencia visual que compite con los posters.
- Búsqueda, biblioteca, favoritos, listas y solicitudes presentan varios modelos de colección; la arquitectura debe aclarar dónde vive cada objeto sin multiplicar accesos.

## 3. Dirección recomendada

### Un solo espacio de cuenta y preferencias

Eliminar la separación conceptual entre Perfil y Ajustes. Mantener **Cuenta** como destino del avatar, con una pantalla limpia que agrupe:

1. Usuario y servidor (identidad discreta, estado de conexión y cambiar cuenta/servidor si aplica).
2. Preferencias de reproducción (audio/subtítulos, saltos, tamaño de subtítulos).
3. Apariencia.
4. Integraciones y diagnóstico en una sección «Avanzado» plegada o secundaria.
5. Cerrar sesión como acción separada al final.

La pantalla no debe tener un segundo hero de avatar ni navegación Perfil → Configuración del perfil → Ajustes. El avatar del Home lleva directamente a Cuenta. Las preferencias de uso frecuente pueden ser filas compactas que abren una subpantalla; no todas necesitan tarjetas.

### Navegación principal adaptada al ecosistema

No se debe imponer el mismo número de tabs y la misma composición a cada dispositivo. La recomendación común es que **Cuenta no sea un destino de consumo persistente**. Buscar y las colecciones se ubican según el patrón de cada plataforma:

- **iPhone:** navegación compacta con Inicio, Buscar y Biblioteca/Guardados; Cuenta desde avatar/toolbar. Elegir Biblioteca o Guardados tras validar dónde encajan mejor Favoritos y Listas.
- **iPad:** tabs adaptables a sidebar según ancho; cuando se navega catálogo, usar lista/cuadrícula y detalle en columnas si el espacio lo permite. Mantener Buscar disponible desde la navegación y soportar teclado, pointer y multitarea.
- **Mac:** sidebar de navegación con Inicio, Buscar, Biblioteca/Guardados y Solicitudes configuradas; Cuenta/Ajustes en una entrada separada de la navegación de contenido o menú de app. Usar toolbar, teclado, menú View para sidebar y split view para explorar/detalle.
- **Apple TV:** destinos superiores mínimos (Inicio, Buscar, Biblioteca/Guardados); acceso a cuenta/configuración en área secundaria. Priorizar navegación por Siri Remote, focus, arte legible a distancia y retorno de foco predecible. No usar gestos táctiles de recarga ni controles pequeños.
- **Apple Vision Pro:** ventana familiar de biblioteca con tabs/toolbar; sidebar cuando la jerarquía lo necesite y el ancho lo permita. Mantener navegación legible para mirada, manos y teclado; reservar profundidad/espacialidad para contenido significativo, no decorar Ajustes.

No fijar una barra flotante custom idéntica en todos los OS por consistencia estética. Preferir navegación nativa adaptable y foco del sistema. Apple recomienda que tabs y sidebars respondan al espacio y a la profundidad de navegación; tvOS, visionOS, iPadOS y macOS tienen modelos de foco distintos ([HIG: Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars), [HIG: Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars), [HIG: Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection/), [HIG: Designing for tvOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-tvos/), [HIG: Windows](https://developer.apple.com/design/human-interface-guidelines/windows)).

### Actualización sin gesto obligatorio

- Actualización automática al entrar a Home si los datos superan un intervalo de frescura configurable internamente; refrescar el progreso al volver de reproducción y solicitudes cuando cambien.
- Actualización best-effort al volver a primer plano; cache visible mientras actualiza.
- Indicador discreto de carga y, solo si hay valor, texto «Actualizado hace…» en el menú/estado de biblioteca.
- Acción visible «Actualizar» en toolbar/menú de Biblioteca o Home como respaldo y para depuración.
- Retirar `.refreshable` de Home si la persona confirma que no quiere el gesto; alternativamente dejarlo como gesto secundario sin enseñarlo ni depender de él. Este plan recomienda retirarlo del Home y ofrecer el control explícito.
- No anunciar sincronización en tiempo real: iOS puede aplazar tareas de background y el servidor decide cuándo termina el escaneo.

### Buscar como espacio de descubrimiento sencillo

- Al abrir Buscar, presentar una entrada evidente y contenido orientativo de bajo ruido: búsquedas recientes (locales y borrables), géneros/categorías útiles y quizá «Continuar viendo» solo si aporta valor. No repetir todas las estanterías de Home.
- Al tocar el campo, iniciar inmediatamente el teclado en iPhone si la intención primaria es buscar. En iPad/Mac conservar espacio para sugerencias y teclado físico.
- Usar `.searchable`/comportamiento nativo cuando permita una interfaz consistente y accesible; diseñar el estado inicial con scope claro. Apple distingue entre una pestaña de búsqueda que invita a explorar y un botón que abre teclado directamente; THISFRAME debe validar con usuarios cuál encaja mejor. Recomendación: tab estándar con landing breve, foco al tocar el campo, no abrir teclado automáticamente en cada cambio de tab.
- Mostrar filtros compactos después de que existan resultados. Usar scopes «Biblioteca» y «Catálogo» solo si el catálogo está configurado; no mezclar estados vacíos.
- Presentar resultados en orden útil: coincidencias exactas y reanudables primero; separar local y externo con encabezados simples. Géneros deben refinar resultados disponibles, no parecer opciones globales si solo se derivan de los primeros resultados.
- Mantener debounce/cancelación y distinguir error de conexión, cero coincidencias locales y catálogo externo no disponible.
- Añadir recientes solo con control para borrar y sin sincronizar consultas privadas.

## 4. Propuesta por superficie y plataforma

| Área | Cambio de experiencia | Qué se simplifica | Riesgo / dependencia |
|---|---|---|---|
| Cuenta (actual Perfil/Ajustes) | Una sola pantalla de cuenta y preferencias, abierta desde el avatar. | Elimina rutas/títulos duplicados y saca Ajustes de navegación principal. | Hay que mapear correctamente los contenidos de SettingsView y ProfileSettingsView para no perder diagnóstico/integraciones. |
| Home | Menos controles visibles sobre el hero; dejar acciones secundarias en menú. Reducir filas duplicadas y priorizar Continue Watching. | Menos elementos sobre artwork y menor competencia entre secciones. | Las filas disponibles cambian según servidor/configuración; conservar contenido real y estados de biblioteca vacía. |
| Buscar | Landing breve, búsqueda de sistema, filtros bajo demanda, scopes locales/externos. | Sustituye el formulario siempre presente y reduce ruido cuando no hay query. | `.searchable` puede variar por plataforma/versiones; búsqueda externa no existe en tvOS/visionOS según condiciones actuales. |
| Actualización | Política automática + botón explícito; Home no depende de pull-to-refresh. | Elimina gesto como única pista de control y evita recarga completa manual repetida. | Intervalo de frescura, polling y operaciones de background requieren política, no solo diseño. |
| Navegación | Áreas de contenido compactas en iPhone; adaptación a sidebar/split view en iPad/Mac; tabs de foco remoto en Apple TV; ventana/toolbar en visionOS. Cuenta fuera de destinos principales. | Menos destinos competidores sin forzar un layout de teléfono en pantallas grandes. | Decidir si Biblioteca o Guardados agrupa Listas/Favoritos; probar navegación y foco en cada OS. |
| Ajustes secundarios | Agrupar reproducción, apariencia, integraciones y diagnóstico por frecuencia. | Menos tarjetas y subtítulos redundantes. | No esconder configuración necesaria para conectar el producto. |

## 5. Revisión minimalista del resto

No se propone rediseñar todo sin evidencia. La primera pasada visual debe comprobar:

- **Home:** ¿el hero sigue siendo útil después de varias semanas? ¿Hay más de una fila recomendada que comunica lo mismo? ¿Se ve contenido suficiente sin una cascada de secciones?
- **Tarjetas:** mantener proporciones y overlays consistentes; mostrar badges solo cuando aporten información nueva. Reducir animaciones de entrada repetidas al volver a Home.
- **Detalle:** una acción principal, una acción de guardar y acciones secundarias agrupadas; limitar metadatos duplicados entre hero y contenido.
- **Reproductor:** controles de transporte primarios a la vista; pistas, calidad y velocidad en un solo panel simple; evitar opciones no soportadas por la ruta actual.
- **Listas/Favoritos/Solicitudes:** definir categorías mentales diferentes (colección propia, guardado rápido, petición pendiente) y no duplicar el mismo título en varias vistas sin motivo.
- **Materiales:** artwork aporta suficiente color; usar superficies neutrales y material solo para controles flotantes. Revisar la sombra fuerte de la barra flotante legacy.
- **Accesibilidad:** minimalismo no significa iconos sin etiqueta. Mantener labels VoiceOver, tamaños dinámicos, foco remoto y contraste.

## 6. Contratos de diseño por plataforma

| Plataforma soportada | Cuenta y Ajustes | Buscar | Actualizar | Criterios de minimalismo |
|---|---|---|---|---|
| **iPhone (target iOS)** | Una pantalla Cuenta desde avatar; secciones de preferencias, servidor y Avanzado. Evitar hoja de perfil anidada dentro de otra navegación. | Landing breve o campo listo al tocar; teclado en una interacción; scopes Biblioteca/Catálogo solo cuando corresponda. | Actualizar automáticamente al volver y tras cambios; botón accesible en toolbar/menú. No depender de pull-to-refresh. | Reducir controles sobre el hero y superficies redundantes; navegación nativa para la versión OS actual y alternativa legacy sobria. |
| **iPad (target iOS)** | Cuenta en panel/hoja de navegación sin tapar contexto innecesariamente; preferencias legibles en ventana redimensionable. | Buscar disponible en toolbar/tab/sidebar; resultados con columna de detalle en ventanas amplias. Teclado externo y foco visibles. | Mismo estado y datos que iPhone; acción en toolbar y atajo de teclado opcional. | Adaptar densidad por ancho, soportar Split View/Stage Manager; no estirar tarjetas móviles a toda la ventana. |
| **Mac** | Preferencias en ventana/página consistente; aprovechar toolbar y menú; conservar sidebar de contenido. Evitar llevar patrones de hoja móvil literalmente. | Campo searchable de macOS, atajos de teclado, foco de campo y resultados en cuadrícula/lista; detalle en split view cuando aporte. | Botón de toolbar y comando de menú/atajo si es una acción frecuente; mostrar último refresco/error de manera discreta. | Respetar redimensionamiento, hover, teclado y sidebar colapsable; sin cápsula flotante móvil persistente. |
| **Apple TV (tvOS)** | Una sección Cuenta/Ajustes simple, alcanzable desde navegación secundaria; opciones agrupadas en filas grandes, no formularios densos. | Pantalla de búsqueda con teclado del sistema/entrada de iPhone; sugerencias útiles antes de escribir; foco siempre visible. | Actualización automática al entrar; acción manual accesible con mando, sin gesto pull. | Arte edge-to-edge, texto legible a distancia, estados de foco nativos y no más niveles de navegación de los necesarios. |
| **Apple Vision Pro (visionOS)** | Ajustes dentro de ventana familiar con controles estándar y secciones cortas. Integraciones no deben forzar una experiencia espacial. | Búsqueda en toolbar/ventana con entrada de texto del sistema y resultados adaptados al espacio disponible. | Actualización automática; acción de toolbar contextual. Comunicar estado sin overlays persistentes. | Mantener una app de ventanas familiar; evitar paneles flotantes decorativos, exceso de profundidad y gestos que compitan con el sistema. |

### Continuidad entre dispositivos Apple

- **Handoff:** al continuar detalle o reproducción, resolver el servidor/cuenta y posición; mostrar recuperación si el destino no puede conectar. No presentar Handoff como sincronización cloud garantizada.
- **Spotlight:** mantener búsqueda de elementos indexados y abrir Cuenta/resultado con contexto estable; nunca indexar información que no deba exponerse en búsqueda del sistema.
- **Now Playing/PiP/AirPlay:** conservar comportamientos de reproducción, explicar el destino activo y evitar que el rediseño de Cuenta o tabs interrumpa una sesión.
- **Cast:** mostrar solo en iOS donde el SDK está incluido; la ausencia en Mac, Apple TV y visionOS no debe dejar botones muertos.
- **App Intents:** aprovechar el intent existente de reanudar si sesión/servidor siguen válidos. Cualquier acción del sistema debe tener fallback de autenticación.
- **Widgets/Live Activities:** no son targets confirmados por este inventario; pueden ser fases separadas, no prerrequisitos del rediseño. No asumir ejecución background exacta.

Las guías de Apple recomiendan patrones de entrada apropiados a cada dispositivo: foco y Siri Remote en tvOS, sidebars adaptables en iPad/Mac y ventanas familiares en visionOS. Referencias: [HIG Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection/), [HIG Designing for tvOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-tvos/), [HIG Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars), [HIG Windows](https://developer.apple.com/design/human-interface-guidelines/windows).

## 7. Plan por fases

### Fase 0 — Validación ligera

- Capturar pantallas actuales en iPhone, iPad (anchos compacto/amplio), Mac, Apple TV y Apple Vision Pro; incluir modo claro/oscuro y navegación con teclado/mando donde aplique.
- Hacer tres recorridos: encontrar un ajuste de subtítulos, buscar un título local/no local y actualizar después de añadirlo al servidor.
- Registrar pasos, ambigüedades, problemas de foco, densidad y navegación duplicada; no cambiar todavía los tokens globales.
- Confirmar versiones de SO objetivo y comportamiento de tabs nativos/legacy en cada target.

### Fase 1 — Unificar Cuenta y Ajustes

- Crear mapa único de secciones y decidir qué opciones permanecen avanzadas.
- Mover Apariencia, Reproducción, Audio/Subtítulos, Integraciones y Diagnóstico a la arquitectura unificada.
- Cambiar nombres/rutas para que Perfil y Ajustes no se dupliquen; el avatar abre Cuenta.
- Revisar cerrar sesión y cambio de servidor con confirmación/contexto adecuados.

### Fase 2 — Rediseñar Buscar

- Definir alcance Biblioteca/Catálogo y estado inicial.
- Adoptar búsqueda nativa donde sea compatible; implementar landing breve, foco/teclado y recientes controlables.
- Simplificar filtros, orden de resultados y estados diferenciados.
- Comprobar navegación al detalle y conservación de query/resultados al volver.

### Fase 3 — Sustituir dependencia del gesto de recarga

- Definir política de frescura y deduplicación de tareas.
- Reutilizar caché mientras refresca, limitar cargas al conjunto afectado y mostrar fallos discretos.
- Añadir botón de actualizar y decidir la retirada del `.refreshable` de Home.
- Verificar estados offline, sesión caducada y refresh concurrente.

### Fase 4 — Pulido minimalista transversal

- Simplificar Home, superficies de ajustes, tarjetas y barras según capturas revisadas.
- Revisar motion, Dynamic Type, VoiceOver, contraste, teclado y foco en cada plataforma.
- Consolidar tokens/componentes solo donde reduzcan variación real.

## 8. Criterios de aceptación

- Una persona encuentra Apariencia, Audio/Subtítulos y Cerrar sesión desde una única ruta llamada Cuenta o Ajustes; no encuentra rutas duplicadas.
- Ninguna plataforma reserva un destino de contenido de primer nivel para Ajustes; Cuenta es evidente, pero la navegación sigue el modelo nativo de cada OS.
- Buscar explica dónde busca y separa biblioteca de catálogo externo; estados de error, sin resultados y proveedor no configurado son distintos.
- La primera acción de búsqueda requiere como máximo un toque para escribir y resultados aparecen progresivamente sin bloquear la biblioteca con el catálogo.
- Home se actualiza al volver según regla de frescura y después de eventos propios; conserva contenido durante carga.
- La actualización manual tiene etiqueta visible y accesible; pull-to-refresh no es necesario para descubrir ni mantener la biblioteca actualizada.
- La propuesta visual reduce capas/tarjetas redundantes sin perder estado, foco ni contraste.
- iPhone, iPad, Mac, Apple TV y Apple Vision Pro muestran navegación apropiada a su plataforma; no se fuerza una réplica del iPhone.
- Los flujos Handoff, Spotlight, Now Playing, PiP, AirPlay y Cast que ya existen siguen funcionando donde están soportados y no se muestran como acciones disponibles en targets incompatibles.

## 9. Métricas de evaluación

- Tiempo y número de pasos para cambiar idioma de audio/subtítulos.
- Éxito en encontrar un título local y un título que solo está en catálogo.
- Proporción de sesiones que llegan a resultado de búsqueda y tiempo hasta primer resultado.
- Frescura de Home al volver y número de cargas de biblioteca por sesión.
- Porcentaje de personas que buscan/usan el botón de actualizar y fallos de refresh.
- Abandono en Cuenta/Ajustes e incidencias de sesión/servidor.
- Evaluación cualitativa de densidad visual y navegación/foco en capturas por dispositivo, modo claro/oscuro y tamaños de texto.

No introducir analytics de títulos consultados o reproducidos por defecto. Métricas de producto deben ser agregadas, opt-in y no incluir credenciales.

## 10. Archivos principalmente implicados

- `Sources/ThisJellyFixFeature/RootView.swift` — destinos/tab bar por versión y plataforma.
- `Sources/ThisJellyFixFeature/HomeView.swift` — Home, acciones del avatar y `.refreshable`.
- `Sources/ThisJellyFixFeature/HomeActionPill.swift` — acceso a Cuenta y acciones sobre hero.
- `Sources/ThisJellyFixFeature/ProfileView.swift` — superficie actual de perfil.
- `Sources/ThisJellyFixFeature/ProfileSettingsView.swift` — preferencias/cuenta anidadas.
- `Sources/ThisJellyFixFeature/SettingsView.swift` — destino actual de ajustes avanzados/integraciones.
- `Sources/ThisJellyFixFeature/SearchView.swift` — campo, filtros, búsqueda local/catálogo y estados.
- `Sources/ThisJellyFixFeature/LibraryModel.swift` — carga, refresco, paginación y progreso.
- `Sources/ThisJellyFixFeature/DesignSystem/FloatingTabBar.swift`, `MareaTabBar.swift`, `MareaTheme.swift` — navegación y capas visuales compartidas.

## 11. Referencias de diseño

- [Apple HIG: Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields): la búsqueda puede ser tab de exploración o entrada directa; sugerencias, scopes y resultados simples reducen fricción.
- [Apple HIG: Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars): los tabs deben representar áreas principales y ser estables/predecibles.
- [Apple HIG: Settings](https://developer.apple.com/design/human-interface-guidelines/settings): ofrecer ajustes propios cuando controlen la experiencia; mantener una organización estable.
- [SwiftUI `refreshable`](https://developer.apple.com/documentation/swiftui/view/refreshable(action:)): el gesto estándar indica una actualización explícita al arrastrar desde el inicio del contenido; no reemplaza una política automática de frescura.
- [Apple HIG: Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection/)
- [Apple HIG: Designing for tvOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-tvos/)
- [Apple HIG: Windows](https://developer.apple.com/design/human-interface-guidelines/windows)

## 12. Estado de ejecución (2026-12-12)

Implementado en la rama `feat/minimal-ux-redesign`:

| Fase | Estado | Qué se hizo |
|---|---|---|
| 0 · Validación | ⏸ Pendiente en dispositivo | Requiere capturas y recorridos reales por plataforma; no bloquea el código. |
| 1 · Cuenta unificada | ✅ Hecho | `ProfileSettingsView` es la única pantalla Cuenta (identidad + servidor, preferencias, listas, Avanzado con integraciones/diagnóstico, cerrar sesión). `ProfileView` es un adaptador a la misma vista. Se retiró Ajustes/Cuenta de los tabs de iOS y tvOS: se abre desde el avatar. |
| 2 · Buscar | ✅ Hecho | `.searchable` nativo, scopes Todo/Biblioteca/Catálogo (catálogo solo si hay proveedor), búsquedas recientes locales borrables, filtros tras resultados y estados vacíos diferenciados (error / sin coincidencias / catálogo no configurado). |
| 3 · Actualización | ✅ Hecho | `LibraryModel.refreshIfStale(maxAge:)` + `lastLoadedAt`; botón explícito "Actualizar" en Home; se retiró `.refreshable`; las filas permanecen durante la recarga. |
| 4 · Pulido | ◐ Parcial | Entradas de fila sin re-animar al volver a Home y sombra más sobria de la barra flotante. El resto exige revisión visual por dispositivo. |

Verificación: `swift build` ✅, `swift test` ✅ 286 tests, y `xcodebuild` ✅ para los schemes `Feature-iOS`, `Feature-tvOS` y `Feature-visionOS`.

## 13. Siguiente pasada — feedback más reciente

Esta sección recoge la dirección más reciente del producto y **sustituye cualquier recomendación anterior en conflicto**. En particular, el botón de actualización descrito en el estado de ejecución se considera temporal y debe retirarse: la persona no quiere botón ni gesto manual.

### Requisitos de experiencia

1. **Recarga automática, sin control manual.** Eliminar el botón «Actualizar» del hero/Home y no volver a introducir pull-to-refresh. Actualizar cuando Home/Biblioteca vuelve a seleccionarse o la persona cambia de página/sección, con throttling para no disparar una descarga completa en cada navegación. Al reactivar la app, hacer refresh best-effort. Mantener el contenido visible durante carga. Comprobar qué datos requieren refresh completo y cuáles solo requieren actualizar progreso/solicitudes.
2. **Recomendaciones en Buscar.** La pantalla inicial de Buscar debe mostrar una selección útil antes de escribir. Combinar picks locales de biblioteca, títulos que continúan, tendencias/recomendaciones de catálogo cuando TMDB esté configurado y filas por género cuando los datos existan. Rotular de dónde viene cada sugerencia; sin proveedor, todavía debe haber recomendaciones locales. Al escribir, reemplazar o desplazar las sugerencias con resultados de búsqueda.
3. **Navbar más completo.** Actualmente los destinos reales son inconsistentes: iOS 26 expone Inicio/Buscar; la barra legacy añade Listas; tvOS expone Inicio/Buscar; macOS tiene sidebar con áreas distintas. Propuesta de áreas: **Inicio, Explorar, Buscar y Guardados**, más Cuenta desde avatar. Explorar agrupa bibliotecas/categorías; Guardados agrupa Favoritos y Listas. Solicitudes se integra en Explorar/Guardados solo si Radarr/Sonarr está configurado. No añadir Ajustes como destino de contenido. Adaptar navegación a sidebar en iPad/Mac/Vision Pro y foco remoto en Apple TV.
4. **Hero de catálogo coherente con la biblioteca.** Las fichas Jellyfin usan un hero inmersivo en `DetailView`; `CatalogDetailView` actualmente muestra backdrop corto y fila poster/título. Unificar estructura, proporción, scrim, tipografía, metadata y posición de acciones. Cambia la acción según estado: «Reproducir» si está en biblioteca, «Solicitar» si aún no está, estado de cola si se pidió y reanudación si aplica. La ficha externa debe sentirse parte del mismo producto sin ocultar que todavía no está disponible.
5. **Ajustes del reproductor más nativos.** La hoja actual es una `NavigationStack`/`List` con icono de engranaje y subhojas; aunque usa controles SwiftUI, visualmente se percibe como ajustes de app incrustados en vídeo. Rediseñar como menú/panel contextual propio de reproducción: controles primarios claros y opciones técnicas agrupadas en una presentación nativa por plataforma. En iPhone/iPad usar sheet compacta con filas estándar y valores actuales; en Mac popover/menú o panel apropiado a la ventana; en tvOS overlay de foco y filas grandes; en visionOS sheet/ventana familiar. Audio, subtítulos, velocidad y calidad deben seguir disponibles. Evaluar AVPlayerViewController solo como referencia/prototipo porque la integración de segmentos, subtítulos externos y Cast puede quedar fuera de sus controles nativos.
6. **Perfil/Cuenta con secciones claras.** La vista única ya se titula Cuenta, pero aún presenta un header de perfil, un grupo Preferencias (Apariencia, Reproducción, Audio y subtítulos, Avanzado), Tus listas y Cerrar sesión como bloques distintos y visualmente cargados. Reorganizar en: **Cuenta y servidor** (identidad, servidor/usuario), **Reproducción** (audio/subtítulos y saltos), **Apariencia**, **Organización** (Favoritos/Listas) y **Avanzado** (integraciones/diagnóstico); cerrar sesión al final, como acción secundaria. Reducir iconos en cajas de color, subtítulos repetidos y tarjetas anidadas; usar filas nativas agrupadas donde resulte natural.

### Detalle multiplataforma de esta pasada

| Target | Navbar y búsqueda | Recarga | Player y perfil |
|---|---|---|---|
| **iOS (iPhone/iPad)** | Hacer visibles Inicio, Explorar, Buscar y Guardados sin un tab de Ajustes; Cuenta con avatar. iPhone usa tabs compactos; iPad puede convertirlos en sidebar/split view. Buscar enseña recomendaciones antes de editar el campo. | En cambio/reselección de área y foreground, con intervalo mínimo y sin UI manual. | Sheet de reproducción compacta con controles SwiftUI estándar; Cuenta con grupos claros. iPad respeta ancho, pointer, teclado y Stage Manager. |
| **macOS** | Sidebar con Inicio, Explorar/bibliotecas, Buscar, Guardados y solicitudes configuradas; Cuenta desde toolbar/menu/avatar. Buscar con recomendaciones y campo nativo/teclado. | Al activar área/ventana y volver a Home, deduplicado por edad del snapshot; sin botón. | Popover/panel contextual en player, keyboard shortcuts y foco; Cuenta organizada en filas/sections macOS, no tarjeta móvil gigante. |
| **tvOS (Apple TV)** | Agregar Explorar y Guardados además de Inicio/Buscar. Focus engine nativo, búsquedas sugeridas antes de teclado, entrada desde iPhone si sistema lo proporciona. | Al entrar/cambiar tab y al regresar a foreground; sin gesto pull ni botón. | Ajustes como overlay de reproducción seleccionable con mando; Cuenta secundaria, texto grande y pocas filas por pantalla. |
| **visionOS (Apple Vision Pro)** | Navegación con áreas Inicio/Explorar/Buscar/Guardados en ventana; permitir sidebar/toolbar del sistema cuando el ancho lo permita. Recomendaciones visibles en la landing. | Al reaparecer/activar ventana y cambiar sección, sin control manual. | Panel nativo de reproducción dentro de ventana/sheet; Cuenta en ventana familiar. No hacer que Ajustes sea espacial por decoración. |

### Orden de implementación recomendado

1. **Navbar y Cuenta:** definir `MareaTab` y destinos consistentes; resolver dónde viven Explorar, Favoritos, Listas y Solicitudes; reducir secciones de Cuenta.
2. **Actualizar por navegación:** quitar el botón del hero y conectar `refreshIfStale` al cambio/reselección de áreas relevantes en cada target. Mantener actualización por eventos propios y foreground; refresco por edad, no por cada `onAppear` repetido.
3. **Recomendaciones de Buscar:** reusar `LibraryRecommender`/`DiscoveryModel` sin bloquear el campo; estados diferenciados por proveedor y plataforma. El landing actual tiene búsquedas recientes y mensaje, pero aún no recomendaciones.
4. **Hero compartido:** separar composición visual reutilizable del modelo de acciones para DetailView y CatalogDetailView.
5. **Player nativo:** crear especificación/maqueta por target antes de sustituir la hoja existente; preservar compatibilidad con audio/subtítulos/Cast/segmentos.
6. **Revisión visual en todo el ecosistema:** capturas y recorridos en iPhone, iPad, Mac, Apple TV y Vision Pro; revisar foco, teclado, mando, tamaño de texto, modo claro/oscuro.

### Aceptación específica

- No queda botón de recarga en Home ni `.refreshable` en las vistas donde el gesto se quiere eliminar.
- Cambiar de área o volver a Home muestra datos actualizados si el snapshot supera el límite de frescura; requests duplicadas se agrupan.
- Buscar enseña recomendaciones útiles sin query en todos los targets; opciones externas desaparecen con una alternativa local cuando no hay TMDB.
- Navbar expone las áreas solicitadas con la convención adecuada a cada OS; no muestra controles sin destino ni acceso muerto.
- Una ficha de catálogo mantiene misma jerarquía visual que una ficha Jellyfin y comunica con claridad el estado/acción disponible.
- Los ajustes del reproductor se perciben como controles contextuales de reproducción y siguen usando interacción nativa por plataforma.
- Cuenta presenta cinco grupos mentales claros, reduce decoración de filas y deja Cerrar sesión como acción aparte.

### Referencias Apple adicionales

- [HIG: Search fields](https://developer.apple.com/design/human-interface-guidelines/search-fields): la búsqueda puede mostrar sugerencias y contenido para explorar antes de escribir.
- [HIG: Focus and selection](https://developer.apple.com/design/human-interface-guidelines/focus-and-selection/): el foco debe ser evidente y coherente con mando, teclado y control indirecto.
- [HIG: Designing for tvOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-tvos/): arte, legibilidad a distancia y navegación Siri Remote.
- [HIG: Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars): navegación amplia y jerárquica en iPad, Mac y visionOS.

## 14. Ejecución de la siguiente pasada (2026-12-13)

| Requisito | Estado | Qué se hizo |
|---|---|---|
| 1 · Recarga automática | ✅ Hecho | Se retiró el botón «Actualizar» del hero (nunca hubo pull-to-refresh tras la pasada anterior). `refreshArea` refresca por edad al cambiar/reseleccionar área y `scenePhase` hace refresh best-effort al volver a primer plano en iOS/macOS/tvOS/visionOS. `refreshIfStale` agrupa peticiones; las filas siguen visibles. |
| 2 · Recomendaciones en Buscar | ✅ Hecho | Landing con «Continuar viendo», «Recomendado para ti» (`LibraryRecommender`), filas «Porque te gusta …» y filas de catálogo (tendencias/para ti) cuando TMDB está configurado. Cada fila indica su fuente; sin proveedor siguen las locales. |
| 3 · Navbar por áreas | ✅ Hecho | `MareaTab` = Inicio, Explorar, Buscar, Guardados (+ Cuenta desde avatar). Nuevas `ExploreView` y `SavedView` (Favoritos + Listas). Solicitudes en Explorar solo con Radarr/Sonarr. iOS/iPad (sidebar adaptable), macOS sidebar, tvOS y visionOS con las mismas áreas. |
| 4 · Hero de catálogo | ✅ Hecho | `CatalogDetailView` usa la misma composición que `DetailView`: backdrop inmersivo, scrim, eyebrow, tipografía, metadata y acciones. La acción cambia según estado (en biblioteca / cola / solicitar / opciones). |
| 5 · Ajustes del reproductor | ◐ Parcial | Se renombró a «Reproducción», el acceso pasa a un icono contextual (`slider.horizontal.3`) y en iOS se presenta como sheet compacta con detents. La reespecificación completa por target (popover macOS, overlay tvOS) queda pendiente, como el propio plan indica. |
| 6 · Cuenta por grupos | ✅ Hecho | Cinco grupos: identidad/servidor (header), Reproducción, Apariencia, Organización (Favoritos/Listas) y Avanzado; cerrar sesión aparte. Filas agrupadas nativas, iconos sin caja de color y subtítulos recortados. |

Verificación de esta pasada: `swift build` ✅, `swift test` ✅ 286 tests y `xcodebuild` ✅ para `Feature-iOS`, `Feature-tvOS` y `Feature-visionOS` (proyecto regenerado con `xcodegen` por los archivos nuevos).

Pendiente real: validación visual y de foco con capturas/dispositivos (Fase 0 del plan original) y la especificación del panel de reproducción por target.

