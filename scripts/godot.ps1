<#
.SYNOPSIS
  .\scripts\godot.ps1          ouvre l'éditeur Godot sur le projet
  .\scripts\godot.ps1 -Run     lance le jeu
  .\scripts\godot.ps1 -Export   exporte le client Windows (build\windows\G-mix.exe) ; modèles d'export 4.7.2 requis
  .\scripts\godot.ps1 -Check   vérification headless : import + chargement de tous les scripts et scènes (code 0/1)
  .\scripts\godot.ps1 -Demo [-Speed 12] [-NoLlm] [-Shots] [-RemotePlayer <rôle> -RemoteLauncher '<cmd>' -RemoteApi <url>]  tournage de la partie de référence (run_demo.ps1) ; pile lancée (start.ps1 -NoGame)
  .\scripts\godot.ps1 -Smoke   liaison headless avec le backend (API + worker system_ping démarrés)
  .\scripts\godot.ps1 -Tour [-Snapshot]  contrôle de lisibilité des écrans avant-jeu et des panneaux du HUD (code 0/1)
  .\scripts\godot.ps1 -Flow [-NoLlm] [-Design | -Roles] [-Products <n>] [-Clients <m>]  parcours formateur de bout en bout : génération, lobby, monde, semaines, débrief
      -Full      sortie complète (toute la sortie Godot, étapes) au lieu du bilan compact ; le journal complet est
                 toujours écrit dans %TEMP%\gmix_logs\ (son chemin est affiché)
      -Snapshot  captures PNG dans %TEMP%\gmix_imgs\ui_tour (fenêtre Godot, GPU requis ; sortie non capturée)
      -NoLlm     sans dialogues avec les agents, donc sans appel à Ollama
      -Pack usine  parcours sur un autre pack de jeu que celui par défaut (atelier) ; avec -Flow seulement
      -Buildings 3  nombre de bâtiments du monde (--buildings=3 transmis à flow_test) ; avec -Flow seulement
      -Products 2   nombre de produits (--products=2 transmis à flow_test) ; avec -Flow seulement, 0 = défaut
      -Clients 2    nombre de clients (--clients=2 transmis à flow_test) ; avec -Flow seulement, 0 = défaut
      -Design    parcours D seul (--only=D) : conception par l'IA puis régénération d'une section ; avec -Flow seulement.
                 Plusieurs appels au modèle (environ 5 s chacun) : délai global du parcours 25 min (watchdog)
      -Roles     parcours R seul (--only=R) : 6 joueurs, rôles de jeu (tranche T7) ; avec -Flow seulement, pas avec -Design.
      -Tour et -Flow : API locale démarrée si elle ne répond pas (et arrêtée ensuite), comptes jetables créés puis
      supprimés en base, même en cas d'échec. Le code de sortie est celui de Godot (0 = OK).
  -Api http://192.168.1.20:8000   avec -Run ou -Smoke : se connecter à un autre serveur (réseau local, distance)
#>
param(
    [switch]$Run, [switch]$Check, [switch]$Smoke, [switch]$Tour, [switch]$Flow, [switch]$Snapshot, [switch]$NoLlm,
    [switch]$Full, [switch]$Design, [switch]$Roles, [switch]$Export, [string]$Api = '', [ValidatePattern('^[a-z][a-z0-9_]*$')][string]$Pack = '', [int]$Buildings = 0, [int]$Products = 0, [int]$Clients = 0,
    [switch]$Demo, [switch]$Shots, [double]$Speed = 0, [string]$RemotePlayer = '', [string]$RemoteLauncher = '', [string]$RemoteApi = ''
)
. "$PSScriptRoot\_common.ps1"
$console = Get-GodotExe -Console
if (-not (Test-Path -LiteralPath $console)) { throw "Godot introuvable : $console (GODOT_CONSOLE_EXE dans .env)" }

## Étape affichée seulement en mode -Full ; le bilan compact porte les verdicts.
function Write-StepFull([string]$Text) { if ($Full) { Write-Step $Text } }

## /docs répond (comme start.ps1) : l'API est là, même si un processus orphelin tient le port.
function Test-ApiUp([string]$Url) {
    try { $null = Invoke-WebRequest -Uri "$Url/docs" -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop; return $true } catch { return $false }
}

## Bilan d'un contrôle -Tour ou -Flow : verdict et nombre de vérifications, défauts et premières erreurs si échec.
## Le verdict et le code de sortie viennent de Godot, inchangés ; -Full affiche toute la sortie.
function Show-UiReport($Result, [string]$Label, [int]$Code, [string]$Journal) {
    if ($Full) { Write-Raw $Result }
    $verdict = @($Result.Out | Where-Object { $_ -match '^(TOUR|FLOW) (OK|KO) : ' }) | Select-Object -Last 1
    $text = 'pas de bilan Godot (voir le journal)'
    if ($null -ne $verdict) { $text = $verdict -replace '^(TOUR|FLOW) (OK|KO) : ', '' }
    if ($Code -eq 0) { Write-Ok "$Label : $text" } else { Write-Ko "$Label : $text (code $Code)" }
    $fails = @($Result.Out + $Result.Err | Where-Object { $_ -match '^TOUR DEFAUT |^FLOW ECHEC |^  KO  ' })
    $scriptErrors = @($Result.Out + $Result.Err | Where-Object { $_ -match 'SCRIPT ERROR' })
    if ($Code -ne 0) {
        if ($fails.Count -gt 0) { Write-Capped $fails 40 } else { Write-Capped @($Result.Out + $Result.Err | Select-Object -Last 20) 20 }
    }
    if ($scriptErrors.Count -gt 0) {
        Write-Warn "$($scriptErrors.Count) erreur(s) de script dans la sortie Godot"
        Write-Capped $scriptErrors 10
    }
    Write-Host "  Journal complet : $Journal"
}

## -Design (ADR 0012 §4) : un seul worker generation, à jour. Périmé = démarré avant la dernière modification
## de tout backend\gmix\**\*.py, ai\packs, ai\prompts ou ai\models.yaml ; il est alors arrêté par arbre (taskkill /T) puis relancé.
function Ensure-GenerationWorker {
    $procs = @(Get-CimInstance Win32_Process | Where-Object { $_.Name -eq 'python.exe' -and [string]$_.CommandLine -match 'gmix\.workers\.generation' })
    $sources = @(Get-ChildItem -Path (Join-Path $BackendDir 'gmix') -Recurse -File -Filter *.py) +
        @(Get-ChildItem -Path (Join-Path $RepoRoot 'ai\packs'), (Join-Path $RepoRoot 'ai\prompts') -Recurse -File) +
        @(Get-Item -Path (Join-Path $RepoRoot 'ai\models.yaml'))
    $latest = ($sources | Measure-Object -Property LastWriteTime -Maximum).Maximum
    if ($procs.Count -gt 0) {
        $started = ($procs | Sort-Object CreationDate | Select-Object -First 1).CreationDate
        if ($started -ge $latest) { Write-Ok "worker generation à jour (démarré à $($started.ToString('HH:mm:ss')))"; return }
        Write-Step "worker generation périmé (démarré à $($started.ToString('HH:mm:ss')), code modifié à $($latest.ToString('HH:mm:ss'))) : relance"
        foreach ($p in $procs) { & taskkill.exe /PID $p.ProcessId /T /F *> $null }
    } else { Write-Step 'worker generation absent : démarrage' }
    $log = New-LogPath 'worker-generation'
    $null = Start-Process -FilePath $VenvPython -ArgumentList @('-u', '-m', 'gmix.workers.generation') -WorkingDirectory $BackendDir `
        -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError ($log + '.err') -PassThru
    Start-Sleep -Seconds 5
    if (@(Get-CimInstance Win32_Process | Where-Object { $_.Name -eq 'python.exe' -and [string]$_.CommandLine -match 'gmix\.workers\.generation' }).Count -eq 0) {
        throw "worker generation arrêté juste après son lancement : voir $log et $log.err"
    }
    Write-Ok "worker generation lancé à $(Get-Date -Format 'HH:mm:ss') ; journal : $log"
}

## -Tour et -Flow : contrôles du client contre l'API locale et la base. Les comptes jetables viennent de
## gmix.tools.ui_accounts ; leurs jetons ne vont qu'aux variables d'environnement de Godot (jamais affichés ni écrits).
function Invoke-UiCheck {
    if ($Tour -and $Flow) { throw '-Tour et -Flow : choisir un seul contrôle' }
    if ($Flow -and $Snapshot) { throw '-Snapshot se lance avec -Tour' }
    if ($Api) { throw '-Tour et -Flow écrivent dans la base locale : pas de -Api' }
    if ($Pack -and -not $Flow) { throw '-Pack se lance avec -Flow' }
    if ($Buildings -and -not $Flow) { throw '-Buildings se lance avec -Flow' }
    if (($Products -or $Clients) -and -not $Flow) { throw '-Products et -Clients se lancent avec -Flow' }
    if ($Design -and $Roles) { throw '-Design et -Roles : choisir un seul parcours' }
    $url = Get-ApiUrl
    $label = 'Tour'
    if ($Flow) { $label = 'Flow' }
    $journal = New-LogPath $label.ToLower()
    $apiProcess = $null
    $accounts = $null
    $code = 1
    try {
        if (-not (Test-ApiUp $url)) {
            Write-Step "API absente sur $url : démarrage temporaire"
            $apiProcess = Start-Process -FilePath $VenvPython -WorkingDirectory $BackendDir -WindowStyle Hidden -PassThru `
                -ArgumentList @('-m', 'uvicorn', 'gmix.api.main:app', '--host', (Get-DotEnv 'API_HOST' '127.0.0.1'), '--port', (Get-DotEnv 'API_PORT' '8000'))
            for ($i = 0; $i -lt 120 -and -not $apiProcess.HasExited -and -not (Test-ApiUp $url); $i++) { Start-Sleep -Milliseconds 500 }
            if (-not (Test-ApiUp $url)) { throw "API non joignable sur $url (port occupé par un processus orphelin ? Get-NetTCPConnection -LocalPort 8000)" }
        }
        if ($Design) { Ensure-GenerationWorker }
        $scenario = 'tour'
        if ($Flow) { $scenario = 'flow' }
        Write-StepFull 'Comptes jetables'
        $created = Invoke-Captured $VenvPython @('-m', 'gmix.tools.ui_accounts', 'create', '--scenario', $scenario) $journal 'comptes jetables'
        if ($Full) { Write-Raw $created }
        if ($created.Code -ne 0) { Write-Capped @($created.Err | Select-Object -Last 3) 3; throw 'création des comptes jetables impossible (voir le journal)' }
        $accounts = ($created.Out | Select-Object -Last 1) | ConvertFrom-Json
        foreach ($variable in $accounts.env.PSObject.Properties) { Set-Item -Path ('env:' + $variable.Name) -Value $variable.Value }
        if ($Flow) {
            Write-StepFull 'Parcours formateur de bout en bout (flow_test, headless)'
            $godot = $console
            $godotArgs = @('--headless', '--path', $GodotDir, 'res://scenes/tools/flow_test/flow_test.tscn', '--', "--api=$url")
            if ($NoLlm) { $godotArgs += '--no-llm' }
            if ($Pack) { $godotArgs += "--pack=$Pack" }
            if ($Buildings -gt 0) { $godotArgs += "--buildings=$Buildings" }
            if ($Products -gt 0) { $godotArgs += "--products=$Products" }
            if ($Clients -gt 0) { $godotArgs += "--clients=$Clients" }
            if ($Design) { $godotArgs += '--only=D' }
            if ($Roles) { $godotArgs += '--only=R' }
        } elseif ($Snapshot) {
            $shots = Join-Path $env:TEMP 'gmix_imgs\ui_tour'
            New-Item -ItemType Directory -Force -Path $shots | Out-Null
            Write-Step "Écrans avant-jeu (fenêtre Godot) : captures dans $shots"
            $godot = Get-GodotExe
            $godotArgs = @('--path', $GodotDir, '--rendering-method', 'gl_compatibility', 'res://scenes/tools/ui_tour/ui_tour.tscn', '--', "--api=$url", '--sizes=1280x720,1366x768,1920x1080,1024x600', "--snapshot=$shots")
        } else {
            Write-StepFull 'Écrans avant-jeu et panneaux du HUD (ui_tour, headless)'
            $godot = $console
            $godotArgs = @('--headless', '--path', $GodotDir, 'res://scenes/tools/ui_tour/ui_tour.tscn', '--', "--api=$url", '--sizes=1280x720,1366x768,1920x1080,1024x600')
        }
        if ($Snapshot) {
            # Fenêtre Godot (exécutable graphique) : sa sortie n'est pas capturée, comme avant.
            & $godot @godotArgs | Out-Host
            $code = $LASTEXITCODE
        } else {
            # Pas de variable « $run » : elle désigne le switch -Run au niveau du script (MetadataError à l'affectation).
            $uiResult = Invoke-Captured $godot $godotArgs $journal $label
            $code = $uiResult.Code
            Show-UiReport $uiResult $label $code $journal
        }
    } finally {
        if ($accounts) {
            $cleaned = Invoke-Captured $VenvPython (@('-m', 'gmix.tools.ui_accounts', 'cleanup') + @($accounts.ids)) $journal 'nettoyage'
            if ($Full) { Write-Raw $cleaned } else { $cleaned.Out | Select-Object -Last 1 | ForEach-Object { Write-Host $_ } }
            if ($cleaned.Code -ne 0) { Write-Ko ('nettoyage en échec, à relancer : ui_accounts cleanup ' + ($accounts.ids -join ' ')); Write-Capped @($cleaned.Err | Select-Object -Last 3) 3; $code = 1 }
            foreach ($variable in $accounts.env.PSObject.Properties) { Remove-Item -Path ('env:' + $variable.Name) -ErrorAction SilentlyContinue }
        }
        if ($apiProcess) { & taskkill.exe /PID $apiProcess.Id /T /F *> $null; Write-Ok 'API temporaire arrêtée' }
    }
    Write-StepFull 'Bilan'
    if ($code -eq 0) { Write-Ok 'Contrôle réussi' } else { Write-Ko "Contrôle en échec (code $code)" }
    exit $code
}

## -Export : exécutable Windows du client (profil « Windows Desktop » de godot/export_presets.cfg), PCK intégré.
## Les modèles doivent être installés pour la version exacte de l'éditeur (4.7.2.stable) : sinon l'export échoue.
function Invoke-Export {
    $templates = Join-Path $env:APPDATA 'Godot\export_templates\4.7.2.stable'
    if (-not (Test-Path -LiteralPath (Join-Path $templates 'windows_release_x86_64.exe'))) {
        throw "modèles d'export Godot 4.7.2 absents : $templates (éditeur > Gérer les modèles d'exportation)"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $GodotDir 'export_presets.cfg'))) { throw 'godot\export_presets.cfg absent : profil « Windows Desktop » manquant' }
    $outDir = Join-Path $RepoRoot 'build\windows'
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    $exe = Join-Path $outDir 'G-mix.exe'
    if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe -Force }
    $journal = New-LogPath 'export'
    Write-Step "Export Windows (release) vers $exe"
    $exportResult = Invoke-Captured $console @('--headless', '--path', $GodotDir, '--export-release', 'Windows Desktop', $exe) $journal 'export'
    if ($exportResult.Code -ne 0 -or -not (Test-Path -LiteralPath $exe)) {
        Write-Ko "export en échec (code $($exportResult.Code))"
        Write-Capped @($exportResult.Out + $exportResult.Err | Where-Object { $_ -match 'ERROR|error' } | Select-Object -Last 10) 10
        Write-Host "  Journal complet : $journal"
        exit 1
    }
    Write-Ok ("export réussi : $exe ({0:N1} Mo)" -f ((Get-Item -LiteralPath $exe).Length / 1MB))
    Write-Host "  Journal complet : $journal"
    exit 0
}

## -Demo : tournage de la partie de référence (godot\scenes\tools\demo_run\run_demo.ps1). Ses paramètres ne sont
## transmis que s'ils sont donnés ; l'API locale doit répondre (run_demo.ps1 le vérifie et le signale).
function Invoke-Demo {
    if ($Check -or $Tour -or $Flow -or $Smoke -or $Run -or $Export) { throw '-Demo se lance seul (pas avec -Check, -Tour, -Flow, -Smoke, -Run ni -Export)' }
    if ($Api) { throw '-Demo utilise l''API locale ; pour le second poste, -RemoteApi' }
    if ($Design -or $Roles -or $Pack -or $Snapshot) { throw '-Demo ne prend pas -Design, -Roles, -Pack ni -Snapshot' }
    $demoArgs = @{}
    if ($Speed -gt 0) { $demoArgs['Speed'] = $Speed }
    if ($NoLlm) { $demoArgs['NoLlm'] = $true }
    if ($Shots) { $demoArgs['Shots'] = $true }
    if ($RemotePlayer) { $demoArgs['RemotePlayer'] = $RemotePlayer }
    if ($RemoteLauncher) { $demoArgs['RemoteLauncher'] = $RemoteLauncher }
    if ($RemoteApi) { $demoArgs['RemoteApi'] = $RemoteApi }
    & (Join-Path $GodotDir 'scenes\tools\demo_run\run_demo.ps1') @demoArgs
    exit $LASTEXITCODE
}
if ($Export) { Invoke-Export }
if ($Demo) { Invoke-Demo }
if ($Design -and -not $Flow) { throw '-Design se lance avec -Flow' }
if ($Roles -and -not $Flow) { throw '-Roles se lance avec -Flow' }
if ($Tour -or $Flow) { Invoke-UiCheck }
if ($Check) {
    $journal = New-LogPath 'godot-check'
    Write-StepFull 'Import des ressources'
    $import = Invoke-Captured $console @('--headless', '--path', $GodotDir, '--import') $journal 'import'
    $importErrors = @($import.Out + $import.Err | Where-Object { $_ -cmatch 'ERROR|Parse Error' })
    Write-StepFull 'Chargement des scripts et scènes'
    $load = Invoke-Captured $console @('--headless', '--path', $GodotDir, '--script', 'res://tools/check_project.gd') $journal 'check_project'
    Write-StepFull 'Formules du tableur SurExel'
    $surexel = Invoke-Captured $console @('--headless', '--path', $GodotDir, '--script', 'res://tools/check_surexel.gd') $journal 'check_surexel'
    # ADR 0014 (F10) : spec_check par spec de référence ; sortie « SPEC_CHECK {json} », code 0 si ok, 1 sinon.
    Write-StepFull 'Specs de partie (spec_check, ADR 0014)'
    $specNames = @('campus2', 'campus3', 'usine')
    $specFails = @()
    foreach ($name in $specNames) {
        $fx = Join-Path $GodotDir "scenes/tools/fixtures/${name}_"
        $sc = Invoke-Captured $console @('--headless', '--path', $GodotDir, 'res://scenes/tools/spec_check/spec_check.tscn', '--', "--spec=${fx}spec.json", "--state=${fx}state.json") $journal "spec_check_$name"
        if ($sc.Code -ne 0) {
            $detail = (@($sc.Out | Where-Object { $_ -match '^SPEC_CHECK ' }) -join ' ')
            if ($detail -eq '') { $detail = 'pas de sortie SPEC_CHECK (code ' + $sc.Code + ')' }
            $specFails += "ÉCHEC spec_check $name : " + $detail
        }
    }
    $specOk = ($specFails.Count -eq 0)
    $loadLines = @(@($specFails) + @($load.Out + $load.Err + $surexel.Out + $surexel.Err) | Where-Object { $_ -cmatch 'ÉCHEC|ERROR|Parse Error|Fichiers vérifiés|SurExel :' })
    $summary = [string](@($loadLines | Where-Object { $_ -match 'Fichiers vérifiés' }) | Select-Object -Last 1)
    $surexelSummary = [string](@($loadLines | Where-Object { $_ -match 'SurExel :' }) | Select-Object -Last 1)
    $ok = ($import.Code -eq 0 -and $load.Code -eq 0 -and $surexel.Code -eq 0 -and $importErrors.Count -eq 0 -and $specOk)
    if ($Full) {
        foreach ($line in $loadLines) { Write-Host "  $line" }
        foreach ($line in $importErrors) { Write-Ko $line.Trim() }
    }
    if ($ok) {
        $okText = 'Projet Godot valide'
        if ($summary.Trim() -ne '') { $okText += ' (' + $summary.Trim() + ')' }
        Write-Ok $okText
        if ($surexelSummary.Trim() -ne '') { Write-Ok $surexelSummary.Trim() }
        Write-Ok ('spec_check : ' + $specNames.Count + ' specs OK (' + ($specNames -join ', ') + ')')
    } else {
        if (-not $Full) {
            if ($summary.Trim() -ne '') { Write-Host "  $($summary.Trim())" }
            if ($surexelSummary.Trim() -ne '') { Write-Host "  $($surexelSummary.Trim())" }
            $problems = @($importErrors | ForEach-Object { $_.Trim() }) + @($loadLines | Where-Object { $_ -cmatch 'ÉCHEC|ERROR|Parse Error' } | ForEach-Object { $_.Trim() })
            Write-Capped $problems 30
        }
        Write-Ko 'Erreurs dans le projet Godot'
    }
    Write-Host "  Journal complet : $journal"
    if ($ok) { exit 0 }
    exit 1
}
$userArgs = @()
if ($Api) { $userArgs += "--api=$Api" }
if ($Smoke) {
    & $console --headless --path $GodotDir -- --smoke @userArgs
    exit $LASTEXITCODE
}
$editor = Get-GodotExe
if ($Run) { & $editor --path $GodotDir -- @userArgs; exit $LASTEXITCODE }
Start-Process -FilePath $editor -ArgumentList @('--path', ('"' + $GodotDir + '"'), '--editor')
