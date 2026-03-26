<#
.SYNOPSIS
    One-time bootstrap: Creates a User-Assigned Managed Identity with Entra ID Application Administrator role.

.DESCRIPTION
    This script must be run ONCE before the first infrastructure deployment, by a user with
    Global Admin or Privileged Role Administrator permissions. It creates:
      1. A resource group for identity resources
      2. A User-Assigned Managed Identity
      3. Assigns the Application Administrator directory role to it

    The output MI Resource ID must be placed in your .bicepparam files as the
    entraUserAssignedMiId parameter value.

.PARAMETER ResourceGroupName
    Resource group to create the MI in. Will be created if it doesn't exist.

.PARAMETER Location
    Azure region for the MI resource.

.PARAMETER ManagedIdentityName
    Name for the User-Assigned Managed Identity.

.EXAMPLE
    .\bootstrap.ps1
    .\bootstrap.ps1 -ResourceGroupName "rg-openclaw-identity" -Location "westeurope"
#>

param(
    [Parameter()]
    [string]$ResourceGroupName = 'rg-openclaw-identity',

    [Parameter()]
    [string]$Location = 'westeurope',

    [Parameter()]
    [string]$ManagedIdentityName = 'mi-openclaw-entra-admin'
)

$ErrorActionPreference = 'Stop'

Write-Host "=== OpenClaw Bootstrap — Entra Admin MI Setup ===" -ForegroundColor Cyan

# ── Pre-flight Checks ──

$account = az account show --output json 2>$null | ConvertFrom-Json
if (-not $account) {
    Write-Error "Not logged in to Azure CLI. Run 'az login' first."
}
Write-Host "  Subscription: $($account.name) ($($account.id))" -ForegroundColor Green
Write-Host "  Tenant: $($account.tenantId)" -ForegroundColor Green

# ── Create Resource Group ──

$rgExists = az group exists --name $ResourceGroupName --output tsv
if ($rgExists -eq "false") {
    Write-Host "`nCreating resource group: $ResourceGroupName" -ForegroundColor Yellow
    az group create `
        --name $ResourceGroupName `
        --location $Location `
        --tags project=openclaw managedBy=bootstrap `
        --output none
} else {
    Write-Host "`nResource group already exists: $ResourceGroupName" -ForegroundColor Green
}

# ── Create User-Assigned Managed Identity ──

Write-Host "`nCreating User-Assigned Managed Identity: $ManagedIdentityName" -ForegroundColor Yellow

$existingMi = az identity show `
    --resource-group $ResourceGroupName `
    --name $ManagedIdentityName `
    --output json 2>$null | ConvertFrom-Json

if ($existingMi) {
    Write-Host "  MI already exists." -ForegroundColor Green
    $miResourceId = $existingMi.id
    $miPrincipalId = $existingMi.principalId
} else {
    $mi = az identity create `
        --resource-group $ResourceGroupName `
        --name $ManagedIdentityName `
        --location $Location `
        --output json | ConvertFrom-Json

    $miResourceId = $mi.id
    $miPrincipalId = $mi.principalId
}

Write-Host "  MI Resource ID : $miResourceId" -ForegroundColor Green
Write-Host "  MI Principal ID: $miPrincipalId" -ForegroundColor Green

# ── Assign Application Administrator Directory Role ──
# Role Template ID for Application Administrator: 9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3

Write-Host "`nAssigning Application Administrator directory role..." -ForegroundColor Yellow

$roleTemplateId = "9b895d92-2cd3-44c7-9d02-a6ac2d5ea5c3"

# Check if assignment already exists
$filter = "principalId eq '$miPrincipalId' and roleDefinitionId eq '$roleTemplateId'"
$existingRole = az rest --method GET `
    --uri "https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignments?`$filter=$filter" `
    --output json 2>$null | ConvertFrom-Json

if ($existingRole.value.Count -gt 0) {
    Write-Host "  Role assignment already exists." -ForegroundColor Green
} else {
    $bodyObj = @{
        '@odata.type'    = '#microsoft.graph.unifiedRoleAssignment'
        principalId      = $miPrincipalId
        roleDefinitionId = $roleTemplateId
        directoryScopeId = '/'
    }
    $bodyFile = [System.IO.Path]::GetTempFileName()
    $bodyObj | ConvertTo-Json | Set-Content -Path $bodyFile -Encoding utf8

    az rest --method POST `
        --uri "https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignments" `
        --headers "Content-Type=application/json" `
        --body "@$bodyFile" `
        --output none 2>&1

    Remove-Item $bodyFile -ErrorAction SilentlyContinue

    if ($LASTEXITCODE -ne 0) {
        Write-Error "Failed to assign directory role. Ensure you have Global Admin or Privileged Role Administrator permissions."
    }
    Write-Host "  Application Administrator role assigned." -ForegroundColor Green
}

# ── Output ──

Write-Host "`n=== Bootstrap Complete ===" -ForegroundColor Green
Write-Host ""
Write-Host "Add this value to your .bicepparam files:" -ForegroundColor Yellow
Write-Host "  param entraUserAssignedMiId = '$miResourceId'" -ForegroundColor White
Write-Host ""
Write-Host "Files to update:" -ForegroundColor Yellow
Write-Host "  - infra/main.bicepparam"
Write-Host "  - infra/environments/dev/dev.bicepparam"
Write-Host "  - infra/environments/prod/prod.bicepparam"
