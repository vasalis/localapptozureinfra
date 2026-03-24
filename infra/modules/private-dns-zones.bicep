// ──────────────────────────────────────────────
// Module: Private DNS Zones + VNet Links
// ──────────────────────────────────────────────

@description('Virtual Network resource ID to link DNS zones to.')
param vnetId string

@description('Tags to apply to all resources.')
param tags object

var dnsZones = [
  'privatelink.vaultcore.azure.net'
  'privatelink.file.${environment().suffixes.storage}'
]

module privateDnsZones 'br/public:avm/res/network/private-dns-zone:0.8.1' = [
  for zone in dnsZones: {
    name: 'deploy-${replace(zone, '.', '-')}'
    params: {
      name: zone
      virtualNetworkLinks: [
        {
          virtualNetworkResourceId: vnetId
          registrationEnabled: false
        }
      ]
      tags: tags
    }
  }
]

@description('Private DNS Zone resource ID for Key Vault.')
output keyVaultDnsZoneId string = privateDnsZones[0].outputs.resourceId

@description('Private DNS Zone resource ID for Storage Files.')
output storageDnsZoneId string = privateDnsZones[1].outputs.resourceId
