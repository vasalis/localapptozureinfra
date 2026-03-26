// ──────────────────────────────────────────────
// Module: Azure Key Vault + Private Endpoint
// ──────────────────────────────────────────────

@description('Azure region for the resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('Subnet resource ID for Private Endpoint.')
param subnetPeId string

@description('Private DNS Zone resource ID for Key Vault.')
param privateDnsZoneId string

@description('Enable purge protection (true for prod).')
param enablePurgeProtection bool

@secure()
@description('Gateway token value to store as a secret.')
param gatewayTokenValue string

@description('Unique suffix for globally unique resource names.')
param uniqueSuffix string

@description('Tags to apply to all resources.')
param tags object

var keyVaultName = 'kv-openclaw-${environment}-${uniqueSuffix}'

module keyVault 'br/public:avm/res/key-vault/vault:0.13.3' = {
  name: 'deploy-${keyVaultName}'
  params: {
    name: keyVaultName
    location: location
    sku: 'standard'
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    enablePurgeProtection: enablePurgeProtection
    publicNetworkAccess: 'Disabled'
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'AzureServices'
    }
    privateEndpoints: [
      {
        name: 'pe-kv-openclaw-${environment}'
        subnetResourceId: subnetPeId
        privateDnsZoneGroup: {
          privateDnsZoneGroupConfigs: [
            {
              privateDnsZoneResourceId: privateDnsZoneId
            }
          ]
        }
      }
    ]
    secrets: [
      {
        name: 'gateway-token'
        value: gatewayTokenValue
      }
      {
        name: 'provider-api-keys'
        value: 'PLACEHOLDER-replace-after-deployment'
      }
    ]
    tags: tags
  }
}

@description('Key Vault resource name.')
output keyVaultName string = keyVault.outputs.name

@description('Key Vault resource ID.')
output keyVaultId string = keyVault.outputs.resourceId

@description('Key Vault URI.')
output keyVaultUri string = keyVault.outputs.uri
