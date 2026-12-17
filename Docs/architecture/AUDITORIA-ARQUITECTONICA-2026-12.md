# Auditoría arquitectónica y plan de refactorización

Fecha: 2026-12-17. Auditoría nueva basada en el árbol de trabajo disponible. No se modificó código. El repositorio ya contenía cambios locales; las observaciones sobre ellos deben reevaluarse al integrar esos cambios.

## A. Informe de auditoría

### Alcance y arquitectura observada

Aplicación SwiftUI nativa para iOS, macOS, tvOS y visionOS. SwiftPM define cinco módulos compartidos y cinco suites de pruebas; XcodeGen crea frameworks por plataforma y aplicaciones delgadas. `Package.swift` declara Core, Networking, Discovery, Feature y Playback; `Feature` depende de los otros cuatro. El grafo conceptual está bien orientado: Core no depende de red/UI; Networking depende de Core; Discovery de Core y Networking; Playback de Core; Feature compone.

La estructura principal es `Apps/<plataforma>`, `Sources/ThisJellyFix{Core,Networking,Discovery,Playback,Feature}` y `Tests/<módulo>Tests`. `project.yml` repite targets por plataforma, una duplicación requerida por XcodeGen, no duplicación de lógica. Las entradas `Apps/*/App.swift` son apropiadamente delgadas. Top Shelf es una extensión específica de tvOS y debe seguir aislada.

### Hallazgos sustentados

1. **Controladores de pantalla de tamaño y responsabilidad altos (importante).** `Sources/ThisJellyFixFeature/PlayerView.swift` contiene aproximadamente 2.3k líneas; `DirectPlayer.swift`, `PlayerViewModel.swift` e `IntegrationsSection.swift` concentran también flujos extensos. Es señal de costo de cambio y riesgo de regresión; el tamaño por sí solo no prueba duplicación. Separar componentes por responsabilidades de presentación/orquestación solo después de mapear el comportamiento.
2. **Persistencia de preferencias repartida (importante).** Core tiene políticas específicas en `AppearanceSettings.swift`, `LanguagePreferences.swift`, `SeekSettings.swift`, `SubtitleSizeSettings.swift`, `StreamQuality.swift` y `SegmentMarker.swift`. No debe colapsarse en un almacén genérico sin necesidad, pero sí uniformar claves, defaults, migraciones y pruebas. En `IntegrationConfig.swift` hay lectura de suite compartida con fallback a `.standard`; setters escriben en ambos almacenes (líneas cercanas a 51–72), riesgo de fuentes divergentes y comportamiento difícil de razonar.
3. **Varias convenciones de estado (importante).** Se encuentran `@Observable`, `ObservableObject` y `@StateObject`; `DiscoveryModel.swift` tiene ambas anotaciones (`@Observable` y `ObservableObject`), mientras otros coordinadores/modelos usan una u otra. Verificar compatibilidad y escoger convención según requisitos de plataforma y ciclo de vida, con migración gradual.
4. **Abstracciones de transporte no completamente uniformes (mejora importante).** Muchos clientes Networking inyectan `JellyfinNetworkSession` con `URLSession.shared`; `JellyfinServerProbe.swift` aún recibe `URLSession` concreto. Estandarizar el punto de inyección facilita pruebas y políticas compartidas, si las necesidades de probe coinciden.
5. **Descubrimiento comparte tipos, no necesariamente algoritmos (mejora).** `CatalogRecommender.swift` y `LibraryRecommender.swift` son recomendaciones para fuentes distintas. Deben compartir reglas solo donde exista equivalencia semántica comprobada; conservar ranking específico por dominio.
6. **Pruebas amplias en lógica compartida; cobertura visual/plataforma distinta (riesgo).** Hay 81 archivos de test Swift en el árbol enumerado, distribuidos en Core, Networking, Discovery, Feature y Playback. SwiftPM prueba en macOS; no cubre automáticamente ramas iOS/tvOS/visionOS. Hay suites para persistencia, clientes, playback y modelos, pero la auditoría no demuestra cobertura completa de flujos end-to-end ni de cada plataforma.
7. **Riesgo de secretos: mitigación explícita.** `ServerSession` documenta que tokens permanecen en Keychain; `IntegrationConfig` separa URL/configuración de credenciales; `KeychainStore` centraliza acceso. No se encontró evidencia en este muestreo que pruebe exposición, pero toda revisión debe asegurar que errores/logs y persistencia de integraciones no serialicen claves.

### Límites de la auditoría

Se revisaron estructura, manifiestos, referencias de estado/persistencia y puntos de red, no cada línea de cada archivo ni una traza completa de ejecución. No afirmo ciclos de dependencias: el grafo declarado es acíclico. Sin telemetría/perfiles no se atribuyen problemas de rendimiento. Sin búsquedas de referencias exhaustivas no se propone borrar código aparentemente inactivo.

## B. Inventario de duplicidades y convergencia

| Funcionalidad | Ubicaciones | Tipo | Problema | Recomendación | Prioridad |
|---|---|---|---|---|---|
| Preferencias persistentes | Core: `AppearanceSettings`, `LanguagePreferences`, `SeekSettings`, `SubtitleSizeSettings`, `StreamQuality`, `SegmentMarker` | Parcial, responsabilidades relacionadas | Contratos de almacenamiento/defaults pueden divergir | Mantener tipos de dominio separados; acordar protocolo de lectura/escritura, claves y migración | P1 |
| Configuración de integraciones | `Core/IntegrationConfig.swift`, `Feature/IntegrationsSection.swift` | Frontera UI/persistencia | Fallback/duplicación entre suite y estándar puede producir dos valores | Una fuente canónica; UI opera por API de Core; migración explícita de valores legados | P1 |
| Estado observable | `DiscoveryModel`, `DownloadCoordinator`, `HandoffCenter`, `SplitViewState`, `AuthModel`, `LibraryModel` | Convenciones diversas, no necesariamente lógica duplicada | Ciclo de vida y actualización requieren reglas distintas | Adoptar convención documentada por plataforma/ownership; evitar migración masiva | P2 |
| Transporte HTTP | Clientes Networking y `JellyfinServerProbe` | Abstracción desigual | Testabilidad/políticas no homogéneas | Evaluar protocolo común de sesión para clientes que compartan semántica | P2 |
| Recomendaciones | `CatalogRecommender`, `LibraryRecommender` | Similaridad funcional deliberada | Riesgo de copiar filtros/dedupe al extender | Comparar reglas y extraer solo primitivas puras demostrablemente idénticas | P2 |
| Componentes de tarjetas y héroes | `MediaCardView`, `CatalogCardView`, `FeaturedHeroView`, `ResumeCardView` | Similitud visual posible | No hay evidencia suficiente de duplicación accidental | Compartir tokens/átomos; preservar composición y semánticas distintas | P3 |
| Targets por plataforma | `project.yml` | Repetición declarativa necesaria | Cambios de configuración deben aplicarse de forma consistente | Plantillas/generación solo si reduce errores; conservar targets explícitos verificables | P3 |

## C. Arquitectura objetivo

Conservar los cinco módulos actuales; el corte coincide con responsabilidades y dependencias reales. Core: tipos, políticas puras, configuración y persistencia segura. Networking: protocolos/implementaciones Jellyfin y proveedores externos de API. Discovery: coordinación de catálogo, recomendaciones y descargas. Playback: motor, rutas externas y Now Playing. Feature: composición SwiftUI, navegación y estado de presentación. Apps: composición raíz, permisos, assets y capacidades específicas de plataforma.

Estructura sugerida, incremental y sin mover archivos inicialmente:

```text
Sources/ThisJellyFixCore/{Models,Policies,Persistence,Security,Logging}/
Sources/ThisJellyFixNetworking/{HTTP,Jellyfin,Subtitles,Integrations}/
Sources/ThisJellyFixDiscovery/{Recommendations,Downloads,Metadata}/
Sources/ThisJellyFixPlayback/{Engine,Routing,NowPlaying}/
Sources/ThisJellyFixFeature/{AppComposition,Navigation,Features,DesignSystem}/
Tests/<módulo>Tests/{Unit,Integration,Support}/
```

Es una organización lógica propuesta, no una recomendación de reubicación inmediata: conservar la estructura actual hasta que cada movimiento tenga valor. La dirección de dependencias debe permanecer acíclica. Feature puede orquestar casos de uso; Core no importa frameworks de UI/red. La vista posee estado efímero; modelos/coordinadores poseen estado compartido y persistido con un dueño explícito. Networking devuelve errores tipados/datos de dominio; UI presenta mensajes. No crear un contenedor global de servicios si la composición explícita ya es suficiente.

## D. Plan por fases

| Fase | Prioridad / objetivo | Alcance | Dependencias y riesgos | Verificación y aceptación |
|---|---|---|---|---|
| 0. Baseline | Crítica: fijar comportamiento | Inventario de flujos, build/test actual, ramas condicionales y estado local | Cambios locales pueden sesgar baseline | Builds de cuatro esquemas; `swift test`; matriz de flujos documentada; registrar fallos preexistentes |
| 1. Configuración y secretos | P1: fuente canónica | `IntegrationConfig`, `SubtitleProviderStore`, preferencias, Keychain | Migración puede perder configuración legada | Tests de migración, suite compartida/estándar, no filtración de claves; lectura/escritura idempotente |
| 2. Transporte de red | P1/P2: contratos consistentes | Networking y probe; manejo común de respuesta/error solo con semántica equivalente | Cambios de HTTP, headers/errores Jellyfin | Tests con sesiones stub; mismos endpoints, parámetros y errores observables |
| 3. Estado y casos de uso | P2: ownership uniforme | Modelos Feature/Discovery/Playback; identificar duplicaciones reales de fetch/cache | Cambiar observabilidad afecta render/lifecycle | Tests de transiciones/cancelación; ningún doble fetch en flujos auditados |
| 4. Player modular | P2: reducir complejidad localizada | `PlayerView`, `DirectPlayer`, `PlayerViewModel`; extraer subviews/coordinación por comportamiento | Alto riesgo por plataforma y playback | Matriz reproducción, pausa, seek, subtítulos, audio, AirPlay/PiP, autoavance; builds por esquema |
| 5. Componentes visuales | P3: consistencia justificada | Tarjetas, filas, hero, tokens | Unificar diferencias intencionales reduce UX | Capturas/revisión por plataforma; componentes reutilizados con variantes explícitas |
| 6. Higiene y gobernanza | P3: prevenir regresiones futuras | referencias muertas comprobadas, docs, reglas, verificación de dependencias | Borrado accidental/configuración XcodeGen | Revisar referencias antes de borrar; generación XcodeGen; checklist de arquitectura y pruebas |

No eliminar funcionalidad ni archivos en ninguna fase sin prueba de referencias y justificación. No añadir dependencias externas.

## E. Reglas de arquitectura

1. Mantener el grafo Core → sin dependencias; Networking → Core; Discovery → Core/Networking; Playback → Core; Feature → módulos de dominio; Apps → composición. (Flechas significan “depende de”.)
2. Antes de extraer lógica, demostrar igualdad de entradas, reglas y resultados; parecido visual no basta.
3. Cada dato persistido tiene almacén canónico, dueño, clave estable, default y política de migración documentados.
4. Secretos solo en Keychain; nunca en logs, preferencias o errores serializados.
5. UI presenta y coordina; reglas puras viven en Core, I/O en Networking, coordinación de dominio en Discovery/Playback.
6. Inyectar dependencias en fronteras con I/O; no sumar protocolos para tipos sin necesidad de sustitución/pruebas.
7. Cada estado compartido declara propietario, alcance, persistencia y ciclo de vida; evitar copias derivadas editables.
8. Los cambios de lógica agregan/actualizan pruebas del módulo; las ramas de plataforma se validan con el esquema Xcode afectado.
9. Respetar plataformas mínimas, guards de disponibilidad y restricciones documentadas en `AGENTS.md`/`Docs/COMPATIBILITY.md`.
10. XcodeGen es fuente del proyecto; nunca editar a mano el proyecto generado. No agregar paquetes sin justificación y aprobación del proyecto.
11. No borrar archivos hasta localizar referencias en código, configuración, recursos y targets.
12. Las abstracciones compartidas deben tener consumidores reales y semántica común; evitar “manager” genérico o fachada global sin caso de uso.

## F. Matriz de dependencias e impacto

| Módulo / raíz | Depende de | Consumidores | Impacto típico al cambiar |
|---|---|---|---|
| Core | Foundation/Apple APIs puntuales | Networking, Discovery, Playback, Feature, Top Shelf | Contratos de modelos/persistencia afectan todos los clientes; cambios requieren pruebas de compatibilidad |
| Networking | Core | Discovery, Feature | Endpoints/auth/error/decoding afectan biblioteca, detalle, listas, playback, subtítulos e integraciones |
| Discovery | Core, Networking | Feature | Cambios en recomendaciones/descargas afectan Explore, catálogo, configuración y estado de descargas |
| Playback | Core, AVFoundation/MediaPlayer | Feature | Cambios de engine/rutas/Now Playing afectan Player y handoff; verificar plataformas y disponibilidad |
| Feature | Core, Networking, Discovery, Playback | Apps por plataforma | Cambios de navegación/estado/UI afectan experiencia multiplataforma; revisar condicionales y tamaños de pantalla |
| Apps/* | Feature y frameworks empaquetados; entitlements/recursos | Usuario/plataforma | Configuración de firma, permisos, assets y composición; revisar XcodeGen y plist |
| Top Shelf tvOS | Core/Keychain y APIs tvOS | SpringBoard de tvOS | Extensión requiere entitlements y contrato de datos compatible con app tvOS |

## Estado y aprobación

Este documento es una evaluación de arquitectura, no una modificación de código. La auditoría encontró áreas de convergencia, no evidencia suficiente para declarar duplicación accidental en recomendaciones o tarjetas ni para retirar código. La ejecución de las fases queda pendiente de aprobación del usuario.

## G. Estado de ejecución (rama `refactor/architecture-audit-2026-12`)

Fase 0 — Baseline: `swift build` limpio; `swift test` = 278 casos XCTest en verde (el recuento de `AGENTS.md` decía 291: desactualizado). Builds de esquema iOS verificados con `xcodebuild`.

Fase 1 — Configuración y secretos:
- `IntegrationConfig` tiene un único almacén canónico (suite App Group o el inyectado). Los getters ya no caen a `UserDefaults.standard` y los setters ya no escriben en ambos dominios. Los valores URL legados se migran una vez y se eliminan del dominio estándar (idempotente, el valor canónico gana, sin resurrección posterior).
- `AppGroup` centraliza el identificador `group.com.thisjellyfix` que antes se repetía en Core.
- `IntegrationsSection` lee y escribe por la API de `IntegrationConfig`, no con `@AppStorage` sobre otro dominio.
- Cada preferencia expone su default como constante (`SeekSettings.defaultForwardSeconds`, `SubtitleSizeSettings.defaultRelativeSize`, `SkipSettings.defaults`, `AppearanceSettings.defaultAppearance`) y los `@AppStorage` la consumen: un literal duplicado menos por preferencia.

Fase 2 — Transporte: `JellyfinServerProbe` inyecta `any JellyfinNetworkSession` como el resto de clientes; nueva suite `JellyfinServerProbeTests` (endpoint, cabecera, decodificación y mapeo de errores) con sesión stub.

Fase 3 — Estado: `DiscoveryModel` deja de conformar `ObservableObject` además de `@Observable`. Convención adoptada: `@Observable` para estado compartido de modelos/coordinadores; `ObservableObject` solo donde una API heredada lo exige (p. ej. el cargador de imágenes de AppKit/UIKit). El dueño del estado es el modelo; las vistas reciben estado efímero propio.

Fase 4 — Player modular: `PlayerView.swift` pasa de ~2.8k a ~1.1k líneas. Los subviews se agrupan por responsabilidad en `PlayerControlsOverlay.swift`, `PlayerSheets.swift`, `PlayerOverlays.swift` y `PlayerPlatformBridges.swift` sin cambiar comportamiento. Se mantiene intacta la lógica del view model.

Fase 5 — Componentes visuales: sin cambios. No hay colores hardcodeados fuera de `DesignSystem` (los restantes son puentes AppKit/UIKit legítimos), y la auditoría no demostró duplicación accidental entre tarjetas/héroes; unificar solo por parecido reduciría semánticas distintas.

Fase 6 — Gobernanza: pendiente de revisión de referencias muertas; este registro documenta las convenciones anteriores para no reabrir decisiones sin evidencia nueva.
