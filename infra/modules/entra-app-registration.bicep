// ──────────────────────────────────────────────
// Module: Entra ID App Registration via Deployment Script
// ──────────────────────────────────────────────
// Bicep cannot natively create Entra ID resources (they are Microsoft Graph, not ARM).
// This module uses a deploymentScript running Azure CLI to create and configure:
//   1. App Registration
//   2. Client Secret
//   3. Service Principal (Enterprise Application)
//   4. User Assignment Required = true
// ──────────────────────────────────────────────

@description('Azure region for the deployment script resource.')
param location string

@description('Environment name (dev/prod).')
param environment string

@description('Container App FQDN for the EasyAuth redirect URI.')
param containerAppFqdn string

@description('Resource ID of a User-Assigned Managed Identity with Application Administrator role in Entra ID.')
param userAssignedMiId string

@description('Tags to apply to all resources.')
param tags object

var scriptName = 'script-entra-openclaw-${environment}'

resource entraSetupScript 'Microsoft.Resources/deploymentScripts@2023-08-01' = {
  name: scriptName
  location: location
  tags: tags
  kind: 'AzureCLI'
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${userAssignedMiId}': {}
    }
  }
  properties: {
    azCliVersion: '2.60.0'
    retentionInterval: 'P1D'
    timeout: 'PT10M'
    cleanupPreference: 'OnSuccess'
    environmentVariables: [
      {
        name: 'APP_DISPLAY_NAME'
        value: 'OpenClaw-${environment}'
      }
      {
        name: 'REDIRECT_URI'
        value: 'https://${containerAppFqdn}/.auth/login/aad/callback'
      }
    ]
    scriptContent: '''
      set -e

      # Get tenant ID
      TENANT_ID=$(az account show --query tenantId -o tsv)

      # Check if app registration already exists
      EXISTING_APP_ID=$(az ad app list --display-name "$APP_DISPLAY_NAME" --query "[0].appId" -o tsv 2>/dev/null || echo "")

      if [ -n "$EXISTING_APP_ID" ] && [ "$EXISTING_APP_ID" != "None" ]; then
        APP_ID=$EXISTING_APP_ID
        echo "App registration already exists: $APP_ID"

        # Update redirect URI
        az ad app update --id "$APP_ID" --web-redirect-uris "$REDIRECT_URI"

        # Rotate client secret
        CLIENT_SECRET=$(az ad app credential reset --id "$APP_ID" --display-name "OpenClaw-EasyAuth-Secret" --query password -o tsv)
      else
        # Create new app registration
        APP_ID=$(az ad app create \
          --display-name "$APP_DISPLAY_NAME" \
          --sign-in-audience AzureADMyOrg \
          --enable-id-token-issuance true \
          --web-redirect-uris "$REDIRECT_URI" \
          --query appId -o tsv)

        echo "Created app registration: $APP_ID"

        # Create client secret
        CLIENT_SECRET=$(az ad app credential reset --id "$APP_ID" --display-name "OpenClaw-EasyAuth-Secret" --query password -o tsv)

        # Create service principal
        az ad sp create --id "$APP_ID" || true

        # Wait for SP propagation
        sleep 10

        # Enable User Assignment Required
        SP_OBJECT_ID=$(az ad sp show --id "$APP_ID" --query id -o tsv)
        az ad sp update --id "$SP_OBJECT_ID" --set appRoleAssignmentRequired=true

        echo "Service principal created with User Assignment Required = true"
      fi

      # Write outputs
      echo "{\"clientId\": \"$APP_ID\", \"clientSecret\": \"$CLIENT_SECRET\", \"tenantId\": \"$TENANT_ID\"}" > $AZ_SCRIPTS_OUTPUT_DIRECTORY/result.json
    '''
  }
}

@description('Entra ID App Registration Client ID.')
output clientId string = entraSetupScript.properties.outputs.clientId

@description('Azure AD Tenant ID.')
output tenantId string = entraSetupScript.properties.outputs.tenantId

@secure()
@description('Entra ID App Registration Client Secret.')
output clientSecret string = entraSetupScript.properties.outputs.clientSecret
