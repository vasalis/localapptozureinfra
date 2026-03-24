// ──────────────────────────────────────────────
// Module: Application Insights
// ──────────────────────────────────────────────

@description('Azure region for the resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('Log Analytics Workspace resource ID.')
param workspaceId string

@description('Tags to apply to all resources.')
param tags object

var appInsightsName = 'ai-openclaw-${environment}'

module appInsights 'br/public:avm/res/insights/component:0.7.1' = {
  name: 'deploy-${appInsightsName}'
  params: {
    name: appInsightsName
    location: location
    workspaceResourceId: workspaceId
    kind: 'web'
    applicationType: 'web'
    tags: tags
  }
}

@description('Application Insights connection string.')
output connectionString string = appInsights.outputs.connectionString

@description('Application Insights instrumentation key.')
output instrumentationKey string = appInsights.outputs.instrumentationKey

@description('Application Insights resource ID.')
output resourceId string = appInsights.outputs.resourceId
