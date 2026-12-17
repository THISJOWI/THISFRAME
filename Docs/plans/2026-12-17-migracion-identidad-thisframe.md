# Plan maestro: identidad ThisJellyFix → ThisFrame

**Fecha de auditoría:** 2026-12-17  
**Alcance:** análisis de solo lectura y plan; no se han aplicado cambios al producto.  
**Estado del árbol al auditar:** había cambios locales preexistentes en seis archivos Swift de `Sources/ThisJellyFixFeature/` y en `thisjellyfix.xcodeproj/project.pbxproj`. Se preservaron. El diff del proyecto generado ya contiene ediciones locales y no se toma como una representación limpia del estado generado desde `project.yml`.

**Aclaración del propietario:** actualmente no hay ninguna instalación. No hace falta preservar datos de usuarios instalados ni mantener una actualización in-place por esa razón. Aún hay que comprobar si existe un listing publicado, una beta externa o configuración de Apple que se quiera conservar.

## 1. Resumen ejecutivo

El proyecto ya tiene identidad visual visible **THISFRAME** en los cuatro productos, pero su identidad interna sigue siendo mayoritariamente `ThisJellyFix`: nombres de módulos y carpetas, nombre del paquete Swift, schemes/targets, proyecto Xcode, bundle IDs, App Group, Keychain groups y servicios persistentes. La búsqueda de seguimiento en archivos versionados encontró 828 líneas con variantes de `ThisJellyFix`, `com.thisjellyfix` o `ThisFrame`; el mayor volumen está en el `project.pbxproj` generado (234 líneas), `project.yml` (55), documentación y las importaciones Swift entre módulos y tests. La cifra es un recuento de líneas de archivos versionados, no de tokens únicos; incluye menciones ya migradas a THISFRAME y no incluye coincidencias en binarios/imágenes.

La migración debe separar cuatro planos:

1. **Marca visible:** nombre de producto, metadatos de interfaz, documentación y material publicado; ya está parcialmente migrado.
2. **Identidad de compilación:** nombres de targets, schemes, módulos y paquete; migrable en etapas, con alto coste de coordinación.
3. **Identidad de instalación y servicios:** bundle IDs, App Group, Keychain access group y claves de almacenamiento; al no haber instalaciones, decidir si renovarlos antes de distribuir y comprobar dependencias externas.
4. **Identidad externa:** identificadores de actividad Handoff y cliente HTTP ante Jellyfin/OpenSubtitles; decidir según compatibilidad del protocolo y consumidores existentes.

**Recomendación actualizada:** sin instalaciones, se pueden adoptar IDs y namespaces `ThisFrame` antes del primer release sin migrar datos de usuarios. Primero confirmar App Store Connect y Apple Developer: si hay un listing publicado que deba continuar, conservar sus bundle IDs; si no existe, ésta es la ventana de menor coste para establecer `com.thisframe.*`, `group.com.thisframe` y namespaces `com.thisframe.*`. Verificar disponibilidad, Team/App Identifier Prefix y entitlements de las cuatro plataformas y Top Shelf. Conservar los valores históricos también es válido y reduce trabajo de registro. Cambiar Handoff junto con sus declaradores, emisor, receptor y tests; no se necesita transición entre versiones si se confirma que aún no hay usuarios de una versión distribuida.

No se encontró uso de `CFBundleURLTypes`, universal links, entitlements de CloudKit/iCloud o una base de datos Core Data/SwiftData en el código de producto inspeccionado. Sí hay App Groups, Keychain Sharing, Handoff y persistencia local en UserDefaults/Keychain. No hay `.xcconfig` en las rutas fuente de producto. Existe `thisjellyfix.xcodeproj` y su workspace implícito, pero no se encontraron schemes compartidos; las preferencias visibles bajo `xcuserdata` son locales.

## 2. Estado actual del proyecto

### Estructura observada

- `Apps/iOS`, `Apps/macOS`, `Apps/tvOS`, `Apps/visionOS`: aplicaciones, Info.plists, entitlements y catálogos de iconos/recursos.
- `Apps/tvOS/TopShelf`: extensión tvOS de Top Shelf, su `TopShelf-Info.plist` y entitlement dedicado.
- `Sources/ThisJellyFixCore`, `Networking`, `Discovery`, `Playback`, `Feature`: cinco módulos SwiftPM; las carpetas, módulos e imports usan el nombre histórico.
- `Tests/ThisJellyFix{Core,Networking,Discovery,Playback,Feature}Tests`: suites XCTest que importan los módulos con nombre histórico.
- `Package.swift`: manifiesto SwiftPM sin dependencias externas declaradas (`dependencies: []`).
- `project.yml`: fuente de verdad XcodeGen, cuatro plataformas, frameworks por plataforma, cuatro apps y la extensión Top Shelf.
- `thisjellyfix.xcodeproj/project.pbxproj`: proyecto Xcode generado y versionado. Su contenido del working tree estaba modificado antes de esta auditoría.
- `scripts/`: scripts por plataforma delegan en `scripts/apple-app.sh`; este codifica schemes y bundle IDs para instalar/ejecutar.
- `Docs/`, `README.md`, `CONTRIBUTING.md`, `AGENTS.md`, `.github/`: documentación, auditorías y plantillas con referencias al nombre histórico.
- Recursos: `Assets.xcassets` raíz y catálogos por plataforma; aparecen `HomeLogo`, `TopShelfImage`, `IconoInicio`, AppIcon macOS/iOS, y un brand asset de tvOS. El repo también contiene `icono.png`.

El inventario completo versionado se consultó con `git ls-files` y `rg --files --hidden`; el checkout también contiene artefactos ignorados (`build/`, `.build/`, `.audit/`, DerivedData) que no son fuente de verdad y no deben incluirse en un reemplazo global. No se encontró un workspace independiente (`.xcworkspace` explícito); Xcode mantiene el workspace de proyecto en `thisjellyfix.xcodeproj/project.xcworkspace`.

### Nombres ya migrados

- `PRODUCT_NAME`, `CFBundleName` y `CFBundleDisplayName` de las cuatro apps apuntan a `THISFRAME`.
- `Apps/{iOS,macOS,tvOS,visionOS}/App.swift` incluye tipos de entrada `ThisFrame…App` y raíz `ThisFrameRootView`.
- Los textos de permisos de red y Top Shelf dicen THISFRAME.
- `Docs/specs/2026-12-12-thisframe-product-experience-audit.md` y algunos comentarios/tests ya usan ThisFrame.

Esto deja una mezcla deliberada o en transición: identidad comercial nueva y namespaces/titulares históricos.

## 3. Inventario de referencias y decisiones

| Área | Ejemplos y rutas | Prioridad | Recomendación |
|---|---|---:|---|
| Marca mostrada | `project.yml`; `Apps/*/Info.plist`; `Apps/tvOS/TopShelf/TopShelf-Info.plist`; vistas Swift; README | Alta | Consolidar forma editorial (`ThisFrame` en prosa, `THISFRAME` como display name según diseño aprobado). No rediseñar iconografía sin evidencia de que aún sea antigua. |
| Targets, schemes y artefactos | `thisjellyfix.xcodeproj`; targets/schemes `thisjellyfix-{iOS,macOS,tvOS,visionOS}` en `project.yml`; scripts | Alta | Renombrar sólo junto con scripts, documentación, scripts locales y referencias de CI/distribución. Actualizar con XcodeGen; nunca editar a mano el pbxproj. |
| SwiftPM y módulos | `Package.swift`, carpetas `Sources/ThisJellyFix*`, `Tests/ThisJellyFix*Tests`, `import ThisJellyFix…` | Media/alta | Renombrado opcional de gran alcance. Los nombres de módulo importables son API fuente para consumidores; preparar cambio coordinado o aliases/etapa de compatibilidad si hay consumidores externos. No cambiar lógica Jellyfin del dominio. |
| Bundle IDs | `project.yml`: `com.thisjellyfix.ios`, `.macos`, `.tvos`, `.visionos`; extensión `.tvos.topshelf` | Alta antes del primer release | Sin instalaciones no hay migración de sandbox. Decidir si se cambian a `com.thisframe.*` tras confirmar que no hay listing publicado que deba continuar y que los App IDs están disponibles. |
| App Group | `Apps/*/App.entitlements`: `group.com.thisjellyfix`; constante `Sources/ThisJellyFixCore/AppGroup.swift` | Media antes del primer release | Puede cambiarse a `group.com.thisframe` antes de distribuir, siempre en todos los participantes. Sin datos instalados no hace falta copiar el contenedor. |
| Keychain access group | Entitlements de iOS/macOS/tvOS/visionOS y Top Shelf: `$(AppIdentifierPrefix)com.thisjellyfix`; `KeychainStore.swift` | Alta antes del primer release | Puede establecerse uno nuevo si los perfiles y capabilities reales lo autorizan. Confirmar Team/App Identifier Prefix; bundle ID y Keychain group son decisiones relacionadas pero separables.
| Namespaces Keychain/UserDefaults | `KeychainKey`, `KeychainStore`, `ServerSession`, `IntegrationConfig`, `SubtitleProviderStore`, `AppGroup.swift` y stores de preferencias | Media antes del primer release | Si se confirma que no existe distribución previa con datos que se deban preservar, se pueden renombrar antes de la primera distribución sin migración dual. Mantener tests que validen los nuevos valores.
| Handoff | `Sources/ThisJellyFixCore/HandoffActivity.swift`; `NSUserActivityTypes` en Info.plist iOS/macOS; tests `HandoffActivityTests` y `InfoPlistNetworkPermissionTests` | Media antes del primer release | Se pueden renombrar en conjunto antes de distribuir; no hace falta conservar alias de transición si no existe versión previa en uso.
| Cliente Jellyfin | `JellyfinAuthClient.swift`, `JellyfinPlaybackClient.swift`, `JellyfinServerProbe.swift`, `JellyfinLibraryClient.swift`, `JellyfinSegmentClient.swift`, `JellyfinSubtitleClient.swift`, `JellyfinItemDetailClient.swift`, `JellyfinUserClient.swift`, `JellyfinUserActionClient.swift`; tests correspondientes | Media | `MediaBrowser Client="thisjellyfix"`, `thisjellyfix/0.1` y perfiles de reproducción son valores de protocolo/telemetría del cliente ante servidores. Cambiar sólo tras confirmar impacto y con pruebas de cabeceras; no hacer replace ciego.
| OpenSubtitles | `Sources/ThisJellyFixNetworking/OpenSubtitlesClient.swift` (`userAgent` incluye ThisJellyFix y URL GitHub histórica) | Media | Actualizar marca y URL sólo tras confirmar repositorio/URL pública de ThisFrame y expectativas del servicio.
| Interfaz/App Intents | `Sources/ThisJellyFixCore/AppIntents/ResumePlaybackIntent.swift` contiene texto “THISJELLYFIX” y `ThisJellyFixShortcuts` | Alta | Actualizar texto visible. Renombrar símbolo del provider sólo coordinado con target membership/metadata de App Intents y pruebas de registro.
| Documentación y repo | README, CONTRIBUTING, AGENTS, auditorías/specs, `.github/*`, `skills-lock.json`, scripts | Media | Distinguir historia/citas de instrucciones vigentes. No reescribir auditorías históricas como si hubieran sido escritas tras la migración; anotar el cambio o preservar el texto histórico.
| Assets | Catálogos raíz y `Apps/*/Assets.xcassets`, nombres `AppIcon*`, `HomeLogo`, `TopShelfImage`, `IconoInicio`, brand assets tvOS | Media | Inspeccionar visualmente/logotipos. Renombrar asset sólo si el nombre/metadata está obsoleto; conservar nombres referenciados por código/build settings hasta cambiar las referencias y validar compilación del catálogo.

Las grafías relevantes incluyen `ThisJellyFix`, `THISJELLYFIX`, `thisjellyfix`, `com.thisjellyfix`, `group.com.thisjellyfix` y variaciones incorporadas en rutas, comentarios, URLs y cadenas de protocolo. `ThisFrame` y `THISFRAME` ya aparecen en código, plists y documentación. La auditoría no debe tratar todas las apariciones del nombre de marca como equivalentes: los imports y valores almacenados requieren un plan distinto de la prosa.

## 4. Auditoría de Xcode y firma

### Configuración declarada

`project.yml` define `name: thisjellyfix`, `bundleIdPrefix: com.thisjellyfix`, `PRODUCT_NAME: thisjellyfix` global, Swift 5.10, targets de despliegue iOS 17/macOS 14/tvOS 17/visionOS 1, versión marketing 1.0, build 1, `DEVELOPMENT_TEAM: LSKYSF7629` y firma automática. Cada app reemplaza el producto visible por `THISFRAME` y define explícitamente un bundle ID histórico. El Top Shelf tiene target `tv-app-extension`, bundle `com.thisjellyfix.tvos.topshelf`, plist `TopShelf-Info.plist` y entitlement compartido. Hay frameworks Core/Networking/Discovery/Playback/Feature duplicados por plataforma.

| Elemento | Estado observado | Cambio previsto / riesgo | Procedimiento futuro |
|---|---|---|---|
| Proyecto | `thisjellyfix.xcodeproj` versionado; nombre base XcodeGen histórico | Renombrarlo afecta scripts, comandos, referencias de IDE y artefactos; impacto de usuario bajo | Decidir si valor real justifica renombrar el proyecto después de asegurar build reproducible desde YAML. |
| Workspace | Sólo workspace implícito dentro del proyecto; sin `.xcworkspace` dedicado | No migrar como entidad separada | Confirmar en Xcode que no se incorpora un workspace externo en el flujo real. |
| Targets | `thisjellyfix-iOS/macOS/tvOS/visionOS`, 20 targets framework por familia/plataforma, extensión `TopShelf-tvOS` | Renombrar target requiere ajustar dependencias, esquema, referencias generadas y automatizaciones | Cambiar nombres en `project.yml`, generar en rama limpia, comparar proyecto y compilar cada plataforma afectada. |
| Schemes | Los nombres se consumen como `thisjellyfix-{platform}` en `scripts/apple-app.sh`; no hay `xcshareddata/xcschemes` versionados visibles. `xcuserdata` tiene preferencias locales | Scripts/comandos requieren actualización; sin schemes compartidos puede variar el descubrimiento en otro checkout | Generar/compartir schemes si se decide como tarea aparte; probar `xcodebuild -list` en checkout limpio. |
| Configuraciones | XcodeGen usa configuración estándar Debug/Release, sin `.xcconfig` fuente localizado | Revisar valores resueltos, no inferirlos sólo del YAML | Capturar `xcodebuild -showBuildSettings` antes/después para apps, frameworks y extensión. |
| Producto y módulos | App visible `THISFRAME`; frameworks se llaman `ThisJellyFixCore` etc mediante `PRODUCT_MODULE_NAME` y `PRODUCT_NAME` | Renombrar módulos cambia imports/ABI, nombre de framework y referencias dinámicas | Hacer en commit coordinado, limpiar derivados y validar cada plataforma; si hay consumidores binarios, plan de compatibilidad separado. |
| Info.plist | iOS y macOS explícitos; Top Shelf explícito y con nombre especial para evitar que XcodeGen asigne el plist de extensión a la app. tvOS/visionOS generan plist | Renombrar o mover archivos puede alterar asignación automática; el gotcha local indica que cualquier Info.plist bajo `sources` puede asignarse al target | Mantener `TopShelf-Info.plist`, comprobar `INFOPLIST_FILE`, principal class y `NSExtensionPointIdentifier` en producto compilado. |
| Entitlements | App Groups y Keychain Sharing en cuatro apps; macOS suma sandbox/red/archivos; Top Shelf tiene Keychain Sharing; cada path se fija desde YAML | Cambiar IDs sin actualizar capabilities, portal y perfiles falla al firmar o desconecta almacenamiento | Auditar App IDs/capabilities y perfiles con el equipo titular; coordinar portal antes de cambiar entitlements. |
| Firma | `DEVELOPMENT_TEAM` presente, Automatic en YAML | Cambio de App ID/capability requiere que los perfiles autoricen grupos nuevos; error -34018 equivale a entitlement ausente | Validación en equipo/dispositivo con provisioning profile real; no dar por validado sólo por simulator build. |
| Archive/distribución | No se hallaron `.xcconfig` de distribución, export options o pipeline CI versionados en fuente del producto | No puede afirmarse que el proceso de archivado esté documentado/reproducible desde repo | Inventariar manualmente App Store Connect/TestFlight, certificados, perfiles, export options y titularidad con propietarios; no hay credenciales en repositorio que permitan verificarlo. |
| pbxproj | Archivo versionado y con cambios locales preexistentes | Riesgo alto de sobrescribir trabajo y de comparar una base incoherente | En ejecución futura, conservar/stash del usuario sólo con su autorización; usar checkout limpio, editar `project.yml`, `xcodegen`, revisar diff generado y resolver cambios locales deliberadamente. |

El nombre final visible de bundle es `THISFRAME.app` según instrucciones del repositorio. Los nombres de schemes/proyecto no tienen que coincidir con `PRODUCT_NAME`; no confundir renombre de esquema con cambio de bundle ID.

## 5. Auditoría de código, datos y servicios

### APIs de módulos

`Package.swift` exporta `ThisJellyFixFeature` y `ThisJellyFixPlayback`; Core, Networking y Discovery son targets dependientes. Feature importa Core/Networking/Playback/Discovery; Discovery depende de Core/Networking; Playback de Core. Tests `@testable import` estos módulos, y Apps/TopShelf también los importan. Cambiar nombres implica actualizar Package.swift, rutas `Sources/` y `Tests/`, imports explícitos en cientos de puntos, dependencias de XcodeGen para todas las plataformas, scripts/comandos locales y documentación. Si sólo se cambia el producto comercial, dejar esos módulos como nombres técnicos es válido y reduce riesgo.

### Persistencia y compatibilidad

- **Instalación/sandbox:** el bundle ID fija el contenedor de datos de cada app. El propietario confirma que no hay instalaciones, así que no hay sandbox de usuario que migrar. Confirmar aparte si existe una app/listing publicado cuya continuidad dependa del ID.
- **App Group:** `AppGroup.identifier == "group.com.thisjellyfix"`; `UserDefaults(suiteName:)` utiliza el grupo y cae a `.standard` si falla. Entitlements iOS/macOS/tvOS/visionOS lo comparten. No se debe cambiar sólo la constante ni sólo el entitlement.
- **Keychain:** grupo `$(AppIdentifierPrefix)com.thisjellyfix`; claves namespaced `com.thisjellyfix.auth.*`, servicios `com.thisjellyfix.auth.v2`, `com.thisjellyfix.integration`, `com.thisjellyfix.subtitleproviders`; sesiones por servidor `com.thisjellyfix.auth.session.*`; datos API keys de proveedores también namespaced. `KeychainStore.swift` implementa migración histórica de service `com.thisjellyfix.auth` al `.v2`. El Top Shelf lee URL/token/user de este Keychain compartido. Cambiar grupo puede hacer que todos parezcan desconectados aunque sigan guardados bajo el grupo anterior.
- **UserDefaults:** hay claves tipadas de ajustes y alguna literal, por ejemplo `search.recentQueries`; el suite del grupo aloja configuración de integraciones/proveedores y defaults estándar aloja preferencias locales. El bundle ID nuevo aislaría los defaults estándar del producto anterior.
- **Handoff:** tipos `com.thisjellyfix.activity.{browsing,detail,playing}` declarados en iOS/macOS y usados por `HandoffActivity`. Son identificadores de interoperabilidad local entre versiones/dispositivos; mantener lectura de los antiguos durante rollout.
- **CloudKit/iCloud:** no se encontraron contenedores CloudKit, capacidades iCloud explícitas ni Core Data/SwiftData en código/entitlements del producto. Comentarios de Keychain describen comportamiento sincronizable opcional, no prueban una integración CloudKit propia. Confirmar configuración del portal fuera del repo.
- **URL schemes/deep links:** no aparece `CFBundleURLTypes`, associated domains ni `applinks:` versionados. La búsqueda no demuestra que App Store Connect o servicios externos no estén configurados; confirmar allí antes de cerrar el inventario.
- **Notificaciones y bases de datos:** no se encontró entitlement de push, base de datos integrada ni identificador de backend propio asociado a la marca en los manifiestos inspeccionados. Jellyfin/Radarr/Sonarr son servidores proporcionados por el usuario; no renombrar sus endpoints, nombres de dominio ni modelos.
- **Jellyfin:** el valor `Client="thisjellyfix"` viaja en Authorization y el probe usa `thisjellyfix/0.1`; el nombre distingue cliente en registros/actividad del servidor. Tests comprueban algunos headers. Cambio potencialmente visible al usuario del servidor, baja criticidad para login pero conviene mantenerlo en la etapa de protocolo con regresiones.
- **Servicios externos:** `OpenSubtitlesClient.userAgent` contiene marca y URL GitHub. `TMDBMetadataProvider` y clientes *Arr existen, pero configuración observada usa endpoints/API suministrados o configurables; no se encontró bundle ID como identificador de cuenta externa.

### Regla de migración de datos si se decide mover namespaces

Con el estado actual, si no hubo distribución previa que deba preservarse, la opción simple es establecer namespaces nuevos antes del primer release y comenzar con almacenamiento limpio. No implementar copia de claves de desarrollo sin un requisito concreto. Si la comprobación descubre instalaciones o una beta con datos que deban conservarse, aplicar entonces la estrategia de lectura dual siguiente:

1. No eliminar la lectura del namespace viejo en la misma versión que introduce el nuevo.
2. Ejecutar migración idempotente al inicio, después de comprobar permiso/entitlement al grupo antiguo y nuevo.
3. Copiar primero a almacenamiento nuevo, verificar valores/cantidad y sólo entonces cambiar el puntero/versión de migración.
4. Conservar origen hasta al menos un ciclo de versión y permitir reintentar tras cierre inesperado.
5. Para secretos Keychain, no volcarlos a logs ni pasar por UserDefaults/archivos; manejar por API Keychain y probar en dispositivo firmado.
6. Diseñar rollback: versión antigua debe seguir leyendo lo que la nueva escribe, o la publicación es irreversible para la base instalada.
7. Si se cambia Bundle ID, tratarlo como nueva app con flujo explícito de exportación/importación o coexistencia; no prometer actualización conservando datos.

## 6. Recursos e identidad visual

Las rutas de catálogo observadas incluyen `Assets.xcassets` raíz y los catálogos de `Apps/iOS`, `macOS`, `tvOS`, `visionOS`. Se identifican sets `AppIcon`, `AppIcon-macOS`, `HomeLogo`, `TopShelfImage`, `IconoInicio` y catálogos/brand assets tvOS (`App Icon & Top Shelf Image.brandassets` con stacks Small/Large y Top Shelf images). Build setting tvOS selecciona expresamente `App Icon & Top Shelf Image`; macOS selecciona `AppIcon-macOS`. Los nombres de archivos de imagen no prueban su identidad visual: se necesita inspección humana de los bitmaps y capturas actuales.

Plan: mantener los artwork aprobados si ya representan THISFRAME; cambiar metadatos/nombres y textos sólo donde haya marca antigua. Si se reemplaza una imagen, respetar tamaños, capas y opacidad de tvOS descritos en `AGENTS.md`. No alterar arte ni crear rediseño como efecto incidental de renombrar. Comprobar `Contents.json`, referencias `Image(...)`, `UIImage(named:)`/`NSImage`, settings de AppIcon y productos instalados por plataforma.

## 7. Matriz de riesgos

Escala: probabilidad e impacto Baja/Media/Alta; prioridad combina ambos y el alcance de usuarios.

| Riesgo | Prob. | Impacto | Prioridad | Prevención | Recuperación |
|---|---:|---:|---:|---|---|
| Bundle ID cambia y App Store no lo trata como actualización | Media | Crítico | P0 | Congelar bundle IDs publicados; confirmar App Store Connect antes del trabajo | Revertir antes de publicar; si publicado como ID nuevo, mantener apps paralelas y preparar transferencia de datos explícita |
| Se pierde acceso a Keychain por cambio de access group/prefix | Media | Crítico | P0 | Conservar grupo y App Identifier Prefix; inspeccionar perfil firmado y capabilities | Restaurar entitlement del grupo anterior y reinstalar build correctamente firmado; secrets pueden no recuperarse si ya no hay acceso |
| App Group nuevo crea defaults compartidos vacíos para Top Shelf/app | Alta si se cambia | Alta | P0 | Mantener grupo; migración dual con miembro legacy aún instalado/firmado | Rehabilitar grupo antiguo y reintentar migración idempotente |
| Renombrado incompleto de módulo/import rompe build de alguna plataforma | Media | Alta | P1 | Matriz iOS/macOS/tvOS/visionOS + host SwiftPM; búsqueda exacta por mayúsculas | Revertir tranche o corregir imports y generar Xcode desde YAML |
| Edición manual del pbxproj diverge de XcodeGen o pisa cambios locales | Alta | Alta | P0 | Tratar YAML como fuente; branch/checkout limpio; revisar estado local | Restaurar sólo artefacto generado desde fuente conocida y reaplicar cambios de usuario conscientemente |
| Bundle de extensión/Top Shelf o plist equivocado | Media | Alta | P1 | Preservar target `tv-app-extension`, `TopShelf-Info.plist`, principal class y embed | Volver al target/plist previo; validar en Apple TV simulator/dispositivo |
| Provisioning profiles no incluyen grupos/capacidades nuevos | Media | Alta | P1 | Crear/actualizar App IDs/capabilities/perfiles antes del cambio; build firmado real | Volver a IDs/capabilities anteriores y regenerar perfiles; no atribuir -34018 a lógica de app |
| Cambio de tipos Handoff deja continuations antiguas sin receptor | Media | Media | P2 | Aceptar ambos tipos por transición; tests entre versiones | Mantener receptor legacy en release siguiente |
| Cambio de User-Agent/MediaBrowser rompe telemetría o filtros server-side | Baja | Media | P2 | Revisar compatibilidad de servidor y pruebas contractuales | Restaurar valor antiguo; el nombre viejo puede permanecer como ID de protocolo estable |
| Reemplazo global altera documentación histórica, tests de claves o datos reales | Alta | Alta | P1 | Lista de allowlist por categoría; excluir binarios/builds; revisión de cada clave persistente | Revertir cambios de datos; mantener alias y ajustar sólo referencias de presentación |
| Producto de macOS/íconos pierde assets tras renombre | Baja | Media | P2 | Verificar nombres seleccionados, assets compilados y resultado instalado | Restaurar setting/set anterior; distribuir actualización con assets corregidos |
| Publicación/display name genera colisión o no está disponible en tienda | Desconocida | Alta | P1 | Verificar App Store Connect, marcas/dominio/repositorio antes de publicar | Ajustar copy pública sin alterar IDs técnicos; coordinar lanzamiento y metadatos |

## 8. Plan de implementación por fases

El siguiente plan es secuencial. Cada fase produce una revisión concreta; no avanzar si fallan sus criterios. Los tamaños son estimaciones de ingeniería para una persona experta, excluyen esperas de Apple/revisión y deben recalibrarse tras inspección visual y acceso a App Store Connect.

### Fase 0 — Congelar decisiones y línea base (S, 0.5–1 día)

- **Objetivo:** decidir alcance de identidad: marca visible solamente o también módulos, rutas, proyecto y schemes; confirmar titularidad, Bundle IDs y objetivo App Store.
- **Componentes:** registro Apple Developer/App Store Connect, Git, `project.yml`, `Package.swift`, scripts y estado de los cambios locales.
- **Dependencias:** ninguna.
- **Riesgos:** iniciar con árbol sucio; definición ambigua de “absolutamente toda”.
- **Aceptación/pruebas:** decisión escrita; backup/branch limpio; línea base de `swift test`, builds de cada scheme, IDs y build settings capturados. Los cambios locales deben conservarse en su rama y no mezclarse inadvertidamente.
- **Puerta:** propietario confirma los identificadores de producción que deben mantenerse; si no se puede confirmar App Store ID/Team, queda bloqueado todo cambio de IDs.

### Fase 1 — Marca visible y textos (S, 0.5–1.5 días)

- **Archivos:** `project.yml`, Info.plists de apps/extensión, `ResumePlaybackIntent.swift`, textos Swift con THISJELLYFIX, README/CONTRIBUTING, páginas de producto y assets sólo si la inspección lo indica.
- **Cambio:** normalizar nombre visible/copy al estilo acordado; confirmar que `THISFRAME` ya está aplicado en los productos; corregir el texto del shortcut y metadatos públicos.
- **Riesgo:** cambiar protocolos o claves junto a texto visible por reemplazo global.
- **Criterios:** ninguna cadena de marca antigua visible al usuario en los flujos objetivo; permisos locales/Handoff siguen declarados; catálogos e íconos compilan y no se propone rediseño sin necesidad.
- **Pruebas/puerta:** búsqueda contextual revisada manualmente, capturas de arranque/listado/Top Shelf/App Intents en plataformas disponibles; no pasar si queda una cadena antigua visible sin decisión documentada.

### Fase 2 — Scripts y documentación operativa (S/M, 1–2 días)

- **Archivos:** `scripts/apple-app.sh`, wrappers `iphone.sh`, `ipad.sh`, `mac.sh`, `appletv.sh`, `visionpro.sh`, `AGENTS.md`, README, CONTRIBUTING, documentos vivos, plantillas `.github`.
- **Cambio:** alinear comandos y ejemplos con nombre elegido; conservar URLs/contenido histórico cuando sean referencias históricas, o anotar contexto; actualizar extensión de docs y nombres de artefactos esperados.
- **Dependencias:** decisión de si proyecto/schemes cambian.
- **Criterios:** los cinco wrappers dirigen a schemes válidos, bundle IDs que correspondan a valores de YAML; README documenta los comandos reales; una búsqueda distingue referencias históricas de referencias activas.
- **Pruebas/puerta:** revisión de shellcheck si está disponible y ejecución de ayuda/listado no destructivo; una construcción de cada destino en fase posterior.

### Fase 3 — Namespaces persistentes y servicios (M, 2–5 días; sólo si hay decisión explícita)

- **Archivos candidatos:** `AppGroup.swift`, `KeychainStore.swift`, `KeychainKey`, `ServerSession.swift`, `IntegrationConfig.swift`, `SubtitleProviderStore.swift`, entitlements de `Apps/*`, `TopShelf.entitlements`, tipos Handoff/Info.plist, tests relacionados.
- **Cambio:** decidir si bundle IDs, grupos y claves persistentes adoptan `ThisFrame`. Sin instalaciones ni distribución previa con datos que se deban preservar, cambiar ahora evita compatibilidad heredada; si hay listing publicado, conservar sus bundle IDs. Actualizar comentarios y descripciones visibles.
- **Riesgos:** firma/perfiles no autorizan nuevos grupos; inconsistencia entre app, extensión o targets; pérdida de datos si la premisa de cero instalaciones/distribuciones no era correcta.
- **Criterios:** grupos nuevos idénticos entre participantes; app y Top Shelf leen/escriben en instalación limpia; sesión y ajustes nuevos funcionan.
- **Pruebas/puerta:** tests con nuevos namespaces, prueba Keychain real en dispositivo con entitlement firmado, y confirmación de estado de listing/beta antes de cambiar. Si existiera distribución previa que se deba mantener, ejecutar upgrade desde esa build y diseñar migración/rollback.

### Fase 4 — Nombres de paquete, módulos y carpetas (L, 3–8 días)

- **Archivos:** `Package.swift`; `Sources/ThisJellyFix*`; `Tests/ThisJellyFix*Tests`; `project.yml`; todas las apps, Top Shelf e imports/test sources; documentación y scripts.
- **Cambio:** si se aprueba, renombrar módulos a `ThisFrameCore/Networking/Discovery/Playback/Feature` (o nomenclatura acordada) en una tranche consistente; considerar target names separados de módulo names para reducir riesgo; decidir si dejar rutas históricas por compatibilidad documental.
- **Dependencias:** Fases 0–3, mapa total de imports, consumidores internos/externos.
- **Riesgos:** imports incompletos ocultos por compilación host, ABI/nombre de framework, `@testable import`, códigos consumidores, membresía de fuentes en XcodeGen, build cache obsoleto.
- **Criterios:** `swift package describe` expone productos/targets pretendidos; cero imports antiguos no intencionales; frameworks embebidos resuelven módulos nuevos en las cuatro plataformas.
- **Pruebas/puerta:** `swift test`, `swift build` y builds Xcode iOS/macOS/tvOS/visionOS. Tests de apps no existen en Xcode actualmente: agregar validación smoke de lanzamiento por esquema como tarea del release.

### Fase 5 — Proyecto, targets y schemes Xcode (M/L, 2–5 días)

- **Archivos:** sólo `project.yml` como edición fuente; luego `thisjellyfix.xcodeproj/project.pbxproj` generado, scripts, documentación y referencias IDE compartidas.
- **Cambio:** opcionalmente renombrar `name`, proyecto, targets/schemes. Mantener nombres de extensión `TopShelf` y configuración especial de plist/target. No renombrar identificadores Apple aquí.
- **Dependencias:** Fase 0 y decisión sobre módulos.
- **Riesgos:** producto/framework path, referencias automáticas, schemes ausentes/compartidos, Top Shelf no invocada, pisar el pbxproj modificado del usuario.
- **Criterios:** proyecto generado es reproducible, `xcodebuild -list` enumera esquemas acordados, dependencies/embedded frameworks consistentes, diff generado no contiene cambios ajenos.
- **Pruebas/puerta:** generar en checkout limpio, `git diff --check`, builds por plataforma y TV Top Shelf integrado/ejecutado en simulador o dispositivo.

### Fase 6 — Identificadores Apple externos (L/XL, 5–15+ días + trámites; por defecto descartada)

- **Archivos:** sólo si existe objetivo de publicar como nueva app: bundle IDs en YAML/scripts, App Groups/keychain access groups, capacidades, perfiles, configuración de App Store Connect y plan de transferencia de usuario.
- **Cambio:** no es renombre interno; registrar IDs y grupos nuevos con titular, generar perfiles, coexistencia app antigua/nueva, migración de secretos/datos y comunicación al usuario.
- **Dependencias:** auditoría de tienda/propietario/legal-operaciones y prototipo de migración ejecutado.
- **Riesgo:** incompatibilidad de actualización y datos inaccesibles. Prioridad P0.
- **Aceptación:** se declara expresamente si será una app nueva; instalación coexistente no sobreescribe datos; export/import comprobado; rollback y soporte comunicados.
- **Puerta:** aprobación de publicación sólo tras pruebas de campo. Mantener IDs viejos si el objetivo es continuidad normal.

### Fase 7 — Release y limpieza (M, 2–4 días + revisión externa)

- **Archivos:** changelog/notas de versión y metadatos store; ningún cambio de firma sorpresa.
- **Cambio:** integrar en releases escalonadas: marca primero, namespaces sólo tras transición, módulos/proyecto si aportan valor.
- **Criterios:** checklist final completo; artefactos firmados muestran marca visible THISFRAME y IDs estables esperados; build upgrade desde release previa conserva datos.

## 9. Estrategia de validación

La ejecución futura debe guardar evidencias (logs/build settings/capturas) por commit y plataforma:

1. **Referencias:** búsquedas case-sensitive y case-insensitive por `ThisJellyFix`, `THISJELLYFIX`, `thisjellyfix`, `com.thisjellyfix`, `group.com.thisjellyfix`; revisar resultados semánticamente. Excluir `.git`, `.build`, `build`, DerivedData, `.audit` y binarios; inspeccionar recursos visuales aparte. Cero resultados sólo es aceptación si se aprobaron cambios de persistencia/protocolo; de otro modo los identificadores históricos esperados deben figurar en allowlist documentada.
2. **SwiftPM:** `swift package describe`, `swift build`, `swift test` (host macOS; no cubre branches iOS/tvOS/visionOS). Todo test histórico de clave/servicio y `InfoPlistNetworkPermissionTests` se debe ajustar sólo después de validar contrato nuevo.
3. **Proyecto:** ejecutar `xcodegen` únicamente durante implementación autorizada; comprobar proyecto limpio en Git, `xcodebuild -list`, targets/schemes, configuración Debug/Release y `xcodebuild -showBuildSettings` de bundle/product/module/plist/entitlement.
4. **Builds:** Debug y Release para iOS, macOS, tvOS, visionOS; compilar por separado extensión Top Shelf. Simulator no valida capacidades reales de Keychain/provisioning.
5. **UI/assets:** instalar y abrir en simuladores/dispositivos disponibles; revisar nombre bajo icono, app switcher/ventanas, App Intents, macOS Finder/Dock, iconos tvOS y Top Shelf. Usar screenshot y comparar con referencia visual.
6. **Firma:** revisar `codesign -d --entitlements :-` y perfil incrustado de artefactos firmados; confirmar Team ID, grupos App Group/Keychain. Instalar en dispositivo físico y leer/escribir datos compartidos con error -34018 ausente.
7. **Compatibilidad de datos:** instalar release previa, crear cuenta/sesión, varios servidores, configuración *Arr/TMDB/OpenSubtitles, preferencias y datos compartidos; actualizar sin borrar app; verificar valores. Probar cierre forzado durante migración y repetición. Verificar Top Shelf usa las mismas credenciales.
8. **Distribución:** `archive` y validación/exportación TestFlight/App Store con perfiles reales. Verificar app update en el mismo listing y que Bundle ID no cambia. App Store Connect y perfiles no se pueden validar desde el repo.
9. **Criterio final:** marca consistente ThisFrame en interfaz/publicación; nombres internos coinciden con la decisión; identificadores de continuidad conservados o migración aprobada; cero errores de build/tests; datos anteriores accesibles; firmas/capabilities correctas en dispositivos; ninguna referencia activa olvidada sin excepción explicada.

## 10. Dependencias entre tareas

```text
Inventario y línea base
        ↓
Decisión de marca + decisión explícita sobre bundle IDs y módulos
        ↓
Marca visible ──→ copy/documentación/scripts
        ↓
Persistencia y protocolos (sólo si se cambia namespace)
        ↓
Módulos/SwiftPM ──→ proyecto XcodeGen/schemes (si se renombran)
        ↓
Firmas, builds por plataforma, tests de upgrade y Top Shelf
        ↓
Archive/TestFlight/App Store + cierre del inventario
```

Los cambios de bundle ID dependen además de titularidad Apple, App Store Connect, grupos y capabilities. Dado que no hay instalaciones, no necesitan una migración de datos de usuarios; aun así, deben conservarse si existe un listing publicado que deba actualizarse. Ningún cambio de branding visible necesita esperar a un cambio de IDs internos.

## 11. Estimación global

| Alcance | Complejidad | Esfuerzo de ingeniería | Nota |
|---|---:|---:|---|
| Normalización de marca visible + docs/scripts | S–M | 2–5 días | Incluye revisión de textos, App Intents, recursos y validación visual. |
| Renombrar paquete/módulos/rutas + Xcode targets/schemes | L | 5–13 días | Gran conjunto de imports; matrices multiplataforma y proyectos generados. |
| Conservar IDs/grupos históricos | S | 0.5–1 día | Menos cambios de registro y firma; técnicamente válido aunque no haya instalaciones. |
| Cambiar App Group/Keychain namespace antes del primer release | M | 2–5 días | Actualizar código y entitlements y verificar firma; sin usuarios no requiere migración de producción. |
| Cambiar bundle IDs antes del primer release | M/L | 3–8 días + trámites | Sin instalaciones no exige coexistencia/datos; requiere comprobar listing, registros y signing. Si existe listing que debe continuar, preservar su ID. |

## 12. Criterios de aceptación consolidados

- Marca THISFRAME/ThisFrame uniforme en lugares visibles y materiales actuales.
- Todas las referencias restantes al nombre antiguo clasificadas como API interna intencional, dato/ID compatible, cita histórica o deuda aprobada.
- `project.yml` sigue siendo fuente XcodeGen; proyecto generado reproducible y sin cambios ajenos.
- Targets, schemes y nombres de módulo son coherentes en SwiftPM, Xcode, scripts, Top Shelf y documentación.
- La decisión sobre bundle IDs considera el estado del listing: conservarlos si se actualizará una app publicada, o validar nuevos IDs antes de la primera distribución.
- Entitlements comparten los App Group/Keychain groups definidos; Top Shelf accede a los datos compartidos en una instalación limpia.
- No se exige migrar datos de usuarios si se confirma que no hay instalaciones ni distribución previa con datos que se quieran conservar.
- Builds Debug/Release y tests host/Xcode aprobados en las cuatro plataformas; firma y archive verificados con perfiles reales.
- Iconos y assets existentes siguen apareciendo y sólo se reemplazan por decisión visual explícita.
- La rama no contiene modificaciones del usuario descartadas ni artefactos de build añadidos.

## 13. Checklist final de ejecución

- [ ] Registrar estado Git y preservar cambios locales preexistentes.
- [ ] Confirmar marca pública, casing y alcance de renombrado interno.
- [ ] Confirmar si existe listing publicado, beta externa o datos distribuidos; el propietario confirma cero instalaciones activas.
- [ ] Decidir explícitamente si se conservan o se cambian bundle IDs, App Group, Keychain group y namespaces antes del primer release.
- [ ] Revisar cada hallazgo del inventario; marcar keep/migrate/history/remove.
- [ ] Inspeccionar visualmente sets de iconos, HomeLogo y assets Top Shelf.
- [ ] Actualizar copy visible y shortcut/App Intents.
- [ ] Actualizar scripts/docs vivos y distinguir auditorías históricas.
- [ ] Si se renombra módulo: actualizar manifiesto, fuentes, imports, tests y dependencias XcodeGen juntos.
- [ ] Si se cambian namespaces antes de distribuir y no hay datos previos: validar almacenamiento limpio; si hay distribución con datos, usar lectura dual, migración idempotente, verificación y rollback.
- [ ] Cambiar sólo `project.yml`; regenerar XcodeGen en checkout controlado y revisar diff del pbxproj.
- [ ] Validar plists/entitlements y target/plist de Top Shelf.
- [ ] Ejecutar búsqueda exhaustiva con allowlist de identificadores históricos.
- [ ] Ejecutar tests SwiftPM y builds Debug/Release por plataforma.
- [ ] Instalar sobre release previa sin desinstalar y comprobar datos/Keychain/App Group/Handoff.
- [ ] Verificar firma real, archive, perfil, export y actualización del listing existente.
- [ ] Confirmar que no se agregaron `build/`, `DerivedData/`, `.build/`, `.audit/`.
- [ ] Publicar evidencia de los criterios y documentar excepciones restantes.

## 14. Límites de verificación

El propietario aclara que no hay instalaciones. No se accedió a App Store Connect, portal Apple Developer, perfiles/provisioning activos, configuraciones de signing externas ni artefactos distribuidos; por ello falta confirmar si hay listing publicado o beta que se deba continuar. Tampoco se verificaron los nombres aprobados ni capabilities configuradas remotamente. Los nombres de imágenes no se validaron visualmente. Antes de ejecutar la fase de identificadores se debe comprobar el estado de publicación.
