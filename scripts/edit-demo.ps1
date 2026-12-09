<#
.SYNOPSIS
  Monte la vidéo de démonstration : mises en page (focus / grid), sous-titres et cartons (ASS, charte G-mix), SRT.
.DESCRIPTION
  .\scripts\edit-demo.ps1 -Dir build\video\<horodatage> [-FreezeSeconds 3]
  Entrées (dossier de record-demo.ps1) : main.mp4 (base), local_<rôle>.mp4, timeline.json (t = secondes de main.mp4), sync_*.json
  (le temps t de main donne une heure Unix, qui donne le temps de la vidéo locale). Sorties dans le dossier : gmix-demo-<date>.mp4
  (1920x1080, 30 i/s), .srt et .cuts.txt.
  Règles : toute coupe ou changement de mise en page = fondu enchaîné de 0,5 s, jamais de coupe sèche ; coupes aux seules
  frontières de segments ; segments « highlight »: false coupés ; vitesse x1 (« walk » : x2) ; attente figée de plus de
  FreezeSeconds : ramenée à 1 s par un seul raccord ; seuls cartons : introduction et conclusion (4 s au plus).
  Mise en page grid : main et local en 960x540 centrés sur fond Forêt, nom du rôle dessous ; local absent à l'instant : focus.
  Sous-titres : une ligne, 2 s au moins, sans chevauchement (le suivant est décalé, ou retiré si 2 s sont impossibles), jamais
  sur un carton. Limites : un seul client local (le premier) ; pas de logo, pas de son.
#>
param([Parameter(Mandatory)][Alias('Raw', 'Timeline')][string]$Dir, [double]$FreezeSeconds = 3, [switch]$KeepSubtitles)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"
$ffDir = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe\ffmpeg-9.1-full_build\bin'
$ffmpeg = Join-Path $ffDir 'ffmpeg.exe'
$ffprobe = Join-Path $ffDir 'ffprobe.exe'
$outDir = (Resolve-Path -LiteralPath $Dir).Path
$tl = Get-Content -LiteralPath (Join-Path $outDir 'timeline.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$inv = [Globalization.CultureInfo]::InvariantCulture
$OH = 1080; $ky = 1.0
$stamp = (Get-Date -Format 'yyyyMMdd-HHmmss')
$noBom = New-Object System.Text.UTF8Encoding($false)
$work = Join-Path $env:TEMP "gmix_edit_$stamp"
New-Item -ItemType Directory -Force -Path (Join-Path $work 'fonts') | Out-Null
Copy-Item (Join-Path $GodotDir 'assets\fonts\Inter-SemiBold.ttf'), (Join-Path $GodotDir 'assets\fonts\InterDisplay-Bold.ttf'), 'C:\Windows\Fonts\seguisym.ttf' (Join-Path $work 'fonts')
function Get-Dur([string]$f) { [double]::Parse((& $ffprobe -v error -show_entries format=duration -of csv=p=0 $f), $inv) }
function Read-Sync([string]$f) { @((Get-Content -LiteralPath $f -Raw | ConvertFrom-Json).samples) }
# Interpolation linéaire (extrapolée aux extrémités) de $to en fonction de $from dans les échantillons
function Convert-Sync($s, [string]$from, [string]$to, [double]$x) {
    $i = 0
    while ($i -lt $s.Count - 2 -and [double]$s[$i + 1].$from -lt $x) { $i++ }
    $a = $s[$i]; $b = $s[$i + 1]
    [double]$a.$to + ($x - [double]$a.$from) * ([double]$b.$to - [double]$a.$to) / ([double]$b.$from - [double]$a.$from)
}

# --- Passe 1 : mises en page (focus / grid) sur l'axe de main.mp4, fondu enchaîné TD entre chaque ---
$TD = 0.5
$mainF = Join-Path $outDir 'main.mp4'
$localF = @(Get-ChildItem -LiteralPath $outDir -Filter 'local_*.mp4' | Sort-Object Name | Select-Object -First 1)
$D = Get-Dur $mainF
$names = @{ main = 'Poste principal'; ordonnanceur = 'Ordonnanceur' }
$tLs = 1e9; $tLe = -1e9; $locName = ''
if ($localF.Count) {
    $locName = $localF[0].BaseName -replace '^local_', ''
    $sm = Read-Sync (Join-Path $outDir 'sync_main.json'); $sl = Read-Sync (Join-Path $outDir "sync_local_$locName.json")
    $locDur = Get-Dur $localF[0].FullName
    $tLs = Convert-Sync $sm 'unix' 'video_s' (Convert-Sync $sl 'video_s' 'unix' 0.0)  # t de main où la vidéo locale commence
    $tLe = Convert-Sync $sm 'unix' 'video_s' (Convert-Sync $sl 'video_s' 'unix' $locDur)
}
function Get-LocalTime([double]$t) { Convert-Sync $sl 'unix' 'video_s' (Convert-Sync $sm 'video_s' 'unix' $t) }
# Mises en page : événements « layout » ; segments < 1 s ou doublons ignorés ; grid limité à la couverture de la vidéo locale
$raw = @([pscustomobject]@{ A = 0.0; Kind = 'focus' })
foreach ($ev in @($tl.events | Where-Object { $_.kind -eq 'layout' } | Sort-Object { [double]$_.t })) {
    $k = if ($ev.id -eq 'grid' -and $localF.Count) { 'grid' } else { 'focus' }
    $t = [double]$ev.t
    if ($t -le 0.01) { $raw[0].Kind = $k; continue }
    if ($k -eq $raw[-1].Kind -or $t - $raw[-1].A -lt 1.0 -or $t -ge $D - 1.0) { continue }
    $raw += [pscustomobject]@{ A = $t; Kind = $k }
}
$lay = @()
for ($r = 0; $r -lt $raw.Count; $r++) {
    $A = $raw[$r].A; $Z = if ($r + 1 -lt $raw.Count) { $raw[$r + 1].A } else { $D }
    if ($raw[$r].Kind -eq 'focus') { $lay += [pscustomobject]@{ A = $A; Kind = 'focus' }; continue }
    $cs = [math]::Max($A, $tLs + 0.1); $ce = [math]::Min($Z, $tLe + 0.4)
    if ($Z - $ce -lt 1.0) { $ce = $Z }  # fin de la vidéo locale prolongée (tpad) sur moins d'une seconde
    if ($ce - $cs -lt 1.0) { $lay += [pscustomobject]@{ A = $A; Kind = 'focus' }; continue }
    if ($cs - $A -ge 1.0) { $lay += [pscustomobject]@{ A = $A; Kind = 'focus' } } else { $cs = $A }
    $lay += [pscustomobject]@{ A = $cs; Kind = 'grid' }
    if ($Z - $ce -ge 1.0) { $lay += [pscustomobject]@{ A = $ce; Kind = 'focus' } }
}
$N = $lay.Count
# Badges de rôle : pastille « symbole + rôle » (Segoe UI Symbol) ; le poste principal est le formateur jusqu'à l'arrivée des joueurs
# (« Les joueurs rejoignent »), puis le joueur dont le poste est affiché (légendes « Poste de <nom> (<rôle>) », 1er joueur : Camille).
$STAR = [string][char]0x2605; $PAWN = [string][char]0x265F
$colors = @{ 'Formateur' = '0xE8A33D'; 'Camille Achats' = '0x3D7BE8'; 'Théo Ordonnancement' = '0x9B59D0'; 'Sacha Ligne' = '0xE05D8A'; 'Yanis Maintenance' = '0x2BA7B8' }
$mainLab = @(); $joinT = 1e9
$jc = @($tl.captions | Where-Object { $_.text -like 'Les joueurs rejoignent*' } | Select-Object -First 1)
if ($jc.Count) { $joinT = [double]$jc[0].t_start }
$mainLab += [pscustomobject]@{ A = 0.0; N = 'Formateur' }
if ($joinT -lt 1e8) { $mainLab += [pscustomobject]@{ A = $joinT; N = 'Camille Achats' } }
foreach ($c in @($tl.captions | Where-Object { $_.text -match '^Poste de (.+?) \(' } | Sort-Object { [double]$_.t_start })) { if ([double]$c.t_start -gt $joinT) { $mainLab += [pscustomobject]@{ A = [double]$c.t_start; N = $matches[1] } } }
# Le formateur reprend le poste pour simuler la semaine (légende « Semaine N simulée », 4 s avant : salle, confirmation) et reste
# affiché (monde 3D de la semaine suivante) jusqu'à la légende « Poste de » suivante. shortcut: repéré par ces légendes, à ~2 s près.
foreach ($c in @($tl.captions | Where-Object { $_.text -match '^Semaine \d+ simulée' })) { if ([double]$c.t_start -gt $joinT) { $mainLab += [pscustomobject]@{ A = [double]$c.t_start - 4.0; N = 'Formateur' } } }
$mainLab = @($mainLab | Sort-Object A)
function Get-Badge([string]$n, [int]$x, [int]$y, [int]$fs, [string]$en) {
    $role = if ($n -eq 'Formateur') { "$STAR  Formateur" } else { "$PAWN  Joueur · $n" }
    $e = if ($en) { ":enable='$en'" } else { '' }
    "drawtext=fontfile=fonts/seguisym.ttf:text='${role}':fontcolor=white:fontsize=${fs}:box=1:boxcolor=$($colors[$n])@0.92:boxborderw=10:x=${x}:y=${y}${e}"
}
function Get-MainBadges([double]$A, [double]$B) {  # un drawtext par étiquette valable dans [A,B] (temps de main, avant trim)
    $o = @()
    for ($i = 0; $i -lt $mainLab.Count; $i++) {
        $z = if ($i + 1 -lt $mainLab.Count) { $mainLab[$i + 1].A } else { 1e9 }
        if ($z -le $A -or $mainLab[$i].A -ge $B) { continue }
        $o += Get-Badge $mainLab[$i].N 24 16 28 ("between(t,{0},{1})" -f $mainLab[$i].A.ToString('0.###', $inv), $z.ToString('0.###', $inv))
    }
    $o -join ','
}$nGrid = @($lay | Where-Object Kind -eq 'grid').Count
$g = @()
$g += "[0:v]fps=30,setpts=PTS-STARTPTS,format=yuv420p,split=$N" + ((0..($N - 1) | ForEach-Object { "[m$_]" }) -join '')
if ($nGrid) { $g += "[1:v]fps=30,setpts=PTS-STARTPTS,tpad=stop_mode=clone:stop_duration=3,format=yuv420p,split=$nGrid" + ((0..($nGrid - 1) | ForEach-Object { "[L$_]" }) -join '') }
$bg = '0x0B3B2C'; $gw = 960; $gh = 540; $gy = 270; $gi = 0
$locLab = 'Théo Ordonnancement'  # shortcut: compte du client local « ordonnanceur » = joueur2 de demo_accounts.py ; à généraliser avec un autre rôle local
for ($j = 0; $j -lt $N; $j++) {
    $A = $lay[$j].A; $B = if ($j + 1 -lt $N) { $lay[$j + 1].A + $TD } else { $D }
    $tr = 'trim=start={0}:end={1},setpts=PTS-STARTPTS' -f $A.ToString('0.###', $inv), $B.ToString('0.###', $inv)
    if ($lay[$j].Kind -eq 'focus') {
        $g += "[m$j]$(Get-MainBadges $A $B),$tr[c$j]"
    } else {
        $l0 = Get-LocalTime $A
        $g += "[m$j]$tr,scale=${gw}:${gh}[gm$j]"
        $g += "[L$gi]trim=start={0}:end={1},setpts=PTS-STARTPTS,scale=${gw}:${gh}[gl$j]" -f $l0.ToString('0.###', $inv), ($l0 + $B - $A).ToString('0.###', $inv)
        $gi++
        $g += "color=c=${bg}:s=1920x${OH}:r=30:d=" + ($B - $A).ToString('0.###', $inv) + "[b$j]"
        $g += "[b$j][gm$j]overlay=0:${gy}:shortest=0[o$j]"
        $ml = @($mainLab | Where-Object { $_.A -le $A + 0.01 })[-1].N  # étiquette du poste principal au début de la fenêtre grid
        $g += "[o$j][gl$j]overlay=960:${gy}:shortest=0,$(Get-Badge $ml 0 ($gy - 64) 34 ''),$(Get-Badge $locLab 960 ($gy - 64) 34 '')[c$j]"
    }
}
$prev = 'c0'; $cum = if ($N -gt 1) { $lay[1].A + $TD } else { $D }
for ($j = 1; $j -lt $N; $j++) {
    $g += '[{0}][c{1}]xfade=transition=fade:duration={2}:offset={3}[y{1}]' -f $prev, $j, $TD.ToString('0.###', $inv), ($cum - $TD).ToString('0.###', $inv)
    $endJ = $D; if ($j + 1 -lt $N) { $endJ = $lay[$j + 1].A + $TD }
    $cum += $endJ - $lay[$j].A - $TD; $prev = "y$j"
}
$g += "[$prev]format=yuv420p[v]"
[IO.File]::WriteAllText((Join-Path $work 'layout.txt'), ($g -join ";`n"), $noBom)
$ins = @('-i', $mainF); if ($localF.Count) { $ins += @('-i', $localF[0].FullName) }
Push-Location $work
try {
    & $ffmpeg -y -hide_banner -loglevel error @ins -/filter_complex layout.txt -map '[v]' -an -c:v libx264 -preset ultrafast -crf 16 -t ($D.ToString('0.###', $inv)) layout.mp4
    if ($LASTEXITCODE -ne 0) { throw "ffmpeg (mise en page) a échoué (code $LASTEXITCODE)" }
} finally { Pop-Location }
Write-Host ("Mises en page : {0} ({1}), transitions {2} s, durée {3:N1} s" -f $N, (($lay | ForEach-Object { "$($_.Kind)@$([math]::Round($_.A,1))" }) -join ' '), $TD, $D)
# Passe 2 : le flux composé (axe = main, décalage nul) alimente le montage habituel
$Raw = Join-Path $work 'layout.mp4'
$duration = Get-Dur $Raw
$offset = 0.0
# Textes : t_end absent (carton final jamais refermé) -> jusqu'à la fin de la vidéo ; highlight absent = true
$items = @($tl.captions | ForEach-Object {
    $s = $offset + [double]$_.t_start
    $e = if ([double]$_.t_end -gt [double]$_.t_start) { $offset + [double]$_.t_end } else { $duration }
    $hl = if ($null -eq $_.highlight) { $true } else { [bool]$_.highlight }
    [pscustomobject]@{ Type = $_.type; Text = [string]$_.text; S = [math]::Max($s, 0); E = [math]::Min($e, $duration); Hl = $hl }
} | Sort-Object S)
# Les textes se suivent : un texte finit au plus tard au début du suivant (t_end manquant ou chevauchement)
for ($i = 0; $i -lt $items.Count - 1; $i++) { if ($items[$i].E -gt $items[$i + 1].S) { $items[$i].E = $items[$i + 1].S } }

# Plans figés (d >= 2 s) du flux composé : servent seulement à choisir la fenêtre grid ; les plans figés du montage sont raccourcis plus bas
$ErrorActionPreference = 'Continue'  # ffmpeg écrit sur stderr
$freezeOut = & $ffmpeg -hide_banner -nostats -i $Raw -vf "freezedetect=n=0.003:d=2" -an -f null - 2>&1 | Out-String
$ErrorActionPreference = 'Stop'
$starts = @([regex]::Matches($freezeOut, 'freeze_start: ([\d.]+)') | ForEach-Object { [double]::Parse($_.Groups[1].Value, $inv) })
$ends = @([regex]::Matches($freezeOut, 'freeze_end: ([\d.]+)') | ForEach-Object { [double]::Parse($_.Groups[1].Value, $inv) })
$freezes = @()
for ($i = 0; $i -lt $starts.Count; $i++) {
    $fe = if ($i -lt $ends.Count) { $ends[$i] } else { $duration }
    $freezes += [pscustomobject]@{ S = $starts[$i]; E = $fe }
}
# Début : tout ce qui précède le marqueur « ready » (instant outil + décalage) est coupé
$readyEv = @($tl.events | Where-Object { $_.type -eq 'ready' -or $_.kind -eq 'ready' }) | Select-Object -First 1
$t0 = if ($readyEv) { [math]::Min($offset + [double]$readyEv.t, $duration) } else { 0.0 }
Write-Host ("Début utile (ready) : {0:N2} s brut" -f $t0)
$items = @($items | Where-Object { $_.E -gt $t0 })
foreach ($it in $items) { if ($it.S -lt $t0) { $it.S = $t0 } }

# Plan : morceaux bruts conservés {S,E,Sp,Kind,Item}. Tout le reste est coupé (segments non forts, trous entre segments).
$FD = 0.5  # fondu enchaîné
$cards = @($items | Where-Object { $_.Type -eq 'card' })
$kept = @()
foreach ($it in $items) {
    if ($it.Type -eq 'card') {
        if ($it -eq $cards[0] -or $it -eq $cards[-1]) { $need = [math]::Max(4.0, [math]::Min(10.0, $it.Text.Length / 15.0)); $e = [math]::Min($it.E, $it.S + $need); $kept += [pscustomobject]@{ S = $it.S; E = $e; Sp = 1.0; Kind = 'carton'; Item = $it; Pad = $need - ($e - $it.S) } }
        continue
    }
    if (-not $it.Hl) { continue }
    $sp = if ($it.Type -eq 'walk') { 2.0 } else { 1.0 }  # shortcut: marche identifiée seulement par le type 'walk' ; à étendre si l'outil de démo en émet un autre
    $kept += [pscustomobject]@{ S = $it.S; E = $it.E; Sp = $sp; Kind = 'fort'; Item = $it; Pad = 0.0 }
}
# Sous 4 min : segments non forts ENTIERS, première occurrence de chaque type pas encore montré, dans l'ordre, jusqu'à ~5 min (jamais > 6 min)
# durée estimée après raccourcissement des plans figés (1 s gardée par plan figé de 2 s ou plus)
function Get-Eff([double]$s, [double]$e) { $l = $e - $s; foreach ($z in $freezes) { $o = [math]::Min($e, $z.E) - [math]::Max($s, $z.S); if ($o -gt 1.0) { $l -= $o - 1.0 } }; $l }
$est = 0.0; foreach ($k in $kept) { $est += (Get-Eff $k.S $k.E) / $k.Sp }
if ($est -lt 300) {
    # type = libellé (avant ' : ' ou ' ('), sinon 3 premiers mots ; chiffres neutralisés) : tous les segments partagent le type « caption »
    function Get-Kind($x) { $l = ([string]$x.Text -split ' : |\s\(')[0]; if ($l -eq [string]$x.Text) { $l = ($l -split '\s+' | Select-Object -First 3) -join ' ' }; ($l -replace '\d+', '#') }
    $seen = @{}; foreach ($k in $kept) { $seen[(Get-Kind $k.Item)] = $true }
    foreach ($it in $items) {
        if ($it.Type -eq 'card' -or $it.Hl -or $seen.ContainsKey((Get-Kind $it)) -or $it.E -le $it.S) { continue }
        $sp = if ($it.Type -eq 'walk') { 2.0 } else { 1.0 }; $len = (Get-Eff $it.S $it.E) / $sp
        if ($est -ge 340 -or $est + $len -gt 400) { continue }
        $seen[(Get-Kind $it)] = $true; $est += $len
        $kept += [pscustomobject]@{ S = $it.S; E = $it.E; Sp = $sp; Kind = 'fort'; Item = $it; Pad = 0.0 }
    }
}
# Encore sous 4 min (plans figés retirés) : autres segments non forts, dans l'ordre, jusqu'à ~4 min 20 s
if ($est -lt 250) {
    foreach ($it in $items) {
        if ($est -ge 260) { break }
        if ($it.Type -eq 'card' -or $it.Hl -or $it.E - $it.S -lt 2 -or @($kept | Where-Object { $_.Item -eq $it }).Count) { continue }
        $sp = if ($it.Type -eq 'walk') { 2.0 } else { 1.0 }; $est += (Get-Eff $it.S $it.E) / $sp
        $kept += [pscustomobject]@{ S = $it.S; E = $it.E; Sp = $sp; Kind = 'fort'; Item = $it; Pad = 0.0 }
    }
}
# Multijoueur visible : une fenêtre grid de 6 à 7 s, la première sans plan figé (même hors temps forts) ; les morceaux qu'elle chevauche sont rognés
$need = 6.0
$gridOk = $false
for ($j = 0; $j -lt $N -and -not $gridOk; $j++) {
    if ($lay[$j].Kind -ne 'grid') { continue }
    $gs = $lay[$j].A + $TD; $ge = if ($j + 1 -lt $N) { $lay[$j + 1].A } else { $D }
    foreach ($len in 7.0, 6.0) {
        for ($ws = $gs; $ws + $len -le $ge - 0.1 -and -not $gridOk; $ws += 0.5) {
            $we = $ws + $len
            if (@($freezes | Where-Object { $_.E -gt $ws -and $_.S -lt $we }).Count) { continue }
            $gridOk = $true
            $host_ = @($items | Where-Object { $_.Type -ne 'card' -and $_.S -le $ws -and $_.E -gt $ws }) | Select-Object -First 1
            $nk = @()
            foreach ($p in $kept) {
                if ($p.E -le $ws -or $p.S -ge $we) { $nk += $p; continue }
                if ($p.S -lt $ws - 0.5) { $nk += [pscustomobject]@{ S = $p.S; E = $ws; Sp = $p.Sp; Kind = $p.Kind; Item = $p.Item; Pad = 0.0 } }
                if ($p.E -gt $we + 0.5) { $nk += [pscustomobject]@{ S = $we; E = $p.E; Sp = $p.Sp; Kind = $p.Kind; Item = $p.Item; Pad = 0.0 } }
            }
            $kept = $nk + [pscustomobject]@{ S = $ws; E = $we; Sp = 1.0; Kind = 'fort'; Item = $host_; Pad = 0.0 }
            Write-Host ("Fenêtre grid ajoutée : {0:N1} -> {1:N1} s brut" -f $ws, $we)
        }
        if ($gridOk) { break }
    }
}
if (-not $gridOk) { Write-Warning 'Aucune fenêtre grid de 6 s sans plan figé : multijoueur non montré.' }
# Morceaux contigus de même vitesse fusionnés (pas de fondu au milieu d'une continuité), morceaux trop courts écartés
$pieces = @()
foreach ($x in @($kept | Where-Object { $_.E - $_.S -gt 0.01 } | Sort-Object S)) {
    $p = if ($pieces.Count) { $pieces[-1] } else { $null }
    if ($p -and [math]::Abs($p.E - $x.S) -lt 0.02 -and $p.Sp -eq $x.Sp -and $p.Kind -eq $x.Kind -and $x.Kind -eq 'fort') { $p.E = $x.E } else { $pieces += $x }
}
$pieces = @($pieces | Where-Object { ($_.E - $_.S) / $_.Sp + $_.Pad -ge 2 * $FD + 0.1 })
foreach ($x in $pieces) { $x | Add-Member -NotePropertyName Dur -NotePropertyValue (($x.E - $x.S) / $x.Sp + $x.Pad) -Force }
$acc = 0.0
for ($i = 0; $i -lt $pieces.Count; $i++) { $pieces[$i] | Add-Member -NotePropertyName Es -NotePropertyValue ($acc - $FD * $i) -Force; $acc += $pieces[$i].Dur }
$total = $acc - $FD * ($pieces.Count - 1)
Write-Host ("Montage : {0} morceaux, {1:N1} s (estimé après plans figés : {2:N0} s)" -f $pieces.Count, $total, $est)


# Coupe SANS sous-titres (fondus de 0,5 s), puis plans figés de plus de 2 s ramenés à 1 s (coupe au milieu d'une image figée : invisible)
$g = @()
for ($i = 0; $i -lt $pieces.Count; $i++) {
    $x = $pieces[$i]
    $pad = if ($x.Pad -gt 0.01) { ',tpad=stop_mode=clone:stop_duration=' + $x.Pad.ToString('0.###', $inv) } else { '' }
    $g += '[0:v]trim={0}:{1},setpts=(PTS-STARTPTS)/{2},fps=30{4}[p{3}]' -f $x.S.ToString('0.###', $inv), $x.E.ToString('0.###', $inv), $x.Sp.ToString('0.####', $inv), $i, $pad
}
$prev = 'p0'; $cum = $pieces[0].Dur
for ($i = 1; $i -lt $pieces.Count; $i++) {
    $g += '[{0}][p{1}]xfade=transition=fade:duration={2}:offset={3}[x{1}]' -f $prev, $i, $FD.ToString('0.###', $inv), ($cum - $FD).ToString('0.###', $inv)
    $cum += $pieces[$i].Dur - $FD; $prev = "x$i"
}
$g += "[$prev]scale=1920:${OH}:force_original_aspect_ratio=decrease,pad=1920:${OH}:(ow-iw)/2:(oh-ih)/2,format=yuv420p[v]"
[IO.File]::WriteAllText((Join-Path $work 'graph.txt'), ($g -join ";`n"), $noBom)
Push-Location $work
try {
    & $ffmpeg -y -hide_banner -loglevel error -i $Raw -/filter_complex graph.txt -map '[v]' -an -c:v libx264 -preset ultrafast -crf 16 cut.mp4
    if ($LASTEXITCODE -ne 0) { throw "ffmpeg (coupe) a échoué (code $LASTEXITCODE)" }
} finally { Pop-Location }
$cardIv0 = @($pieces | Where-Object Kind -eq 'carton' | ForEach-Object { [pscustomobject]@{ S = $_.Es; E = $_.Es + $_.Dur } })
$ErrorActionPreference = 'Continue'
$fo = & $ffmpeg -hide_banner -nostats -i (Join-Path $work 'cut.mp4') -vf 'freezedetect=n=0.003:d=2' -an -f null - 2>&1 | Out-String
$ErrorActionPreference = 'Stop'
$fs = @([regex]::Matches($fo, 'freeze_start: ([\d.]+)') | ForEach-Object { [double]::Parse($_.Groups[1].Value, $inv) })
$fe = @([regex]::Matches($fo, 'freeze_end: ([\d.]+)') | ForEach-Object { [double]::Parse($_.Groups[1].Value, $inv) })
$rem = @()
for ($i = 0; $i -lt $fs.Count; $i++) {
    $a = $fs[$i]; $b = if ($i -lt $fe.Count) { $fe[$i] } else { $total }
    foreach ($c in $cardIv0) { if ($a -ge $c.S -and $a -lt $c.E) { $a = $c.E } elseif ($c.S -gt $a -and $c.S -lt $b) { $b = $c.S } }  # cartons exclus
    if ($b - ($a + 1.0) -gt 0.1) { $rem += [pscustomobject]@{ S = $a + 1.0; E = $b } }
}
# Écrans vides (fond uni vert sans interface ni monde 3D : voile de fondu, fenêtre qui se redessine) : coupés aussi, hors cartons et écran de connexion (< 13 s)
$ErrorActionPreference = 'Continue'
$so = & $ffmpeg -hide_banner -nostats -i (Join-Path $work 'cut.mp4') -vf 'crop=1800:700:60:100,signalstats,metadata=print:file=-' -an -f null NUL 2>&1 | Out-String
$ErrorActionPreference = 'Stop'
$bt = 0.0; $lo = 0.0; $av = 255.0; $bl = @()
foreach ($l in ($so -split "`n")) {
    if ($l -match 'pts_time:([\d.]+)') { $bt = [double]::Parse($matches[1], $inv) }
    if ($l -match 'YLOW=([\d.]+)') { $lo = [double]::Parse($matches[1], $inv) }
    if ($l -match 'YAVG=([\d.]+)') { $av = [double]::Parse($matches[1], $inv) }
    if ($l -match 'YHIGH=([\d.]+)' -and [double]::Parse($matches[1], $inv) - $lo -lt 80 -and $av -lt 170 -and $bt -gt 13) {
        $inCard = $false; foreach ($c in $cardIv0) { if ($bt -ge $c.S - 0.1 -and $bt -le $c.E + 0.1) { $inCard = $true } }
        if (-not $inCard) { $bl += $bt }
    }
}
$bs = $null; $bp = 0.0
foreach ($x in ($bl + 1e9)) {
    if ($null -ne $bs -and $x - $bp -gt 0.1) { $rem += [pscustomobject]@{ S = [math]::Max(0, $bs - 0.1); E = $bp + 0.25 }; $bs = $null }
    if ($null -eq $bs) { $bs = $x }; $bp = $x
}
$mr = @()  # plages fusionnées si elles se touchent
foreach ($r in @($rem | Sort-Object S)) { if ($mr.Count -and $r.S -le $mr[-1].E + 0.05) { $mr[-1].E = [math]::Max($mr[-1].E, $r.E) } else { $mr += $r } }
$rem = $mr
$cutSrc = Join-Path $work 'cut.mp4'
if ($rem.Count) {
    $g = @(); $a = 0.0; $k = 0
    foreach ($r in $rem) { $g += '[0:v]trim={0}:{1},setpts=PTS-STARTPTS[k{2}]' -f $a.ToString('0.###', $inv), $r.S.ToString('0.###', $inv), $k; $a = $r.E; $k++ }
    $g += '[0:v]trim=start={0},setpts=PTS-STARTPTS[k{1}]' -f $a.ToString('0.###', $inv), $k
    $g += ((0..$k | ForEach-Object { "[k$_]" }) -join '') + "concat=n=$($k + 1):v=1:a=0[v]"
    [IO.File]::WriteAllText((Join-Path $work 'freeze.txt'), ($g -join ";`n"), $noBom)
    Push-Location $work
    try {
        & $ffmpeg -y -hide_banner -loglevel error -i cut.mp4 -/filter_complex freeze.txt -map '[v]' -an -c:v libx264 -preset ultrafast -crf 16 cut2.mp4
        if ($LASTEXITCODE -ne 0) { throw "ffmpeg (plans figés) a échoué (code $LASTEXITCODE)" }
    } finally { Pop-Location }
    $cutSrc = Join-Path $work 'cut2.mp4'
}
$gain = 0.0; foreach ($r in $rem) { $gain += $r.E - $r.S - 0.0 }
$total2 = $total - $gain
Write-Host ("Plans figés et écrans vides retirés : {0} plages, {1:N1} s ; durée {2:N1} s" -f $rem.Count, $gain, $total2)
if ($total2 -gt 360) { Write-Warning ("Durée finale {0:N0} s > 360 s : à signaler." -f $total2) }
# Temps de la coupe -> temps final (les plages retirées s'effondrent sur leur début)
function ConvertTo-Final([double]$t) { $d = 0.0; foreach ($r in $rem) { if ($t -gt $r.S) { $d += [math]::Min($t, $r.E) - $r.S } }; $t - $d }

# Temps brut -> temps monté (un instant coupé tombe au début du morceau suivant)
function ConvertTo-Edited([double]$t) {
    foreach ($x in $pieces) {
        if ($t -le $x.S) { return $x.Es }
        if ($t -le $x.E) { return $x.Es + ($t - $x.S) / $x.Sp }
    }
    return $total
}
function Format-Ass([double]$t) { $cs = [int][math]::Round($t * 100); '{0}:{1:00}:{2:00}.{3:00}' -f [math]::Floor($cs / 360000), ([math]::Floor($cs / 6000) % 60), ([math]::Floor($cs / 100) % 60), ($cs % 100) }
function Format-Srt([double]$t) { $ms = [int][math]::Round($t * 1000); '{0:00}:{1:00}:{2:00},{3:000}' -f [math]::Floor($ms / 3600000), ([math]::Floor($ms / 60000) % 60), ([math]::Floor($ms / 1000) % 60), ($ms % 1000) }
function Protect-Ass([string]$s) { ($s -replace '[{}]', '') -replace "`r?`n", ' ' }

# Charte : Forêt 0B3B2C, Pousse 7BD89E, Menthe DDF1E4, Papier F4F7F2 (ASS : &HBBGGRR)
$ass = New-Object System.Collections.Generic.List[string]
$ass.AddRange([string[]]@(
    '[Script Info]', 'ScriptType: v4.00+', 'PlayResX: 1920', "PlayResY: $OH", 'WrapStyle: 0', 'ScaledBorderAndShadow: yes', '',
    '[V4+ Styles]',
    'Format: Name,Fontname,Fontsize,PrimaryColour,SecondaryColour,OutlineColour,BackColour,Bold,Italic,Underline,StrikeOut,ScaleX,ScaleY,Spacing,Angle,BorderStyle,Outline,Shadow,Alignment,MarginL,MarginR,MarginV,Encoding',
    'Style: Sub,Inter SemiBold,36,&H00F2F7F4,&H00F2F7F4,&H602C3B0B,&H00000000,0,0,0,0,100,100,0,0,3,16,0,2,60,60,70,1',
    'Style: Kicker,Inter SemiBold,40,&H009ED87B,&H009ED87B,&H00000000,&H00000000,0,0,0,0,100,100,2,0,1,0,0,5,200,200,0,1',
    'Style: Title,Inter Display,84,&H00F2F7F4,&H00F2F7F4,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,1,0,0,5,200,200,0,1',
    'Style: Body,Inter SemiBold,44,&H00E4F1DD,&H00E4F1DD,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,5,260,260,0,1',
    'Style: Back,Inter SemiBold,40,&H002C3B0B,&H002C3B0B,&H002C3B0B,&H002C3B0B,0,0,0,0,100,100,0,0,1,0,0,7,0,0,0,1', '',
    '[Events]', 'Format: Layer,Start,End,Style,Name,MarginL,MarginR,MarginV,Effect,Text'))
function Add-Card([double]$s, [double]$e, [string]$text) {
    $a = Format-Ass $s; $b = Format-Ass $e
    $parts = @($text -split ' : ', 3)
    while ($parts.Count -lt 3) { $parts += '' }
    $ass.Add("Dialogue: 0,$a,$b,Back,,0,0,0,,{\fad(400,400)\p1}m 0 0 l 1920 0 1920 $OH 0 $OH")
    # une ligne par texte (\q2, police réduite pour tenir dans 1500 px) : plus de retour à la ligne qui chevauche le texte voisin
    function Fit([string]$t, [int]$max, [double]$w) { [int][math]::Min($max, [math]::Max(24, $w / (0.6 * [math]::Max(1, $t.Length)))) }
    $k = (Protect-Ass $parts[0].ToUpper()); $ti = (Protect-Ass $parts[1]); $bo = (Protect-Ass $parts[2])
    $ass.Add("Dialogue: 1,$a,$b,Kicker,,0,0,0,,{\q2\fad(400,400)\pos(960,330)\fs$(Fit $k 40 1500)}$k")
    $ass.Add("Dialogue: 1,$a,$b,Title,,0,0,0,,{\q2\fad(400,400)\pos(960,470)\fs$(Fit $ti 84 1500)}$ti")
    $bo = [regex]::Replace($bo, '(.{1,80})(\s+|$)', '$1\N') -replace '\\N$', ''  # corps sur plusieurs lignes (80 signes), jamais coupé
    $ass.Add("Dialogue: 1,$a,$b,Body,,0,0,0,,{\q2\fad(400,400)\pos(960,720)\fs36}$bo")
}
$srt = New-Object System.Collections.Generic.List[string]
foreach ($x in $pieces) { if ($x.Kind -eq 'carton') { Add-Card (ConvertTo-Final $x.Es) (ConvertTo-Final ($x.Es + $x.Dur)) $x.Item.Text } }
# Sous-titres : seulement ceux des temps forts conservés ; durée de lecture max(2 s, signes / 15 s), 7 s au plus ; ils peuvent
# franchir un raccord ; en cas de conflit le suivant est décalé, jamais de plus de 3 s ; jamais sur un carton
$subs = @($items | Where-Object { $it = $_; $it.Type -ne 'card' -and @($pieces | Where-Object { $_.Kind -eq 'fort' -and $it.S -ge $_.S - 0.01 -and $it.S -lt $_.E }).Count } | ForEach-Object {
    [pscustomobject]@{ S = ConvertTo-Final (ConvertTo-Edited $_.S); Text = ($_.Text -replace '\s*\r?\n\s*', ' ') }
} | Sort-Object S)
if (-not $KeepSubtitles) { $subs = @() }  # demande : aucun sous-titre une fois l'application affichée (le présentateur commente) ; -KeepSubtitles les remet
$cardIv = @($cardIv0 | ForEach-Object { [pscustomobject]@{ S = ConvertTo-Final $_.S; E = ConvertTo-Final $_.E } })
$n = 0; $pe = 0.0
foreach ($s in $subs) {
    $st = [math]::Max($s.S, $pe)
    foreach ($c in $cardIv) { if ($st -ge $c.S -and $st -lt $c.E) { $st = $c.E } }
    $en = [math]::Min($st + [math]::Min(7.0, [math]::Max(2.0, $s.Text.Length / 15.0)), $total2)
    foreach ($c in $cardIv) { if ($c.S -ge $st -and $en -gt $c.S - 0.3) { $en = $c.S - 0.3 } }
    if ($en - $st -lt 2.0 - 1e-6 -or $st - $s.S -gt 3.0) { continue }  # lecture impossible ou trop loin de son image : retiré
    $pe = $en; $n++
    $txt = $s.Text
    # À l'écran : 2 lignes au plus (~95 signes par ligne) ; au-delà de 190 signes, coupe à un mot et « … » (le SRT garde tout)
    $shown = $txt
    if ($shown.Length -gt 190) { $shown = $shown.Substring(0, 190); $shown = $shown.Substring(0, $shown.LastIndexOf(' ')) + '…' }
    $cut = [int][math]::Floor($shown.Length / 2); $sp = $shown.LastIndexOf(' ', [math]::Max(0, [math]::Min($cut, $shown.Length - 1)))
    $two = if ($shown.Length -gt 85 -and $sp -gt 0) { $shown.Substring(0, $sp) + '\N' + $shown.Substring($sp + 1) } else { $shown }
    $fs = if ($shown.Length -gt 150) { 30 } else { 34 }
    $ass.Add("Dialogue: 2,$(Format-Ass $st),$(Format-Ass $en),Sub,,0,0,0,,{\q2\fad(150,150)\fs$fs}$(Protect-Ass $two)")
    $srt.Add("$n"); $srt.Add("$(Format-Srt $st) --> $(Format-Srt $en)"); $srt.Add($txt); $srt.Add('')
}
$report = @(foreach ($x in $pieces) { '{0,7:N1}s -> {1,7:N1}s brut, x{2} ({3}) -> coupe {4:N1} s' -f $x.S, $x.E, $x.Sp.ToString('0.#', $inv), $x.Kind, $x.Es })
$reportText = (@("Brut $([math]::Round($duration,1)) s -> monté $([math]::Round($total2,1)) s ; coupes aux frontières, fondu $FD s") + $report) -join "`n"
Write-Host $reportText

$final = Join-Path $outDir "gmix-demo-$stamp.mp4"
[IO.File]::WriteAllLines([IO.Path]::ChangeExtension($final, 'srt'), $srt, $noBom)
[IO.File]::WriteAllText([IO.Path]::ChangeExtension($final, 'cuts.txt'), $reportText, $noBom)
# sequences.txt : une ligne « m:ss<TAB>étape » par morceau conservé, libellé = dernière légende de la timeline avant le morceau (même non incrustée)
$seq = foreach ($x in $pieces) {
    $lab = if ($x.Kind -eq 'carton') { ($x.Item.Text -split ' : ')[0..1] -join ' : ' } else {
        $c = @($items | Where-Object { $_.Type -ne 'card' -and $_.S -le $x.S + 0.5 } | Sort-Object S | Select-Object -Last 1)
        if ($c.Count) { ($c[0].Text -replace '\s*\r?\n\s*', ' ') } else { '(début)' } }
    $t = [timespan]::FromSeconds([math]::Floor((ConvertTo-Final $x.Es)))
    '{0}:{1:00}{2}{3}' -f [int][math]::Floor($t.TotalMinutes), $t.Seconds, "`t", $lab
}
[IO.File]::WriteAllLines([IO.Path]::ChangeExtension($final, 'sequences.txt'), [string[]]@($seq), $noBom)
[IO.File]::WriteAllLines((Join-Path $work 'demo.ass'), $ass, $noBom)
Push-Location $work
try {
    & $ffmpeg -y -hide_banner -loglevel error -i $cutSrc -vf "ass=demo.ass:fontsdir=fonts,format=yuv420p" -an -c:v libx264 -preset veryfast -crf 20 -movflags +faststart $final
    if ($LASTEXITCODE -ne 0) { throw "ffmpeg a échoué (code $LASTEXITCODE)" }
} finally { Pop-Location }
$d = & $ffprobe -v error -show_entries format=duration -of csv=p=0 $final
Write-Host ("Vidéo montée : {0} ({1:N1} Mo, {2:N1} s) ; {3} sous-titres" -f $final, ((Get-Item $final).Length / 1MB), [double]$d, $n)
