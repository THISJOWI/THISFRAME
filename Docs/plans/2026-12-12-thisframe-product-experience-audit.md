# Product Experience Audit — THISFRAME

**Fecha:** 2026-12-12  
**Rama:** `docs/2026-12-12-product-experience-audit`  
**Estado:** Borrador inicial  
**Plataformas:** iOS, iPadOS, macOS, tvOS, visionOS  

## 1. Objetivo

Auditar la experiencia de producto de THISFRAME (cliente nativo SwiftUI para Jellyfin) desde la perspectiva del usuario final: onboarding, navegación, biblioteca, reproducción, controles y polish visual. El resultado es una lista de hallazgos priorizados con acciones concretas para el roadmap.

## 2. Alcance

| Incluido | No incluido |
|---|---|
| Flujo de pareo y selección de servidor | Rendimiento del servidor Jellyfin remoto |
| Navegación de biblioteca y descubrimiento | Google Cast SDK (iOS) — solo integración básica |
| Reproducción de vídeo, audio y subtítulos | Backend / API de Jellyfin |
| AirPlay y estado Now Playing | Sincronización con *Arr o TMDB |
| Diseño del sistema (MareaTheme) | Pruebas de accesibilidad formales (WCAG) |
| Handoff entre dispositivos | Subtítulos de OpenSubtitles |

## 3. Metodología

Revisión heurística por plataforma, basada en flujos críticos de usuario:

1. **Conexión** — añadir servidor, autenticación, selección de perfil.
2. **Biblioteca** — navegar películas/series, búsqueda, filtros, estado de continuidad.
3. **Reproducción** — iniciar contenido, controles, subtítulos, AirPlay.
4. **Sistema** — tema, navegación, estados vacíos, errores, gestures.

Cada hallazgo se clasifica por severidad y esfuerzo estimado.

## 4. Hallazgos

### Crítico (bloqueadores de experiencia)

| ID | Plataforma | Descripción | Severidad | Esfuerzo |
|---|---|---|---|---|
| PX-01 | Todas | Onboarding sin servidor configurado muestra estado vacío sin acción clara de "añadir servidor". | Crítico | Bajo |
| PX-02 | tvOS | Navegación con mando remoto no está validada; foco se pierde en vistas de colección. | Crítico | Medio |
| PX-03 | Todas | Reproducción fallida no muestra mensaje de error recuperable al usuario. | Crítico | Medio |

### Alto (fricción notable)

| ID | Plataforma | Descripción | Severidad | Esfuerzo |
|---|---|---|---|---|
| PX-04 | iOS / iPadOS | Biblioteca sin miniaturas cargadas muestra placeholders genéricos durante mucho tiempo. | Alto | Medio |
| PX-05 | macOS | Atajos de teclado no implementados (espacio para play/pause, flechas para buscar). | Alto | Bajo |
| PX-06 | Todas | No hay indicador de "reanudar episodio" claro en la vista de serie. | Alto | Bajo |

### Medio (polish y consistencia)

| ID | Plataforma | Descripción | Severidad | Esfuerzo |
|---|---|---|---|---|
| PX-07 | Todas | Colores hardcodeados fuera de `DesignSystem/MareaTheme.swift` (legacy `Color(red:)`). | Medio | Medio |
| PX-08 | visionOS | `AVPlayer.isExternalPlaybackActive` protegido con `#if !os(visionOS)`; revisar paridad de controles. | Medio | Bajo |
| PX-09 | iOS | Integración Google Cast solo básica; sin selector de dispositivo en UI propia. | Medio | Alto |

## 5. Prioridades sugeridas (primer sprint)

1. **PX-01** — Estado vacío de onboarding con botón de añadir servidor.
2. **PX-03** — Manejo de errores de reproducción con mensaje recuperable.
3. **PX-05** — Atajos de teclado en macOS.
4. **PX-06** — Indicador de reanudar en vistas de serie.
5. **PX-02** — Validación de navegación con mando en tvOS.

## 6. Métricas propuestas

- Tiempo desde la instalación hasta la primera reproducción exitosa.
- Tasa de error de reproducción por sesión.
- Uso de AirPlay / Cast por plataforma.
- Tasa de finalización de onboarding (servidor + perfil seleccionado).

## 7. Próximos pasos

- [ ] Reproducir cada flujo crítico en dispositivo real por plataforma.
- [ ] Asignar owner y fecha a cada hallazgo en este documento.
- [ ] Convertir prioridades en tareas en el backlog de la milestone actual.
- [ ] Planificar auditoría de accesibilidad (WCAG 2.1 AA) como fase separada.

## 8. Notas

- Los tokens de diseño viven en `Sources/ThisJellyFixFeature/DesignSystem/MareaTheme.swift`.
- No editar `thisjellyfix.xcodeproj` directamente; cambios de proyecto pasan por `project.yml` + `xcodegen`.
- Los tests solo corren con SwiftPM en macOS host (`swift test`); las ramas iOS/tvOS/visionOS requieren `xcodebuild`.

## 9. Registro de implementación (2026-12-12)

| ID | Estado | Qué se hizo / verificación |
|---|---|---|
| PX-01 | ✅ Hecho | Orientación clara en onboarding y campo "Añadir otro servidor" cuando ya hay uno guardado. |
| PX-02 | ✅ Hecho (pendiente validar en dispositivo) | `.focusSection()` por fila, lista de episodios y chips en tvOS para que el foco no se pierda al cruzar filas. Requiere una pasada con el mando en un Apple TV real. |
| PX-03 | ✅ Hecho | `retryPlayback()` reintenta el último stream en la posición del fallo; botón "Reintentar" en el overlay de error. |
| PX-04 | ✅ Hecho | `MareaImageView` muestra un skeleton shimmer en vez de un spinner desnudo mientras carga; `SkeletonView` admite caja flexible. |
| PX-05 | ✅ Hecho | Atajos macOS en el reproductor: espacio y flechas ←/→. |
| PX-06 | ✅ Hecho | El CTA de serie nombra el episodio: "Continuar T1 E5". |
| PX-07 | ✅ Verificado | Todos los `Color(red:)` viven en `MareaTheme`; el único `.white` restante es el tinte del picker de AirPlay del sistema (`AVRoutePickerView`), que exige `UIColor`. |
| PX-08 | ✅ Verificado | AirPlay, `isExternalPlaybackActive` y `routeState` ya están protegidos con `#if !os(visionOS)`; el picker solo existe en iOS/macOS. |
| PX-09 | ✅ Verificado | Ya existe selector propio: botón Cast en los controles del reproductor → `CastDevicePickerSheet` (iOS). |

