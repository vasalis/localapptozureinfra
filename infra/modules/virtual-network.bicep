// ──────────────────────────────────────────────
// Module: Virtual Network + Subnets
// ──────────────────────────────────────────────

@description('Azure region for the resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('Tags to apply to all resources.')
param tags object

var vnetName = 'vnet-openclaw-${environment}'
var nsgPeName = 'nsg-snet-pe-${environment}'

module vnet 'br/public:avm/res/network/virtual-network:0.7.2' = {
  name: 'deploy-${vnetName}'
  params: {
    name: vnetName
    location: location
    addressPrefixes: [
      '10.0.0.0/16'
    ]
    subnets: [
      {
        name: 'snet-aca'
        addressPrefix: '10.0.0.0/23'
        delegation: 'Microsoft.App/environments'
      }
      {
        name: 'snet-pe'
        addressPrefix: '10.0.2.0/24'
        networkSecurityGroupResourceId: nsgPe.outputs.resourceId
      }
    ]
    tags: tags
  }
}

module nsgPe 'br/public:avm/res/network/network-security-group:0.5.0' = {
  name: 'deploy-${nsgPeName}'
  params: {
    name: nsgPeName
    location: location
    tags: tags
  }
}

@description('Virtual Network resource ID.')
output vnetId string = vnet.outputs.resourceId

@description('Virtual Network name.')
output vnetName string = vnet.outputs.name

@description('Subnet ID for Container Apps Environment.')
output subnetAcaId string = vnet.outputs.subnetResourceIds[0]

@description('Subnet ID for Private Endpoints.')
output subnetPeId string = vnet.outputs.subnetResourceIds[1]
