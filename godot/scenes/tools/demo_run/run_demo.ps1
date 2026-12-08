<#
.SYNOPSIS
  Joue pour de vrai la partie de référence dans le client Godot (fenêtre 1920x1080, sous-titres) pour filmer la vidéo.
.DESCRIPTION
  .\godot\scenes\tools\demo_run\run_demo.ps1 [-Speed 1.0] [-Reference <yaml>] [-Captions <yaml>] [-NoLlm]
  Prérequis : pile lancée (.\scripts\start.ps1 -NoGame : Docker, API, Ollama). Crée 5 comptes jetables (formateur et
  4 joueurs, noms lisibles), convertit les YAML en JSON (Godot n'a pas d'analyseur YAML), lance Godot, puis supprime
  comptes, jeux et lobbies. Sortie : journal horodaté %TEMP%\gmix_demo\timeline.json ; code 0 = partie jouée sans
  divergence de KPI par rapport au YAML.
    -Speed 1     rythme de tournage ; 8 à 20 : passage de contrôle rapide
    -RemotePlayer <rôle>   ce rôle est tenu depuis un second poste ; -RemoteLauncher '<commande PowerShell>' ({api} {token} {code} {role})
                 absent : seconde instance locale du client (--demo-token/--demo-lobby) ; -RemoteApi : adresse vue du second poste
    -LocalPlayers <rôle,rôle>   1 ou 2 rôles tenus par des instances locales du client (quarts d'écran haut droit puis bas gauche ;
                 --demo-walk : elles marchent dans le monde) ; le joueur distant ou la VM prend le quart bas droit
    -Overlay off|on   off (défaut, tournage) : ni bandeau ni cartons à l'écran, les textes et leur minutage sont dans timeline.json
                 (captions) pour le montage ; on : incrustés (répétitions)
    -Ext avi|ogv   format (avi MJPEG par défaut : ogv écarte les images identiques, durée peu fiable) des vidéos que chaque client enregistre lui-même (Movie Maker, 30 i/s, 1920x1080) : main.<ext>, local_<rôle>.<ext>,
                 sync_<client>.json (unix <-> temps vidéo) ; fenêtres hors écran (--position 20000,20000, jamais déplacées), qualité MJPEG 0.75, le montage compose grid/focus
    -NoLlm       saute les questions aux personnages (jamais pour filmer)
#>
param(
    [double]$Speed = 1.0, [string]$Reference = '', [string]$Captions = '', [switch]$NoLlm, [switch]$Shots, [ValidateSet('avi', 'ogv')][string]$Ext = 'avi', [string]$Resolution = '1920x1080',
    [string]$RemotePlayer = '', [string]$RemoteLauncher = '', [string]$RemoteApi = '', [string]$LocalPlayers = '',
    [ValidateSet('off', 'on')][string]$Overlay = 'off'
)
$ErrorActionPreference = 'Stop'
$Here = $PSScriptRoot
. (Join-Path $Here '..\..\..\..\scripts\_common.ps1')
if (-not $Reference) { $Reference = Join-Path $RepoRoot 'ai\demo\usine-partie-reference.yaml' }
if (-not $Captions) { $Captions = Join-Path $Here 'captions.yaml' }
$url = Get-ApiUrl
$out = Join-Path $env:TEMP 'gmix_demo'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$journal = New-LogPath 'demo-run'
try { $null = Invoke-WebRequest -Uri "$url/docs" -UseBasicParsing -TimeoutSec 5 } catch { throw "API absente sur $url : lancer .\scripts\start.ps1 -NoGame" }

foreach ($pair in @(@($Reference, 'reference.json'), @($Captions, 'captions.json'))) {
    & $VenvPython (Join-Path $Here 'yaml_to_json.py') $pair[0] (Join-Path $out $pair[1])
    if ($LASTEXITCODE -ne 0) { throw "conversion YAML impossible : $($pair[0])" }
}
Remove-Item -ErrorAction SilentlyContinue (Join-Path $out 'timeline.json')
# Movie Maker enregistre la taille de la fenêtre : 1920x1080 sans toucher au viewport de référence 1280x720 (retiré en fin de script)
$overrideFile = Join-Path $GodotDir 'override.cfg'
Set-Content -Path $overrideFile -Value "[display]`nwindow/size/window_width_override=1920`nwindow/size/window_height_override=1080`n[editor]`nmovie_writer/video_quality=0.75"  # 0.75 : ~3 Mo/s mesurés, 15 min = 2,7 Go (< 4 Go AVI)
foreach ($pattern in 'main.*', 'local_*', 'sync_*', 'stop') { Remove-Item -ErrorAction SilentlyContinue (Join-Path $out $pattern) }

$accounts = $null
$code = 1
try {
    $env:PYTHONPATH = $BackendDir
    $created = Invoke-Captured $VenvPython @((Join-Path $Here 'demo_accounts.py')) $journal 'comptes jetables'
    if ($created.Code -ne 0) { Write-Capped @($created.Err | Select-Object -Last 3) 3; throw 'création des comptes jetables impossible' }
    $accounts = ($created.Out | Select-Object -Last 1) | ConvertFrom-Json
    foreach ($variable in $accounts.env.PSObject.Properties) { Set-Item -Path ('env:' + $variable.Name) -Value $variable.Value }
    $godotArgs = @('--path', $GodotDir, '--resolution', $Resolution, '--windowed', '--position', '20000,20000', '--write-movie', (Join-Path $out "main.$Ext"), '--fixed-fps', '30', 'res://scenes/tools/demo_run/demo_run.tscn', '--',
        "--api=$url", "--reference=$(Join-Path $out 'reference.json')", "--captions=$(Join-Path $out 'captions.json')",
        "--speed=$Speed", "--out=$out", "--overlay=$Overlay")
    if ($NoLlm) { $godotArgs += '--no-llm' }
    if ($Shots) { $godotArgs += '--shots' }
    $client = "& '$(Get-GodotExe)' --path '$GodotDir' --resolution 1920x1080 --windowed --position 20000,20000 --write-movie '{out}.$Ext' --fixed-fps 30 -- --api={api} --demo-token={token} --demo-lobby={code} --demo-role={role} '--demo-out=$out' --demo-walk"
    $LocalPlayers = $LocalPlayers -replace '\s+', ','  # `-LocalPlayers a,b` non guillemeté arrive en « a b »
    if ($LocalPlayers) { $godotArgs += "--local-players=$LocalPlayers", "--local-launcher=$client" }
    if ($RemotePlayer) {
        if (-not $RemoteLauncher) { $RemoteLauncher = $client }
        $godotArgs += "--remote-player=$RemotePlayer", "--remote-launcher=$RemoteLauncher"
        if ($RemoteApi) { $godotArgs += "--remote-api=$RemoteApi" }
    }
    Write-Step "Partie de référence jouée dans Godot (vitesse $Speed) ; journal $journal"
    $ErrorActionPreference = 'Continue'  # Godot écrit ses avertissements sur stderr : pas des erreurs PowerShell
    & (Get-GodotExe -Console) @godotArgs 2>&1 | Tee-Object -FilePath $journal | Out-Host
    $ErrorActionPreference = 'Stop'
    $code = $LASTEXITCODE
} finally {
    Remove-Item -ErrorAction SilentlyContinue $overrideFile
    if ($LocalPlayers) {  # arrêt propre des clients locaux (fichier « stop », relu toutes les 2 s) : leur .avi est finalisé
        Set-Content -Path (Join-Path $out 'stop') -Value 'stop'
        for ($i = 0; $i -lt 120 -and (Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -match '--demo-token' }); $i++) { Start-Sleep -Seconds 1 }  # délai max 2 min avant arrêt forcé
    }
    if ($RemotePlayer -or $LocalPlayers) { Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -match '--demo-token' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } }
    if ($accounts) {
        $cleaned = Invoke-Captured $VenvPython (@('-m', 'gmix.tools.ui_accounts', 'cleanup') + @($accounts.ids)) $journal 'nettoyage'
        $cleaned.Out | Select-Object -Last 1 | ForEach-Object { Write-Host $_ }
        if ($cleaned.Code -ne 0) { Write-Ko ('nettoyage en échec : ui_accounts cleanup ' + ($accounts.ids -join ' ')); $code = 1 }
        foreach ($variable in $accounts.env.PSObject.Properties) { Remove-Item -Path ('env:' + $variable.Name) -ErrorAction SilentlyContinue }
    }
}
if ($code -eq 0) { Write-Ok "Partie jouée sans divergence ; chronologie : $(Join-Path $out 'timeline.json')" } else { Write-Ko "Échec (code $code), voir $journal" }
exit $code