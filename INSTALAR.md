# Instalar Open Comms a mano

**Lo más fácil es el [launcher](https://github.com/CarlosNahuelcoy/x4-open-comms/releases/latest):** lo abres, sigues su lista pulsando los botones y a jugar. Revisa todo y te deja escuchar las voces antes de abrir el juego.

Si por cualquier razón prefieres no usarlo, no pierdes nada: todo lo que instala está en esta descarga o viene de las mismas páginas oficiales, y aquí están todos los pasos. Los pasos 1 a 4 llevan unos cinco minutos. La voz es el paso 5.

## 1. Copiar el mod

1. Cierra X4 y descomprime la descarga en cualquier carpeta.
2. Copia la carpeta `betty_ai` dentro de la carpeta `extensions` de tu juego (créala si no existe). Para encontrar el juego en Steam: clic derecho en X4 > *Administrar* > *Ver archivos locales*.

Compruébalo: este archivo tiene que existir, y no una carpeta más adentro.

```
X4 Foundations\extensions\betty_ai\content.xml
```

*Con Vortex:* instala el zip allí, pulsa *Deploy Mods* y sigue en el paso 2. No lo copies también a mano.

## 2. Crear el movimiento de los labios

Con el juego cerrado, haz doble clic en `make_lips.bat`, en `X4 Foundations\extensions\betty_ai\lips`. Tarda unos segundos y no descarga nada: crea el movimiento con los archivos de tu propio juego. Si te lo saltas, todo lo demás funciona, pero la tripulación hablará sin mover la boca.

## 3. Dejar que el juego lo cargue

1. Abre X4 y entra al menú *Extensiones*: **Open Comms** tiene que estar activado.
2. En los ajustes de extensiones, desactiva **Protected UI Mode**. Si está activado, el juego no deja que ningún mod use una DLL, y este necesita la suya.
3. Reinicia el juego.

## 4. Conectar la IA

Una IA escribe lo que dicen, y tú eliges cuál.

**Player2 (recomendado para empezar).** Carga tu partida, pulsa **F11** y escríbele algo a Betty. La primera vez se abre tu navegador para que apruebes el mod; si no tienes cuenta, puedes crearla gratis en https://player2.game. Tiene modelos gratuitos que bastan para probar el mod y créditos gratis cada día. No hace falta su app de escritorio.

**Otra.** F11, engranaje, *Inteligencia artificial*: Gemini, OpenAI, OpenRouter, Groq, DeepSeek, Ollama o LM Studio en tu computadora, o cualquier otra compatible con OpenAI. *Conseguir una clave* abre la página correcta; copia la clave, pégala y listo.

Ya te responde por escrito. Falta la voz.

## 5. Elegir una voz

| | Para quién | Qué necesita |
|---|---|---|
| **Pocket TTS** | **recomendado para casi todos** | cualquier procesador reciente y 3 GB libres en el disco (al final ocupa la mitad). La tarjeta de video queda libre para el juego |
| **OmniVoice** | solo para PC potentes | una tarjeta NVIDIA con 8 GB de memoria de video o más (6 GB es el mínimo, y va muy justa: X4 usa la misma tarjeta), 14 GB de disco y 6,5 GB de descarga |
| Player2, ElevenLabs, OpenAI o compatibles | quien prefiera voces en línea | no hay que instalar nada: F11, engranaje, *Voces*. Usan tu propia cuenta y pueden costar dinero |
| Sin voz | | nada: F11, engranaje, *Voces*, *Sin voz (solo subtítulos)* |

Pocket y OmniVoice son gratis y clonan las voces de tu propio juego en tu PC. **Si ya tienes uno de los dos, pasa a "Comprobar": el mod lo busca solo.** Solo hace falta uno.

### Antes de empezar (Pocket y OmniVoice)

1. Instala **Python 3.11** (64 bits) desde https://www.python.org/downloads/release/python-3119/ ("Windows installer (64-bit)", al final de la página). No importa si tienes otras versiones.
2. Abre la carpeta donde descomprimiste la descarga, haz clic en su barra de direcciones, escribe `cmd` y pulsa Enter. Se abre una ventana negra. **Tiene que ser esa y no PowerShell**, o los comandos no funcionarán.
3. Copia los comandos uno por uno y espera a que termine cada uno.

### Pocket TTS (recomendado)

```
py -3.11 -m venv "%LOCALAPPDATA%\BettyAI\pocket\venv"
"%LOCALAPPDATA%\BettyAI\pocket\venv\Scripts\python.exe" -m pip install pip==26.2.2
"%LOCALAPPDATA%\BettyAI\pocket\venv\Scripts\python.exe" -m pip install torch==2.15.0 --index-url https://download.pytorch.org/whl/cpu
"%LOCALAPPDATA%\BettyAI\pocket\venv\Scripts\python.exe" -m pip install -r installer\pocket.txt
```

Para que pueda **clonar las voces del juego**, sus creadores piden una cuenta gratis de Hugging Face:

1. Acepta las condiciones en https://huggingface.co/kyutai/pocket-tts
2. Crea un token de tipo *Read* en https://huggingface.co/settings/tokens
3. Ejecuta esto y pega el token cuando lo pida (no se ve nada mientras lo pegas; pulsa Enter):

```
"%LOCALAPPDATA%\BettyAI\pocket\venv\Scripts\python.exe" -c "from huggingface_hub import login; login()"
```

Sin esta parte, Pocket funciona igual, pero con sus propias voces en lugar de la de Betty.

### OmniVoice (tarjeta NVIDIA potente)

No pide ninguna cuenta. Antes, actualiza el controlador de tu tarjeta NVIDIA.

```
py -3.11 -m venv "%LOCALAPPDATA%\BettyAI\omnivoice\venv"
"%LOCALAPPDATA%\BettyAI\omnivoice\venv\Scripts\python.exe" -m pip install pip==26.2.2
"%LOCALAPPDATA%\BettyAI\omnivoice\venv\Scripts\python.exe" -m pip install torch==2.8.0 torchaudio==2.8.0 --index-url https://download.pytorch.org/whl/cu128
"%LOCALAPPDATA%\BettyAI\omnivoice\venv\Scripts\python.exe" -m pip install -r installer\omnivoice.txt
```

Luego, en el juego: F11, engranaje, *Clonarlas con*, *OmniVoice*. Si va lento mientras juegas, la tarjeta se quedó sin memoria: vuelve a Pocket.

### Comprobar

Abre X4, carga tu partida y háblale a Betty con F11. **La primera vez tarda unos minutos**, porque descarga el modelo de voz; después, unos segundos.

Si un mensaje dice `DLL load failed`, a tu Windows le falta un componente de Microsoft: instala https://aka.ms/vs/17/release/vc_redist.x64.exe y prueba otra vez.

Si ya tenías Pocket u OmniVoice y el registro dice `too few usable lines`, no tiene con qué leer el audio del juego. Agrégaselo: `"<tu python.exe>" -m pip install av`

Si el mod no encuentra tu Pocket u OmniVoice, dile dónde está su `python.exe`. Crea o abre `%LOCALAPPDATA%\BettyAI\settings.txt` con el Bloc de notas y agrega la línea que necesites, con tu propia ruta:

```
python = D:\MisVoces\Pocket\venv\Scripts\python.exe
omnivoice_python = D:\MisVoces\OmniVoice\venv\Scripts\python.exe
```

## Actualizar

Cierra X4, reemplaza `extensions\betty_ai` por la nueva y repite el paso 2. Tus conversaciones, ajustes y voces están en otra carpeta.

## Quitar

Borra `extensions\betty_ai`. Para borrar también conversaciones, ajustes, claves y las voces instaladas en el paso 5, borra `%LOCALAPPDATA%\BettyAI`. Una voz instalada por el launcher en otro disco está en su carpeta `OpenCommsVoice`. Si hiciste el paso 5 a mano, los modelos de voz están en `%USERPROFILE%\.cache\huggingface`, que otros programas pueden compartir.

## Punto medio: install.bat

Si no quieres el launcher pero tampoco escribir comandos, `install.bat` hace solo los pasos 1, 2 y 5. Es un script de texto que puedes leer antes (`installer\install.ps1`).

Si algo falla, mira "Something is wrong" en `README.md`.
