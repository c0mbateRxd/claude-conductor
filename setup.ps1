# setup.ps1 - installs and sets up everything the conductor skill needs. Safe to re-run.
# Runs on Windows PowerShell 5.1, PowerShell 7 on Windows and pwsh on Linux. No Node.js or npm needed.
# From cmd: powershell -NoProfile -ExecutionPolicy Bypass -File "%USERPROFILE%\.claude\skills\conductor\setup.ps1"
param(
  [string]$ZenConsent = '',    # yes|no: answer the OpenCode Zen consent question without a prompt
  [string]$AllowTraining = ''  # yes|no: opt in to free models that may train on code
)
$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Utf8 = New-Object Text.UTF8Encoding $false  # files are written without a BOM
$Context7 = 'https://mcp.context7.com/mcp'  # up-to-date library docs for workers (agy, OpenCode; Claude workers get worker-mcp.json). Never added to Opus.
$Windows = $PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows  # $IsWindows only exists in PowerShell 6+
. (Join-Path $PSScriptRoot 'scripts/platform.ps1')
function Say($m, $c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Has($cmd) { [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }
function Read-Text($p) { [IO.File]::ReadAllText($p) }
function Write-Text($p, $t) { [IO.File]::WriteAllText($p, $t, $Utf8) }
function Read-Consent($path) {
  if (Test-Path -LiteralPath $path) {
    try {
      $c = (Read-Text $path) | ConvertFrom-Json -ErrorAction Stop
      if ($c -is [Management.Automation.PSCustomObject]) { return $c }
    } catch { }
  }
  [pscustomobject]@{}
}
# OpenCode Zen consent, required before any code goes to its two free models (roster.ps1 reads this file).
function Write-ZenConsent($allowed) {
  $dir = Join-Path $HOME '.config/conductor'
  New-Item -ItemType Directory -Force $dir | Out-Null
  $cf = Join-Path $dir 'consent.json'
  $c = Read-Consent $cf
  $c | Add-Member -Force -NotePropertyName 'opencode-zen' -NotePropertyValue ([pscustomobject]@{ allowed = [bool]$allowed; at = (Get-Date).ToUniversalTime().ToString('o') })
  Write-JsonAtomic $cf $c
}
# When on, free models that may train on your code (zen-mimo, OpenRouter) may read it as researchers and zen-mimo may take small coding overflow; it also counts as Zen consent; .conductor/private still wins.
function Write-AllowTraining($allowed) {
  $dir = Join-Path $HOME '.config/conductor'
  New-Item -ItemType Directory -Force $dir | Out-Null
  $cf = Join-Path $dir 'consent.json'
  $c = Read-Consent $cf
  $c | Add-Member -Force -NotePropertyName 'allow_training' -NotePropertyValue ([bool]$allowed)
  $c | Add-Member -Force -NotePropertyName 'allow_training_at' -NotePropertyValue ((Get-Date).ToUniversalTime().ToString('o'))
  Write-JsonAtomic $cf $c
}
if ($ZenConsent -and $ZenConsent -notin @('yes', 'no')) { Say '-ZenConsent must be yes or no.' Red; exit 1 }
if ($AllowTraining -and $AllowTraining -notin @('yes', 'no')) { Say '-AllowTraining must be yes or no.' Red; exit 1 }

# Installers change PATH in the registry; reload it so later steps find the new tools.
function Update-Path {
  if (-not $Windows) { return }
  $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
  foreach ($d in "$HOME\.local\bin", "$env:LOCALAPPDATA\Programs\opencode") { if ((Test-Path $d) -and ($env:Path -split ';') -notcontains $d) { $env:Path += ";$d" } }
}
# Append to the user PATH, keeping its %VARIABLES% unexpanded.
function Add-UserPath($dir) {
  if (-not $Windows) { return }
  $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
  $raw = [string]$k.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
  if (($raw -split ';') -notcontains $dir) { $k.SetValue('Path', (@($raw.TrimEnd(';'), $dir) | Where-Object { $_ }) -join ';', 'ExpandString') }
  $k.Close()
  [Environment]::SetEnvironmentVariable('CONDUCTOR_SETUP', '1', 'User'); [Environment]::SetEnvironmentVariable('CONDUCTOR_SETUP', $null, 'User')  # tells Windows PATH changed
}
# Playwright MCP (browser tools for workers) is optional: it needs Node.js 20+ (npx) and Edge or Chrome.
function Get-Browser {
  if (-not $Windows) { return }
  foreach ($b in @(@('msedge', "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"), @('msedge', "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"), @('msedge', "$env:LOCALAPPDATA\Microsoft\Edge\Application\msedge.exe"),
                   @('chrome', "$env:ProgramFiles\Google\Chrome\Application\chrome.exe"), @('chrome', "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe"), @('chrome', "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"))) {
    if (Test-Path $b[1]) { return $b }
  }
}
$Browser = Get-Browser
$Playwright = if ((Has 'npx') -and $Browser) { @('@playwright/mcp@latest', '--browser', $Browser[0], '--executable-path', $Browser[1], '--headless', '--isolated') }
function Get-File($url, $out) { curl.exe -fsSL -o $out $url; $LASTEXITCODE -eq 0 }
function Install-Cmd($url) {
  if (-not $Windows) { return }
  $f = Join-Path $env:TEMP 'conductor-install.cmd'; if (Get-File $url $f) { & $f; Remove-Item $f -ErrorAction SilentlyContinue }
}
# OpenCode's official standalone build (no Node/npm): unzip opencode.exe and put it on PATH.
function Install-OpenCode {
  if (-not $Windows) { return }
  $dir = Join-Path $env:LOCALAPPDATA 'Programs\opencode'; $zip = Join-Path $env:TEMP 'opencode.zip'
  $builds = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { @('arm64') } else { @('x64', 'x64-baseline') }  # baseline: older CPUs
  foreach ($b in $builds) {
    if (-not (Get-File "https://opencode.ai/update/api/latest/cli/opencode/opencode-windows-$b.zip" $zip)) { continue }
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($zip, $dir); Remove-Item $zip
    if (& (Join-Path $dir 'opencode.exe') --version 2>$null) { Add-UserPath $dir; return }
  }
}

Say "`n== 1/7 Tools (Windows: installs whatever is missing; Linux: checks and prints install hints)" Cyan
Update-Path
$missing = @()
if (-not $Windows) {
  # Linux: install nothing, print hints. Required: pwsh, herdr-app, git, hc; the rest are optional.
  $hints = [ordered]@{
    'pwsh'      = 'https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-linux'
    'herdr-app' = 'https://herdr.dev/download'
    'git'       = 'your package manager, for example: sudo apt install git'
    'opencode'  = 'https://opencode.ai/docs/'
    'agy'       = 'https://antigravity.google/cli'
  }
  foreach ($t in $hints.Keys) {
    if (Has $t) { Say "  ok       $t" Green; continue }
    Say "  MISSING  $t - install: $($hints[$t])" Yellow; $missing += $t
  }
  if (-not (Has 'claude')) { Say "  MISSING  claude - install Claude Code from curl -fsSL https://claude.ai/install.sh | bash" Yellow; $missing += 'claude' }
  if (-not (Has 'hc')) { $missing += 'hc' }
  if ($missing | Where-Object { $_ -in 'claude', 'herdr-app', 'git', 'pwsh', 'hc' }) { Say "`nClaude Code, Herdr, git, pwsh and hc are required. Install them, then run setup again." Red; exit 1 }
}
else {
  $tools = [ordered]@{
    'herdr-app' = { & (Get-PwshExe) -NoProfile -ExecutionPolicy Bypass -Command 'irm https://releases.herdr.dev/app/install.ps1 | iex' }  # Herdr's official installer
    'git'       = { if (Has 'winget') { winget install --id Git.Git -e --silent --accept-package-agreements --accept-source-agreements } else { Say '           winget missing: install Git from https://git-scm.com/download/win' Yellow } }
    'claude'    = { Install-Cmd 'https://claude.ai/install.cmd' }
    'agy'       = { Install-Cmd 'https://antigravity.google/cli/install.cmd' }
    'opencode'  = { Install-OpenCode }
  }
  foreach ($t in $tools.Keys) {
    if (Has $t) { Say "  ok       $t" Green; continue }
    Say "  install  $t ..." Yellow
    & $tools[$t]; Update-Path
    if (Has $t) { Say "  ok       $t (installed)" Green } else { Say "  FAILED   $t" Red; $missing += $t }
  }
  if (-not (Has 'hc')) { $missing += 'hc' }
  if ($missing | Where-Object { $_ -in 'claude', 'herdr-app', 'hc' }) { Say "`nClaude Code and the Herdr app are required. Fix the errors above, open a NEW cmd window and run setup again." Red; exit 1 }
}

Say "`n== 2/7 Claude Code plugins (ponytail, unslop, elephant-goldfish, humanizer, crafting-effective-readmes)" Cyan
$plugins = @(
  @{ repo = 'DietrichGebert/ponytail'; id = 'ponytail@ponytail' },
  @{ repo = 'heydamir/unslop'; id = 'unslop@heydamir' },
  @{ repo = 'google/elephant-goldfish-model'; id = 'egm@egm' },
  @{ repo = 'blader/humanizer'; id = 'humanizer@humanizer' },
  @{ repo = 'softaworks/agent-toolkit'; id = 'crafting-effective-readmes@agent-toolkit' }
)
# Newest cached copy of a Claude plugin's skill folder ($Sub = path inside the version folder; '' = the version folder).
function Get-PluginSkillDir($Cache, $Sub) {
  Get-ChildItem (Join-Path $HOME ".claude/plugins/cache/$Cache") -Directory -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | ForEach-Object { if ($Sub) { Join-Path $_.FullName $Sub } else { $_.FullName } } |
    Where-Object { Test-Path (Join-Path $_ 'SKILL.md') } | Select-Object -First 1
}
$installed = (claude plugin list 2>&1 | Out-String)
foreach ($p in $plugins) {
  if ($installed -match [regex]::Escape($p.id)) { Say "  ok       $($p.id) (already installed)" Green; continue }
  claude plugin marketplace add $p.repo 2>&1 | Out-Null
  $out = claude plugin install $p.id 2>&1 | Out-String
  if ($LASTEXITCODE -eq 0) { Say "  added    $($p.id)" Green } else { Say "  FAILED   $($p.id): $($out.Trim())" Red }
}

Say "`n== 3/7 agy: same plugins (imported from Claude Code) + Context7 docs + Playwright browser (optional)" Cyan
if (Has 'agy') {
  $out = agy plugin import claude 2>&1 | Out-String
  $lines = @($out -split "`n" | Where-Object { $_ -match '\[(ok|skip)\]' })
  if ($lines) { $lines | ForEach-Object { Say "  $($_.Trim())" Green } } else { Say "  not yet: log in to agy (run: agy), then run setup again" Yellow }
  # crafting-effective-readmes ships without a plugin.json, so agy's import skips it: wrap it in a minimal one.
  $cer = Get-PluginSkillDir 'agent-toolkit/crafting-effective-readmes' 'skills/crafting-effective-readmes'
  if ($lines -and $cer -and -not ((agy plugin list 2>&1 | Out-String) -match 'crafting-effective-readmes')) {
    $wrap = Join-Path ([IO.Path]::GetTempPath()) 'conductor-cer/crafting-effective-readmes'
    Remove-Item (Split-Path $wrap) -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force (Join-Path $wrap 'skills') | Out-Null
    Copy-Item $cer (Join-Path $wrap 'skills') -Recurse -Force
    Write-Text (Join-Path $wrap 'plugin.json') '{ "name": "crafting-effective-readmes", "description": "Use when writing or improving README files.", "license": "MIT" }'
    agy plugin install $wrap 2>&1 | Out-Null
    Say "  added    crafting-effective-readmes" Green
  }
  if ((agy mcp list 2>&1 | Out-String) -match 'context7') { Say "  ok       context7 (already)" Green }
  else { agy mcp add context7 $Context7 2>&1 | Out-Null; Say "  added    context7" Green }
  if (-not $Playwright) { Say "  skipped  playwright browser tools (optional: needs Node.js 20+ and Edge or Chrome)" Yellow }
  elseif ((agy mcp list 2>&1 | Out-String) -match 'playwright') { Say "  ok       playwright (already)" Green }
  else { agy mcp add playwright npx -- @Playwright 2>&1 | Out-Null; Say "  added    playwright ($($Browser[0]), headless)" Green }
} else { Say "  skipped (agy not installed)" Yellow }

Say "`n== 4/7 OpenCode: ponytail plugin + unslop, humanizer, README skills + Context7 docs" Cyan
if (Has 'opencode') {
  $cfg = Join-Path $HOME '.config/opencode/opencode.json'
  if ((Test-Path $cfg) -and ((Read-Text $cfg) -match 'dietrichgebert/ponytail')) { Say "  ok       ponytail (already in opencode.json)" Green }
  else { opencode plugin add '@dietrichgebert/ponytail' 2>&1 | Out-Null; Say "  added    ponytail" Green }
  if ((Test-Path $cfg) -and ((Read-Text $cfg) -match 'context7')) { Say "  ok       context7 (already)" Green }
  else { opencode mcp add context7 --url $Context7 --global 2>&1 | Out-Null; Say "  added    context7" Green }
  # No Playwright here: OpenCode's background service starts it per worker folder and never stops it
  # (leaked browsers, locked worktrees). Browser tasks go to agy. Remove it if an older setup added it.
  if ((Test-Path $cfg) -and ((Read-Text $cfg) -match 'playwright')) {
    $j = Read-Text $cfg | ConvertFrom-Json
    foreach ($m in @($j.mcp, $j.mcp.servers)) { if ($m -and $m.playwright) { $m.PSObject.Properties.Remove('playwright'); Write-Text $cfg ($j | ConvertTo-Json -Depth 20); Say "  removed  playwright (browser tasks go to agy)" Green } }
  }
  # OpenCode reads ~/.config/opencode/skills; copy skills from Claude's plugin cache.
  $dst = Join-Path $HOME '.config/opencode/skills'
  foreach ($k in @(
      @{ name = 'unslop'; cache = 'heydamir/unslop'; sub = 'skills/unslop' },
      @{ name = 'crafting-effective-readmes'; cache = 'agent-toolkit/crafting-effective-readmes'; sub = 'skills/crafting-effective-readmes' },
      @{ name = 'humanizer'; cache = 'humanizer/humanizer'; sub = '' })) {
    $src = Get-PluginSkillDir $k.cache $k.sub
    if (-not $src) { Say "  skipped  $($k.name) (not found in Claude's plugin cache)" Yellow; continue }
    $to = Join-Path $dst $k.name
    New-Item -ItemType Directory -Force $to | Out-Null
    # humanizer's skill is its repo root: copy only SKILL.md so its AGENTS.md and repo files stay out.
    if ($k.sub) { Copy-Item (Join-Path $src '*') $to -Recurse -Force } else { Copy-Item (Join-Path $src 'SKILL.md') $to -Force }
    Say "  ok       $($k.name) skill -> $to" Green
  }
  # Consent to send project code to OpenCode Zen's two free models (roster.ps1 refuses them without it).
  $cf = Join-Path $HOME '.config/conductor/consent.json'
  $cz = $null
  if (Test-Path $cf) { try { $cz = (Read-Text $cf) | ConvertFrom-Json -ErrorAction Stop } catch { } }
  if ($ZenConsent) {  # an explicit answer always wins, so -ZenConsent no can revoke an earlier yes
    Write-ZenConsent ($ZenConsent -eq 'yes')
    Say "  set      OpenCode Zen consent: $ZenConsent" Green
  }
  elseif ($cz -and $cz.'opencode-zen') {
    Say "  ok       OpenCode Zen consent: $(if ($cz.'opencode-zen'.allowed) { 'allowed' } else { 'not allowed' }) (change with -ZenConsent yes|no)" Green
  }
  elseif ([Console]::IsInputRedirected) {
    Say "  skipped  OpenCode Zen consent (run setup with -ZenConsent yes|no)" Yellow
  }
  else {
    Say "  OpenCode Zen's free models deepseek-v4.1-flash-free and hy4-flash-free are documented as zero-retention, no training (opencode.ai/docs/console/models)."
    Say "  OpenCode's terms let it use content from unpaid accounts to improve its own service. Allow conductor to send project code to these two models? (y/N)"
    $yes = [bool]((Read-Host '  >') -match '^(y|yes)$')
    Write-ZenConsent $yes
    Say "  set      OpenCode Zen consent: $(if ($yes) { 'yes' } else { 'no' })" Green
  }
} else { Say "  skipped (opencode not installed)" Yellow }
$cfAt = Join-Path $HOME '.config/conductor/consent.json'
if ($AllowTraining) {
  Write-AllowTraining ($AllowTraining -eq 'yes')
  Say "  set      allow training: $AllowTraining" Green
}
else {
  $cat = Read-Consent $cfAt
  if ($cat.allow_training -eq $true) {
    Say '  ok       allow training: on (free models that may train may read code; change with -AllowTraining yes|no)' Green
  }
  else {
    Say '  ok       allow training: off (free models that may train never see your code; change with -AllowTraining yes|no)' Green
  }
}

Say "`n== 5/7 Claude settings: subagents never run on Opus + plan usage for the status bar" Cyan
$sp = Join-Path $HOME '.claude/settings.json'
$s = $null
if (-not (Test-Path $sp)) { $s = [pscustomobject]@{} }
else { try { $s = (Read-Text $sp) | ConvertFrom-Json -ErrorAction Stop } catch { } }
# A local command, no model and no tokens: it saves the plan usage Claude Code hands it, prints nothing.
$statusCmd = 'mkdir -p ~/.config/conductor && cat > ~/.config/conductor/claude-status.json'
if ($s -isnot [Management.Automation.PSCustomObject]) {
  # Never overwrite a settings file we couldn't parse.
  Say "  SKIPPED  $sp isn't valid JSON. Add this by hand inside it:" Yellow
  Say '           "env": { "CLAUDE_CODE_SUBAGENT_MODEL": "sonnet", "CLAUDE_CODE_SUBAGENT_MODEL_FORCE": "1" }' Yellow
}
else {
  $changed = $false
  if ($s.env.CLAUDE_CODE_SUBAGENT_MODEL -eq 'sonnet' -and $s.env.CLAUDE_CODE_SUBAGENT_MODEL_FORCE -eq '1') { Say "  ok       subagents on sonnet (already)" Green }
  else {
    if ($s.env -isnot [Management.Automation.PSCustomObject]) { $s | Add-Member -Force env ([pscustomobject]@{}) }
    $s.env | Add-Member -Force CLAUDE_CODE_SUBAGENT_MODEL 'sonnet'
    $s.env | Add-Member -Force CLAUDE_CODE_SUBAGENT_MODEL_FORCE '1'
    $changed = $true; Say "  set      subagents on sonnet" Green
  }
  if ($s.statusLine.command -eq $statusCmd) { Say "  ok       Claude usage for the status bar (already)" Green }
  elseif ($s.statusLine) { Say "  skipped  Claude usage gauge: you already have a status line (kept as is)" Yellow }
  else { $s | Add-Member -Force statusLine ([pscustomobject]@{ type = 'command'; command = $statusCmd }); $changed = $true; Say "  set      Claude usage for the status bar (local, no tokens)" Green }
  if ($changed) {
    New-Item -ItemType Directory -Force (Split-Path $sp) | Out-Null
    if (Test-Path $sp) { Copy-Item $sp "$sp.bak" -Force; Say "           backup: $sp.bak" Gray }
    Write-Text $sp ($s | ConvertTo-Json -Depth 50)
  }
}

Say "`n== 6/7 Herdr: pane labels (worker name and tier) + conductor status bar" Cyan
$app = Join-Path $HOME '.config/herdr-app'
$st = $null; try { $st = herdr-app status 2>$null | Out-String | ConvertFrom-Json -ErrorAction Stop } catch { }
if (-not $st.layout) { Say "  not yet: open the Herdr app, then run setup again" Yellow }
else {
  # Herdr's shipped mods/layouts are read-only: clone the pane header and the current layout, then point one at the other.
  $mod = Join-Path $app 'mods/conductor-pane/main.js'
  if (-not (Test-Path $mod)) { herdr-app do mod.clone --name pane --as conductor-pane | Out-Null }
  $js = Read-Text $mod
  if ($js -notmatch 'conductor\.tier') {
    $js = $js.Replace('import { panes, props, run, theme, home, layout } from "herdr";', 'import { panes, props, run, theme, home, layout, terminals } from "herdr";')
    $old = '    const name = ((p.program?.agent || p.program?.shell) && p.program.name) || p.title || p.program?.name || "shell";'
    $new = @'
    // conductor: label workers "<name> \u00b7 <tier>" and the orchestrator "opus \u00b7 orchestrator".
    const term = p.terminal ? terminals().find((x) => x.address === p.terminal) : null;
    const lab = term?.labels || {};
    const name = lab["conductor.role"] === "orchestrator" ? "opus \u00b7 orchestrator"
      : lab["conductor.tier"] ? `${term.name || p.terminal} \u00b7 ${lab["conductor.tier"]}`
      : ((p.program?.agent || p.program?.shell) && p.program.name) || p.title || p.program?.name || "shell";
'@
    if (-not $js.Contains($old)) { Say "  FAILED   Herdr's pane header changed; labels not installed (workers still work)." Red }
    else { Write-Text $mod $js.Replace($old, $new.TrimEnd()); Say "  ok       pane header mod: conductor-pane" Green }
  } else { Say "  ok       pane header mod: conductor-pane (already)" Green }
  $lay = Join-Path $app 'layouts/conductor.json'
  if (-not (Test-Path $lay)) { herdr-app do layout.clone --name $st.layout --as conductor | Out-Null }
  $lj = Read-Text $lay
  $lj2 = $lj -replace '"mod":\s*"pane"', '"mod": "conductor-pane"'
  if ($lj2 -ne $lj) { Write-Text $lay $lj2 }
  herdr-app do layout.switch --name conductor | Out-Null
  # Status bar (workers per tab, agy quota, OpenRouter left). Copied after the switch so it docks into the conductor layout.
  $sm = Join-Path $app 'mods/conductor-status'; New-Item -ItemType Directory -Force $sm | Out-Null
  Copy-Item (Join-Path $PSScriptRoot 'herdr/conductor-status/*') $sm -Force
  Say "  ok       status bar mod: conductor-status" Green
  $orig = if ($st.layout -eq 'conductor') { 'main' } else { $st.layout }
  Say "  ok       layout 'conductor' active (undo anytime: herdr-app do layout.switch --name $orig)" Green
}

Say "`n== 7/7 OpenRouter free limit (optional: 50/day, or 1000/day once 10 credits were bought)" Cyan
$kf = Join-Path $HOME '.config/conductor/openrouter.key'
if (-not (Test-Path $kf) -and -not $env:OPENROUTER_API_KEY -and -not [Console]::IsInputRedirected) {
  Say '  Paste your OpenRouter key so conductor can check your daily free limit (Enter to skip):'
  & (Get-PwshExe) -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'scripts/openrouter-check.ps1') -SetKey | ForEach-Object { Say "  $_" Green }
}
else {
  & (Get-PwshExe) -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'scripts/openrouter-check.ps1') | ForEach-Object { Say "  $_" Green }
}
Say '  tip      set your OpenRouter key''s credit limit to $0 on openrouter.ai (Settings > Keys) so paid calls are impossible.' Gray

Say "`n== Self-test" Cyan
& (Get-PwshExe) -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'scripts/spawn.ps1') -SelfTest

if ($missing) { Say "`nNot installed: $($missing -join ', '). Fix the errors above and run setup again." Yellow }
Say "`nNext: log in once to claude and agy if you haven't, open the Herdr app, and run this setup again." Cyan
Say "Then start claude in your project folder inside Herdr and type:  /conductor build <something>" Cyan
