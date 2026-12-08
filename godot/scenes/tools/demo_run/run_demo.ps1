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
    -NoLlm       saute les questions aux personnages (jamais pour filmer)
#>
param(
    [double]$Speed = 1.0, [string]$Reference = '', [string]$Captions = '', [switch]$NoLlm, [string]$Resolution = '1920x1080',
    [string]$RemotePlayer = '', [string]$RemoteLauncher = '', [string]$RemoteApi = ''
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

$convert = 'import json,sys,yaml; json.dump(yaml.safe_load(open(sys.argv[1],encoding="utf-8")), open(sys.argv[2],"w",encoding="utf-8"), ensure_ascii=False)'
foreach ($pair in @(@($Reference, 'reference.json'), @($Captions, 'captions.json'))) {
    & $VenvPython -c $convert $pair[0] (Join-Path $out $pair[1])
    if ($LASTEXITCODE -ne 0) { throw "conversion YAML impossible : $($pair[0])" }
}
Remove-Item -ErrorAction SilentlyContinue (Join-Path $out 'timeline.json')

$accounts = $null
$code = 1
try {
    $env:PYTHONPATH = $BackendDir
    $created = Invoke-Captured $VenvPython @((Join-Path $Here 'demo_accounts.py')) $journal 'comptes jetables'
    if ($created.Code -ne 0) { Write-Capped @($created.Err | Select-Object -Last 3) 3; throw 'création des comptes jetables impossible' }
    $accounts = ($created.Out | Select-Object -Last 1) | ConvertFrom-Json
    foreach ($variable in $accounts.env.PSObject.Properties) { Set-Item -Path ('env:' + $variable.Name) -Value $variable.Value }
    $godotArgs = @('--path', $GodotDir, '--resolution', $Resolution, '--windowed', 'res://scenes/tools/demo_run/demo_run.tscn', '--',
        "--api=$url", "--reference=$(Join-Path $out 'reference.json')", "--captions=$(Join-Path $out 'captions.json')",
        "--speed=$Speed", "--out=$out")
    if ($NoLlm) { $godotArgs += '--no-llm' }
    if ($RemotePlayer) {
        if (-not $RemoteLauncher) { $RemoteLauncher = "& '$(Get-GodotExe)' --path '$GodotDir' --resolution 960x540 --windowed -- --api={api} --demo-token={token} --demo-lobby={code}" }
        $godotArgs += "--remote-player=$RemotePlayer", "--remote-launcher=$RemoteLauncher"
        if ($RemoteApi) { $godotArgs += "--remote-api=$RemoteApi" }
    }
    Write-Step "Partie de référence jouée dans Godot (vitesse $Speed) ; journal $journal"
    & (Get-GodotExe -Console) @godotArgs 2>&1 | Tee-Object -FilePath $journal | Out-Host
    $code = $LASTEXITCODE
} finally {
    if ($RemotePlayer) { Get-CimInstance Win32_Process | Where-Object { [string]$_.CommandLine -match '--demo-token' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } }
    if ($accounts) {
        $cleaned = Invoke-Captured $VenvPython (@('-m', 'gmix.tools.ui_accounts', 'cleanup') + @($accounts.ids)) $journal 'nettoyage'
        $cleaned.Out | Select-Object -Last 1 | ForEach-Object { Write-Host $_ }
        if ($cleaned.Code -ne 0) { Write-Ko ('nettoyage en échec : ui_accounts cleanup ' + ($accounts.ids -join ' ')); $code = 1 }
        foreach ($variable in $accounts.env.PSObject.Properties) { Remove-Item -Path ('env:' + $variable.Name) -ErrorAction SilentlyContinue }
    }
}
if ($code -eq 0) { Write-Ok "Partie jouée sans divergence ; chronologie : $(Join-Path $out 'timeline.json')" } else { Write-Ko "Échec (code $code), voir $journal" }
exit $code