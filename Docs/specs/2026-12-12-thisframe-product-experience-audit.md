# THISFRAME — auditoría de producto y propuesta de evolución

**Fecha:** 12 de diciembre de 2026  
**Alcance:** auditoría estática del código compartido SwiftUI, Core, Networking, Discovery y Playback, junto con la estructura de targets y la documentación existente. No se ejecutó la app en simuladores ni se inspeccionó visualmente una compilación. Las observaciones de interfaz se basan en implementación, no en capturas o mediciones de uso.

## 1. Resumen ejecutivo

THISFRAME ya cuenta con una base funcional amplia: conexión y acceso a Jellyfin, Home visual con arte real, búsqueda, fichas, favoritos, listas, integraciones de catálogo y solicitudes, y un reproductor con continuidad, subtítulos y funciones del sistema Apple. También hay una identidad visual propia en MareaTheme y componentes reutilizables.

La mayor oportunidad no está en sumar funciones de forma indiscriminada. Está en hacer que el usuario llegue al primer contenido sin conocimientos técnicos, que la biblioteca se mantenga al día sin intervención constante y que la app conecte el descubrimiento, las solicitudes y la reproducción en un flujo continuo. Después, hay espacio para una experiencia más personal, familiar y consciente de la calidad multimedia.

**Visión:** THISFRAME es la puerta más clara y agradable a una biblioteca multimedia que el usuario controla. Conecta servidor, contenido y dispositivos sin convertir la configuración en una barrera; ayuda a descubrir algo que ver; y retoma la reproducción con la menor fricción posible.

**Apuestas de producto prioritarias:**

1. Onboarding guiado desde servidor vacío hasta primera reproducción.
2. Biblioteca que se actualiza automáticamente y explica cuándo se sincronizó.
3. Diagnóstico y recuperación de problemas de servidor para usuarios no técnicos.
4. Ciclo cerrado entre descubrir, solicitar en Radarr/Sonarr y reproducir cuando esté disponible.
5. Continuidad y preferencias por usuario entre dispositivos.

## 2. Estado actual inspeccionado

### Pantallas, funciones y flujos existentes

| Área | Estado observado en el proyecto |
|---|---|
| Conexión y cuenta | Conexión con servidor, probe, login Jellyfin, restauración de sesión, cierre de sesión y manejo de expiración. |
| Inicio | Hero de series con acción para reanudar o abrir el detalle; filas de biblioteca; continuar viendo, episodios nuevos, añadidos recientes y recomendaciones locales; chips de categorías; esqueletos, errores y reintentos. |
| Descubrimiento | Filas de catálogo externo y recomendaciones basadas en biblioteca, con TMDB configurable. Los datos externos se contrastan con los títulos locales. |
| Búsqueda | Búsqueda de biblioteca, filtros por tipo/género, estados vacío/error y una sección de catálogo externo cuando hay proveedor configurado. |
| Biblioteca | Cuadrícula paginada de vistas/categorías del servidor. |
| Fichas | Películas y series con arte, sinopsis, metadatos, favoritos/visto, temporadas, episodios y reproducción/reanudación. Fichas separadas de catálogo para solicitudes Radarr/Sonarr. |
| Organización | Favoritos Jellyfin y listas personales. No son equivalentes a una watchlist necesariamente, y su utilidad depende de distinguirlas en navegación. |
| Solicitudes | Gestión de la cola de Radarr/Sonarr y seguimiento de estado; las solicitudes pueden detectarse como disponibles cuando aparecen en la biblioteca. No son descargas offline al dispositivo. |
| Reproductor | AVPlayer, controles, progreso, selección de pistas, tamaño de subtítulos, velocidad, opciones de calidad, saltos de segmentos disponibles, lista/avance/retroceso de episodios y gestos de zoom/búsqueda. |
| Sistema Apple | PiP y restauración en iOS, AirPlay, Now Playing/comandos remotos, Handoff y Spotlight. Cast está limitado a iOS según el proyecto. |
| Preferencias | Apariencia clara/oscura, preferencias de idioma de audio/subtítulos y tamaño de subtítulos. |
| Plataformas | iOS con tabs; macOS con NavigationSplitView; tvOS con navegación nativa por tabs; visionOS comparte áreas de interfaz con restricciones de APIs. |

### Fortalezas

- **Identidad visual definida:** Crimson Frame, fondos/superficies adaptables, escala de espaciado y radios en MareaTheme.
- **Diseño guiado por el contenido:** hero y tarjetas usan artwork real del servidor, no imágenes de muestra.
- **Continuidad de reproducción:** reanudación, progreso Jellyfin, Handoff, PiP, Now Playing y cambio de episodio están contemplados.
- **Reproducción completa:** selección de audio/subtítulos, subtítulos externos, velocidad, opciones de calidad y segmentos cuando el servidor los ofrece.
- **Base de componentes:** FeaturedHeroView, RowSection, ResumeCardView, SkeletonView, badges, chips y barras de progreso.
- **Estados de carga/error:** Home, búsqueda, grids, listas y solicitudes contemplan varios estados y reintentos.
- **Descubrimiento existente:** recomendaciones locales explicables y catálogo TMDB opcional; solicitudes integrables con Radarr/Sonarr.
- **Capacidades nativas valiosas:** Spotlight, Handoff, PiP, AirPlay y Now Playing aportan diferenciación real.

### Debilidades y oportunidades

- El flujo técnico de servidor/login puede seguir siendo una barrera para quien no sabe qué es una URL de Jellyfin, una biblioteca, TMDB o Radarr.
- Home tiene muchas fuentes potenciales de filas y sus datos varían por biblioteca; conviene dar control y explicar recomendaciones.
- El hero inspeccionado prioriza series y se construye con heurísticas ligadas a nombres concretos de filas. Películas, arte ausente y bibliotecas pequeñas necesitan igual cuidado.
- El usuario puede no saber si un título está en Jellyfin, en catálogo externo o en proceso de solicitud.
- Existe actualización al volver a primer plano en ciertos flujos y tras cerrar el reproductor; falta una estrategia de frescura consistente que informe al usuario y se recupere bien.
- Favoritos y listas están separados, pero su jerarquía cambia entre plataformas; Favoritos no aparece como destino equivalente en el sidebar de macOS.
- Cuenta, perfil, preferencias de reproducción e integraciones se reparten entre varias superficies.
- El reproductor es capaz, pero opciones de calidad y datos técnicos pueden no existir para todas las rutas; hay que mostrar solo información conocida.
- No se ha certificado VoiceOver, Dynamic Type, contraste sobre artwork, foco remoto, teclado, Reducir movimiento ni comportamiento bajo fallos de red.
- El estado de auditoría no incluye métricas reales de uso, revisión visual de simulador ni pruebas con distintos servidores/bibliotecas.

## 3. Auditoría por pantalla

| Pantalla | Objetivo y organización actual | Recomendación concreta | Prioridad |
|---|---|---|---|
| Bienvenida/conexión | Añadir o recuperar un servidor. | Guiar con lenguaje simple, probar dirección antes del login y separar error de red, TLS, credenciales y permisos. Mantener entrada manual aunque exista descubrimiento local. | P0 |
| Login | Autenticar usuario Jellyfin. | Presentar servidor confirmado, usuario/contraseña, errores recuperables y opción de cambiar servidor. No guardar contraseñas fuera de Keychain. | P0 |
| Home | Reanudar y descubrir en hero y estanterías. | Dar primacía a Continuar viendo; equilibrar hero entre retomar y descubrir; exponer por qué aparece una recomendación; ocultar/reordenar filas más adelante; eliminar duplicados y filas vacías. | P0 |
| Buscar | Encontrar contenido local y externo. | Separar claramente «En tu biblioteca» de «Descubrir y solicitar»; filtros persistentes por tipo/género y orden solo si el endpoint lo soporta; mantener alcance y proveedor visibles. | P0 |
| Cuadrícula de biblioteca | Explorar una vista/categoría paginada. | Mostrar biblioteca/categoría actual; conservar filtro y posición al volver; distinguir carga inicial de carga de página; incluir ordenar/filtrar solo con soporte real. | P1 |
| Detalle de película | Decidir reproducir, reanudar, marcar o guardar. | CTA principal inequívoco; metadatos compactos y legibles; sinopsis expandible; datos técnicos solo cuando estén disponibles y sean fiables. | P0 |
| Detalle de serie | Elegir temporada/episodio y continuar. | Elevar el episodio recomendado para continuar; aclarar temporada/progreso/estado visto; autoavance cancelable y ajuste posterior. | P0 |
| Detalle de catálogo | Solicitar contenido ausente del servidor. | Indicar que todavía no está disponible en Jellyfin; explicar proveedor y estado; una vez importado, cambiar a CTA Reproducir. Aclarar las acciones destructivas. | P1 |
| Reproductor | Ver y ajustar reproducción. | Dar feedback inmediato de preparación; controles primarios simples; sheet agrupado de audio, subtítulos, velocidad y calidad; distinguir calidad solicitada de efectiva; alternativa visible a gestos. | P0 |
| Listas | Organizar selecciones propias. | Explicar que las listas se almacenan en Jellyfin y qué sincronizan; crear/editar con acciones directas y estados de contenido ausente. | P1 |
| Favoritos | Acceder a elementos marcados. | Mantenerlo claramente distinto de listas; agrupar por tipo; corregir diferencias de navegación entre macOS e iOS. | P1 |
| Solicitudes | Seguir trabajos Radarr/Sonarr. | Nombrar con precisión; mostrar actualización, progreso y resultado; botón «Ya disponible» cuando el contenido entre en Jellyfin. | P0/P1 |
| Perfil y ajustes | Gestionar cuenta, servidor y preferencias. | Agrupar Cuenta/Servidor, Reproducción, Apariencia, Integraciones y Diagnóstico. Evitar que el usuario busque una opción en dos lugares. | P0 |
| Picker de Cast/AirPlay | Elegir destino de reproducción. | Aclarar el estado de conexión y qué funciones controla THISFRAME; diferenciar Cast iOS del selector AirPlay nativo. | P1 |

## 4. Apuestas de producto para ampliar los horizontes

Estas propuestas complementan el trabajo visual con mejoras de valor cotidiano. No se asume que estén implementadas, salvo donde se indica expresamente.

| Apuesta | Experiencia propuesta | Valor | Complejidad y dependencias | Prioridad |
|---|---|---|---|---|
| **Onboarding de servidor a primera reproducción** | Asistente corto para encontrar/introducir servidor, probar conexión, iniciar sesión, comprobar permisos/bibliotecas y llegar a una Home útil. Opciones TMDB, Radarr/Sonarr y proveedores de subtítulos aparecen después y son opcionales. | Convierte una app técnica en una experiencia que entrega valor en la primera sesión; reduce abandonos por configuración. | **M.** Probe, auth y APIs actuales. Descubrimiento de servidores LAN requiere permisos y protocolos compatibles; debe ser voluntario y nunca reemplazar entrada manual. | **P0** |
| **Actualización automática de biblioteca** | Refrescar al volver a la app, después de eventos propios y en segundo plano cuando el SO lo permita; mostrar última actualización, mantener contenido en pantalla y ofrecer «Actualizar ahora». | El contenido nuevo aparece sin que el usuario entienda escaneos de servidor ni tenga que refrescar a mano. | **M** para foreground y acciones; **A** para sincronización de fondo fiable. El servidor controla su escaneo. iOS no garantiza ejecución a una hora concreta. Un canal de eventos Jellyfin debe comprobarse por versión y reconexión antes de depender de él. | **P0** |
| **Diagnóstico y recuperación** | Estado de red, TLS, autenticación, permisos y compatibilidad; explicar el siguiente paso y permitir reintentar sin borrar la configuración. Diagnóstico exportable con secretos redactados. | Hace resolubles los problemas de instalación y cambios de red sin soporte técnico. | **M.** Aprovecha probe existente; definir errores y ocultar secretos/direcciones sensibles en registros compartidos. | **P0** |
| **Solicitud → disponibilidad → reproducción** | El usuario pide desde catálogo; THISFRAME sigue cola y biblioteca; cuando el elemento aparece en Jellyfin, la ficha se convierte en reproducible y, opcionalmente, se notifica. | Cierra el salto entre catálogo, *Arr* y Jellyfin; no obliga a comprobar tres servicios. | **M.** Ya existen cola/polling de *Arr* y detección de disponibilidad por TMDB ID; robustecer casos sin ID y gestión de escena. | **P0/P1** |
| **Centro de continuidad** | «Seguir viendo» actualizado con estado de Jellyfin, Handoff reforzado y resolución comprensible si dos dispositivos avanzan en paralelo. | La biblioteca se siente coherente en iPhone, Mac y Apple TV. | **M.** Progreso y Handoff existen. La última posición fiable depende de lo que reporte servidor/cliente; si no se puede arbitrar, dejar elegir. | **P1** |
| **Preferencias por usuario Jellyfin** | Idioma, subtítulos, apariencia y filas de Home ajustados por usuario; cambio de cuenta limpia datos privados locales. | Evita mezclar preferencias e historial en hogares compartidos. | **M.** Jellyfin ya ofrece identidad de usuario; no crear cuentas paralelas. Asegurar aislamiento de credenciales, caché y recomendaciones. | **P1** |
| **Colecciones por intención** | Colecciones como «algo corto», «para ver en familia» o «ciencia ficción ligera», basadas en metadatos existentes y reglas editables/explicables. | Resuelve «no sé qué poner» con control y transparencia, sin caja negra. | **M** para reglas locales; **A** para semántica/ML. No inferir clasificación sensible si no hay fuente confiable. | **P1** |
| **Estado de acceso fuera de casa** | Probar alcance del servidor y mostrar qué comprobar si solo funciona en LAN; explicar TLS/DNS/ruta sin reconfigurar automáticamente el servidor. | Evita descubrir durante un viaje que la biblioteca no es accesible. | **M.** Probe y guía; acceso remoto depende del propietario, firewall, DNS, certificados y servidor. | **P1** |
| **Modo de conexión limitada** | Ajustar tamaño de artwork, precarga y avisos de red móvil; reintentar al recuperar conexión. | Menos consumo y mejor uso en redes débiles. | **M.** Offline real es proyecto separado con almacenamiento, expiración y soporte del servidor; no confundirlo con peticiones *Arr*. | **P2** |
| **Peticiones compartidas del hogar** | Lista familiar compartida con prioridad/voto y aviso cuando un título llega. | Hace THISFRAME útil como centro de coordinación de una biblioteca común. | **A.** Requiere identidad/permisos y probablemente servicio backend. Probar primero listas Jellyfin existentes como MVP. | **P2** |
| **Widgets y App Intents** | Reanudar desde Siri/Shortcuts/Spotlight y widget de Continuar viendo. | Menos pasos hasta reproducir y mejor integración del ecosistema. | **M/A.** Existe ResumePlaybackIntent y Spotlight; auditar alcance actual. Widget requiere snapshot/cache segura y nuevo target. | **P1/P2** |
| **SharePlay / watch party** | Invitar a otra persona a ver un contenido y mantener sincronía. | Experiencia social premium. | **A.** Sincronización, buffering, invitaciones y compatibilidad del servidor; probar SharePlay como experimento acotado antes de un sistema propio. | **P3** |

### Onboarding: flujo recomendado

1. **Bienvenida:** «Conecta tu biblioteca Jellyfin» con acción principal y explicación breve; no pedir API keys aún.
2. **Servidor:** introducir URL o iniciar descubrimiento local voluntario; validar formato y conexión con feedback claro.
3. **Cuenta:** autenticar y guardar la sesión de forma segura; errores específicos con acción siguiente.
4. **Biblioteca:** comprobar bibliotecas y permisos; informar si están vacías o el servidor todavía las está cargando.
5. **Primera Home:** skeleton con progreso y contenido real; ofrecer ayuda si no hay títulos o imágenes.
6. **Complementos opcionales:** presentar catálogo externo, Radarr/Sonarr y subtítulos solo después de que la reproducción principal funcione.
7. **Checklist persistente:** diagnóstico, cambiar servidor/usuario y activar complementos desde Cuenta; reabrir onboarding sin borrar preferencias.

**Métricas sugeridas:** conversión de instalación a primer play, tiempo hasta primer play, porcentaje de probes fallidos recuperados, abandono por paso y errores de login. Instrumentación mínima y opt-in; no recopilar títulos ni credenciales.

### Actualización automática: política recomendada

- Refrescar al primer inicio, al volver a primer plano tras un intervalo razonable, con pull-to-refresh y después de eventos propios como terminar reproducción o enviar una solicitud.
- Actualizar solo la fila afectada si basta; el código ya refresca progreso en ciertos flujos y no conviene volver a cargar toda la biblioteca sin necesidad.
- Conservar el contenido anterior mientras carga; mostrar última actualización solo si el último refresco tuvo éxito; ofrecer reintento sin vaciar la pantalla.
- En segundo plano, usar mecanismos nativos como best effort y dejar claro que iOS puede aplazar tareas. No prometer sincronización en tiempo real.
- Comprobar soporte de eventos Jellyfin antes de adoptarlos; mantener refresco al foreground como mecanismo de recuperación.
- Evitar peticiones constantes cuando no hay cambios, servidor inaccesible o app inactiva.

**Métricas sugeridas:** edad de biblioteca al abrir Home, contenido nuevo visible sin acción manual, fallos de refresco, solicitudes detectadas como disponibles y peticiones por sesión.

### Ideas ambiciosas condicionadas a evidencia

- **Varios servidores:** puede servir a usuarios avanzados, pero añade duplicados, orden, autenticación y seguridad. Validar demanda antes de mezclar bibliotecas.
- **Descubrimiento entre servicios:** aporta conveniencia, pero aumenta dependencias de cuentas, disponibilidad y mantenimiento. Jellyfin debe seguir siendo el centro.
- **Asistente conversacional:** explorar solo si explica sus resultados, protege privacidad y resuelve mejor que colecciones basadas en reglas.
- **Automatización del servidor:** recomendar pasos de configuración está bien; cambiar firewall, bibliotecas o *Arr* sin intervención no. El propietario conserva control.
- **Live Activities/watchOS:** evaluar después de las mejoras de continuidad; Now Playing y PiP ya cubren una parte del caso de reproducción activa.

## 5. Identidad visual y Design System

### Filosofía visual

**Marea como cine personal:** fondos neutros profundos por defecto, artwork como fuente de color y Crimson Frame reservado para acción, selección y progreso. Mantener el modo claro plenamente soportado. Usar material translúcido en controles flotantes cuando se superponen al contenido; no convertir toda superficie en vidrio.

### Tokens

MareaTheme ya centraliza fondos dark/light, superficies, acento, contraste de texto, espaciado y radios. Completar tokens semánticos:

| Familia | Tokens/criterio propuesto |
|---|---|
| Color | `background`, `surface`, `surfaceElevated`, texto primario/secundario, acento/acento de texto, éxito, aviso, error y foco. Arte nunca reemplaza contraste de controles. |
| Tipografía | San Francisco y estilos dinámicos del sistema; jerarquía editorial para hero, título/metadata de detalle, cuerpo legible y etiquetas compatibles con Dynamic Type. |
| Espaciado | Escala existente 4/8/16/24/32; documentar usos y reducir valores locales repetidos. |
| Forma | Radios existentes para pequeño, tarjeta y hero; radio grande reservado a superficies destacadas. |
| Movimiento | Transiciones breves para cambios de estado; evitar animar estanterías completas al refrescar; respetar Reducir movimiento. |
| Material | Material nativo en barras/sheets flotantes y controles sobre vídeo; superficies opacas en contenido y ajustes. |

### Componentes a consolidar

1. `MediaCard` con variantes poster, landscape, compacta y resume; badge, progreso, foco remoto y etiqueta VoiceOver consistentes.
2. `SectionHeader` con título, contexto y acción Ver todo.
3. `PrimaryPlaybackButton` para reproducir, reanudar, preparar o mostrar indisponibilidad.
4. `MetadataLine`, `TrackPicker`, `PlaybackStatus` y `EpisodeRow`.
5. `SearchField`, `FilterChip`, `EmptyState`, `InlineError` y skeletons.
6. `PreferenceRow`, `SettingsGroup`, `ServerStatus` y confirmación de acción destructiva.

Priorizar componentes SwiftUI nativos cuando aporten comportamiento y semántica. Las tarjetas y el hero sí pueden expresar identidad propia. Las barras deben mantener destinos/etiquetas previsibles; Apple recomienda navegación adaptable y apariencia de tabs sobria cuando el contenido ya aporta color ([HIG: Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars), [HIG: Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars)).

## 6. Navegación por plataforma

- **iPhone:** conservar tabs de primer nivel, cada uno con pila propia. Evaluar si Favoritos y Listas son destinos separados o una sección «Guardados». Llevar ajustes dentro de Perfil/Cuenta para no gastar un tab en configuración.
- **iPad:** navegación adaptable a sidebar y split view (biblioteca → detalle) cuando el ancho lo permita. Soportar multitarea, Stage Manager, teclado y pointer.
- **macOS:** sidebar persistente con Inicio, Bibliotecas, Buscar, Guardados, Solicitudes y Cuenta; toolbar para acciones del contexto; detalle en columna adyacente cuando ayude. Corregir el destino de Favoritos y conservar navegación al cambiar áreas.
- **tvOS:** pocas áreas principales, foco predecible, tarjetas grandes, estanterías y búsqueda optimizadas para mando. No trasladar filtros táctiles.
- **visionOS:** navegación espacial sobria y legible; validar ventanas y controles nativos. No prometer reproducción inmersiva sin soporte de formato y pruebas.

## 7. Reproductor premium

El reproductor ya tiene base avanzada. La evolución debe reducir incertidumbre y hacer descubribles sus capacidades:

- Dar feedback inmediato al preparar, cargar y recuperar reproducción; nunca dejar una pantalla negra sin explicación.
- Diferenciar calidad solicitada de formato/resolución conocida; mostrar «Automática» si no hay dato real.
- Etiquetar pistas por idioma y canales/codec solo cuando estén reportados; destacar selección activa.
- Mantener preferencia de audio/subtítulos por usuario, con override por reproducción.
- Hacer visible «Desactivados» y el estado de descarga/error de subtítulos externos.
- Autoavance con cuenta atrás cancelable; saltar intro/créditos solo con marcas de segmento disponibles.
- Probar bloqueo, interrupciones, rutas AirPlay/Cast, pérdida de red, PiP, Now Playing y fin de contenido.
- Añadir alternativas accesibles a gestos, etiquetas de tiempo/progreso para VoiceOver y foco de tvOS/teclado.

## 8. Ecosistema Apple y límites técnicos

| Integración | Estado observado / oportunidad | Dependencia |
|---|---|---|
| iOS/iPadOS/macOS | SwiftUI compartido; falta completar adaptación de navegación, multitarea, teclado y estado entre áreas. | Cliente y diseño por plataforma. |
| tvOS | Target y navegación propia; mando/foco son requisitos principales. | AVPlayer, cliente y Jellyfin. |
| visionOS | Target existente; mantener guardas de APIs y validar interfaz específica. | OS, formatos y pruebas. |
| AirPlay | Reproductor observa ruta y usa selector nativo; mejorar feedback de cambio/retorno. | AVFoundation/OS y contenido. |
| Google Cast | Integración solo iOS según configuración actual. | SDK Google Cast y receiver compatible. |
| PiP | Existe en iOS, incluido retorno a fullscreen. | AVPlayer/OS. |
| Now Playing | Controlador de sistema implementado; revisar metadata y comandos en transiciones/rutas. | MediaPlayer/OS. |
| Handoff | Actividades de navegación, detalle y reproducción implementadas; reforzar casos de servidor inaccesible/sesión caducada. | Mismo servidor y estado transferible. |
| Spotlight | Indexador implementado; asegurar deep link robusto y limpieza/reindexación. | Core Spotlight y datos locales. |
| App Intents | Existe `ResumePlaybackIntent`; auditar alcance real antes de proponer nuevos. | App Intents y sesión válida. |
| Widgets | No confirmados en el código inspeccionado. Un widget de Continuar viendo puede ayudar si cache y permisos son seguros. | Widget target, snapshots y actualización limitada. |
| Live Activities | No confirmadas. Evaluar solo si aportan más que Now Playing/PiP. | ActivityKit y ciclo de vida. |
| SharePlay/watchOS | No confirmados; deben ser iniciativas separadas. | Sincronía, targets, conectividad y mantenimiento. |

## 9. Comparativa de referencias

Comparación de patrones de producto, no inspección visual de versiones instaladas.

| Referencia | Patrón destacado | Oportunidad para THISFRAME |
|---|---|---|
| Apple TV | Continuidad/Up Next y presentación editorial. | Unificar reanudación y dar contexto sin fingir catálogo comercial. |
| Apple Music | Navegación por áreas y controles del contenido activo. | Mantener orientación y retorno rápido a reproducción. |
| Apple Photos | Búsqueda y colecciones sobre contenido personal. | Organizar biblioteca con filtros, estado y privacidad. |
| Netflix | Descubrimiento visual, jerarquía por filas y CTA claro. | Adoptar ritmo de exploración, no recomendaciones opacas o promoción agresiva. |
| Disney+ | Colecciones y universos editoriales. | Usar colecciones solo si Jellyfin o el usuario las proveen. |
| Infuse | Foco en reproducción, formatos, metadatos, servidores, PiP y continuidad. | Competir en confianza de reproducción y claridad técnica. Ver [Infuse](https://firecore.com/infuse) y su [integración con Jellyfin](https://support.firecore.com/hc/en-us/articles/360006462093-Streaming-from-Plex-Emby-and-Jellyfin). |
| Plex | Descubrimiento y organización sobre servidor personal. | Mantener la autoridad del servidor clara y evitar agregación innecesaria. |
| Jellyfin | Control del servidor, progreso y datos propios. | Ser fiel a lo que servidor y plugins realmente ofrecen; explicar límites. |

## 10. Priorización

Escala de complejidad: **B** baja, **M** media, **A** alta.

| Prioridad / tipo | Propuesta | Valor e impacto | Complejidad / dependencias |
|---|---|---|---|
| P0, funcional | Onboarding servidor a primera reproducción. | Muy alto: reduce barrera de entrada. | M; probe, auth, bibliotecas. |
| P0, funcional | Actualización de Home al volver, tras acciones y en segundo plano best effort. | Muy alto: contenido confiable y fresco. | M/A; límites del OS y Jellyfin. |
| P0, UX | Diagnóstico de conexión/sesión con recuperación. | Alto: evita abandono y soporte manual. | M; probe y matriz de errores. |
| P0, funcional | Cerrar flujo de solicitud hasta disponibilidad y reproducción. | Alto: conecta funciones hoy separadas. | M; *Arr*, matching y biblioteca. |
| P0, visual/UX | Jerarquía y estados consistentes en Home, ficha, búsqueda y player. | Alto: mejora cada sesión. | M; Design System. |
| P0, accesibilidad | VoiceOver, Dynamic Type, contraste, teclado, foco tvOS y Reducir movimiento. | Alto: uso universal y calidad nativa. | M; evaluación por plataforma. |
| P0, playback | Feedback de preparación, pistas y calidad conocida. | Alto: confianza y menos confusión. | M; AVPlayer/Jellyfin varían. |
| P1, funcional | Orden/visibilidad de Home y recomendaciones explicables. | Alto: personalización útil. | M; persistencia local inicial. |
| P1, funcional | Filtros/orden soportados y contexto restaurado en biblioteca. | Medio-alto. | M; endpoints Jellyfin. |
| P1, funcional | Preferencias de audio/subtítulos por usuario. | Alto en hogares multilingües. | M; selección y persistencia. |
| P1, Apple | Profundizar Spotlight/App Intents existentes. | Medio-alto: acceso directo al contenido. | M; auth y deep links. |
| P2, funcional | Ocultar contenido, historial y estadísticas personales. | Medio; más control sobre biblioteca. | M/A; privacidad y consistencia. |
| P2, Apple | Widgets de Continuar viendo. | Medio. | M/A; cache y refresh limitado. |
| P2, funcional | Modo de viaje/conexión limitada; offline si existe soporte adecuado. | Medio. | M para ahorro de datos, A para offline. |
| P2, social | Lista familiar de solicitudes. | Medio-alto en hogares. | A; identidad/backend o capacidades Jellyfin. |
| P3, experimental | Recomendación semántica/asistente. | Potencial alto, riesgo de caja negra. | A; datos, privacidad, coste y evaluación. |
| P3, experimental | Watch party/SharePlay. | Diferenciación posible. | A; sincronía y plataformas. |

**No priorizar ahora:** cuentas paralelas si Jellyfin ya gestiona usuarios; offline prometido usando únicamente integraciones *Arr*; datos de HDR/bitrate no confirmados; IA sin datos suficientes/consentimiento; automatizar cambios de red/servidor sin intervención del propietario.

## 11. Roadmap recomendado

### Etapa 0 — Primer valor y confiabilidad

- Diseñar onboarding y diagnóstico de servidor a primera reproducción.
- Definir política de actualización: foreground, pull-to-refresh, progreso, solicitudes y best effort en background.
- Añadir frescura/errores recuperables sin vaciar contenido.
- Medir conversión a primer play con telemetría mínima, opt-in y sin títulos privados.

### Etapa 1 — Coherencia y accesibilidad

- Cerrar tokens semánticos y patrones comunes.
- Consolidar tarjetas, botones, filas, errores, vacíos y skeletons.
- Resolver diferencias de navegación iOS/macOS/tvOS.
- Auditoría manual de accesibilidad y foco en cada plataforma.

### Etapa 2 — Descubrir y decidir

- Refinar Home y fichas según bibliotecas reales.
- Explicar recomendaciones locales y separar servidor de catálogo externo.
- Mejorar búsqueda, filtros soportados y restauración de contexto.
- Probar personalización ligera antes de añadir perfiles internos.

### Etapa 3 — Playback confiable

- Feedback de preparación, calidad/pistas y errores de ruta.
- Autoavance visible y cancelable; segmentos solo cuando el servidor los da.
- Verificar PiP, AirPlay, Now Playing, Cast iOS, interrupciones y recuperación en dispositivos.

### Etapa 4 — Preferencias y colecciones

- Preferencias por usuario y personalización de secciones.
- Evaluar watchlist frente a listas/favoritos existentes.
- Explorar colecciones por intención, ocultación e historial según demanda.

### Etapa 5 — Ecosistema

- Mejorar Spotlight/App Intents; Widgets si existe cache segura y utilidad probada.
- Adaptar iPad/macOS/tvOS con pruebas específicas.
- Investigar watchOS, SharePlay o Live Activities solo con evidencia de uso.

## 12. Visión a largo plazo

THISFRAME debería ser la mejor forma de disfrutar una biblioteca que el usuario ya controla. La app conecta servidor, hogar y dispositivos; mantiene la biblioteca fresca; explica sus sugerencias; y devuelve al usuario exactamente al punto donde dejó la historia. Su ventaja no es tener más filas que un servicio comercial: es unir propiedad de biblioteca, descubrimiento transparente, reproducción confiable y calidad nativa Apple.

## 13. Decisiones de producto pendientes

1. ¿Favoritos y Listas son destinos separados o una única sección «Guardados»?
2. ¿La configuración opcional de TMDB/*Arr* se ofrece como checklist posterior al primer play?
3. ¿La actualización en segundo plano se limita a best effort nativo o justifica un servicio complementario?
4. ¿Las preferencias de Home son locales por dispositivo o vinculadas al usuario Jellyfin?
5. ¿Qué información técnica puede mostrarse con fiabilidad en Direct Play, transcodificación, AirPlay y Cast?
6. ¿Hay demanda real para varios servidores, solicitudes familiares o Watch Party?

## Fuentes de diseño

- [Apple Human Interface Guidelines: Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)
- [Apple Human Interface Guidelines: Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars)
- [Infuse](https://firecore.com/infuse)
- [Infuse: streaming desde Plex, Emby y Jellyfin](https://support.firecore.com/hc/en-us/articles/360006462093-Streaming-from-Plex-Emby-and-Jellyfin)
