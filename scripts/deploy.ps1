<#
.SYNOPSIS
    Deploys the OpenClaw infrastructure to Azure.

.DESCRIPTION
    Two-phase deployment orchestration:
      Phase 1 (Foundation): Deploys all infrastructure except the Container App
        (VNet, ACR, Key Vault, Storage, CAE, Entra App, DNS, etc.)
      Phase 2 (Application): Imports the container image into ACR, then deploys
        the Container App with its role assignments.

    This avoids the chicken-and-egg problem where the Container App needs an image
    that doesn't exist in ACR yet.

    Prerequisites:
      - Azure CLI installed and logged in
      - Bicep CLI installed (comes with Azure CLI)
      - User-Assigned MI created via bootstrap.ps1 and its resource ID in the .bicepparam file

.PARAMETER Environment
    Target environment (dev or prod). Default: dev

.PARAMETER Location
    Azure region. Default: westeurope

.PARAMETER SourceImage
    Source container image to import into ACR (e.g. ghcr.io/openclaw/openclaw:latest).
    Required on first deployment. If omitted, image import is skipped (assumes image already in ACR).

.EXAMPLE
    # ── OpenClaw ──────────────────────────────────────────────────────────────

    # First deployment — OpenClaw (North Europe, custom RG)
    .\deploy.ps1 -Environment dev -SourceImage "ghcr.io/openclaw/openclaw:latest" -Location northeurope -ResourceGroupName "rg-openclaw-dev"

    # Subsequent deployments — infrastructure already exists, image already in ACR
    .\deploy.ps1 -Environment dev -ResourceGroupName "rg-openclaw-dev"

    # Update to a specific OpenClaw release
    .\deploy.ps1 -Environment dev -SourceImage "ghcr.io/openclaw/openclaw:2026.3.23" -ResourceGroupName "rg-openclaw-dev"

    # ── OpenWebUI (alternative) ────────────────────────────────────────────────

    # First deployment — OpenWebUI
    .\deploy.ps1 -Environment dev -SourceImage "ghcr.io/open-webui/open-webui:latest" -Location northeurope -ResourceGroupName "rg-openwebui-dev"

    # Update to a specific OpenWebUI release
    .\deploy.ps1 -Environment dev -SourceImage "ghcr.io/open-webui/open-webui:0.6.0" -ResourceGroupName "rg-openwebui-dev"
#>

param(
    [Parameter()]
    [ValidateSet('dev', 'prod')]
    [string]$Environment = 'dev',

    [Parameter()]
    [string]$Location = 'westeurope',

    [Parameter()]
    [string]$ResourceGroupName = '',

    [Parameter()]
    [string]$SourceImage = ''
)

$ErrorActionPreference = 'Stop'

if (-not $ResourceGroupName) {
    $ResourceGroupName = "rg-openclaw-$Environment"
}
$FoundationTemplate = Join-Path $PSScriptRoot '..\infra\main.bicep'
$AppTemplate = Join-Path $PSScriptRoot '..\infra\app.bicep'
$ParameterFile = Join-Path $PSScriptRoot "..\infra\environments\$Environment\$Environment.bicepparam"

# ══════════════════════════════════════════════════════
# 1. Pre-flight Checks
# ══════════════════════════════════════════════════════

Write-Host "`n=== Pre-flight Checks ===" -ForegroundColor Cyan

# Azure CLI
$azVersionOutput = az version --output json 2>$null
if (-not $azVersionOutput) {
    Write-Error "Azure CLI is not installed or not in PATH. Install from https://aka.ms/installazurecliwindows"
}
$azVersion = $azVersionOutput | ConvertFrom-Json
Write-Host "  Azure CLI: $($azVersion.'azure-cli')" -ForegroundColor Green

# Bicep
$bicepVersion = az bicep version 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host "  Installing Bicep CLI..." -ForegroundColor Yellow
    az bicep install
    $bicepVersion = az bicep version 2>&1
}
Write-Host "  $bicepVersion" -ForegroundColor Green

# Logged-in account
$account = az account show --output json 2>$null | ConvertFrom-Json
if (-not $account) {
    Write-Error "Not logged in to Azure CLI. Run 'az login' first."
}
Write-Host "  Subscription: $($account.name) ($($account.id))" -ForegroundColor Green
Write-Host "  Tenant: $($account.tenantId)" -ForegroundColor Green

# Parameter file
if (-not (Test-Path $ParameterFile)) {
    Write-Error "Parameter file not found: $ParameterFile"
}
Write-Host "  Parameter file: $ParameterFile" -ForegroundColor Green

# Check for placeholder MI value
$paramContent = Get-Content $ParameterFile -Raw
if ($paramContent -match '<REPLACE-WITH-USER-ASSIGNED-MI-RESOURCE-ID>') {
    Write-Error @"
The entraUserAssignedMiId parameter is still a placeholder in $ParameterFile.
Run scripts/bootstrap.ps1 first to create the Managed Identity, then update the parameter file.
"@
}

# Validate Bicep
Write-Host "`n=== Validating Bicep Templates ===" -ForegroundColor Cyan
az bicep build --file $FoundationTemplate 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Error "Foundation template validation failed. Fix errors above."
}
az bicep build --file $AppTemplate 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Error "App template validation failed. Fix errors above."
}
Write-Host "  Templates are valid." -ForegroundColor Green

# ══════════════════════════════════════════════════════
# 2. Resource Group
# ══════════════════════════════════════════════════════

Write-Host "`n=== Ensuring Resource Group ===" -ForegroundColor Cyan
$rgExists = az group exists --name $ResourceGroupName --output tsv
if ($rgExists -eq "false") {
    Write-Host "  Creating: $ResourceGroupName in $Location" -ForegroundColor Yellow
    az group create `
        --name $ResourceGroupName `
        --location $Location `
        --tags project=openclaw environment=$Environment managedBy=bicep `
        --output none
    Write-Host "  Created." -ForegroundColor Green
} else {
    Write-Host "  Already exists: $ResourceGroupName" -ForegroundColor Green
}

# ══════════════════════════════════════════════════════
# 3. Phase 1 — Foundation (VNet, ACR, KV, Storage, CAE, Entra)
# ══════════════════════════════════════════════════════

Write-Host "`n=== Phase 1: Deploying Foundation ===" -ForegroundColor Cyan
Write-Host "  Template:       $FoundationTemplate"
Write-Host "  Parameters:     $ParameterFile"
Write-Host "  Resource Group: $ResourceGroupName"
Write-Host ""

$deploymentName1 = "openclaw-$Environment-foundation-$(Get-Date -Format 'yyyyMMdd-HHmmss')"

$deployOutput1 = az deployment group create `
    --resource-group $ResourceGroupName `
    --template-file $FoundationTemplate `
    --parameters $ParameterFile `
    --name $deploymentName1 `
    --output json 2>&1

if ($LASTEXITCODE -ne 0) {
    Write-Error "Foundation deployment failed. Fix errors above before continuing.`n$deployOutput1"
}

$deployment1 = $deployOutput1 | ConvertFrom-Json
$foundationOutputs = $deployment1.properties.outputs

Write-Host "  Foundation deployed successfully." -ForegroundColor Green
Write-Host "  ACR:          $($foundationOutputs.containerRegistryLoginServer.value)"
Write-Host "  Key Vault:    $($foundationOutputs.keyVaultName.value)"
Write-Host "  Entra Client: $($foundationOutputs.entraAppClientId.value)"

$acrName = $foundationOutputs.containerRegistryName.value

# ══════════════════════════════════════════════════════
# 4. Import Container Image to ACR
# ══════════════════════════════════════════════════════

if ($SourceImage) {
    Write-Host "`n=== Importing Container Image ===" -ForegroundColor Cyan

    if ($SourceImage -match ':([^:]+)$') {
        $imageTag = $Matches[1]
    } else {
        $imageTag = 'latest'
    }

    Write-Host "  Source: $SourceImage"
    Write-Host "  Target: $acrName.azurecr.io/openclaw:$imageTag"

    az acr import `
        --name $acrName `
        --source $SourceImage `
        --image "openclaw:$imageTag" `
        --force 2>&1

    if ($LASTEXITCODE -ne 0) {
        Write-Error "Image import failed. Fix the issue and re-run the script."
    }
    Write-Host "  Image imported successfully." -ForegroundColor Green
} else {
    Write-Host "`n=== Skipping Image Import ===" -ForegroundColor Yellow
    Write-Host "  No -SourceImage provided. Assuming image already exists in ACR."
}

# ══════════════════════════════════════════════════════
# 5. Phase 2 — Application (Container App + role assignments)
# ══════════════════════════════════════════════════════

Write-Host "`n=== Phase 2: Deploying Container App ===" -ForegroundColor Cyan

$deploymentName2 = "openclaw-$Environment-app-$(Get-Date -Format 'yyyyMMdd-HHmmss')"

# Resolve image tag (from -SourceImage or default)
if (-not $imageTag) { $imageTag = 'latest' }

$deployOutput2 = az deployment group create `
    --resource-group $ResourceGroupName `
    --template-file $AppTemplate `
    --parameters `
        environment=$Environment `
        containerAppEnvironmentId=$($foundationOutputs.containerAppEnvironmentId.value) `
        registryLoginServer=$($foundationOutputs.containerRegistryLoginServer.value) `
        containerAppMiId=$($foundationOutputs.containerAppMiId.value) `
        kvName=$($foundationOutputs.keyVaultName.value) `
        entraClientId=$($foundationOutputs.entraAppClientId.value) `
        imageTag=$imageTag `
    --name $deploymentName2 `
    --output json 2>&1

if ($LASTEXITCODE -ne 0) {
    Write-Error "Application deployment failed. Check errors above.`n$deployOutput2"
}

$deployment2 = $deployOutput2 | ConvertFrom-Json
$appOutputs = $deployment2.properties.outputs

Write-Host "  Container App deployed successfully." -ForegroundColor Green

$containerAppName = $appOutputs.containerAppName.value
$appUrl = "https://$($appOutputs.containerAppFqdn.value)"

# ══════════════════════════════════════════════════════
# 6. Verify Container App Health
# ══════════════════════════════════════════════════════

Write-Host "`n=== Verifying Container App Health ===" -ForegroundColor Cyan

$maxRetries = 18  # 18 x 10s = 3 minutes
$retry = 0
$healthy = $false

while ($retry -lt $maxRetries) {
    $latestRev = (az containerapp show `
        -g $ResourceGroupName -n $containerAppName `
        --query "properties.latestRevisionName" -o tsv 2>$null)

    $health = (az containerapp revision show `
        -g $ResourceGroupName -n $containerAppName `
        --revision $latestRev `
        --query "properties.healthState" -o tsv 2>$null)

    if ($health -eq 'Healthy') {
        $healthy = $true
        break
    }

    $retry++
    Write-Host "  [$retry/$maxRetries] Revision $latestRev health: $health" -ForegroundColor Gray
    Start-Sleep 10
}

if ($healthy) {
    Write-Host "  Container App is healthy!" -ForegroundColor Green
} else {
    Write-Warning "  Container App did not become healthy within 3 minutes. Check logs manually."
}

# ══════════════════════════════════════════════════════
# 7. Summary
# ══════════════════════════════════════════════════════

Write-Host "`n=== Deployment Complete ===" -ForegroundColor Green
Write-Host "  App URL: $appUrl"
Write-Host ""
Write-Host "Remaining steps:" -ForegroundColor Yellow
Write-Host "  1. Assign users/groups: Entra Admin Center -> Enterprise Apps -> openclaw-$Environment -> Users and groups"
Write-Host "  2. Add LLM API keys to Key Vault secret 'provider-api-keys'"
Write-Host ""
