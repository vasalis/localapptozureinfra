// ══════════════════════════════════════════════════════════════
// Application Deployment (OpenWebUI or OpenClaw)
// ════════════════════════════════════════════════════════════
// Deploys the Container App with EasyAuth and Key Vault role assignment.
// Requires the foundation infrastructure (main.bicep) to be deployed
// first, and the container image to exist in ACR.
//
// Usage:
//   az deployment group create \
//     --resource-group rg-openclaw-dev \
//     --template-file infra/app.bicep \
//     --parameters environment=dev \
//                  appType=openclaw \
//                  containerAppEnvironmentId=<from-foundation> \
//                  registryLoginServer=<from-foundation> \
//                  containerAppMiId=<from-foundation> \
//                  kvName=<from-foundation> \
//                  entraClientId=<from-foundation>
// ══════════════════════════════════════════════════════════════

targetScope = 'resourceGroup'

// ── Parameters (from foundation outputs) ──

@description('Environment name (dev/prod).')
@allowed(['dev', 'prod'])
param environment string

@description('Application to deploy.')
@allowed(['openwebui', 'openclaw'])
param appType string = 'openclaw'

@description('Azure region.')
param location string = resourceGroup().location

@description('Container Apps Environment resource ID.')
param containerAppEnvironmentId string

@description('ACR login server (e.g. acropenclawdev12345.azurecr.io).')
param registryLoginServer string

@description('Resource ID of the user-assigned managed identity for ACR pull (pre-assigned AcrPull in foundation).')
param containerAppMiId string

@description('Key Vault resource name (e.g. kv-openclaw-dev-12345).')
param kvName string

@description('Entra ID App Registration Client ID.')
param entraClientId string

// ── Parameters (application config) ──

@description('Container image tag in ACR.')
param imageTag string = 'latest'

@description('Container CPU cores (e.g. 0.5, 1.0).')
param containerCpu string = '1'

@description('Container memory (e.g. 1Gi, 2Gi).')
param containerMemory string = '2Gi'

@description('Minimum container replicas.')
param minReplicas int = 1

@description('Maximum container replicas.')
param maxReplicas int = 1

@description('Resource tags.')
param tags object = {}

@secure()
@description('OpenClaw gateway auth token (256-bit hex). Auto-generated if empty.')
param gatewayToken string = ''

// ── Computed Values ──

var commonTags = union(tags, {
  project: 'openclaw'
  environment: environment
  managedBy: 'bicep'
})

// ══════════════════════════════════════════════════════════════
// Read Entra Client Secret from Key Vault
// ══════════════════════════════════════════════════════════════

resource keyVault 'Microsoft.KeyVault/vaults@2023-07-01' existing = {
  name: kvName
}

// ══════════════════════════════════════════════════════════════
// Container App + EasyAuth
// ════════════════════════════════════════════════════════════

module containerApp 'modules/container-app.bicep' = {
  name: 'deploy-container-app'
  params: {
    location: location
    environment: environment
    appType: appType
    environmentId: containerAppEnvironmentId
    registryLoginServer: registryLoginServer
    imageTag: imageTag
    containerCpu: containerCpu
    containerMemory: containerMemory
    minReplicas: minReplicas
    maxReplicas: maxReplicas
    entraClientId: entraClientId
    entraClientSecret: keyVault.getSecret('entra-client-secret')
    tenantId: tenant().tenantId
    containerAppMiId: containerAppMiId
    gatewayToken: gatewayToken
    tags: commonTags
  }
}

// ══════════════════════════════════════════════════════════════
// Role Assignment: Key Vault Secrets User
// ══════════════════════════════════════════════════════════════

// Key Vault Secrets User — Container App system MI → Key Vault
resource kvSecretsRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(resourceGroup().id, kvName, 'kvsecretsuser')
  scope: keyVault
  properties: {
    principalId: containerApp.outputs.managedIdentityPrincipalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4633458b-17de-408a-b874-0445c86b69e6') // Key Vault Secrets User
    principalType: 'ServicePrincipal'
  }
}

// ══════════════════════════════════════════════════════════════
// Outputs
// ══════════════════════════════════════════════════════════════

@description('Container App name.')
output containerAppName string = containerApp.outputs.containerAppName

@description('Container App FQDN.')
output containerAppFqdn string = containerApp.outputs.containerAppFqdn

@description('Container App system-assigned Managed Identity principal ID.')
output containerAppManagedIdentityPrincipalId string = containerApp.outputs.managedIdentityPrincipalId

#disable-next-line outputs-should-not-contain-secrets
@description('OpenClaw Control UI URL (with embedded token).')
output controlUiUrl string = containerApp.outputs.controlUiUrl
