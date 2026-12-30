# PuckFrame

Coach de composición fotográfica para iPhone, inspirado en el concepto de
«encontrar la foto escondida en la escena»: apuntas, escaneas, la app propone
un marco amarillo, te guía con el zoom de las lentes reales hasta alinearlo,
disparas y revelas con looks de película.

App nativa SwiftUI + AVFoundation + CoreImage, sin dependencias externas,
pensada para un iPhone 14 Pro (iOS 17+ como mínimo) y para instalarse como
IPA firmado con SideStore o Feather. Todo el código es original.

## Qué hace la v1

- **Cámara real a pantalla completa**: cámara virtual triple trasera y frontal.
- **Lentes reales 0,5× / 1× / 2× / 3×** con `videoZoomFactor` sobre el
  dispositivo virtual (en la triple, factor 1 = 0,5×, 2 = 1×, 4 = 2×, 6 = 3×;
  el mapeo se calcula desde `virtualDeviceSwitchOverVideoZoomFactors`), más
  zoom continuo con gesto de pinza.
- **Marco amarillo de composición** arrastrable y redimensionable, con
  oscurecimiento exterior, esquinas tipo bracket, rejilla de tercios y
  aspectos 3:4, 4:5, 1:1, 9:16, 4:3 y 16:9.
- **Modo Escanear**: análisis de composición en el propio iPhone (saliency:
  gradiente de Sobel + saturación + imagen integral sobre un frame reducido a
  ~160 px). Anima el marco al mejor rectángulo, da un consejo en español y un
  zoom objetivo; el obturador se ilumina en verde (con háptico) al alinearte.
  Si la escena es uniforme, lo dice en vez de inventarse un sujeto.
- **Modo Mi encuadre**: marco libre sin escaneo.
- **Captura a máxima calidad** recortada exactamente a la región del marco
  (mapeo con `metadataOutputRectConverted` de la capa de preview y corrección
  de orientación EXIF).
- **ProRAW** (solo si el dispositivo lo soporta): guarda el DNG original en
  Fotos y pasa una copia revelada al editor.
- **Controles**: tap para enfocar/exponer, compensación EV, modo manual
  ISO/velocidad de obturación, linterna y flash si el dispositivo los tiene.
- **Editor de revelado**: looks Original, Limpio, Atardecer, Cine, Miel,
  Siena y Mono; sliders de exposición, contraste, saturación, temperatura,
  grano y viñeta; marcos Sin marco, Blanco, Negro, Papel y Datos (borde con
  «Shot on iPhone · PuckFrame · ×zoom · fecha» impreso en la imagen).
  Guardar en Fotos y compartir el JPEG final.
- **Importar foto** de la galería con el mismo marco y escaneo.

## Motor de escaneo: local o API de IA (opcional)

En Ajustes (engranaje) se elige el motor:

- **En el iPhone** (por defecto): el saliency local descrito arriba. No sale
  ninguna foto del dispositivo.
- **API de IA (opcional)**: cliente compatible con el formato de OpenAI, con
  presets editables **NeuroThread** (`https://api.neurothread.ai/v1`, modelo
  `claude-sonnet-5-6`), **OpenAI**, **OpenRouter** y **Personalizado**
  (URL base y modelo libres). Al escanear se envía un JPEG reducido
  (máx. 768 px, calidad 0,7) y se espera solo JSON
  `{x,y,w,h,zoom,consejo}` con coordenadas normalizadas; el parseo es
  robusto, los valores se validan y limitan, y hay timeout de 20 s.
  Si la API falla o no hay clave, avisa y usa el escaneo local.
  Hay botón **Probar conexión**.

La clave API se guarda **solo en el llavero (Keychain)** del iPhone: nunca en
la app, ni en UserDefaults, ni en registros. Ninguna clave va empaquetada.

**Privacidad**: en modo local no sale nada del iPhone. En modo API, al
escanear sale una copia reducida de la escena hacia el proveedor que elijas,
con tu clave.

## Cómo compila

El proyecto se genera con [XcodeGen](https://github.com/yonaskolb/XcodeGen)
desde `project.yml` (target iOS 17, bundle id `com.gianny.puckframe`, solo
arm64, Release con `-Osize`, dead-code stripping y stripping de símbolos).

En GitHub Actions (`.github/workflows/build-ipa.yml`), con cada push a
`main` o lanzándolo a mano (`workflow_dispatch`):

1. Runner `macos-26`, instala XcodeGen con Homebrew y genera el proyecto.
2. Compila sin firmar:
   `xcodebuild -sdk iphoneos -configuration Release CODE_SIGNING_ALLOWED=NO …`
3. Empaqueta `Payload/PuckFrame.app` en `PuckFrame.ipa`, imprime su tamaño
   (`ls -lh`) y lo sube como artefacto **`PuckFrame-ipa`**.

Sin dependencias y con un solo icono de 1024 px, el IPA debería pesar pocos
MB. En local con un Mac sería: `brew install xcodegen && xcodegen generate`
y abrir `PuckFrame.xcodeproj`.

## Cómo instalar el IPA

1. En GitHub, abre la ejecución del workflow **Build IPA** y descarga el
   artefacto **PuckFrame-ipa** (en el móvil está al final de la página de la
   ejecución; si baja como `.zip`, dentro va `PuckFrame.ipa`).
2. Ábrelo con **SideStore** o **Feather** y fírmalo con tu Apple ID.
3. Instala y concede el permiso de cámara al abrirla.

Con Apple ID gratuito, SideStore tendrá que refrescar la firma cada 7 días,
como con el resto de apps sideloaded.

## Limitaciones honestas

- El escaneo local es análisis de composición (contraste, bordes, color), no
  un modelo de IA entrenado: en escenas complejas puede proponer encuadres
  mediocres. Para eso está el motor API opcional.
- El recorte al marco se mapea desde la capa de preview; con zoom digital muy
  alto o en apaisado conviene verificar en el dispositivo que el recorte
  coincide al píxel con el marco.
- En modo ProRAW el DNG original se guarda en Fotos, pero el editor trabaja
  sobre una copia revelada: los ajustes no se aplican sobre el RAW.
- No hay biblioteca interna de fotos: lo guardado va a Fotos.
- Sin cuenta, sin nube, sin analítica.
