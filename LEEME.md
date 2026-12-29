# Open Comms para X4: Foundations

Habla con Betty, la computadora de tu nave, y con la tripulación. **F11** abre la ventana; el botón del engranaje tiene los ajustes. Para instalarlo a mano, mira [INSTALAR.md](INSTALAR.md). La guía completa está en `README.md` (en inglés).

Hace falta X4 9.00 con el *Protected UI Mode* desactivado (menú de ajustes de las extensiones; el propio juego lo pregunta), porque el mod usa una DLL, y una IA que escriba lo que dicen.

## Qué IA usar

**[Player2](https://player2.game)** es la recomendada para empezar: es gratis, tiene modelos gratuitos para probar el mod y créditos gratis cada día, y no hay que copiar ninguna clave (la primera vez se abre el navegador para aprobarlo). No hace falta su app de escritorio.

También puedes usar **[Gemini](https://aistudio.google.com/apikey)** o **[Groq](https://console.groq.com/keys)** (sus claves tienen un nivel gratuito), **[OpenRouter](https://openrouter.ai/settings/keys)** (cientos de modelos, algunos gratis con pocos mensajes al día), **[OpenAI](https://platform.openai.com/api-keys)** o **[DeepSeek](https://platform.deepseek.com/api_keys)** (pagas lo que usas), **Ollama o LM Studio** en tu computadora, o cualquier otro servicio compatible con OpenAI. Se elige en los ajustes, en *Inteligencia artificial*, y se puede cambiar cuando quieras.

## Instalar

Hay tres formas de instalarlo y todas dan el mismo resultado: el **launcher** (recomendado: pulsar botones y jugar), **`install.bat`** (un script de texto que lo hace solo) o **a mano**, con todos los archivos y pasos.

## Con el launcher (recomendado, no obligatorio)

[`OpenCommsLauncher.exe`](https://github.com/CarlosNahuelcoy/x4-open-comms/releases/latest) se descarga aparte. Hace todo lo de abajo con botones y permite **escuchar a Betty y a la tripulación, y hablar con Betty, sin abrir el juego**. Busca X4 en Steam, GOG y otros discos, revisa los requisitos, instala o repara el mod y las voces, y crea un informe sin claves ni conversaciones si algo falla. Tiene los mismos ajustes que el juego (idioma de voz, de texto y de menús por separado), avisa cuando hay una versión nueva y se actualiza con un clic, y reconoce si el mod lo instaló Vortex. Después se puede borrar: el mod no lo necesita. No está firmado, así que Windows puede avisar; su código está en la carpeta `launcher`.

## Con install.bat

1. Cierra X4 y descomprime la descarga en cualquier carpeta.
2. Ejecuta `install.bat`. Encuentra tu juego, copia el mod y **busca si ya tienes Pocket TTS u OmniVoice: si los tienes, los usa tal como están y no descarga nada.** Si no, te pregunta cuál quieres.
3. Abre X4 y pulsa F11.

No es un `.exe`: es texto. Abre `installer\install.ps1` con el Bloc de notas y mira qué hace. No pide permisos de administrador. `install.bat -DetectOnly` solo dice lo que encuentra y `uninstall.bat` quita el mod y pregunta si borrar también tus conversaciones y ajustes.

## A mano

[INSTALAR.md](INSTALAR.md) tiene todos los pasos, con los comandos listos para copiar. En resumen: copia `betty_ai` en `<tu X4>\extensions\`, ejecuta `lips\make_lips.bat` con el juego cerrado, activa la extensión con el *Protected UI Mode* desactivado e instala una voz (si ya tienes una, el mod la encuentra).

## Voces

**Pocket TTS** (procesador, gratis, recomendado para casi todos) y **OmniVoice** (gratis, solo para PC con una NVIDIA potente de 8 GB o más) clonan las voces de tu propio juego en tu PC. **Player2, ElevenLabs, OpenAI o compatibles** usan tu cuenta y le dan a cada personaje una voz propia. En los ajustes, *Voz de cada personaje* permite elegirlas una por una.

No compartas `player2_session.txt` ni `api_keys.txt` de `%LOCALAPPDATA%\BettyAI`: son tus claves.
