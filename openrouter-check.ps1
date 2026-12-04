# openrouter-check.ps1 - prints this OpenRouter account's free-model daily limit. Never prints the key.
# Key from $env:OPENROUTER_API_KEY, else ~/.config/conductor/openrouter.key.
# openrouter-check.ps1 -SetKey   asks for the key (hidden input), saves it readable by you only, then checks.
# 50/day = no credits bought; 1000/day = at least 10 credits bought once (free models still cost nothing).
param([switch]$SetKey)
$f = Join-Path $HOME '.config/conductor/openrouter.key'
if ($SetKey) {
  # Easiest: copy the key first, then run this. Falls back to a hidden prompt.
  Add-Type -AssemblyName System.Windows.Forms
  $clip = ([Windows.Forms.Clipboard]::GetText()).Trim()
  if ($clip -match '^sk-or-\S+$') { $plain = $clip; [Windows.Forms.Clipboard]::Clear(); 'using the key from your clipboard (clipboard cleared)' }
  else {
    $sec = Read-Host 'No key on the clipboard. Paste your OpenRouter key (right-click pastes; input is hidden; Enter to cancel)' -AsSecureString
    $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)).Trim()
  }
  if (-not $plain) { 'cancelled: nothing saved'; exit 1 }
  if ($plain -notmatch '^sk-or-') { "that doesn't look like an OpenRouter key (they start with sk-or-): nothing saved"; exit 1 }
  New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
  [IO.File]::WriteAllText($f, $plain, (New-Object Text.UTF8Encoding $false))
  icacls $f /inheritance:r /grant:r "$($env:USERNAME):F" | Out-Null  # readable by you only
  "saved to $f"
}
$key = if ($env:OPENROUTER_API_KEY) { $env:OPENROUTER_API_KEY } elseif (Test-Path $f) { ([IO.File]::ReadAllText($f)).Trim() }
if (-not $key) { 'openrouter: no key saved -> assume 50 free requests/day (run setup.ps1 to add one)'; exit }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
try { $d = (Invoke-RestMethod -Uri 'https://openrouter.ai/api/v1/key' -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 15).data }
catch {
  if ($_.Exception.Message -match '401') { 'openrouter: the saved key was rejected (deleted or mistyped?). Copy a valid key and run: openrouter-check.ps1 -SetKey'; exit 1 }
  "openrouter: check failed ($($_.Exception.Message)) -> assume 50 free requests/day"; exit
}
$q = $d.free_model_daily_requests
if ($q.limit) { "openrouter: $($q.limit) free requests/day, $($q.remaining) left today (UTC)" }
else { 'openrouter: limit not reported -> assume 50 free requests/day' }
