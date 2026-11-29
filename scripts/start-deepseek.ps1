param([switch]$ChangeKey)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$state = Join-Path $project '.local-tools\daynote-local'
$launcher = Join-Path $state 'start-daynote.ps1'
$keyFile = Join-Path $state 'deepseek-api-key.dpapi'
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) {
    throw 'The local Daynote launcher was not found. See the local setup in README.md.'
}

$oldKey = [Environment]::GetEnvironmentVariable('DEEPSEEK_API_KEY', 'Process')
$oldProvider = [Environment]::GetEnvironmentVariable('JOURNAL_AI_PROVIDER', 'Process')
$model = if ($env:DEEPSEEK_MODEL) { $env:DEEPSEEK_MODEL.Trim() } else { 'deepseek-flash' }
$key = if ($oldKey) { $oldKey.Trim() } else { '' }
if (-not $ChangeKey -and -not $key -and (Test-Path -LiteralPath $keyFile -PathType Leaf)) {
    $saved = (Get-Content -LiteralPath $keyFile -Raw).Trim() | ConvertTo-SecureString
    $key = [System.Net.NetworkCredential]::new('', $saved).Password
}

if ($ChangeKey -or -not $key) {
    $entered = Read-Host 'DeepSeek API key' -AsSecureString
    $key = [System.Net.NetworkCredential]::new('', $entered).Password.Trim()
    if (-not $key) { throw 'No DeepSeek API key was entered.' }
    try {
        $models = Invoke-RestMethod -Uri 'https://api.deepseek.com/models' `
            -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 15 -MaximumRedirection 0
    } catch {
        $status = $_.Exception.Response.StatusCode
        if ($status -and [int]$status -in 401, 403) {
            throw 'DeepSeek rejected the API key. Check it in the DeepSeek API console.'
        }
        throw 'Could not reach the DeepSeek model list. Check the connection and try again.'
    }
    if ($model -notin @($models.data.id)) { throw "DeepSeek did not list the configured model: $model" }
    $secret = ConvertTo-SecureString -String $key -AsPlainText -Force
    $secret | ConvertFrom-SecureString | Set-Content -LiteralPath $keyFile -Encoding ascii
    Write-Host 'DeepSeek API key verified and saved for the current Windows user.'
}

try {
    $env:JOURNAL_AI_PROVIDER = 'deepseek'
    $env:DEEPSEEK_API_KEY = $key
    Write-Host "Starting Daynote with DeepSeek ($model)."
    & $launcher
} finally {
    [Environment]::SetEnvironmentVariable('DEEPSEEK_API_KEY', $oldKey, 'Process')
    [Environment]::SetEnvironmentVariable('JOURNAL_AI_PROVIDER', $oldProvider, 'Process')
}
