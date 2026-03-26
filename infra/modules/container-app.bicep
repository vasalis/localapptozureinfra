// ──────────────────────────────────────────────
// Module: Container App (OpenClaw Gateway) + EasyAuth
// ──────────────────────────────────────────────

@description('Azure region for the resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('Container Apps Environment resource ID.')
param environmentId string

@description('ACR login server (e.g. acropenclawprod.azurecr.io).')
param registryLoginServer string

@description('OpenClaw container image tag.')
param imageTag string

@description('Container CPU cores.')
param containerCpu string

@description('Container memory.')
param containerMemory string

@description('Minimum number of replicas.')
param minReplicas int

@description('Maximum number of replicas.')
param maxReplicas int

@description('Entra ID App Registration Client ID for EasyAuth.')
param entraClientId string

@secure()
@description('Entra ID App Registration Client Secret for EasyAuth.')
param entraClientSecret string

@description('Azure AD Tenant ID.')
param tenantId string

@description('Tags to apply to all resources.')
param tags object

@description('Resource ID of the user-assigned managed identity for ACR pull.')
param containerAppMiId string

var containerAppName = 'ca-openclaw-${environment}'

resource containerApp 'Microsoft.App/containerApps@2024-03-01' = {
  name: containerAppName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned, UserAssigned'
    userAssignedIdentities: {
      '${containerAppMiId}': {}
    }
  }
  properties: {
    managedEnvironmentId: environmentId
    configuration: {
      activeRevisionsMode: 'Single'
      ingress: {
        external: true
        targetPort: 8080
        transport: 'auto'
        allowInsecure: false
        stickySessions: {
          affinity: 'sticky'
        }
      }
      secrets: [
        {
          name: 'microsoft-provider-authentication-secret'
          value: entraClientSecret
        }
      ]
      registries: [
        {
          server: registryLoginServer
          identity: containerAppMiId
        }
      ]
    }
    template: {
      containers: [
        {
          name: 'openclaw'
          image: '${registryLoginServer}/openclaw:${imageTag}'
          resources: {
            cpu: json(containerCpu)
            memory: containerMemory
          }
          env: [
            {
              name: 'WEBUI_AUTH'
              value: 'false'
            }
          ]
          probes: [
            {
              type: 'Liveness'
              httpGet: {
                path: '/health'
                port: 8080
              }
              periodSeconds: 30
              initialDelaySeconds: 60
              failureThreshold: 5
            }
            {
              type: 'Readiness'
              httpGet: {
                path: '/health'
                port: 8080
              }
              periodSeconds: 10
              initialDelaySeconds: 30
              failureThreshold: 5
            }
          ]
        }
      ]
      scale: {
        minReplicas: minReplicas
        maxReplicas: maxReplicas
        rules: [
          {
            name: 'http-scaling'
            http: {
              metadata: {
                concurrentRequests: '50'
              }
            }
          }
        ]
      }
    }
  }
}

// ── EasyAuth Configuration ──
resource authConfig 'Microsoft.App/containerApps/authConfigs@2024-03-01' = {
  name: 'current'
  parent: containerApp
  properties: {
    platform: {
      enabled: true
    }
    globalValidation: {
      unauthenticatedClientAction: 'RedirectToLoginPage'
      redirectToProvider: 'azureactivedirectory'
    }
    identityProviders: {
      azureActiveDirectory: {
        enabled: true
        registration: {
          clientId: entraClientId
          clientSecretSettingName: 'microsoft-provider-authentication-secret'
          openIdIssuer: 'https://sts.windows.net/${tenantId}/v2.0'
        }
        validation: {
          allowedAudiences: [
            'api://${entraClientId}'
          ]
        }
      }
    }
  }
}

@description('Container App resource name.')
output containerAppName string = containerApp.name

@description('Container App resource ID.')
output containerAppId string = containerApp.id

@description('Container App FQDN.')
output containerAppFqdn string = containerApp.properties.configuration.ingress.fqdn

@description('Container App system-assigned Managed Identity principal ID.')
output managedIdentityPrincipalId string = containerApp.identity.principalId
