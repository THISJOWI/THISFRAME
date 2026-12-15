# Plan de compatibilidad amplia para «Transmitir»

**Fecha:** 2026-12-15  
**Estado:** Plan para implementación  
**Alcance inicial:** iOS/iPadOS; reproducción del contenido de Jellyfin en un receptor remoto  
**No incluye:** duplicación completa de la pantalla del iPhone

## 1. Objetivo de producto

Permitir que una persona elija un destino compatible desde una experiencia coherente de THISFRAME, aunque el destino use un protocolo distinto. La lista debe incluir únicamente destinos encontrados y compatibles con la operación solicitada. No debe prometerse compatibilidad universal: cada televisor o reproductor debe implementar un protocolo de emisor admitido y aceptar el tipo de contenido que Jellyfin entrega.

La primera entrega debe mantener Google Cast y AirPlay, añadir compatibilidad de reproducción con receptores DLNA/UPnP y abrir una ruta Matter Casting para dispositivos compatibles con Fire TV. Las rutas que requieren una app receptora concreta se muestran como tales; descubrir o abrir una app no equivale a enviarle vídeo.

## 2. Estado actual del código

- `CastSDK` inicializa Google Cast con el Default Media Receiver `CC1AD845`.
- `CastManager` descubre los dispositivos que informa `GCKDiscoveryManager`; `CastDevicePickerSheet` inicia el escaneo al aparecer.
- El `Info.plist` de iOS declara `NSLocalNetworkUsageDescription`, `_googlecast._tcp` y `_<receiverID>._googlecast._tcp`.
- El botón actual de Cast solo representa Google Cast. AirPlay tiene una ruta separada con `AVRoutePickerView` y `AVPlayer`.
- La carga de Cast ya tiene un punto de partida reutilizable: resolución de stream Jellyfin, preflight de URL, MIME, controles y estado remoto.
- No existe un destino Fire TV ni una capa neutral de selección entre proveedores.

Por tanto, si el receptor es Fire TV y no anuncia Google Cast, que no aparezca en el selector Cast actual es el comportamiento esperado. La ampliación debe añadir protocolos y un selector común; no debe cambiar el permiso de red como supuesto arreglo.

## 3. Matriz de protocolos y límites

| Ruta | Descubrimiento | Reproducción/control | Alcance y límites |
|---|---|---|---|
| Google Cast | Google Cast SDK y DNS-SD | Sesión Cast y Default Media Receiver | Conservar la implementación. No presupone Fire TV. [Google Cast iOS](https://developers.google.com/cast/docs/ios_sender/) |
| AirPlay | Lo gestiona AVKit/Apple | `AVPlayer` envía el elemento reproducido a una ruta AirPlay | Ya existe; integrarlo visualmente en la experiencia común sin reemplazar el selector del sistema. [Apple: AirPlay](https://support.apple.com/en-gb/guide/deployment/-dep9151c4ace/web) |
| DLNA / UPnP AV MediaRenderer | SSDP, anuncios y búsquedas UPnP | `ConnectionManager` y `AVTransport` con URL, MIME y metadatos compatibles | Añadir para televisores/reproductores que anuncien un MediaRenderer. El dispositivo debe alcanzar la URL de Jellyfin y admitir el formato. [UPnP AV Architecture](https://upnp.org/specs/av/UPnP-av-AVArchitecture-v2.pdf) |
| Matter Casting | SDK Matter iOS y descubrimiento Matter/DNS-SD | Conexión Matter, selección de endpoint y `ContentLauncher.LaunchURL`/controles soportados | Ruta para Fire TV compatible (la guía de Amazon indica la mayoría de los dispositivos Fire OS 7+) y otros Matter Casting. Requiere que el endpoint de contenido del receptor acepte la URL y comandos. [Amazon: descripción](https://developer.amazon.com/docs/fire-tv/overview-of-matter-casting), [integración](https://developer.amazon.com/docs/fire-tv/matter-casting-integration) |
| DIAL | SSDP/HTTPU | Descubrir/abrir una app registrada y enviar parámetros de lanzamiento | No es un protocolo genérico de reproducción. Incluir solo como acción de lanzamiento si existe app receptora compatible. [Amazon: DIAL en Fire TV](https://developer.amazon.com/docs/fire-tv/dial-integration) |
| Roku ECP | SSDP y API ECP local | Lanzamiento/deep link/control; reproducción depende de la app Roku que reciba los parámetros | No tratar ECP como receptor genérico de URL. Requiere un canal que implemente el contrato de reproducción esperado. [Roku ECP](https://developer.roku.com/dev/docs/external-control-api) |

Amazon Fling no debe ser la base de desarrollo: Amazon indica que terminó su soporte estándar el 5 de marzo de 2026 y recomienda Matter Casting. [Amazon Fling](https://www.developer.amazon.com/docs/fling/integrating-amazon-fling-into-your-fire-tv-app.html)

### Requisito Apple que debe verificarse antes de implementar SSDP/Matter

Apple exige el entitlement restringido `com.apple.developer.networking.multicast` para enviar o recibir multicast/broadcast directamente en iOS. Este entitlement requiere autorización de Apple. El agente implementador debe comprobar qué operaciones usa realmente cada SDK: Bonjour declarado puede no requerirlo en todos los casos, pero SSDP UDP sí. No se debe dar por terminado el soporte DLNA/Matter en hardware iOS real hasta comprobar la aprobación y los perfiles de firma. [Apple: entitlement multicast](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast), [Apple TN3179](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)

## 4. Arquitectura propuesta

### 4.1 Modelo neutral de destino

Crear en `ThisJellyFixCore` tipos de valor independientes de UI y SDK:

- `PlaybackDestinationID`: identificador namespaced estable (`cast:<id>`, `dlna:<udn>`, `matter:<nodeID>`).
- `PlaybackDestination`: nombre, fabricante/modelo opcionales, proveedor y estado de disponibilidad.
- `PlaybackCapabilities`: cargar URL, reproducir, pausar, buscar, consultar progreso, controlar volumen y tipos MIME conocidos. Cada capacidad puede ser `.supported`, `.unsupported` o `.unknown`.
- `PlaybackTargetError`: permiso, entitlement, descubrimiento, conexión, URL inaccesible, formato no soportado, autorización Matter y error remoto. Evitar exponer errores internos sin texto recuperable.

Los modelos no importan `GoogleCast`, `Network`, AVFoundation ni frameworks Matter.

### 4.2 Contrato de proveedor remoto

Crear una abstracción de proveedor en el módulo de salida remota iOS, consumida por la UI mediante un coordinador:

- `startDiscovery()` / `stopDiscovery()` con ciclo de vida explícito.
- Eventos incrementales de insertar, actualizar y retirar destino; estado/error de proveedor.
- `connect(to:)`, `load(request:)`, `play`, `pause`, `seek`, `stop`, `disconnect`.
- Estado remoto tipado: conectando, conectado, cargando, reproduciendo, pausado, finalizado, fallido.
- Cada proveedor declara las capacidades reales del destino elegido; los controles deshabilitan acciones que ese protocolo no ofrece.

No forzar que todos los protocolos compartan el mismo concepto de sesión. AirPlay lo controla AVKit/AVPlayer; el coordinador representa la ruta y el estado observables, pero mantiene `AVRoutePickerView` como UI nativa de selección.

### 4.3 Módulos y propiedad

- `ThisJellyFixCore`: identificadores, capacidades, solicitudes y estados de destino neutrales.
- `ThisJellyFixCast`: conservar aquí los adaptadores remotos iOS durante esta fase para evitar una migración de targets innecesaria; encapsular el código Google existente como `GoogleCastProvider` y añadir proveedores separados. No colocar SDKs ni sockets en Core.
- `ThisJellyFixNetworking`: seguir resolviendo streams Jellyfin; exponer solicitudes de reproducción, no conocer SDKs de receptores.
- `ThisJellyFixFeature`: selector común, errores por proveedor y controles que dependen de capacidades.
- `Apps/iOS`: permisos, entitlement y bootstrap del SDK Matter.
- `project.yml`: registrar frameworks, paquetes, build scripts y entitlements; regenerar el proyecto con XcodeGen. Nunca editar el `.pbxproj` manualmente.

No renombrar el módulo `ThisJellyFixCast` como parte del MVP. Revaluar el nombre cuando haya al menos dos proveedores adicionales estables.

## 5. Fases de implementación

### Fase 0 — Base de diagnóstico Cast

1. Añadir a `CastManager` logging estructurado de inicio/parada del descubrimiento, estado del SDK, cambios de lista y errores; no registrar tokens ni URLs firmadas.
2. Reflejar en el selector si está buscando, si un proveedor falló o si terminó la ventana de espera sin destinos.
3. Confirmar que el `Info.plist` efectivo del producto instalado conserva los dos Bonjour services y que `CastSDK.initialize()` se ejecuta una sola vez.
4. Verificar con al menos un Chromecast/Google Cast real y un iPhone con permiso concedido.

**Aceptación:** un receptor Google Cast aparece en THISFRAME; un fallo de permiso o SDK se distingue de una lista genuinamente vacía.

### Fase 1 — Abstracción y selector común

1. Añadir los modelos neutrales a `ThisJellyFixCore` y pruebas unitarias puras para identidad, capacidades, deduplicación y errores.
2. Extraer de `CastManager` la implementación de Google Cast a `GoogleCastProvider`, manteniendo el SDK y los mismos comportamientos de sesión/media.
3. Crear `RemotePlaybackCoordinator` como fuente única de destinos, proveedor activo y eventos para la UI.
4. Reemplazar etiquetas “Google Cast” por “Transmitir” donde la acción abra el selector común; dentro del selector indicar el protocolo junto al nombre del destino.
5. Incluir entrada AirPlay con el selector nativo `AVRoutePickerView`; no intentar enumerar destinos AirPlay por código propio.
6. Añadir estados de carga, vacío, error por proveedor y reintento sin ocultar un error de descubrimiento como “no hay dispositivos”.

**Aceptación:** Cast conserva conexión/reproducción y AirPlay sigue funcionando; la UI no tiene dependencias directas de `GCKDevice` ni de Matter.

### Fase 2 — DLNA/UPnP MediaRenderer

1. Revisar si ya existe un MediaRenderer y si `project.yml`/entitlements permiten la búsqueda SSDP desde una app distribuida.
2. Solicitar/configurar `com.apple.developer.networking.multicast` antes de depender de SSDP en dispositivos físicos. Declarar Local Network usage y los servicios Bonjour requeridos por los SDK usados.
3. Implementar descubrimiento SSDP limitado al grupo/puerto estándar, parsear respuestas de forma defensiva y descargar la descripción UPnP por HTTP con límites de tamaño/tiempo.
4. Validar `deviceType`, `serviceList`, `ConnectionManager` y `AVTransport`; mostrar solo dispositivos con capacidades de reproducción suficientes.
5. Negociar `protocolInfo` contra MIME/contenedor/códecs de la URL. Si Jellyfin puede transcodificar a un perfil DLNA compatible, pedir una fuente compatible; si no, explicar el formato no compatible.
6. Implementar `SetAVTransportURI`, `Play`, `Pause`, `Seek`, `Stop` y consulta/subscripción de estado donde el renderer lo soporte; tolerar respuestas incompletas y diferencias entre fabricantes.
7. Cancelar búsquedas, renovaciones y peticiones al cerrar el selector o terminar sesión.

**Aceptación:** reproducir un MP4/H.264 y un HLS en un MediaRenderer real compatible; probar también que un dispositivo UPnP sin `AVTransport` no se ofrezca como reproductor.

**Seguridad:** restringir las conexiones a la red local; validar esquemas y destinos de URL de descripciones SSDP para impedir SSRF hacia redes externas o servicios locales no relacionados; limitar XML y desactivar entidades externas.

### Fase 3 — Matter Casting y Fire TV

1. Pinnear un commit/release de `connectedhomeip` que incluya el ejemplo iOS Matter Casting; producir el framework de forma reproducible según la guía oficial. Evitar copiar binarios opacos sin versión ni checksum.
2. Confirmar licencia, tamaño, tiempo de compilación, soporte de Xcode vigente y requisitos de firma. Añadir el framework y scripts al target iOS mediante `project.yml`.
3. Revisar los requisitos iOS de Bonjour, acceso a red local, multicast entitlement y perfiles de aprovisionamiento. Solicitar el entitlement restringido de Apple si el stack realiza multicast/broadcast directamente.
4. Implementar el `MCAppParametersDataSource`, identificador rotatorio persistente y datos de commissioning. No incluir credenciales DAC de demostración en una compilación de producción; preparar credenciales/attestation de fabricante válidas y almacenamiento seguro de secretos.
5. Inicializar/detener el SDK en ciclo de vida controlado; descubrir dispositivos Matter Casting; gestionar actualización/eliminación, commissioning/UDC, conexión CASE, selección de endpoint y errores recuperables.
6. Inspeccionar capabilities/clusters del endpoint. Ofrecer un Fire TV solo si el endpoint/Content App admite la acción de lanzamiento de URL y controles requeridos.
7. Preparar una prueba en Fire TV compatible con Fire OS 7+ y una app de receptor Matter Casting. Confirmar si el reproductor interno expone una app de contenido que acepte la URL. Si Jellyfin/THISFRAME necesita una Content App propia en Fire OS, crear un entregable separado de receptor Fire TV: este repositorio Swift no contiene una app Android/Fire OS.
8. Adaptar la URL Jellyfin al contrato Matter del receptor, incluyendo autenticación que el Fire TV pueda usar y alcance de red; no asumir que la URL firmada del SDK Cast sirve sin cambios.

**Aceptación:** detectar un Fire TV compatible, establecer sesión Matter, lanzar un elemento reproducible en un endpoint Content App compatible y recibir al menos estado de play/pause. Si falta receptor compatible o entitlement/certificado, el proveedor explica el prerrequisito y no muestra el Fire TV como listo para reproducir.

### Fase 4 — Roku y DIAL como integraciones condicionadas

1. No añadir Roku o DIAL al listado de “reproducción compatible” hasta identificar una app receptora que acepte el esquema de deep-link/payload que THISFRAME enviará.
2. Si se selecciona una app receptora concreta, crear un proveedor separado que use descubrimiento y transporte documentados por ese fabricante; probar el contrato con la app instalada.
3. Mostrar “Abrir app en Roku/Fire TV” como acción de lanzamiento distinta de “Transmitir vídeo” cuando solo haya deep link.
4. No controlar dispositivos con endpoints locales sin consentimiento del usuario y no persistir credenciales de control no documentadas.

**Aceptación:** ningún destino solo-control/solo-lanzamiento aparece como si pudiese reproducir directamente una sesión Jellyfin.

### Fase 5 — Matriz de compatibilidad, UX y soporte

1. Mantener `Docs/COMPATIBILITY.md` con protocolo, modelos verificados, versiones, formatos, controles, VLAN/permisos, restricciones y última fecha de prueba.
2. Agregar una pantalla/hoja de diagnóstico exportable con proveedores activos y errores sanitizados. Ocultar IP/identificadores sensibles salvo acción explícita del usuario.
3. Añadir métricas locales sin telemetría de contenido: resultado de descubrimiento, error de conexión, codec/formato fallido, proveedor y versión; siempre sin tokens ni URLs completas.
4. Validar emisiones desde URLs HTTP/HTTPS, Jellyfin con clave de acceso, HLS, MP4, subtítulos, reanudación, cambios de pista, buffering, seek y desconexión.
5. Documentar para cada protocolo qué cambia al usar VLAN, aislamiento Wi‑Fi o firewall; no incluir una configuración de red genérica como requisito de soporte.

## 6. Reglas de seguridad y playback

- El receptor obtiene el stream directamente; el iPhone no actúa automáticamente como proxy. La URL debe ser alcanzable desde la VLAN del receptor.
- No registrar URL completa, query de `ApiKey`, token, datos de commissioning ni credenciales Matter. Reutilizar `TJFLog` y su redacción; añadir redacción específica si un protocolo envía secretos de otro modo.
- No enviar streams locales/loopback ni direcciones inaccesibles al destino; reutilizar y ampliar `CastStreamPreflight` como política neutral.
- No hacer transcodificación local ni duplicar el motor AVPlayer. Usar perfiles Jellyfin por familia de destino y limitarse a capacidades anunciadas/confirmadas.
- Desconectar debe detener o soltar la sesión remota según el protocolo; cerrar el selector no debe detener reproducción existente.
- Distinguir “descubierto”, “conectado”, “URL aceptada” y “reproducción confirmada”. No presentar conectado como reproducción exitosa.

## 7. Pruebas y definición de terminado

### Pruebas automatizadas

- Core: identificadores namespaced, merge/deduplicación de proveedores, capacidades, estados, errores y reglas de compatibilidad de MIME.
- Networking: resolver URLs Jellyfin reproducibles para cada perfil; validar autenticación sin registrar secretos.
- Adaptadores: parsers de respuestas SSDP/XML, SOAP y Matter payloads usando fixtures; límites de tamaño/timeout y datos malformados.
- Feature: estados agregados de proveedores y capacidad de mantener AirPlay como ruta del sistema.
- Xcode: compilar `thisjellyfix-iOS`; compilar también las plataformas no iOS para asegurar que las dependencias/condicionales sigan aisladas.

### Validación física mínima

1. Chromecast con Google Cast.
2. Apple TV o televisor AirPlay.
3. Un televisor DLNA MediaRenderer con MP4 y HLS.
4. Fire TV con Matter Casting compatible y Content App capaz de aceptar una URL.
5. iPhone sin entitlement multicast (esperar fallo claro) y con entitlement/provisioning aprobado.
6. Repetir en misma subred y en VLAN distintas para registrar límites; no cambiar el firewall durante validación de la app.

**Definición de terminado:** cada protocolo soportado detecta, identifica capacidad, conecta, carga/lanza, controla y recupera errores en al menos un receptor real; el resto de destinos muestra una explicación precisa de compatibilidad. Documentar explícitamente que no se ofrece duplicación universal de pantalla y que DIAL/ECP sin receiver app no implica reproducción.

## 8. Referencias técnicas principales

- [Google Cast Sender iOS: SDK, descubrimiento y permisos](https://developers.google.com/cast/docs/ios_sender/)
- [Apple: usar AirPlay con dispositivos Apple](https://support.apple.com/en-gb/guide/deployment/-dep9151c4ace/web)
- [Amazon: visión general Matter Casting](https://developer.amazon.com/docs/fire-tv/overview-of-matter-casting)
- [Amazon: integración Matter Casting iOS y endpoints de contenido](https://developer.amazon.com/docs/fire-tv/matter-casting-integration)
- [Amazon: soporte Fire TV DIAL](https://developer.amazon.com/docs/fire-tv/dial-integration)
- [UPnP AV Architecture 2](https://upnp.org/specs/av/UPnP-av-AVArchitecture-v2.pdf)
- [Roku External Control Protocol](https://developer.roku.com/dev/docs/external-control-api)
- [Apple: multicast networking entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast)
- [Apple TN3179: privacidad de red local](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy)
- [Matter SDK upstream](https://github.com/project-chip/connectedhomeip)
