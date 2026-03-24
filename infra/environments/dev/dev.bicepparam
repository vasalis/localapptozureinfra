using '../../main.bicep'

// ── Dev environment overrides ──

param environment = 'dev'
param location = 'westeurope'
param openClawImageTag = 'latest'
param containerCpu = '0.5'
param containerMemory = '1Gi'
param minReplicas = 1
param maxReplicas = 1
param fileShareQuotaGb = 5
param logRetentionDays = 30
param storageSkuName = 'Standard_LRS'
param acrSkuName = 'Basic'
param enablePurgeProtection = false
param entraUserAssignedMiId = '<REPLACE-WITH-USER-ASSIGNED-MI-RESOURCE-ID>'
param tags = {
  project: 'openclaw'
  managedBy: 'bicep'
  environment: 'dev'
}