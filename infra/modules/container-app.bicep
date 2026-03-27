// ──────────────────────────────────────────────
// Module: Container App + EasyAuth
// Supports both OpenWebUI and OpenClaw via appType param.
// ──────────────────────────────────────────────

@description('Azure region for the resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('Application to deploy.')
@allowed(['openwebui', 'openclaw'])
param appType string = 'openclaw'

@description('Container Apps Environment resource ID.')
param environmentId string

@description('ACR login server (e.g. acropenclawprod.azurecr.io).')
param registryLoginServer string

@description('Container image tag in ACR.')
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

@secure()
@description('OpenClaw gateway auth token (256-bit hex). Required when appType=openclaw.')
param gatewayToken string = ''

// ── App-type–specific configuration ──

var containerAppName = 'ca-openclaw-${environment}'
var isOpenWebUI = appType == 'openwebui'
var targetPort = isOpenWebUI ? 8080 : 18789
var containerName = appType
var imagePath = '${registryLoginServer}/${appType}:${imageTag}'

// Predicted FQDN for OpenClaw allowed origins — follows Container Apps naming pattern
var caeResource = resourceId('Microsoft.App/managedEnvironments', split(environmentId, '/')[8])
var appFqdn = 'https://${containerAppName}.${reference(caeResource, '2024-03-01').defaultDomain}'

var openwebuiEnv = [
  { name: 'WEBUI_AUTH', value: 'false' }
]
var openclawEnv = [
  { name: 'OPENCLAW_GATEWAY_TOKEN', secretRef: 'gateway-token' }
  { name: 'NODE_ENV', value: 'production' }
  { name: 'HOME', value: '/home/node' }
  { name: 'TERM', value: 'xterm-256color' }
]

// OpenClaw startup: onboard non-interactively, configure gateway, then start
var openclawCommand = [
  '/bin/sh'
  '-c'
  'openclaw onboard --non-interactive --accept-risk --mode local --flow manual --auth-choice skip --gateway-port 18789 --gateway-bind lan --gateway-auth token --gateway-token $OPENCLAW_GATEWAY_TOKEN --skip-channels --skip-skills --skip-daemon --skip-health && openclaw config set gateway.controlUi.allowInsecureAuth true && openclaw config set gateway.controlUi.allowedOrigins.[0] ${appFqdn} && openclaw config set gateway.trustedProxies.[0] 0.0.0.0/0 && exec openclaw gateway --allow-unconfigured --bind lan --port 18789'
]

var openwebuiProbes = [
  {
    type: 'Liveness'
    httpGet: { path: '/health', port: 8080 }
    periodSeconds: 30
    initialDelaySeconds: 60
    failureThreshold: 5
  }
  {
    type: 'Readiness'
    httpGet: { path: '/health', port: 8080 }
    periodSeconds: 10
    initialDelaySeconds: 30
    failureThreshold: 5
  }
]
var openclawProbes = [
  {
    type: 'Liveness'
    tcpSocket: { port: 18789 }
    periodSeconds: 30
    initialDelaySeconds: 60
    failureThreshold: 5
  }
  {
    type: 'Readiness'
    tcpSocket: { port: 18789 }
    periodSeconds: 10
    initialDelaySeconds: 30
    failureThreshold: 5
  }
]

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
        targetPort: targetPort
        transport: 'http'
        allowInsecure: false
        stickySessions: {
          affinity: 'sticky'
        }
      }
      secrets: concat([
        {
          name: 'microsoft-provider-authentication-secret'
          value: entraClientSecret
        }
      ], isOpenWebUI ? [] : [
        {
          name: 'gateway-token'
          value: gatewayToken
        }
      ])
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
          name: containerName
          image: imagePath
          command: isOpenWebUI ? [] : openclawCommand
          resources: {
            cpu: json(containerCpu)
            memory: containerMemory
          }
          env: isOpenWebUI ? openwebuiEnv : openclawEnv
          probes: isOpenWebUI ? openwebuiProbes : openclawProbes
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

@description('OpenClaw Control UI URL (with embedded token for access).')
#disable-next-line outputs-should-not-contain-secrets
output controlUiUrl string = isOpenWebUI ? '' : '${appFqdn}/#token=${gatewayToken}'
