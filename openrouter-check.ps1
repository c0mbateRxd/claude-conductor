# openrouter-check.ps1 - prints this OpenRouter account's free-model daily limit. Never prints the key.
# Key from $env:OPENROUTER_API_KEY, else ~/.config/conductor/openrouter.key (setup.ps1 offers to save it).
# 50/day = no credits bought; 1000/day = at least 10 credits bought once (free models still cost nothing).
$f = Join-Path $HOME '.config/conductor/openrouter.key'
$key = if ($env:OPENROUTER_API_KEY) { $env:OPENROUTER_API_KEY } elseif (Test-Path $f) { ([IO.File]::ReadAllText($f)).Trim() }
if (-not $key) { 'openrouter: no key saved -> assume 50 free requests/day (run setup.ps1 to add one)'; exit }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
try { $d = (Invoke-RestMethod -Uri 'https://openrouter.ai/api/v1/key' -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 15).data }
catch { "openrouter: check failed ($($_.Exception.Message)) -> assume 50 free requests/day"; exit }
$q = $d.free_model_daily_requests
if ($q.limit) { "openrouter: $($q.limit) free requests/day, $($q.remaining) left today (UTC)" }
else { 'openrouter: limit not reported -> assume 50 free requests/day' }
