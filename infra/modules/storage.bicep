// ──────────────────────────────────────────────
// Module: Storage Account + File Share + PE
// ──────────────────────────────────────────────

@description('Azure region for the resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('Storage SKU (Standard_LRS for dev, Standard_ZRS for prod).')
param skuName string

@description('File share quota in GB.')
param fileShareQuotaGb int

@description('Subnet resource ID for Private Endpoint.')
param subnetPeId string

@description('Private DNS Zone resource ID for Storage Files.')
param privateDnsZoneId string

@description('Unique suffix for globally unique resource names.')
param uniqueSuffix string

@description('Tags to apply to all resources.')
param tags object

var storageAccountName = 'stopenclaw${environment}${uniqueSuffix}'
var fileShareName = 'openclaw-data'

module storageAccount 'br/public:avm/res/storage/storage-account:0.32.0' = {
  name: 'deploy-${storageAccountName}'
  params: {
    name: storageAccountName
    location: location
    skuName: skuName
    kind: 'StorageV2'
    allowBlobPublicAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
    publicNetworkAccess: 'Disabled'
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'AzureServices'
    }
    fileServices: {
      shares: [
        {
          name: fileShareName
          shareQuota: fileShareQuotaGb
        }
      ]
    }
    privateEndpoints: [
      {
        name: 'pe-st-openclaw-${environment}'
        subnetResourceId: subnetPeId
        service: 'file'
        privateDnsZoneGroup: {
          privateDnsZoneGroupConfigs: [
            {
              privateDnsZoneResourceId: privateDnsZoneId
            }
          ]
        }
      }
    ]
    tags: tags
  }
}

@description('Storage Account name.')
output storageAccountName string = storageAccount.outputs.name

@description('Storage Account resource ID.')
output storageAccountId string = storageAccount.outputs.resourceId

@description('Azure File Share name.')
output fileShareName string = fileShareName

@secure()
@description('Storage Account primary access key.')
output storageAccountKey string = storageAccount.outputs.primaryAccessKey
