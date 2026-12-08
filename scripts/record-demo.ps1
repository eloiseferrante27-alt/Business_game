<#
.SYNOPSIS
  Joue la démo (run_demo.ps1, un enregistrement Movie Maker par client Godot) et range les vidéos dans build\video\<horodatage>\.
.DESCRIPTION
  .\scripts\record-demo.ps1 [-Speed 1] [-LocalPlayers <rôles>] [-NoLlm] [-Shots] [-Overlay on|off]
  .\scripts\record-demo.ps1 -ConvertOnly <dossier>   (conversion seule des AVI du dossier)
  Prérequis : pile lancée (.\scripts\start.ps1 -NoGame), 12 Go libres. Sorties : main.mp4, local_<rôle>.mp4 (h264_nvenc, cq 19,
  30 i/s, 1920x1080, sans son), timeline.json, sync_<client>.json. Un AVI n'est supprimé qu'après contrôle du nombre d'images.
  Montage : .\scripts\edit-demo.ps1 -Dir build\video\<horodatage>
#>
param([double]$Speed = 0, [string]$LocalPlayers = '', [switch]$NoLlm, [switch]$Shots, [ValidateSet('off', 'on')][string]$Overlay = '', [string]$ConvertOnly = '')
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"
$ffDir = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-9.1-full_build\bin'
$ffmpeg = Join-Path $ffDir 'ffmpeg.exe'
$ffprobe = Join-Path $ffDir 'ffprobe.exe'
if (-not (Test-Path -LiteralPath $ffmpeg)) { throw "ffmpeg introuvable : $ffmpeg" }

function Get-FrameCount([string]$f) { [int](& $ffprobe -v error -count_frames -select_streams v:0 -show_entries stream=nb_read_frames -of csv=p=0 $f) }

# AVI MJPEG -> mp4 h264 ; l'AVI est supprimé seulement si le nombre d'images est identique
function Convert-DemoAvi([string]$Dir) {
    foreach ($avi in @(Get-ChildItem -LiteralPath $Dir -Filter '*.avi')) {
        $mp4 = [IO.Path]::ChangeExtension($avi.FullName, 'mp4')
        $sw = [Diagnostics.Stopwatch]::StartNew()
        & $ffmpeg -y -hide_banner -loglevel error -i $avi.FullName -an -vf 'fps=30,scale=1920:1080,format=yuv420p' -c:v h264_nvenc -preset p5 -rc vbr -cq 19 -b:v 0 -r 30 -movflags +faststart $mp4
        if ($LASTEXITCODE -ne 0) { throw "conversion de $($avi.Name) échouée (code $LASTEXITCODE)" }
        $a = Get-FrameCount $avi.FullName; $b = Get-FrameCount $mp4
        if ($a -ne $b) { throw "$($avi.Name) : $a images en AVI, $b en mp4 : AVI conservé" }
        Remove-Item -LiteralPath $avi.FullName
        Write-Host ("{0} -> {1} : {2} images, {3:N0} Mo, {4:N0} s" -f $avi.Name, (Split-Path $mp4 -Leaf), $b, ((Get-Item -LiteralPath $mp4).Length / 1MB), $sw.Elapsed.TotalSeconds)
    }
}

if ($ConvertOnly) { Convert-DemoAvi (Resolve-Path -LiteralPath $ConvertOnly).Path; return }

$free = (Get-PSDrive -Name ((Split-Path $RepoRoot -Qualifier).TrimEnd(':'))).Free
if ($free -lt 12GB) { throw ("Espace libre insuffisant : {0:N1} Go (12 Go requis)" -f ($free / 1GB)) }
$tmp = Join-Path $env:TEMP 'gmix_demo'
$demoArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + (Join-Path $GodotDir 'scenes\tools\demo_run\run_demo.ps1') + '"'))  # espace dans « Projet IE »
if ($Speed -gt 0) { $demoArgs += @('-Speed', "$Speed") }
if ($LocalPlayers) { $demoArgs += @('-LocalPlayers', $LocalPlayers) }
if ($NoLlm) { $demoArgs += '-NoLlm' }
if ($Shots) { $demoArgs += '-Shots' }
if ($Overlay) { $demoArgs += @('-Overlay', $Overlay) }

# Préchauffage du modèle de dialogue (évite 10 à 20 s au premier appel)
if (-not $NoLlm) { try { $null = Invoke-RestMethod -Uri 'http://127.0.0.1:11434/api/generate' -Method Post -Body (@{ model = 'qwen2.5:3b'; prompt = 'Bonjour'; stream = $false; keep_alive = '30m' } | ConvertTo-Json) -ContentType 'application/json' -TimeoutSec 120 } catch { Write-Warning "préchauffage Ollama impossible : $($_.Exception.Message)" } }

$demo = Start-Process powershell.exe -ArgumentList $demoArgs -PassThru -NoNewWindow -Wait
$code = $demo.ExitCode
if (-not (Test-Path -LiteralPath (Join-Path $tmp 'main.avi'))) { throw "main.avi absent de $tmp : rien filmé (code $code)" }
$out = Join-Path $RepoRoot ('build\video\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
New-Item -ItemType Directory -Force -Path $out | Out-Null
foreach ($p in '*.avi', 'timeline.json', 'sync_*.json') { Move-Item -Path (Join-Path $tmp $p) -Destination $out -Force }
Convert-DemoAvi $out
Write-Host "Vidéos : $out ; démo code $code ; montage : .\scripts\edit-demo.ps1 -Dir `"$out`""
exit $code
