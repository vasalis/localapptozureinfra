// ──────────────────────────────────────────────
// Module: Azure Container Registry
// ──────────────────────────────────────────────

@description('Azure region for the resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('ACR SKU (Basic for dev, Standard for prod).')
param skuName string

@description('Unique suffix for globally unique resource names.')
param uniqueSuffix string

@description('Tags to apply to all resources.')
param tags object

var registryName = 'acropenclaw${environment}${uniqueSuffix}'

module registry 'br/public:avm/res/container-registry/registry:0.12.0' = {
  name: 'deploy-${registryName}'
  params: {
    name: registryName
    location: location
    acrSku: skuName
    acrAdminUserEnabled: false
    anonymousPullEnabled: false
    tags: tags
  }
}

@description('Container Registry name.')
output registryName string = registry.outputs.name

@description('Container Registry resource ID.')
output registryId string = registry.outputs.resourceId

@description('Container Registry login server (e.g. acropenclawprod.azurecr.io).')
output registryLoginServer string = registry.outputs.loginServer
