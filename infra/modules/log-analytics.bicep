// ──────────────────────────────────────────────
// Module: Log Analytics Workspace
// ──────────────────────────────────────────────

@description('Azure region for the resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('Log retention in days.')
param retentionInDays int

@description('Tags to apply to all resources.')
param tags object

var workspaceName = 'law-openclaw-${environment}'

module workspace 'br/public:avm/res/operational-insights/workspace:0.15.0' = {
  name: 'deploy-${workspaceName}'
  params: {
    name: workspaceName
    location: location
    skuName: 'PerGB2018'
    dataRetention: retentionInDays
    tags: tags
  }
}

@description('Log Analytics Workspace resource ID.')
output workspaceId string = workspace.outputs.resourceId

@description('Log Analytics Workspace name.')
output workspaceName string = workspace.outputs.name

@description('Log Analytics Workspace customer ID (for Container Apps Environment).')
output workspaceCustomerId string = workspace.outputs.logAnalyticsWorkspaceId

@secure()
@description('Log Analytics Workspace shared key.')
output workspaceSharedKey string = workspace.outputs.primarySharedKey
