# setup.ps1 - one-time setup for the conductor skill. Safe to re-run.
# Run from cmd:  pwsh -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\setup.ps1"
$ErrorActionPreference = 'Continue'
function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Has($cmd) { [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }

Say "`n== 1/6 Checking tools" Cyan
$need = [ordered]@{
  'herdr-app' = 'powershell -c "irm https://releases.herdr.dev/app/install.ps1 | iex"'
  'hc'        = '(comes with the herdr app installer above)'
  'git'       = 'winget install --id Git.Git -e'
  'claude'    = 'curl -fsSL https://claude.ai/install.cmd -o install.cmd && install.cmd && del install.cmd'
  'agy'       = 'curl -fsSL https://antigravity.google/cli/install.cmd -o install.cmd && install.cmd && del install.cmd'
  'opencode'  = 'npm install -g @opencode/cli   (needs Node: winget install --id OpenJS.NodeJS.LTS -e)'
}
$missing = @()
foreach ($k in $need.Keys) { if (Has $k) { Say "  ok       $k" Green } else { Say "  MISSING  $k  ->  $($need[$k])" Yellow; $missing += $k } }
if ('claude' -in $missing -or 'hc' -in $missing) { Say "`nInstall the missing tools above, open a NEW terminal, then run setup again." Red; exit 1 }

Say "`n== 2/6 Claude Code plugins (ponytail, unslop, elephant-goldfish)" Cyan
$plugins = @(
  @{ repo = 'DietrichGebert/ponytail'; id = 'ponytail@ponytail' },
  @{ repo = 'heydamir/unslop'; id = 'unslop@heydamir' },
  @{ repo = 'google/elephant-goldfish-model'; id = 'egm@egm' }
)
$installed = (claude plugin list 2>&1 | Out-String)
foreach ($p in $plugins) {
  if ($installed -match [regex]::Escape($p.id)) { Say "  ok       $($p.id) (already installed)" Green; continue }
  claude plugin marketplace add $p.repo 2>&1 | Out-Null
  $out = claude plugin install $p.id 2>&1 | Out-String
  if ($LASTEXITCODE -eq 0) { Say "  added    $($p.id)" Green } else { Say "  FAILED   $($p.id): $($out.Trim())" Red }
}

Say "`n== 3/6 Same plugins for agy (imported from Claude Code)" Cyan
if (Has 'agy') { agy plugin import claude 2>&1 | Select-String '\[(ok|skip)\]' | ForEach-Object { Say "  $($_.Line.Trim())" Green } }
else { Say "  skipped (agy not installed)" Yellow }

Say "`n== 4/6 OpenCode: ponytail plugin + unslop skill" Cyan
if (Has 'opencode') {
  $cfg = Join-Path $HOME '.config/opencode/opencode.json'
  if ((Test-Path $cfg) -and ((Get-Content $cfg -Raw) -match 'dietrichgebert/ponytail')) { Say "  ok       ponytail (already in opencode.json)" Green }
  else { opencode plugin add '@dietrichgebert/ponytail' 2>&1 | Out-Null; Say "  added    ponytail" Green }
  # OpenCode reads ~/.config/opencode/skills; take unslop from Claude's plugin cache.
  $src = Get-ChildItem (Join-Path $HOME '.claude/plugins/cache/heydamir/unslop') -Directory -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | ForEach-Object { Join-Path $_.FullName 'skills/unslop' } | Where-Object { Test-Path $_ } | Select-Object -First 1
  if ($src) {
    $dst = Join-Path $HOME '.config/opencode/skills'
    New-Item -ItemType Directory -Force $dst | Out-Null
    Copy-Item $src $dst -Recurse -Force
    Say "  ok       unslop skill -> $dst\unslop" Green
  } else { Say "  skipped  unslop (not found in Claude's plugin cache)" Yellow }
} else { Say "  skipped (opencode not installed)" Yellow }

Say "`n== 5/6 Claude settings: subagents never run on Opus" Cyan
$sp = Join-Path $HOME '.claude/settings.json'
$s = $null
try { $s = if (Test-Path $sp) { Get-Content $sp -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -ErrorAction Stop } else { @{} } } catch { }
if ($null -eq $s) { $s = 'invalid' }
if ($s -is [string]) {
  # Never overwrite a settings file we couldn't parse.
  Say "  SKIPPED  $sp isn't valid JSON. Add this by hand inside it:" Yellow
  Say '           "env": { "CLAUDE_CODE_SUBAGENT_MODEL": "sonnet", "CLAUDE_CODE_SUBAGENT_MODEL_FORCE": "1" }' Yellow
}
elseif ($s.env -and $s.env.CLAUDE_CODE_SUBAGENT_MODEL -eq 'sonnet' -and $s.env.CLAUDE_CODE_SUBAGENT_MODEL_FORCE -eq '1') { Say "  ok       already set" Green }
else {
  if (-not $s.env) { $s.env = @{} }
  if (Test-Path $sp) { Copy-Item $sp "$sp.bak" -Force }
  $s.env.CLAUDE_CODE_SUBAGENT_MODEL = 'sonnet'; $s.env.CLAUDE_CODE_SUBAGENT_MODEL_FORCE = '1'
  New-Item -ItemType Directory -Force (Split-Path $sp) | Out-Null
  $s | ConvertTo-Json -Depth 50 | Set-Content $sp -Encoding utf8
  Say "  set      (backup: $sp.bak)" Green
}

Say "`n== 6/6 Herdr pane labels (each pane shows its worker name and tier)" Cyan
$app = Join-Path $HOME '.config/herdr-app'
$st = $null; try { $st = herdr-app status 2>$null | ConvertFrom-Json -ErrorAction Stop } catch { }
if (-not $st.layout) { Say "  skipped  Herdr isn't open. Open the Herdr app and run setup again for pane labels." Yellow }
else {
  # Herdr's shipped mods/layouts are read-only: clone the pane header and the current layout, then point one at the other.
  $mod = Join-Path $app 'mods/conductor-pane/main.js'
  if (-not (Test-Path $mod)) { herdr-app do mod.clone '{"name":"pane","as":"conductor-pane"}' | Out-Null }
  $js = Get-Content $mod -Raw
  if ($js -notmatch 'conductor\.tier') {
    $js = $js.Replace('import { panes, props, run, theme, home, layout } from "herdr";', 'import { panes, props, run, theme, home, layout, terminals } from "herdr";')
    $old = '    const name = ((p.program?.agent || p.program?.shell) && p.program.name) || p.title || p.program?.name || "shell";'
    $new = @'
    // conductor: label workers "<name> · <tier>" and the orchestrator "opus · orchestrator".
    const term = p.terminal ? terminals().find((x) => x.address === p.terminal) : null;
    const lab = term?.labels || {};
    const name = lab["conductor.role"] === "orchestrator" ? "opus · orchestrator"
      : lab["conductor.tier"] ? `${term.name || p.terminal} · ${lab["conductor.tier"]}`
      : ((p.program?.agent || p.program?.shell) && p.program.name) || p.title || p.program?.name || "shell";
'@
    if (-not $js.Contains($old)) { Say "  FAILED   Herdr's pane header changed; labels not installed (workers still work)." Red }
    else { Set-Content $mod $js.Replace($old, $new.TrimEnd()) -Encoding utf8; Say "  ok       pane header mod: conductor-pane" Green }
  } else { Say "  ok       pane header mod: conductor-pane (already)" Green }
  $lay = Join-Path $app 'layouts/conductor.json'
  if (-not (Test-Path $lay)) { herdr-app do layout.clone (ConvertTo-Json -Compress @{ name = $st.layout; as = 'conductor' }) | Out-Null }
  $lj = Get-Content $lay -Raw
  $lj2 = $lj -replace '"mod":\s*"pane"', '"mod": "conductor-pane"'
  if ($lj2 -ne $lj) { Set-Content $lay $lj2 -Encoding utf8 }
  herdr-app do layout.switch --name conductor | Out-Null
  $orig = if ($st.layout -eq 'conductor') { 'main' } else { $st.layout }
  Say "  ok       layout 'conductor' active (undo anytime: herdr-app do layout.switch --name $orig)" Green
}

Say "`n== Self-test" Cyan
pwsh -NoProfile -File (Join-Path $PSScriptRoot 'spawn.ps1') -SelfTest

Say "`nDone. Open the Herdr app, start Claude in your project folder and type:  /conductor build <something>" Cyan
if ($missing) { Say "Still missing (optional workers): $($missing -join ', ')" Yellow }
