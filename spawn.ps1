# spawn.ps1 -Name code-auth -Tier agy-high [-Main] [-Model openrouter/...:free]
# spawn.ps1 -Name sh-tests -Tier shell -Command "npm test"
# The name's prefix is the worker's category and decides its tab (any number of tabs):
#   code-*                              -> "coders" tab, max 8 panes each; then "coders 2", "coders 3", ...
#   test- / dbg- / web- / sh- / misc-*  -> "support" tab, no cap
#   -Main                               -> Opus's own tab (max 3 workers), any category
# Each pane is labelled "<name> · <tier>" (via the conductor-pane header mod; see setup.ps1).
# Agent workers read .conductor/tasks/<Name>.md. spawn.ps1 -SelfTest checks the tiling math.
param([string]$Name, [string]$Tier, [string]$Model, [string]$Command, [switch]$Main, [switch]$SelfTest)
$ErrorActionPreference = 'Stop'
$MainCap = 4; $CoderCap = 8  # main counts Opus's own pane

# Tiling: each new pane splits the biggest pane in its tab (never Opus's) along its longer side.
function Get-Rects($n, [double]$x, [double]$y, [double]$w, [double]$h) {
  if ($n.type -eq 'block') { return [pscustomobject]@{ id = $n.id; w = $w; h = $h } }
  $kids = @($n.children)
  $ws = @($kids | ForEach-Object { $_.size.weight })
  $given = @($ws | Where-Object { $null -ne $_ })
  $fill = if ($given.Count -eq 0) { 1.0 } else { [math]::Max(0.05, (1 - ($given | Measure-Object -Sum).Sum) / [math]::Max(1, $kids.Count - $given.Count)) }
  $ws = @($ws | ForEach-Object { if ($null -eq $_) { $fill } else { [double]$_ } })
  $sum = ($ws | Measure-Object -Sum).Sum
  for ($i = 0; $i -lt $kids.Count; $i++) {
    $f = $ws[$i] / $sum
    if ($n.type -eq 'row') { Get-Rects $kids[$i] $x $y ($w * $f) $h; $x += $w * $f }
    else { Get-Rects $kids[$i] $x $y $w ($h * $f); $y += $h * $f }
  }
}
function Get-Placement($root, $myPane, [double]$aspect) {
  $c = @(Get-Rects $root 0 0 $aspect 1 | Where-Object id -ne $myPane)
  if (-not $c) { return @{ pane = $myPane; dir = 'right' } }
  $t = $c | Sort-Object { $_.w * $_.h } -Descending | Select-Object -First 1
  @{ pane = $t.id; dir = $(if ($t.w -ge $t.h) { 'right' } else { 'down' }) }
}
# Which tab gets the worker, given pane counts per tab name.
function Select-Tab([string]$name, [bool]$main, $count) {
  if ($main) { if ([int]$count['main'] -lt $MainCap) { return 'main' }; throw 'Main tab already holds 3 workers. Spawn without -Main, or close one first.' }
  if ($name -notlike 'code-*') { return 'support' }
  for ($i = 1; ; $i++) { $t = if ($i -eq 1) { 'coders' } else { "coders $i" }; if ([int]$count[$t] -lt $CoderCap) { return $t } }
}

if ($SelfTest) {
  $tree = '{"type":"row","children":[{"type":"block","id":"me","size":{"weight":0.5}},{"type":"column","size":{"weight":0.5},"children":[{"type":"block","id":"a"},{"type":"block","id":"b"}]}]}' | ConvertFrom-Json
  $solo = '{"type":"row","children":[{"type":"block","id":"me"}]}' | ConvertFrom-Json
  $one = '{"type":"row","children":[{"type":"block","id":"me","size":{"weight":0.5}},{"type":"block","id":"a","size":{"weight":0.5}}]}' | ConvertFrom-Json
  $p = Get-Placement $solo 'me' 1.6; if ("$($p.pane) $($p.dir)" -ne 'me right') { throw "solo: $($p.pane) $($p.dir)" }
  $p = Get-Placement $one 'me' 1.6; if ("$($p.pane) $($p.dir)" -ne 'a down') { throw "one: $($p.pane) $($p.dir)" }
  $p = Get-Placement $tree 'me' 1.6; if ("$($p.pane) $($p.dir)" -ne 'a right') { throw "two: $($p.pane) $($p.dir)" }
  $p = Get-Placement $one '' 1.6; if ("$($p.pane) $($p.dir)" -ne 'me down') { throw "no-exclude: $($p.pane) $($p.dir)" }
  if ((Select-Tab 'code-a' $false @{ main = 1; coders = 3 }) -ne 'coders') { throw 'code -> coders' }
  if ((Select-Tab 'code-a' $false @{ main = 1; coders = 8 }) -ne 'coders 2') { throw 'coders full -> coders 2' }
  if ((Select-Tab 'code-a' $false @{ main = 1; coders = 8; 'coders 2' = 8 }) -ne 'coders 3') { throw '-> coders 3' }
  if ((Select-Tab 'code-a' $false @{ main = 1; coders = 5; 'coders 2' = 8 }) -ne 'coders') { throw 'reuse freed coders slot' }
  if ((Select-Tab 'dbg-a' $false @{ main = 1; support = 40 }) -ne 'support') { throw 'support uncapped' }
  if ((Select-Tab 'web-a' $true @{ main = 2 }) -ne 'main') { throw 'main' }
  $threw = $false; try { Select-Tab 'x' $true @{ main = 4 } | Out-Null } catch { $threw = $true }; if (-not $threw) { throw 'main cap' }
  'selftest ok'; return
}

if (-not $Name -or -not $Tier) { throw 'Usage: spawn.ps1 -Name code-auth -Tier agy-high [-Main] | -Name sh-x -Tier shell -Command "..."' }
if (-not $env:HC_TERMINAL_ID) { throw 'Not inside herdr (HC_TERMINAL_ID unset).' }
if ($Name -notmatch '^(code|test|dbg|web|sh|misc)-[a-z0-9_-]{1,26}$') { throw "Name must be <category>-<id>, category one of code test dbg web sh misc: $Name" }
$cwd = (Get-Location).Path
$task = Join-Path $cwd ".conductor/tasks/$Name.md"
if ($Tier -ne 'shell' -and -not (Test-Path $task)) { throw "Write the task first: $task" }
New-Item -ItemType Directory -Force (Join-Path $cwd '.conductor/results') | Out-Null
Set-Content (Join-Path $cwd '.conductor/.gitignore') '*'

$msg = "You are worker '$Name'; the orchestrator's hc address is $env:HC_TERMINAL_ID. Read the rules in $(Join-Path $PSScriptRoot 'worker.md'), then do the task in $task."

# The tier table is the free-only allow-list: nothing outside it can start. Never add paid models.
function OC($m) {
  if ($m -notmatch '^openrouter/[^~\s]+:free$') { throw "Refused, not a free OpenRouter model: $m" }
  'opencode', 'mini', '-m', $m, '--prompt', $msg
}
$argv = switch -regex ($Tier) {
  '^agy-(low|medium|high|xhigh)$' { 'agy', '--model', "gemini-4-hydrogen-$($Matches[1])", '--dangerously-skip-permissions', '-i', $msg }
  '^claude-(sonnet|haiku)$' { 'claude', '--model', $Matches[1], '--dangerously-skip-permissions', $msg }
  '^oc-ultra$' { OC 'openrouter/nvidia/nemotron-3-ultra-550b-a55b:free' }
  '^oc-fast$' { OC 'openrouter/nvidia/nemotron-3.5-lightning:free' }
  '^oc-light$' { OC 'openrouter/baidu/ernie-5.5-flash-preview:free' }
  '^oc-vision$' { OC 'openrouter/nvidia/nemotron-3.5-super-vl:free' }
  '^oc$' { OC $Model }
  '^shell$' { if (-not $Command) { throw '-Tier shell needs -Command' }; 'pwsh', '-NoLogo', '-Command', $Command }  # pane closes when it ends
  default { throw "Unknown tier '$Tier'. See routing.md." }
}

# Pick the tab before starting anything, so a full tab refuses cleanly.
$ls = herdr-app ls | ConvertFrom-Json
$mine = $null; $mySpace = $null
foreach ($s in $ls.spaces) { foreach ($t in $s.tabs) { foreach ($x in $t.terminals) { if ($x.terminal -eq $env:HC_TERMINAL_ID) { $mySpace = $s; $mine = [pscustomobject]@{ space = $s.id; tab = $t.id; pane = $x.pane; n = @($t.terminals).Count } } } } }
if (-not $mine) { throw 'Could not find this terminal in herdr-app ls.' }
$catTabs = @{}; $count = @{ main = $mine.n }
foreach ($t in $mySpace.tabs) { if ($t.name -match '^(coders( \d+)?|support)$' -and $t.id -ne $mine.tab) { $catTabs[$t.name] = $t; $count[$t.name] = @($t.terminals).Count } }
$tabName = Select-Tab $Name $Main.IsPresent $count

# Start hidden (no herdr labels) so herdr doesn't auto-place it; then give it a pane where the tiler says.
$w = hc run --bg --json --name $Name --cwd $cwd --label "conductor.tier=$Tier" '--' @argv | ConvertFrom-Json
if (-not $w.address) { throw "hc run failed: $w" }
$docsPath = Join-Path $env:LOCALAPPDATA 'herdr-core/Default/docs.json'  # undocumented herdr-core file; fallback below
function Wait-Pane($id) { for ($i = 0; $i -lt 50 -and -not (Select-String -Path $docsPath -SimpleMatch "`"$id`"" -Quiet); $i++) { Start-Sleep -Milliseconds 100 } }

# terminal.keep splits the *focused* pane, so: wait until herdr knows the new terminal, focus the target,
# keep, wait for the pane to land (it grabs focus when it does), then hand focus back. For a target in
# another tab the person's view flips there for that moment.
function Set-Pane($target, $dir) {
  for ($i = 0; $i -lt 30 -and -not ((herdr-app ls | Out-String) -match "`"$($w.address)`""); $i++) { Start-Sleep -Milliseconds 100 }
  $back = (herdr-app status | ConvertFrom-Json).focused_pane
  herdr-app do pane.focus --pane $target | Out-Null
  for ($k = 0; $k -lt 30; $k++) {
    $r = herdr-app do terminal.keep --terminal $w.address --place $dir | ConvertFrom-Json
    if ($r.error -notmatch 'no running terminal') { break }
    Start-Sleep -Milliseconds 100
  }
  if (-not $r.error) { Wait-Pane $r.pane }
  if ($back) { herdr-app do pane.focus --pane $back | Out-Null }
  if ($r.error) { throw $r.error }
}

$where = $tabName
try {
  $tabs = (Get-Content $docsPath -Raw | ConvertFrom-Json).'herdr-app'.value.spaces.tabs
  $b = (Get-Content (Join-Path $HOME '.config/herdr-app/window.json') -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json).bounds
  $aspect = if ($b) { $b[2] / $b[3] } else { 16 / 9 }
  if ($tabName -eq 'main') {
    $p = Get-Placement ($tabs | Where-Object id -eq $mine.tab).root $mine.pane $aspect
    Set-Pane $p.pane $p.dir
  } elseif (-not $catTabs[$tabName]) {
    # First worker of this category: an unknown tab id makes herdr create the tab without switching the view.
    $id = 'tb' + [guid]::NewGuid().ToString('N')
    hc label $w.address "herdr.space=$($mine.space)" "herdr.tab=$id" | Out-Null
    Wait-Pane $w.address
    herdr-app do tab.rename --id $id --name $tabName | Out-Null
  } else {
    $p = Get-Placement ($tabs | Where-Object id -eq $catTabs[$tabName].id).root '' $aspect
    Set-Pane $p.pane $p.dir
  }
} catch {
  # Fallback: let herdr place it in Opus's tab (it may get narrow, but stays visible).
  $where = "main (fallback: $($_.Exception.Message))"
  hc label $w.address "herdr.space=$($mine.space)" "herdr.tab=$($mine.tab)" | Out-Null
}
"spawned $Name ($Tier) as $($w.address) in $where"
