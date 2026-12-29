# Open Comms - makes the crew's lip movement from the files of YOUR copy of the game. Nothing is downloaded.
#
# X4 only moves a character's mouth if the line has a lip file. The lines of this mod are new and have none, so this script
# copies the lip files of a few of the game's own lines (lines.txt) and joins them to silent audio (silence\, made for this
# mod). What you hear is the mod's voice; the mouth moves for about as long, not in time with the words.
# These files belong to Egosoft: that is why they do not come with the mod. Please do not share the result.
#
# Writes, in the mod's folder: subst_01.cat, subst_01.dat and libraries\sound_library.xml. Close the game first.
param([string]$Game = "")
$ErrorActionPreference = "Stop"
try {
    $mod = Split-Path $PSScriptRoot -Parent
    if (-not $Game) { $Game = Split-Path (Split-Path $mod -Parent) -Parent }
    if (-not (Test-Path -LiteralPath "$Game\X4.exe")) { throw "X4.exe is not in $Game. Put the betty_ai folder in <your X4>\extensions first." }

    $lines = @{}
    foreach ($l in [IO.File]::ReadAllLines("$PSScriptRoot\lines.txt")) {
        if ($l -match "^\s*(\d+)\s*=\s*(\d+)/(\d+)") { $lines[[int]$Matches[1]] = "voice-l044/$($Matches[2])/lipsync/$($Matches[3]).xpm" }
    }
    # the game's catalogues: "path size date md5" per line, and the files one after another in the .dat. The newest one wins.
    $wanted = @{}; foreach ($p in $lines.Values) { $wanted[$p] = $null }
    $cats = @(Get-ChildItem -LiteralPath $Game -Filter "*.cat" | Where-Object { $_.Name -match "^\d\d\.cat$" } | Sort-Object Name -Descending)
    foreach ($cat in $cats) {
        if (-not ($wanted.Values -contains $null)) { break }
        $text = [IO.File]::ReadAllText($cat.FullName)
        if ($text.IndexOf("voice-l044/", [StringComparison]::Ordinal) -lt 0) { continue }
        $offset = [long]0
        $places = @{}
        foreach ($line in $text.Split("`n")) {
            $parts = $line.Split(" ")
            $n = $parts.Length
            if ($n -lt 4) { continue }
            $size = [long]$parts[$n - 3]
            if ($n -eq 4 -and $wanted.ContainsKey($parts[0]) -and $null -eq $wanted[$parts[0]]) { $places[$parts[0]] = @($offset, $size) }
            $offset += $size
        }
        $dat = [IO.File]::OpenRead([IO.Path]::ChangeExtension($cat.FullName, ".dat"))
        try {
            foreach ($p in $places.Keys) {
                $data = New-Object byte[] $places[$p][1]
                $null = $dat.Seek($places[$p][0], "Begin")
                $read = 0
                while ($read -lt $data.Length) { $k = $dat.Read($data, $read, $data.Length - $read); if ($k -le 0) { throw "$($cat.Name): file cut short" }; $read += $k }
                $wanted[$p] = $data
            }
        } finally { $dat.Close() }
    }
    $missing = @($wanted.Keys | Where-Object { $null -eq $wanted[$_] })
    if ($missing) { throw "This version of the game does not have: $($missing -join ', ')" }

    # three copies of each length, for the English and the German voices (the lips fit both)
    $files = @{}
    foreach ($s in $lines.Keys) {
        $ogg = [IO.File]::ReadAllBytes("$PSScriptRoot\silence\$s.ogg")
        foreach ($slot in 1, 2, 3) {
            foreach ($voice in "voice-l044", "voice-l049") {
                $files["$voice/90104/comm/$s$slot.ogg"] = $ogg
                $files["$voice/90104/lipsync/$s$slot.xpm"] = $wanted[$lines[$s]]
            }
        }
    }
    $names = [string[]]@($files.Keys)
    [Array]::Sort($names, [StringComparer]::Ordinal)
    $md5 = [Security.Cryptography.MD5]::Create()
    $index = New-Object Text.StringBuilder
    $out = [IO.File]::Create("$mod\subst_01.dat.part")
    try {
        foreach ($n in $names) {
            $data = $files[$n]
            $out.Write($data, 0, $data.Length)
            $hash = [BitConverter]::ToString($md5.ComputeHash($data)).Replace("-", "").ToLower()
            $null = $index.Append("$n $($data.Length) 1767225600 $hash`n")
        }
    } finally { $out.Close() }
    New-Item -ItemType Directory -Force "$mod\libraries" | Out-Null
    Copy-Item -LiteralPath "$PSScriptRoot\sound_library.xml" -Destination "$mod\libraries\sound_library.xml" -Force
    Move-Item -LiteralPath "$mod\subst_01.dat.part" -Destination "$mod\subst_01.dat" -Force
    [IO.File]::WriteAllText("$mod\subst_01.cat", $index.ToString(), (New-Object Text.UTF8Encoding($false)))
    Write-Host "Lip movement ready: $($names.Length) files in $mod" -ForegroundColor Green
} catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "The mod works all the same, but the faces will not move their lips."
    exit 1
}
