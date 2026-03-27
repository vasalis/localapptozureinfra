using '../../main.bicep'

// ── Dev environment overrides ──

param environment = 'dev'
param location = 'northeurope'
param fileShareQuotaGb = 5
param logRetentionDays = 30
param storageSkuName = 'Standard_LRS'
param acrSkuName = 'Basic'
param enablePurgeProtection = false
param entraUserAssignedMiId = '<YOUR_USER_ASSIGNED_MI_RESOURCE_ID>'
param tags = {
  project: 'openclaw'
  managedBy: 'bicep'
  environment: 'dev'
}