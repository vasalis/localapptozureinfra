<#
.SYNOPSIS
    Deploys the OpenClaw infrastructure to Azure.

.DESCRIPTION
    Full deployment orchestration script that handles:
      1. Pre-flight validation (CLI, login, Bicep, parameter file)
      2. Resource group creation
      3. Bicep infrastructure deployment
      4. Container image import to ACR (optional)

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
    If omitted, image import is skipped.

.PARAMETER SkipImageImport
    Explicitly skip the container image import step.

.EXAMPLE
    # Dev deployment (infrastructure only)
    .\deploy.ps1 -Environment dev

    # Prod deployment with image import
    .\deploy.ps1 -Environment prod -SourceImage "ghcr.io/openclaw/openclaw:2026.3.23"
#>

param(
    [Parameter()]
    [ValidateSet('dev', 'prod')]
    [string]$Environment = 'dev',

    [Parameter()]
    [string]$Location = 'westeurope',

    [Parameter()]
    [string]$SourceImage = '',

    [switch]$SkipImageImport
)

$ErrorActionPreference = 'Stop'

$ResourceGroupName = "rg-openclaw-$Environment"
$TemplateFile = Join-Path $PSScriptRoot '..\infra\main.bicep'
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
Write-Host "`n=== Validating Bicep Template ===" -ForegroundColor Cyan
az bicep build --file $TemplateFile 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Error "Bicep validation failed. Fix errors above before deploying."
}
Write-Host "  Template is valid." -ForegroundColor Green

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
# 3. Bicep Deployment
# ══════════════════════════════════════════════════════

Write-Host "`n=== Deploying Infrastructure ===" -ForegroundColor Cyan
Write-Host "  Template:       $TemplateFile"
Write-Host "  Parameters:     $ParameterFile"
Write-Host "  Resource Group: $ResourceGroupName"
Write-Host ""

$deploymentName = "openclaw-$Environment-$(Get-Date -Format 'yyyyMMdd-HHmmss')"

$deployOutput = az deployment group create `
    --resource-group $ResourceGroupName `
    --template-file $TemplateFile `
    --parameters $ParameterFile `
    --name $deploymentName `
    --output json 2>&1

if ($LASTEXITCODE -ne 0) {
    Write-Host $deployOutput -ForegroundColor Red
    Write-Error "Deployment failed. See errors above."
}

$deployment = $deployOutput | ConvertFrom-Json
$outputs = $deployment.properties.outputs

Write-Host "`n=== Deployment Succeeded ===" -ForegroundColor Green
Write-Host "  Container App:  https://$($outputs.containerAppFqdn.value)"
Write-Host "  ACR:            $($outputs.containerRegistryLoginServer.value)"
Write-Host "  Key Vault:      $($outputs.keyVaultName.value)"
Write-Host "  Entra Client:   $($outputs.entraAppClientId.value)"

# ══════════════════════════════════════════════════════
# 4. Container Image Import
# ══════════════════════════════════════════════════════

if (-not $SkipImageImport -and $SourceImage) {
    Write-Host "`n=== Importing Container Image ===" -ForegroundColor Cyan

    $acrName = $outputs.containerRegistryName.value
    # Extract tag from source image, default to 'latest'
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
        Write-Warning "Image import failed. You can import manually:"
        Write-Host "  az acr import --name $acrName --source $SourceImage --image openclaw:$imageTag"
    } else {
        Write-Host "  Image imported successfully." -ForegroundColor Green
    }
} elseif (-not $SkipImageImport -and -not $SourceImage) {
    Write-Host "`n=== Skipping Image Import ===" -ForegroundColor Yellow
    Write-Host "  No -SourceImage provided. Import manually:"
    Write-Host "  az acr import --name $($outputs.containerRegistryName.value) --source <source-image> --image openclaw:<tag>"
}

# ══════════════════════════════════════════════════════
# 5. Summary
# ══════════════════════════════════════════════════════

Write-Host "`n=== Deployment Complete ===" -ForegroundColor Green
Write-Host "  App URL: https://$($outputs.containerAppFqdn.value)"
Write-Host ""
Write-Host "Remaining steps:" -ForegroundColor Yellow
Write-Host "  1. Assign users/groups: Entra Admin Center -> Enterprise Apps -> OpenClaw-$Environment -> Users and groups"
Write-Host "     (Or re-deploy with -entraAssignedGroupId parameter to automate this)"
Write-Host "  2. Add API keys to Key Vault secret 'provider-api-keys'"
if (-not $SourceImage) {
    Write-Host "  3. Import container image to ACR (see command above)"
}
Write-Host ""
