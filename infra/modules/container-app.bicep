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

@secure()
@description('OpenClaw gateway token.')
param gatewayToken string

@description('Entra ID App Registration Client ID for EasyAuth.')
param entraClientId string

@secure()
@description('Entra ID App Registration Client Secret for EasyAuth.')
param entraClientSecret string

@description('Azure AD Tenant ID.')
param tenantId string

@description('Tags to apply to all resources.')
param tags object

var containerAppName = 'ca-openclaw-${environment}'

resource containerApp 'Microsoft.App/containerApps@2024-03-01' = {
  name: containerAppName
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    managedEnvironmentId: environmentId
    configuration: {
      activeRevisionsMode: 'Single'
      ingress: {
        external: true
        targetPort: 18789
        transport: 'auto'
        allowInsecure: false
        stickySessions: {
          affinity: 'sticky'
        }
      }
      secrets: [
        {
          name: 'gateway-token'
          value: gatewayToken
        }
        {
          name: 'microsoft-provider-authentication-secret'
          value: entraClientSecret
        }
      ]
      registries: [
        {
          server: registryLoginServer
          identity: 'system'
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
              name: 'OPENCLAW_GATEWAY_BIND'
              value: 'lan'
            }
            {
              name: 'OPENCLAW_GATEWAY_TOKEN'
              secretRef: 'gateway-token'
            }
            {
              name: 'NODE_ENV'
              value: 'production'
            }
          ]
          probes: [
            {
              type: 'Liveness'
              httpGet: {
                path: '/healthz'
                port: 18789
              }
              periodSeconds: 30
              initialDelaySeconds: 10
              failureThreshold: 3
            }
            {
              type: 'Readiness'
              httpGet: {
                path: '/readyz'
                port: 18789
              }
              periodSeconds: 10
              initialDelaySeconds: 5
              failureThreshold: 3
            }
          ]
          volumeMounts: [
            {
              volumeName: 'openclaw-data'
              mountPath: '/home/node/.openclaw'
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
      volumes: [
        {
          name: 'openclaw-data'
          storageName: 'openclawstorage'
          storageType: 'AzureFile'
        }
      ]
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
