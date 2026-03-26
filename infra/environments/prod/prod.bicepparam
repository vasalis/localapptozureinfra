using '../../main.bicep'

// ── Prod environment overrides ──

param environment = 'prod'
param location = 'westeurope'
param fileShareQuotaGb = 10
param logRetentionDays = 90
param storageSkuName = 'Standard_ZRS'
param acrSkuName = 'Standard'
param enablePurgeProtection = true
param entraUserAssignedMiId = '<REPLACE-WITH-USER-ASSIGNED-MI-RESOURCE-ID>'
param tags = {
  project: 'openclaw'
  managedBy: 'bicep'
  environment: 'prod'
}