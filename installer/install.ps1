# Open Comms for X4: Foundations - installer. Plain text on purpose: read it before running it.
#
# What it does:
#   1. finds your copies of X4 and copies the mod to <X4>\extensions\betty_ai
#   2. looks for Pocket TTS or OmniVoice already on this computer and uses them as they are, without changing them
#   3. only if there is none, and you say yes, installs one in %LOCALAPPDATA%\BettyAI, with its own private Python
#   4. tests the voice: Betty's is made on your computer, from the files of your own game
#   The lip movement of the crew is made the same way, by betty_ai\lips\make_lips.ps1
# What it does not do: ask for administrator rights, change Windows, PATH or the registry, start with Windows, send data.
# Downloads come only from python.org, pypi.org, download.pytorch.org and huggingface.co, over https.
#
# Usage: install.bat [options]
#   -Game <folder>                        only this copy of X4
#   -Voice ask|pocket|omnivoice|none      which engine to use or install (default: the one you have; if none, asks)
#   -Yes                                  no questions (without an engine, installs Pocket TTS)
#   -DetectOnly                           only say what was found
#   -Uninstall                            remove the mod and, if you want, its data
param([string]$Game = "", [ValidateSet("ask", "pocket", "omnivoice", "none")][string]$Voice = "ask",
      [switch]$Yes, [switch]$DetectOnly, [switch]$Uninstall)
$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$spanish = (Get-UICulture).TwoLetterISOLanguageName -eq "es"
function L([string]$en, [string]$es) { if ($spanish) { $es } else { $en } }
function Say([string]$text, [string]$color = "Gray") { Write-Host $text -ForegroundColor $color }
function Ask([string]$question, [bool]$default = $true) {
    if ($Yes) { return $default }
    $hint = if ($default) { L " [Y/n]" " [S/n]" } else { L " [y/N]" " [s/N]" }
    $a = (Read-Host ($question + $hint)).Trim()
    if (-not $a) { return $default }
    return $a -match "^[ysYS]"
}

$root = Split-Path $PSScriptRoot -Parent
$source = Join-Path $root "betty_ai"
$data = Join-Path $env:LOCALAPPDATA "BettyAI"
$enginesFile = Join-Path $data "engines.txt"
# the versions the mod was tested with, so that a new release cannot break it
$pythonUrl = "https://www.python.org/ftp/python/3.11.9/python-3.11.9-embed-amd64.zip"
$pythonSha = "009d6bf7e3b2ddca3d784fa09f90fe54336d5b60f0e0f305c37f400bf83cfd3b"
$pipUrl = "https://files.pythonhosted.org/packages/3f/06/3e4420302363fbb71be3c7f35ce042f54bfca330e3e66b3a2e3c4cca579f/pip-26.2.2-py3-none-any.whl"
$pipSha = "fd7f4dfa8190e014013b9f08f3e973f4e4c26ffd179a204895533a7254813a70"

# ---------------------------------------------------------------- the game
function Find-Games {
    $list = @()
    $steam = (Get-ItemProperty "HKCU:\Software\Valve\Steam" -ErrorAction SilentlyContinue).SteamPath
    if ($steam) {
        $libraries = @($steam)
        $vdf = Join-Path $steam "steamapps\libraryfolders.vdf"
        if (Test-Path -LiteralPath $vdf) {
            foreach ($m in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw), '"path"\s+"([^"]+)"')) { $libraries += $m.Groups[1].Value -replace "\\\\", "\" }
        }
        foreach ($l in $libraries) { $list += "$l\steamapps\common\X4 Foundations" }
    }
    foreach ($g in @(Get-ItemProperty "HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games\*" -ErrorAction SilentlyContinue)) { if ($g.path) { $list += $g.path } }
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        if ($d.DriveType -eq "Fixed" -and $d.IsReady) { foreach ($n in "X4 Foundations", "Games\X4 Foundations", "GOG Games\X4 Foundations") { $list += $d.Name + $n } }
    }
    # unzipped inside the game's own folder
    $up = $root
    while ($up) { $list += $up; $up = Split-Path $up -Parent }
    $seen = @{}
    foreach ($p in $list) {
        if (-not (Test-Path -LiteralPath "$p\X4.exe")) { continue }
        $full = (Get-Item -LiteralPath $p).FullName.TrimEnd("\")
        if (-not $seen[$full.ToLower()]) { $seen[$full.ToLower()] = 1; $full }
    }
}

# ---------------------------------------------------------------- voice engines that are already here
$package = @{ pocket = "pocket_tts"; omnivoice = "omnivoice" }
function Get-PythonHome([string]$python) {
    $h = Split-Path $python -Parent
    if ((Split-Path $h -Leaf) -eq "Scripts") { $h = Split-Path $h -Parent }
    return $h
}
function Test-Engine([string]$python, [string]$engine) {
    if (-not $python -or -not $python.EndsWith(".exe") -or -not (Test-Path -LiteralPath $python)) { return $false }
    return Test-Path -LiteralPath ((Get-PythonHome $python) + "\Lib\site-packages\" + $package[$engine] + "\__init__.py")
}
function Find-Inside([string]$dir, [string]$engine) {
    foreach ($s in "\venv\Scripts", "\.venv\Scripts", "\env\Scripts", "\Scripts", "\python", "") {
        $p = $dir.TrimEnd("\") + $s + "\python.exe"
        if (Test-Engine $p $engine) { return $p }
    }
}
function Get-Folders([string]$dir) { @(Get-ChildItem -LiteralPath $dir -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) }
function Read-Engines {
    $h = @{}
    if (Test-Path -LiteralPath $enginesFile) {
        foreach ($l in Get-Content -LiteralPath $enginesFile -Encoding UTF8) { if ($l -match "^\s*(\w+)\s*=\s*(.+?)\s*$") { $h[$Matches[1]] = $Matches[2] } }
    }
    return $h
}
function Save-Engine([string]$engine, [string]$python) {
    $h = Read-Engines
    $h[$engine] = $python -replace "\\", "/"
    New-Item -ItemType Directory -Force $data | Out-Null
    [IO.File]::WriteAllLines($enginesFile, [string[]]@($h.Keys | ForEach-Object { "$_ = $($h[$_])" }), (New-Object Text.UTF8Encoding($false)))
}
# the same search the mod does in the game: folder names only, nothing is opened or changed
function Find-Engine([string]$engine) {
    # what the player wrote in the mod's settings wins, like in the game
    $setting = if ($engine -eq "omnivoice") { "omnivoice_python" } else { "python" }
    if (Test-Path -LiteralPath "$data\settings.txt") {
        foreach ($l in Get-Content -LiteralPath "$data\settings.txt" -Encoding UTF8) {
            if ($l -match "^\s*$setting\s*=\s*`"?(.+?)`"?\s*$" -and (Test-Engine ($Matches[1] -replace "/", "\") $engine)) { return ($Matches[1] -replace "/", "\") }
        }
    }
    $saved = (Read-Engines)[$engine]
    if ($saved -and (Test-Engine $saved $engine)) { return $saved }
    foreach ($c in @(Get-Command python.exe -All -ErrorAction SilentlyContinue)) { if (Test-Engine $c.Source $engine) { return $c.Source } }
    $u = $env:USERPROFILE
    $places = @("$data\pocket", "$data\omnivoice", "$env:LOCALAPPDATA\Programs\Python", $u, $env:LOCALAPPDATA, "$u\Documents", "$u\Desktop", "$u\Downloads", "$u\miniconda3\envs", "$u\anaconda3\envs")
    foreach ($d in [IO.DriveInfo]::GetDrives()) { if ($d.DriveType -eq "Fixed" -and $d.IsReady) { $places += $d.Name } }
    foreach ($p in $places) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $r = Find-Inside $p $engine; if ($r) { return $r }
        foreach ($f in Get-Folders $p) {
            $r = Find-Inside $f $engine; if ($r) { return $r }
            if ((Split-Path $f -Leaf) -match "tts|omni|pocket|voice") {
                foreach ($g in Get-Folders $f) { $r = Find-Inside $g $engine; if ($r) { return $r } }
            }
        }
    }
}

# ---------------------------------------------------------------- installing one
function Get-File([string]$url, [string]$file, [string]$sha) {
    $server = ([Uri]$url).Host
    for ($try = 1; $try -le 3; $try++) {
        try { Invoke-WebRequest $url -OutFile $file -UseBasicParsing; break }
        catch {
            if ($try -eq 3) { throw (L "This PC cannot reach ${server}: check the connection, or a VPN, proxy, firewall or antivirus ($($_.Exception.Message))" "Esta PC no llega a ${server}: revisa la conexión, o una VPN, proxy, firewall o antivirus ($($_.Exception.Message))") }
            Start-Sleep -Seconds 3
        }
    }
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $sha) {
        Remove-Item -LiteralPath $file
        throw (L "The download is not the expected file: $url" "La descarga no es el archivo esperado: $url")
    }
}
function Invoke-Python([string]$python, [string[]]$arguments) {
    # programs write notes to stderr: that is not a failure, the exit code is
    $old = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    & $python @arguments 2>&1 | ForEach-Object { "$_" } | Out-Host
    $code = $LASTEXITCODE; $ErrorActionPreference = $old
    if ($code -ne 0) { throw "python $($arguments -join ' ') -> $code" }
}
function New-PrivatePython([string]$dir) {
    $py = "$dir\python"
    New-Item -ItemType Directory -Force $dir | Out-Null
    if (-not (Test-Path -LiteralPath "$py\python.exe")) {
        Say "  Python 3.11 (11 MB, python.org)..."
        Get-File $pythonUrl "$dir\python.zip" $pythonSha
        Expand-Archive -LiteralPath "$dir\python.zip" -DestinationPath $py -Force
        Remove-Item -LiteralPath "$dir\python.zip"
        # this kind of Python ignores installed packages until "import site" is on
        $pth = (Get-ChildItem -LiteralPath $py -Filter "python*._pth" | Select-Object -First 1).FullName
        [IO.File]::WriteAllLines($pth, [string[]]((Get-Content -LiteralPath $pth) -replace "^#\s*import site", "import site"))
    }
    if (-not (Test-Path -LiteralPath "$py\Lib\site-packages\pip\__init__.py")) {
        Get-File $pipUrl "$dir\pip.zip" $pipSha
        Expand-Archive -LiteralPath "$dir\pip.zip" -DestinationPath "$py\Lib\site-packages" -Force
        Remove-Item -LiteralPath "$dir\pip.zip"
    }
    return "$py\python.exe"
}
# Windows without the Visual C++ runtime: some packages do not load ("DLL load failed while importing _sentencepiece").
# PyTorch or numpy bring a copy, which goes next to python.exe
function Add-Runtime([string]$python) {
    $h = Get-PythonHome $python
    if ((Test-Path -LiteralPath "$env:WINDIR\System32\msvcp140.dll") -or (Test-Path -LiteralPath "$h\msvcp140.dll")) { return }
    foreach ($p in "$h\Lib\site-packages\torch\lib\msvcp140.dll", "$h\Lib\site-packages\numpy.libs\msvcp140*.dll") {
        $dll = Get-Item -Path $p -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($dll) { Copy-Item -LiteralPath $dll.FullName -Destination "$h\msvcp140.dll"; return }
    }
}
function Test-Space([double]$gb) {
    $free = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($data))).AvailableFreeSpace / 1GB
    if ($free -lt $gb) { throw (L "Not enough space on the drive of ${data}: it needs $gb GB and has $([math]::Round($free, 1))" "No hay espacio en el disco de ${data}: hacen falta $gb GB y quedan $([math]::Round($free, 1))") }
}
$pip = @("-m", "pip", "install", "--disable-pip-version-check", "--timeout", "30", "--retries", "10", "--resume-retries", "10", "--no-warn-script-location", "--progress-bar", "off", "-q")
function Install-Pocket {
    Test-Space 3
    $exe = New-PrivatePython "$data\pocket"
    Say (L "  PyTorch and Pocket TTS (a few minutes)..." "  PyTorch y Pocket TTS (unos minutos)...")
    Invoke-Python $exe ($pip + @("torch==2.15.0", "--index-url", "https://download.pytorch.org/whl/cpu"))
    Invoke-Python $exe ($pip + @("-r", "$PSScriptRoot\pocket.txt"))
    Add-Runtime $exe
    return $exe
}
function Install-OmniVoice {
    Test-Space 14
    $exe = New-PrivatePython "$data\omnivoice"
    Say (L "  PyTorch for NVIDIA (about 3 GB) and OmniVoice..." "  PyTorch para NVIDIA (unos 3 GB) y OmniVoice...")
    Invoke-Python $exe ($pip + @("torch==2.8.0", "torchaudio==2.8.0", "--index-url", "https://download.pytorch.org/whl/cu128"))
    Invoke-Python $exe ($pip + @("-r", "$PSScriptRoot\omnivoice.txt"))
    Add-Runtime $exe
    return $exe
}
# an engine that was already here may lack something to read the game's .ogg files: it goes to our own folder, not to theirs
function Add-AudioReader([string]$python) {
    $site = (Get-PythonHome $python) + "\Lib\site-packages"
    foreach ($p in "$site\av", "$site\soundfile.py", "$data\pylibs\av") { if (Test-Path -LiteralPath $p) { return } }
    Say (L "  Adding PyAV, to read the game's audio, to $data\pylibs" "  Agrego PyAV, para leer el audio del juego, en $data\pylibs")
    # their pip may be years old, or missing: only options every one understands, and the installation goes on without it
    try { Invoke-Python $python @("-m", "pip", "install", "--disable-pip-version-check", "--timeout", "30", "--retries", "10", "--progress-bar", "off", "-q", "--no-deps", "--target", "$data\pylibs", "av==18.1.1") }
    catch { Say (L "  It could not be added. Add the package `"av`" to that Python yourself, or the voices cannot be cloned." "  No se pudo agregar. Agrega tú el paquete `"av`" a ese Python, o no se podrán clonar las voces.") "Yellow" }
}

# ---------------------------------------------------------------- trying the voice, exactly as the mod does it
function Test-Voice([string]$python, [string]$engine, [string]$gameDir) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $python
    $info.Arguments = '-I "' + $gameDir + '\extensions\betty_ai\voz\tts_engine.py"'
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $info.UseShellExecute = $false; $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true; $info.CreateNoWindow = $true
    $p = [Diagnostics.Process]::Start($info)
    $wav = "$data\test.wav"
    $cloning = $null
    try {
        $null = $p.StandardOutput.ReadLine()
        foreach ($order in @{ op = "setup"; engine = $engine; language = "en"; quality = "high"; steps = 4; cache = "$data\voces" },
                           @{ op = "voice_betty"; id = "betty" },
                           @{ op = "say"; id = "betty"; text = "Voice systems online. Welcome aboard, Commander."; out = $wav }) {
            $bytes = [Text.Encoding]::UTF8.GetBytes(($order | ConvertTo-Json -Compress) + "`n")
            $p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length); $p.StandardInput.BaseStream.Flush()
            $line = $p.StandardOutput.ReadLine()
            if (-not $line) { throw (L "the voice engine closed" "el motor de voz se cerró") }
            $r = $line | ConvertFrom-Json
            if (-not $r.ok) { throw $r.error }
            if ($order.op -eq "setup") { $cloning = $r.cloning }
        }
    } finally {
        $p.StandardInput.Close()
        if (-not $p.WaitForExit(15000)) { $p.Kill() }
    }
    if (-not $Yes) { (New-Object Media.SoundPlayer $wav).PlaySync() }
    Remove-Item -LiteralPath $wav -ErrorAction SilentlyContinue
    return $cloning
}

function Main {
    Say "Open Comms - X4: Foundations" "Cyan"
    if ($Game) {
        if (-not (Test-Path -LiteralPath "$Game\X4.exe")) { throw (L "There is no X4.exe in $Game" "No hay un X4.exe en $Game") }
        $games = @($Game.TrimEnd("\"))
    } else { $games = @(Find-Games) }
    if (-not $games -and -not $DetectOnly) {
        if ($Yes) { throw (L "X4 was not found. Use -Game <folder>" "No encontré X4. Usa -Game <carpeta>") }
        $typed = (Read-Host (L "X4 was not found. Paste the folder that has X4.exe" "No encontré X4. Pega la carpeta que tiene X4.exe")).Trim('" ')
        if (-not $typed -or -not (Test-Path -LiteralPath "$typed\X4.exe")) { throw (L "There is no X4.exe there" "Ahí no hay un X4.exe") }
        $games = @($typed.TrimEnd("\"))
    }
    foreach ($g in $games) { Say "  X4: $g" }

    if ($Uninstall) {
        if (Get-Process X4 -ErrorAction SilentlyContinue) { throw (L "Close X4 first" "Cierra X4 primero") }
        foreach ($g in $games) {
            $dest = "$g\extensions\betty_ai"
            if ((Test-Path -LiteralPath "$dest\content.xml") -and (Ask (L "Remove $dest ?" "¿Quitar $dest ?"))) { Remove-Item -LiteralPath $dest -Recurse -Force }
        }
        # never deleted without an answer: it has the player's conversations, keys and settings
        if ((Test-Path -LiteralPath $data) -and (Ask (L "Also delete $data (conversations, settings, keys and any engine this installer put there)?" "¿Borrar también $data (conversaciones, ajustes, claves y el motor que haya puesto este instalador)?") $false)) {
            Remove-Item -LiteralPath $data -Recurse -Force
        }
        Say (L "Done." "Listo.") "Green"
        return
    }

    # voices already installed
    $found = [ordered]@{}
    foreach ($e in "pocket", "omnivoice") {
        $p = Find-Engine $e
        if ($p) { $found[$e] = $p; Say (L "  Already installed: $e -> $p" "  Ya instalado: $e -> $p") "Green" } else { Say (L "  Not installed: $e" "  No instalado: $e") }
    }
    if ($DetectOnly) { return }

    # the mod
    if (Get-Process X4 -ErrorAction SilentlyContinue) { throw (L "Close X4 first" "Cierra X4 primero") }
    $done = @()
    foreach ($g in $games) {
        $dest = "$g\extensions\betty_ai"
        if (-not (Ask (L "Install the mod in $dest ?" "¿Instalar el mod en $dest ?"))) { continue }
        New-Item -ItemType Directory -Force $dest | Out-Null
        Get-ChildItem -LiteralPath $source -Force | Copy-Item -Destination $dest -Recurse -Force
        # an antivirus may remove a file without a word: better to know now
        foreach ($f in Get-ChildItem -LiteralPath $source -Recurse -File) {
            $there = $dest + $f.FullName.Substring($source.Length)
            if (-not (Test-Path -LiteralPath $there) -or (Get-Item -LiteralPath $there).Length -ne $f.Length) { throw (L "$there did not get there: an antivirus may have removed it" "$there no llegó: puede que un antivirus lo haya quitado") }
        }
        & "$dest\lips\make_lips.ps1" -Game $g
        $done += $g
    }
    if (-not $done) { Say (L "Nothing was installed." "No se instaló nada."); return }

    # the voice
    $engine = $null
    if ($Voice -eq "pocket" -or $Voice -eq "omnivoice") { $engine = $Voice }
    elseif ($Voice -eq "ask") {
        if ($found.Count) { $engine = @($found.Keys)[0] }
        elseif ($Yes) { $engine = "pocket" }
        else {
            Say (L "`nHow should they speak?" "`n¿Cómo quieres que hablen?") "Cyan"
            Say (L "  1  Pocket TTS: the game's own voices, on the processor. Free. Recommended." "  1  Pocket TTS: las voces del propio juego, con el procesador. Gratis. Recomendado.")
            Say (L "  2  OmniVoice: the same, for a powerful NVIDIA card (8 GB or more). Several GB to download." "  2  OmniVoice: lo mismo, para una NVIDIA potente (8 GB o más). Descarga varios GB.")
            Say (L "  3  None for now: online voices (Player2, ElevenLabs...) or only subtitles, chosen in the game." "  3  Ninguno por ahora: voces en línea (Player2, ElevenLabs...) o solo subtítulos; se elige en el juego.")
            switch ((Read-Host (L "Number [1]" "Número [1]")).Trim()) { "2" { $engine = "omnivoice" } "3" { } default { $engine = "pocket" } }
        }
    }
    if ($engine) {
        $python = $found[$engine]
        if (-not $python) {
            Say (L "`nInstalling $engine in $data\$engine" "`nInstalo $engine en $data\$engine") "Cyan"
            $python = if ($engine -eq "pocket") { Install-Pocket } else { Install-OmniVoice }
        }
        Save-Engine $engine $python
        Add-AudioReader $python
        Say (L "`nMaking Betty's voice from your game and trying it (the first time it downloads the voice model)..." "`nCreo la voz de Betty con tu juego y la pruebo (la primera vez descarga el modelo de voz)...") "Cyan"
        $cloning = Test-Voice $python $engine $done[0]
        if ($engine -eq "pocket" -and -not $cloning) {
            Say (L "Pocket TTS works, but with its own voices: to clone the game's, its makers (Kyutai) ask for a free Hugging Face account." "Pocket TTS funciona, pero con sus propias voces: para clonar las del juego, sus creadores (Kyutai) piden una cuenta gratis de Hugging Face.") "Yellow"
            Say (L "  1. Accept their terms at https://huggingface.co/kyutai/pocket-tts" "  1. Acepta sus condiciones en https://huggingface.co/kyutai/pocket-tts")
            Say (L "  2. Create a token of type Read at https://huggingface.co/settings/tokens" "  2. Crea un token de tipo Read en https://huggingface.co/settings/tokens")
            if (-not $Yes -and (Ask (L "Do it now? (Hugging Face's own program asks for the token; this installer never sees it)" "¿Hacerlo ahora? (el token lo pide el programa de Hugging Face; este instalador no lo ve)"))) {
                Start-Process "https://huggingface.co/kyutai/pocket-tts"
                & $python -I -c "from huggingface_hub import login; login()"
                $cloning = Test-Voice $python $engine $done[0]
                if ($cloning) { Say (L "Cloning works." "La clonación funciona.") "Green" }
                else { Say (L "Still without cloning. You can run this installer again later." "Sigue sin clonación. Puedes volver a ejecutar este instalador más tarde.") "Yellow" }
            }
        }
    }
    Say (L "`nDone. Start X4 and press F11 to open the Open Comms window." "`nListo. Abre X4 y pulsa F11 para abrir la ventana de Open Comms.") "Green"
    Say (L "If it does not appear, check that Open Comms is enabled in the game's Extensions menu." "Si no aparece, revisa que Open Comms esté activado en el menú Extensiones del juego.")
}

try { Main } catch { Say ("ERROR: " + $_.Exception.Message) "Red"; exit 1 }
