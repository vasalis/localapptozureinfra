// ══════════════════════════════════════════════════════════════
// OpenClaw on Azure — Foundation Infrastructure
// ══════════════════════════════════════════════════════════════
// Deploys all foundation infrastructure: networking, monitoring,
// storage, ACR, Key Vault, Container Apps Environment, and
// Entra ID App Registration.
//
// The Container App itself is deployed separately via app.bicep
// after the container image has been imported into ACR.
//
// Usage:
//   az deployment group create \
//     --resource-group rg-openclaw-prod \
//     --template-file infra/main.bicep \
//     --parameters infra/environments/prod/prod.bicepparam
// ══════════════════════════════════════════════════════════════

targetScope = 'resourceGroup'

// ── Parameters ──

@description('Environment name (dev/prod).')
@allowed(['dev', 'prod'])
param environment string

@description('Azure region for all resources.')
param location string

@description('Azure File Share quota in GB.')
param fileShareQuotaGb int

@description('Log Analytics data retention in days.')
param logRetentionDays int

@description('Storage Account SKU (Standard_LRS or Standard_ZRS).')
param storageSkuName string

@description('Container Registry SKU (Basic or Standard).')
param acrSkuName string

@description('Enable Key Vault purge protection (true for prod).')
param enablePurgeProtection bool

@description('Resource ID of User-Assigned Managed Identity with Entra ID Application Administrator role.')
param entraUserAssignedMiId string

@description('Object ID of an Entra ID group to assign to the Enterprise Application. Leave empty to skip.')
param entraAssignedGroupId string = ''

@description('Resource tags.')
param tags object = {}

// ── Computed Values ──

var commonTags = union(tags, {
  project: 'openclaw'
  environment: environment
  managedBy: 'bicep'
})

// Short suffix for globally unique resource names (storage, KV, ACR)
var uniqueSuffix = substring(uniqueString(resourceGroup().id, subscription().subscriptionId), 0, 5)

// Generate a deterministic gateway token (stored in KV and passed to Container App)
var gatewayTokenValue = uniqueString(resourceGroup().id, 'openclaw-gateway-token', environment)

// ══════════════════════════════════════════════════════════════
// 1. Log Analytics Workspace
// ══════════════════════════════════════════════════════════════

module logAnalytics 'modules/log-analytics.bicep' = {
  name: 'deploy-log-analytics'
  params: {
    location: location
    environment: environment
    retentionInDays: logRetentionDays
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 2. Application Insights
// ══════════════════════════════════════════════════════════════

module appInsights 'modules/app-insights.bicep' = {
  name: 'deploy-app-insights'
  params: {
    location: location
    environment: environment
    workspaceId: logAnalytics.outputs.workspaceId
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 3. Virtual Network + Subnets
// ══════════════════════════════════════════════════════════════

module vnet 'modules/virtual-network.bicep' = {
  name: 'deploy-vnet'
  params: {
    location: location
    environment: environment
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 4. Private DNS Zones
// ══════════════════════════════════════════════════════════════

module dnsZones 'modules/private-dns-zones.bicep' = {
  name: 'deploy-dns-zones'
  params: {
    vnetId: vnet.outputs.vnetId
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 5. Key Vault + Private Endpoint
// ══════════════════════════════════════════════════════════════

module keyVault 'modules/key-vault.bicep' = {
  name: 'deploy-key-vault'
  params: {
    location: location
    environment: environment
    uniqueSuffix: uniqueSuffix
    subnetPeId: vnet.outputs.subnetPeId
    privateDnsZoneId: dnsZones.outputs.keyVaultDnsZoneId
    enablePurgeProtection: enablePurgeProtection
    gatewayTokenValue: gatewayTokenValue
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 6. Storage Account + File Share + Private Endpoint
// ══════════════════════════════════════════════════════════════

module storage 'modules/storage.bicep' = {
  name: 'deploy-storage'
  params: {
    location: location
    environment: environment
    uniqueSuffix: uniqueSuffix
    skuName: storageSkuName
    fileShareQuotaGb: fileShareQuotaGb
    subnetPeId: vnet.outputs.subnetPeId
    privateDnsZoneId: dnsZones.outputs.storageDnsZoneId
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 7. Azure Container Registry
// ══════════════════════════════════════════════════════════════

module acr 'modules/container-registry.bicep' = {
  name: 'deploy-acr'
  params: {
    location: location
    environment: environment
    uniqueSuffix: uniqueSuffix
    skuName: acrSkuName
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 8. Container Apps Environment
// ══════════════════════════════════════════════════════════════

module containerAppEnvironment 'modules/container-app-environment.bicep' = {
  name: 'deploy-cae'
  params: {
    location: location
    environment: environment
    logAnalyticsCustomerId: logAnalytics.outputs.workspaceCustomerId
    logAnalyticsSharedKey: logAnalytics.outputs.workspaceSharedKey
    subnetAcaId: vnet.outputs.subnetAcaId
    storageAccountName: storage.outputs.storageAccountName
    storageAccountKey: storage.outputs.storageAccountKey
    fileShareName: storage.outputs.fileShareName
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 9. Entra ID App Registration (via Deployment Script)
//    Uses the CAE default domain to predict Container App FQDN,
//    avoiding a circular dependency.
// ══════════════════════════════════════════════════════════════

// The Container App FQDN follows the pattern: {app-name}.{env-default-domain}
var predictedFqdn = 'ca-openclaw-${environment}.${containerAppEnvironment.outputs.defaultDomain}'

module entraAppReg 'modules/entra-app-registration.bicep' = {
  name: 'deploy-entra-app-reg'
  params: {
    location: location
    environment: environment
    containerAppFqdn: predictedFqdn
    userAssignedMiId: entraUserAssignedMiId
    assignedGroupId: entraAssignedGroupId
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 10. Container App Managed Identity + AcrPull Role
//     Pre-created so the Container App can pull images from ACR
//     immediately when deployed in Phase 2 (app.bicep).
// ══════════════════════════════════════════════════════════════

var containerAppMiName = 'mi-openclaw-${environment}'
var acrName = 'acropenclaw${environment}${uniqueSuffix}'

resource containerAppMi 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: containerAppMiName
  location: location
  tags: commonTags
}

resource acrResource 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: acrName
}

resource acrPullRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, acrName, containerAppMiName, 'acrpull')
  scope: acrResource
  properties: {
    principalId: containerAppMi.properties.principalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7f951dda-4ed3-4680-a7ca-43fe172d538d') // AcrPull
    principalType: 'ServicePrincipal'
  }
  dependsOn: [
    acr
  ]
}

// ══════════════════════════════════════════════════════════════
// 11. Persist Entra Client Secret in Key Vault
// ══════════════════════════════════════════════════════════════

// Compute resource names (must match child modules for existing resource references)
var kvName = 'kv-openclaw-${environment}-${uniqueSuffix}'

// Reference existing Key Vault for scoping secret creation
resource kvResource 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: kvName
}

resource entraClientSecretInKv 'Microsoft.KeyVault/vaults/secrets@2023-07-01' = {
  parent: kvResource
  name: 'entra-client-secret'
  properties: {
    value: entraAppReg.outputs.clientSecret
  }
  dependsOn: [
    keyVault
  ]
}

// ══════════════════════════════════════════════════════════════
// Outputs
// ══════════════════════════════════════════════════════════════

@description('Resource group name.')
output resourceGroupName string = resourceGroup().name

@description('Virtual Network name.')
output vnetName string = vnet.outputs.vnetName

@description('Virtual Network resource ID.')
output vnetId string = vnet.outputs.vnetId

@description('Container Apps Environment name.')
output containerAppEnvironmentName string = containerAppEnvironment.outputs.environmentName

@description('Container Apps Environment resource ID.')
output containerAppEnvironmentId string = containerAppEnvironment.outputs.environmentId

@description('Azure Container Registry name.')
output containerRegistryName string = acr.outputs.registryName

@description('Azure Container Registry login server.')
output containerRegistryLoginServer string = acr.outputs.registryLoginServer

@description('Key Vault name.')
output keyVaultName string = keyVault.outputs.keyVaultName

@description('Key Vault URI.')
output keyVaultUri string = keyVault.outputs.keyVaultUri

@description('Storage Account name.')
output storageAccountName string = storage.outputs.storageAccountName

@description('Azure File Share name.')
output fileShareName string = storage.outputs.fileShareName

@description('Log Analytics Workspace resource ID.')
output logAnalyticsWorkspaceId string = logAnalytics.outputs.workspaceId

@description('Application Insights connection string.')
output appInsightsConnectionString string = appInsights.outputs.connectionString

@description('Entra ID App Registration Client ID.')
output entraAppClientId string = entraAppReg.outputs.clientId

@description('Container App User-Assigned Managed Identity resource ID.')
output containerAppMiId string = containerAppMi.id
