// ──────────────────────────────────────────────
// Module: Container Apps Environment
// ──────────────────────────────────────────────

@description('Azure region for the resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('Log Analytics Workspace customer ID.')
param logAnalyticsCustomerId string

@secure()
@description('Log Analytics Workspace shared key.')
param logAnalyticsSharedKey string

@description('Subnet resource ID for Container Apps infrastructure.')
param subnetAcaId string

@description('Storage Account name for the Azure File Share mount.')
param storageAccountName string

@secure()
@description('Storage Account access key.')
param storageAccountKey string

@description('Azure File Share name to mount.')
param fileShareName string

@description('Tags to apply to all resources.')
param tags object

var environmentName = 'cae-openclaw-${environment}'

resource managedEnvironment 'Microsoft.App/managedEnvironments@2024-03-01' = {
  name: environmentName
  location: location
  tags: tags
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: logAnalyticsCustomerId
        sharedKey: logAnalyticsSharedKey
      }
    }
    vnetConfiguration: {
      infrastructureSubnetId: subnetAcaId
      internal: false
    }
    zoneRedundant: false
  }
}

resource storageMount 'Microsoft.App/managedEnvironments/storages@2024-03-01' = {
  parent: managedEnvironment
  name: 'openclawstorage'
  properties: {
    azureFile: {
      accountName: storageAccountName
      accountKey: storageAccountKey
      shareName: fileShareName
      accessMode: 'ReadWrite'
    }
  }
}

@description('Container Apps Environment resource ID.')
output environmentId string = managedEnvironment.id

@description('Container Apps Environment name.')
output environmentName string = managedEnvironment.name

@description('Container Apps Environment default domain.')
output defaultDomain string = managedEnvironment.properties.defaultDomain
