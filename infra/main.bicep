// ══════════════════════════════════════════════════════════════
// OpenClaw on Azure — Main Orchestrator
// ══════════════════════════════════════════════════════════════
// Deploys all infrastructure for the OpenClaw personal AI assistant
// on Azure Container Apps with Entra ID EasyAuth authentication.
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

@description('OpenClaw container image tag in ACR.')
param openClawImageTag string

@description('Container CPU cores (e.g. 0.5, 1.0).')
param containerCpu string

@description('Container memory (e.g. 1Gi, 2Gi).')
param containerMemory string

@description('Minimum container replicas.')
param minReplicas int

@description('Maximum container replicas.')
param maxReplicas int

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
// 10. Container App (OpenClaw Gateway) + EasyAuth
// ══════════════════════════════════════════════════════════════

module containerApp 'modules/container-app.bicep' = {
  name: 'deploy-container-app'
  params: {
    location: location
    environment: environment
    environmentId: containerAppEnvironment.outputs.environmentId
    registryLoginServer: acr.outputs.registryLoginServer
    imageTag: openClawImageTag
    containerCpu: containerCpu
    containerMemory: containerMemory
    minReplicas: minReplicas
    maxReplicas: maxReplicas
    entraClientId: entraAppReg.outputs.clientId
    entraClientSecret: entraAppReg.outputs.clientSecret
    tenantId: entraAppReg.outputs.tenantId
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// 11. Role Assignments
// ══════════════════════════════════════════════════════════════

// Compute resource names (must match child modules for existing resource references)
var acrName = 'acropenclaw${environment}${uniqueSuffix}'
var kvName = 'kv-openclaw-${environment}-${uniqueSuffix}'

// Reference existing ACR for scoping role assignment
resource acrResource 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: acrName
}

// AcrPull — Container App MI → ACR
resource acrPullRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, acrName, 'acrpull')
  scope: acrResource
  properties: {
    principalId: containerApp.outputs.managedIdentityPrincipalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7f951dda-4ed3-4680-a7ca-43fe172d538d') // AcrPull
    principalType: 'ServicePrincipal'
  }
}

// Reference existing Key Vault for scoping role assignment
resource kvResource 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: kvName
}

// Key Vault Secrets User — Container App MI → Key Vault
resource kvSecretsRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, kvName, 'kvsecretsuser')
  scope: kvResource
  properties: {
    principalId: containerApp.outputs.managedIdentityPrincipalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4633458b-17de-408a-b874-0445c86b69e6') // Key Vault Secrets User
    principalType: 'ServicePrincipal'
  }
}

// ══════════════════════════════════════════════════════════════
// 12. Persist Entra Client Secret in Key Vault
// ══════════════════════════════════════════════════════════════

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

@description('Container App name.')
output containerAppName string = containerApp.outputs.containerAppName

@description('Container App FQDN (HTTPS URL).')
output containerAppFqdn string = containerApp.outputs.containerAppFqdn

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

@description('Container App system-assigned Managed Identity principal ID.')
output containerAppManagedIdentityPrincipalId string = containerApp.outputs.managedIdentityPrincipalId
