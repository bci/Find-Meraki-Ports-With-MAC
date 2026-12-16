<#
.SYNOPSIS
    Tests the Meraki /devices/{serial}/switch/liveTools/clients endpoint.
    This is an Early Access API - may 404 if not enabled for your org.

.DESCRIPTION
    Developer probe, not part of the build. It loads MERAKI_API_KEY and
    MERAKI_BASE_URL from a .env file next to this script (not from
    ~/.env.find-mac), POSTs a live-tools clients job for one switch, prints the
    raw response, then polls the job every 2 seconds and prints the result as
    JSON. It calls the real Meraki API with the configured key.

    The job ID field name was unknown when this was written, so it tries
    clientsId, id and jobId in turn.

.PARAMETER Serial
    Switch serial number (e.g. Q2XX-XXXX-XXXX). Prompts if not supplied.
    Note: the parameter has a hard-coded default serial, so the prompt only
    appears when an empty string is passed explicitly (-Serial '').

.PARAMETER MaxPoll
    Maximum number of 2-second poll attempts (default: 10).

.EXAMPLE
    .\test-live-clients.ps1 -Serial Q2HP-XXXX-XXXX

.INPUTS
    None. This script does not accept pipeline input.

.OUTPUTS
    System.String. JSON text of the create response and of the final poll
    response.

.NOTES
    Requires PowerShell 7+ (uses the ?? operator). Exit codes: 0 on a
    completed job or when no job ID is returned; 1 when the key is missing,
    the create call fails or the job reports "failed". A poll timeout ends
    without an explicit exit code.
#>
param(
    [string]$Serial = "Q2DY-HRFF-L8UJ",
    [int]$MaxPoll = 10
)

# ---------------------------------------------------------------------------
# Load .env
# ---------------------------------------------------------------------------
$envFile = if ($env:HOMEDRIVE) { Join-Path "$env:HOMEDRIVE\" ".env\meraki-ports-with-mac.env" }
           else { Join-Path $HOME ".env/meraki-ports-with-mac.env" }
if (Test-Path $envFile) {
    Get-Content $envFile | Where-Object { $_ -match '^\s*[^#]\S+=\S' } | ForEach-Object {
        $key, $val = $_ -split '=', 2
        $val = $val -replace "^'|'$", ''   # strip single quotes
        [System.Environment]::SetEnvironmentVariable($key.Trim(), $val.Trim())
    }
}

$apiKey  = $env:MERAKI_API_KEY
$baseUrl = if ($env:MERAKI_BASE_URL) { $env:MERAKI_BASE_URL } else { "https://api.meraki.com/api/v1" }

if (-not $apiKey) {
    Write-Error "MERAKI_API_KEY not set (check $envFile)"
    exit 1
}

if (-not $Serial) {
    $Serial = Read-Host "Switch serial number"
}

$headers = @{
    "X-Cisco-Meraki-API-Key" = $apiKey
    "Content-Type"           = "application/json"
}

# ---------------------------------------------------------------------------
# Step 1 - Create job
# ---------------------------------------------------------------------------
$createUrl = "$baseUrl/devices/$Serial/switch/liveTools/clients"
Write-Host "`nPOST $createUrl" -ForegroundColor Cyan

try {
    $create = Invoke-RestMethod -Uri $createUrl -Method POST -Headers $headers -Body "{}" -ErrorAction Stop
} catch {
    $status = $_.Exception.Response.StatusCode.value__
    Write-Host "FAILED ($status): $_" -ForegroundColor Red
    if ($status -eq 404) {
        Write-Host "404 = endpoint not available on this org (Early Access not enabled, or unsupported firmware)." -ForegroundColor Yellow
    }
    exit 1
}

Write-Host "Response:" -ForegroundColor Green
$create | ConvertTo-Json -Depth 5

# Try to extract a job ID - key name unknown until we see a real response
$jobId = $create.clientsId ?? $create.id ?? $create.jobId ?? $null
if (-not $jobId) {
    Write-Host "`nNo job ID found in response - cannot poll. Raw response above." -ForegroundColor Yellow
    exit 0
}

Write-Host "`nJob ID: $jobId" -ForegroundColor Cyan

# ---------------------------------------------------------------------------
# Step 2 - Poll for results
# ---------------------------------------------------------------------------
$pollUrl = "$baseUrl/devices/$Serial/switch/liveTools/clients/$jobId"
for ($i = 1; $i -le $MaxPoll; $i++) {
    Start-Sleep -Seconds 2
    Write-Host "Poll $i/$MaxPoll ..." -ForegroundColor DarkGray

    try {
        $result = Invoke-RestMethod -Uri $pollUrl -Method GET -Headers $headers -ErrorAction Stop
    } catch {
        Write-Host "Poll error: $_" -ForegroundColor Red
        break
    }

    $st = $result.status
    Write-Host "  status: $st"

    if ($st -eq "complete") {
        Write-Host "`nResults:" -ForegroundColor Green
        $result | ConvertTo-Json -Depth 10
        exit 0
    } elseif ($st -eq "failed") {
        Write-Host "Job failed." -ForegroundColor Red
        $result | ConvertTo-Json -Depth 5
        exit 1
    }
}

Write-Host "`nTimed out after $MaxPoll polls. Last response:" -ForegroundColor Yellow
$result | ConvertTo-Json -Depth 5
