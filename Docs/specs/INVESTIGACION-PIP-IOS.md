# Investigación técnica: fallo intermitente de Picture in Picture en iOS

Fecha: 2026-12-15  
Alcance: diagnóstico estático del código y contraste con documentación oficial de Apple. No se modificó código de la aplicación ni se reprodujo el fallo en un dispositivo.

## 1. Resumen

La aplicación tiene una única ruta PiP explícita: `PipCoordinator` crea un `AVPictureInPictureController` sobre el `AVPlayerLayer` del motor de reproducción. No se encontró una implementación activa con `AVPlayerViewController` ni un segundo controlador PiP. El motor y el coordinador intentan conservar el mismo `AVPlayer`/layer durante swaps de contenido y tras desmontar la pantalla SwiftUI.

El código cubre varias causas habituales: audio de fondo, activación de audio al reproducir, interrupciones, retención de la vista raíz, restauración de la interfaz y fallos de inicio. No obstante, la revisión no permite afirmar una causa raíz del síntoma intermitente sin logs de una sesión fallida y versión/modelo de iOS.

La línea de investigación prioritaria es la sincronización del ciclo de vida del controlador con la capa y el estado de sesión. El coordinador mantiene un solo `controller`/`configuredEngine`; al configurar un motor distinto reemplaza las referencias, y algunos caminos de restauración y detención dependen de flags (`windowStarted`, `restoring`, `programmaticStop`) además del estado real de AVKit. Debe comprobarse si se llega a reemplazar el controlador mientras AVKit aún mantiene una sesión activa y si los callbacks tardíos se interpretan con flags pertenecientes a otra transición. Esto es una hipótesis, no un defecto confirmado.

## 2. Arquitectura actual y evidencias

### PiP y capa

- [`PipCoordinator.swift`](../../Sources/ThisJellyFixFeature/PipCoordinator.swift): singleton `@MainActor`; crea el controlador con `.init(playerLayer: engine.playerLayer)`, retiene el controlador y el motor configurado, y asigna su delegate.
- El inicio manual llama a `startPictureInPicture()` solo cuando `isPictureInPicturePossible`; inicio automático se controla con `canStartPictureInPictureAutomaticallyFromInline`.
- `float(_:)` reclama la sesión solo si el controlador existe y PiP ya está activo o puede iniciarse. En caso de fallo de inicio libera el VM y detiene/reporta la reproducción.
- [`AVPlaybackEngine.swift`](../../Sources/ThisJellyFixPlayback/AVPlaybackEngine.swift): cada instancia construye `AVPlayer` y `AVPlayerLayer`; `prepare` cambia el item del player existente. El diseño documentado de “un player” aplica a cada sesión/motor, no demuestra que haya una instancia global única.
- [`PlayerView.swift`](../../Sources/ThisJellyFixFeature/PlayerView.swift): la capa se monta mediante contenedores UIKit; `PipLayerHostView` permite moverla al host raíz cuando la vista del reproductor desaparece.

### Propiedad y restauración SwiftUI

- [`RootView.swift`](../../Sources/ThisJellyFixFeature/RootView.swift): conserva un host PiP durante la vida de la raíz, registra handlers persistentes y reconstruye la pantalla completa adoptando el mismo `PlayerViewModel` al restaurar.
- `PlayerViewModel.onDisappear` puede transferir la sesión al coordinador; el coordinator retiene `floatingVM` mientras la ventana flota. Al volver, el VM pasa de nuevo a pantalla completa.
- El coordinador conserva solo un conjunto actual de controlador/motor. `configure(engine:)` retorna si el motor es el mismo; para otro motor crea controlador nuevo y sobrescribe el anterior.
- `closeFloating()` intenta cerrar PiP, parar el VM y retirar la capa. `stop()` y `closeFloating()` usan `programmaticStop`; `didStop` clasifica el callback usando `restoring`, `programmaticStop`, `floatingVM` y `liveVM`.

### Audio y segundo plano

- `RootView.configureAudioSession()` fija `.playback` con modo `.moviePlayback`; la activación queda para el inicio de audio.
- `AVPlaybackEngine.play()` activa `AVAudioSession`; también hay reactivación al final de interrupción/reset de servicios multimedia.
- `AVPlaybackEngine` observa interrupciones: pausa al comenzar y reanuda si la opción del sistema incluye `shouldResume` y el player estaba reproduciendo.
- `Apps/iOS/Info.plist` incluye `UIBackgroundModes = [audio]`, la clave que Apple denomina en Xcode “Audio, AirPlay, and Picture in Picture”.
- Hay además activación en el coordinador de `AVRoutePickerView` al presentar rutas, relacionada con AirPlay y no otra implementación de PiP.

### Controladores duplicados y delegados

No se encontró uso de `AVPlayerViewController` ni otro `AVPictureInPictureController` en la app. Hay un coordinator compartido. El delegate maneja inicio, fallo, restauración y parada. En la restauración, el completion handler se invoca tanto al aceptar como al rechazar. Es importante preservar esta propiedad en cambios futuros.

## 3. Hallazgos clasificados

### Confirmado por inspección

1. **PiP está basado directamente en `AVPlayerLayer`.** La elegibilidad depende de un item de vídeo listo y de que AVKit considere posible el inicio; el botón puede ser rechazado antes de esa condición.
2. **El controlador se configura una vez por identidad de motor, pero el coordinador solo retiene una configuración.** Un motor nuevo reemplaza las referencias anteriores. Falta instrumentación que demuestre que ocurra durante una sesión PiP activa.
3. **La clasificación de parada depende de flags independientes del estado de AVKit.** El callback es asíncrono y puede llegar después de que la UI ya haya cambiado; no se observa una máquina de estados formal ni identificador de generación para asociar callbacks al controlador/motor esperado.
4. **El proyecto conserva el VM al flotar y tiene host raíz para la capa.** Esto reduce la probabilidad de una pérdida simple de referencias al desmontar SwiftUI.
5. **Audio e interrupciones tienen manejo explícito.** No se puede descartar un problema de ruta/códec o una reactivación rechazada; los errores quedan registrados.
6. **No hay selección de formato de vídeo/audios específica para PiP en esta capa.** Se usa el stream servido por Jellyfin en `AVPlayer`.

### Hipótesis ordenadas por probabilidad de investigación

1. **Carrera entre callback y transición/recambio de motor (media).** El reemplazo del controlador y las flags globales podrían dejar una sesión activa usando un controlador distinto del que consulta `isWindowActive`, o hacer que un `didStop` tardío aplique el cierre al VM equivocado. Validar secuencias reales antes de corregir.
2. **Capa no lista o temporalmente fuera de jerarquía (media).** `isPictureInPicturePossible` puede ser falso mientras item/video aún no está listo. El código ya lo comprueba, pero la ruta manual y automática pueden coincidir con carga o cambio de item. Registrar `readyForDisplay`, estado del item y jerarquía/superlayer en cada transición.
3. **Diferencias de transición de escena/iOS y auto-start (media-baja).** Auto PiP se delega al sistema mientras hay también rutas manuales y de “safety-net”; faltan logs correlacionados de `scenePhase` con inicio de AVKit.
4. **Audio/interrupción/ruta (baja-media).** Hay observadores, pero falta comprobar el resultado efectivo del reanudar, estado de `AVPlayer.timeControlStatus`, categoría/ruta y si AVKit conserva la sesión visual cuando el audio se interrumpe.
5. **Limitación de stream/códec/servidor (baja-media, dependiente del contenido).** Podría explicar fallos asociados a archivos concretos, pero no hay evidencia de correlación actual.

No hay evidencia suficiente para atribuir el fallo a una fuga de memoria, duplicación de players o ausencia de background mode.

## 4. Contraste con documentación de Apple

- `AVPictureInPictureController.ContentSource` soporta un `AVPlayerLayer`, que coincide con la ruta implementada. Apple indica que si se cambia el content source durante una sesión, la nueva fuente debe estar lista para mostrarse; de lo contrario, la sesión termina inmediatamente. El código crea un controlador por motor, no cambia explícitamente el source del mismo controlador.
- Apple define `isPictureInPicturePossible` y `startPictureInPicture()` como la comprobación/acción correspondiente; el código consulta la propiedad, pero el valor puede cambiar entre la comprobación y el inicio. Debe tratarse como una condición dinámica, no garantía.
- `canStartPictureInPictureAutomaticallyFromInline` concuerda con el modo automático implementado. El gate de política evita iniciar automáticamente cuando el usuario pausó o existe error.
- `AVAudioSession.Category.playback` es la categoría adecuada para reproducción multimedia y permite audio con el teléfono bloqueado. Apple recomienda diferir `setActive` hasta comenzar playback, tal como hace el motor.
- El modo `audio` de `UIBackgroundModes` habilita el comportamiento de audio de fondo y PiP documentado por Apple; está presente en el plist iOS.
- Interrupciones requieren atender el fin y respetar `shouldResume`; el motor lo hace. Aun así, el resultado real de reactivación debe medirse y el estado visual de PiP debe observarse independientemente del estado de audio.
- La app usa el delegate del controlador explícito y no `AVPlayerViewController`; por tanto, recomendaciones específicas para un `AVPlayerViewController` no se aplican directamente.

Fuentes oficiales:

- [AVPictureInPictureController.ContentSource](https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/contentsource-swift.class)
- [AVPictureInPictureController.contentSource](https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/contentsource-swift.property)
- [AVPictureInPictureController: inicio automático inline](https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/canstartpictureinpictureautomaticallyfrominline)
- [AVPlayerViewController](https://developer.apple.com/documentation/avkit/avplayerviewcontroller) (referencia comparativa; no se usa en esta implementación)
- [AVAudioSession](https://developer.apple.com/documentation/avfaudio/avaudiosession)
- [Categoría playback](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playback)
- [Configurar la app para reproducción multimedia](https://developer.apple.com/documentation/avfoundation/configuring-your-app-for-media-playback)

## 5. Plan de actuación recomendado

### Paso 1 — Capturar evidencia antes de cambiar arquitectura

Añadir logs estructurados, sin tokens ni URLs sensibles, con un identificador de sesión y de motor. Registrar:

- al configurar controlador: identidad de motor/layer/controlador, soporte PiP, `isPictureInPicturePossible`, `readyForDisplay`, `canStart...`;
- antes/después de start/stop: origen manual/automático/safety-net, `isPictureInPictureActive`, `isPictureInPicturePossible`, `windowStarted`, `isFloating`, item ID anonimizado;
- cada delegate callback: nombre, identidad del controlador callback, identidad del controlador actual, flags previas/posteriores, VM asociado y error/código;
- cambios del item: `AVPlayerItem.status`, `timeControlStatus`, rate, `AVPlayerLayer.isReadyForDisplay`, duración y si se hizo `replaceCurrentItem`;
- transiciones de escena y attach/detach de capa: fase, `superlayer`, host presente;
- audio: categoría/modo/activo, interrupción begin/end + opciones, ruta y resultado de `setActive`;
- eventos terminales: stop reportado, close/restore y motivo.

### Paso 2 — Reproducir matriz de escenarios

En dispositivo físico, repetir cada secuencia 10–20 veces en al menos una versión actual y una versión soportada anterior de iOS:

1. iniciar reproducción, esperar imagen lista, activar PiP;
2. activar PiP y bloquear/desbloquear el iPhone;
3. restaurar desde ventana flotante;
4. cambiar episodio mientras PiP está activo;
5. cerrar reproductor y volver a abrirlo;
6. alternar rápidamente entre PiP y pantalla completa;
7. atender llamada/Siri y permitir o negar reanudación;
8. cambiar entre apps con PiP activo;
9. probar streams/códecs variados y transcodificación/remux del servidor;
10. repetir todo con app fría/caliente, red estable e inestable.

Guardar sysdiagnose/logs de consola cuando se reproduzca. Comparar caso exitoso y fallido por la última transición común.

### Paso 3 — Corrección localizada según evidencia

Si se confirma desalineación de controlador/callback, consolidar transiciones en una máquina de estados pequeña propiedad de `PipCoordinator`, con callbacks asociados a identidad/generación y reglas idempotentes. No permitir reemplazo de controlador mientras esté activo: completar el stop/cierre de la sesión anterior antes de configurar el motor nuevo. Derivar el estado publicado de PiP del controlador y delegate, dejando flags solo para intención temporal.

Si se confirma readiness/layer, retrasar el inicio hasta `isPictureInPicturePossible` con espera acotada y cancelable, y verificar `readyForDisplay`/host sin reconstruir el player.

Si se confirma audio, ajustar únicamente la reactivación/interrupción y reportar fallos de activación. Mantener el tratamiento de `shouldResume`; no forzar playback después de interrupciones donde el sistema no lo recomienda.

Evitar crear `AVPlayerViewController` como segundo dueño: complicaría la autoridad sobre el mismo player y los callbacks sin evidencia de que aporte solución.

## 6. Archivos implicados

### Probables para una implementación posterior

- `Sources/ThisJellyFixFeature/PipCoordinator.swift`: estado, identidad del controlador, transiciones y logs.
- `Sources/ThisJellyFixFeature/RootView.swift`: eventos de escena y ciclo de vida del host/restauración, solo si los logs muestran un hueco allí.
- `Sources/ThisJellyFixFeature/PlayerViewModel.swift`: los puntos que conectan configuración, auto-start, aparición/desaparición y cierre.
- `Sources/ThisJellyFixPlayback/AVPlaybackEngine.swift`: readiness del item/layer, estado de reproducción e interrupciones, si la evidencia lo requiere.
- `Sources/ThisJellyFixFeature/PlayerView.swift`: montaje de la capa SwiftUI/UIKit, solo si se confirma desanclaje o duplicación.
- `Apps/iOS/Info.plist`: no se anticipa cambio; ya declara `audio`.

### Documento de investigación

- `Docs/specs/INVESTIGACION-PIP-IOS.md`

## 7. Riesgos y aceptación

Riesgos: alterar la clasificación de callbacks puede cerrar una sesión flotante o detener reproducción válida; retrasar el inicio puede sentirse como un botón que no responde; cambiar la sesión de audio puede interrumpir AirPlay u otras fuentes. Los cambios deben conservar el mismo `AVPlayer` y VM durante restauraciones y swaps.

Criterios de aceptación para la fase de solución:

- 20 ciclos consecutivos por secuencia crítica sin desaparición, bloqueo ni player invisible;
- abrir/restaurar/cerrar PiP conserva posición, estado de reproducción y un solo reporte de stop;
- cambio de episodio en PiP mantiene una sesión válida o termina de forma explícita y recuperable;
- interrupciones siguen la recomendación de reanudación del sistema;
- no se crean controladores concurrentes activos para motores distintos ni se pierde el callback de restauración;
- comprobar manualmente en dispositivo físico las versiones iOS objetivo; el test macOS de SwiftPM no cubre AVKit de iOS.

## Actualización: defecto encontrado y corrección aplicada

La inspección posterior encontró un defecto concreto de ciclo de vida en `PipCoordinator`:

1. `startPictureInPicture()` devuelve inmediatamente tras solicitar el inicio, mientras que AVKit entrega `didStart` de forma asíncrona.
2. Si el reproductor se cierra durante esa ventana, `closeFloating()` podía pedir stop antes de que el controlador estuviera activo y aun así dejar `programmaticStop = true`. No había garantía de que llegase `didStop` para limpiar ese flag.
3. La siguiente parada real podía entonces interpretarse como programática y saltarse el cierre/report del VM. También podía cambiarse de motor/controlador mientras el controlador anterior todavía tenía PiP activo.

Se corrigió en `PipCoordinator.swift`: se registra el inicio pendiente; un cierre durante el inicio solicita parar al llegar `didStart`; el flag programático solo se establece si hay una parada real o un inicio pendiente; y el controlador para un motor nuevo queda pendiente hasta que el anterior entregue `didStop` o falle al iniciar. Esto elimina la ventana de estado obsoleto y evita reemplazar el controlador que posee la sesión activa.

Este defecto está confirmado por el flujo del código, pero no se pudo reproducir el síntoma en dispositivo para demostrar que explique todos los reportes. La readiness de la capa y variaciones entre versiones siguen como hipótesis secundarias.

Validación realizada: `swiftc -frontend -parse` sobre `PipCoordinator.swift` y `git diff --check` pasaron. El build de iOS se intentó, pero Xcode no pudo resolver las dependencias de Google Cast por falta de acceso de red a GitHub, por lo que la compilación de la rama iOS queda pendiente de un entorno con esas dependencias disponibles. No se añadieron ni ejecutaron tests.
