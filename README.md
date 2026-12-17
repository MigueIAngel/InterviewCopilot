# InterviewCopilot (macOS Native · agy Background Session + Apple Offline Translation)

App nativa para macOS 15+ (SwiftUI + ScreenCaptureKit + Apple Speech + Apple Translation + `agy` CLI) diseñada para entrevistas en inglés **sin API keys**:

- **Captura nativa del audio del Mac (sin BlackHole):** Escucha Zoom, Google Meet, Microsoft Teams o el navegador usando `ScreenCaptureKit`.
- **Transcripción 100% local en tu Mac:** Apple Speech (`SFSpeechRecognizer` con `requiresOnDeviceRecognition`) con rotación automática de sesión.
- **Traducción 100% local sin IA (EN → ES):** Usa el framework nativo **`Translation` de Apple** sobre el Neural Engine de tu Mac (~20 ms, sin llamadas a IA ni API).
- **Respuestas basadas en tu CV mediante sesión persistente de `agy` de fondo:**
  - Mantiene vivo un proceso `agy --input-format stream-json --output-format stream-json` usando tu cuenta autenticada de Antigravity (sin API keys).
  - Carga tu CV (PDF/TXT) y la descripción del puesto una sola vez al inicio de la conversación para responder rápido (~1.5–2.5 s) en cada pregunta.
  - Detección híbrida de preguntas (automática + atajo global **`⌘⇧A`** + clic en cualquier frase).
  - Respuestas en inglés con **Puntos Clave naturales**, **estructura STAR**, **opción de expandir a respuesta completa** y **frases clave útiles**.
- **Ventana flotante HUD:** Siempre visible encima, opacidad y fuente ajustables, y modo privacidad para ocultarla si compartes pantalla.

## Compilar y actualizar la app del Dock

```bash
./scripts/build_app.sh
```

El script compila, empaqueta con el icono, firma y actualiza automáticamente `~/Applications/InterviewCopilot.app` (la misma que apunta a tu Dock).

## Atajos de teclado globales

| Atajo | Acción |
| :--- | :--- |
| `⌘⇧A` | Pedir respuesta en inglés a `agy` ahora (basada en tu CV) |
| `⌘⇧L` | Iniciar / Pausar escucha del audio del PC |
| `⌘⇧K` | Limpiar transcripción y respuestas |
| `⌘,` | Abrir Ajustes / CV / Sesión `agy` |
