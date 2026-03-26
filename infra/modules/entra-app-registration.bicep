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

@description('Object ID of an Entra ID group to assign to the Enterprise Application. Leave empty to skip.')
param assignedGroupId string = ''

@description('Force re-execution of the deployment script.')
param forceUpdateTag string = utcNow()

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
    cleanupPreference: 'Always'
    forceUpdateTag: forceUpdateTag
    environmentVariables: [
      {
        name: 'APP_DISPLAY_NAME'
        value: 'OpenClaw-${environment}'
      }
      {
        name: 'REDIRECT_URI'
        value: 'https://${containerAppFqdn}/.auth/login/aad/callback'
      }
      {
        name: 'ASSIGNED_GROUP_ID'
        value: assignedGroupId
      }
    ]
    scriptContent: '''
      set -e

      # Get tenant ID
      TENANT_ID=$(az account show --query tenantId -o tsv)
      echo "Tenant ID: $TENANT_ID"

      # Check if app registration already exists
      EXISTING_APP_ID=$(az ad app list --display-name "$APP_DISPLAY_NAME" --query "[0].appId" -o tsv 2>/dev/null || echo "")

      if [ -n "$EXISTING_APP_ID" ] && [ "$EXISTING_APP_ID" != "None" ]; then
        APP_ID=$EXISTING_APP_ID
        echo "App registration already exists: $APP_ID"

        # Update redirect URI via Graph API (more reliable across CLI versions)
        echo "Updating redirect URI..."
        az rest --method PATCH \
          --uri "https://graph.microsoft.com/v1.0/applications(appId='$APP_ID')" \
          --headers "Content-Type=application/json" \
          --body "{\"web\":{\"redirectUris\":[\"$REDIRECT_URI\"]}}" \
          --output none
        echo "Redirect URI updated."

        # Create new client secret via Graph API
        echo "Creating new client secret..."
        SECRET_RESPONSE=$(az rest --method POST \
          --uri "https://graph.microsoft.com/v1.0/applications(appId='$APP_ID')/addPassword" \
          --headers "Content-Type=application/json" \
          --body "{\"passwordCredential\":{\"displayName\":\"OpenClaw-EasyAuth-Secret\"}}")
        CLIENT_SECRET=$(echo "$SECRET_RESPONSE" | jq -r '.secretText')
        echo "Client secret created."

        # Get SP object ID for group assignment
        SP_OBJECT_ID=$(az ad sp show --id "$APP_ID" --query id -o tsv)
      else
        # Create new app registration
        APP_ID=$(az ad app create \
          --display-name "$APP_DISPLAY_NAME" \
          --sign-in-audience AzureADMyOrg \
          --enable-id-token-issuance true \
          --web-redirect-uris "$REDIRECT_URI" \
          --query appId -o tsv)

        echo "Created app registration: $APP_ID"

        # Create client secret via Graph API
        echo "Creating client secret..."
        SECRET_RESPONSE=$(az rest --method POST \
          --uri "https://graph.microsoft.com/v1.0/applications(appId='$APP_ID')/addPassword" \
          --headers "Content-Type=application/json" \
          --body "{\"passwordCredential\":{\"displayName\":\"OpenClaw-EasyAuth-Secret\"}}")
        CLIENT_SECRET=$(echo "$SECRET_RESPONSE" | jq -r '.secretText')
        echo "Client secret created."

        # Create service principal
        az ad sp create --id "$APP_ID" || true

        # Poll for SP propagation (Entra ID replication can take 30+ seconds)
        MAX_RETRIES=6
        RETRY_COUNT=0
        SP_OBJECT_ID=""
        while [ $RETRY_COUNT -lt $MAX_RETRIES ]; do
          SP_OBJECT_ID=$(az ad sp show --id "$APP_ID" --query id -o tsv 2>/dev/null || echo "")
          if [ -n "$SP_OBJECT_ID" ] && [ "$SP_OBJECT_ID" != "None" ]; then
            echo "Service principal found: $SP_OBJECT_ID"
            break
          fi
          RETRY_COUNT=$((RETRY_COUNT + 1))
          echo "Waiting for SP propagation (attempt $RETRY_COUNT/$MAX_RETRIES)..."
          sleep 10
        done

        if [ -z "$SP_OBJECT_ID" ] || [ "$SP_OBJECT_ID" = "None" ]; then
          echo "ERROR: Service principal not found after $MAX_RETRIES attempts"
          exit 1
        fi

        # Enable User Assignment Required
        az ad sp update --id "$SP_OBJECT_ID" --set appRoleAssignmentRequired=true

        echo "Service principal created with User Assignment Required = true"
      fi

      # Assign group to Enterprise Application if specified
      if [ -n "$ASSIGNED_GROUP_ID" ]; then
        echo "Assigning group $ASSIGNED_GROUP_ID to enterprise application..."
        az rest --method POST \
          --uri "https://graph.microsoft.com/v1.0/servicePrincipals/$SP_OBJECT_ID/appRoleAssignedTo" \
          --headers "Content-Type=application/json" \
          --body "{\"principalId\": \"$ASSIGNED_GROUP_ID\", \"resourceId\": \"$SP_OBJECT_ID\", \"appRoleId\": \"00000000-0000-0000-0000-000000000000\"}" \
          2>/dev/null || echo "Group assignment may already exist, continuing..."
        echo "Group $ASSIGNED_GROUP_ID assigned to enterprise application"
      fi

      # Write outputs
      echo "Writing outputs to $AZ_SCRIPTS_OUTPUT_PATH"
      jq -n \
        --arg clientId "$APP_ID" \
        --arg clientSecret "$CLIENT_SECRET" \
        --arg tenantId "$TENANT_ID" \
        '{clientId: $clientId, clientSecret: $clientSecret, tenantId: $tenantId}' \
        > "$AZ_SCRIPTS_OUTPUT_PATH"
      echo "Done."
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
