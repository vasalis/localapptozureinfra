# Azure AVM Bicep Agent — Infrastructure-as-Code Instructions

## Objective

Create a complete set of **Azure Bicep IaC templates** using **Azure Verified Modules (AVM)** that provisions the entire OpenClaw-on-Azure infrastructure. This covers **infrastructure only** — no application deployment, no container image push, no CI/CD pipeline. However, it **must** include the Entra ID App Registration and EasyAuth configuration needed to lock down the Container App to specific users.

---

## Architecture Reference

Read these files for full context before starting:

- `docs/architecture/architecture-diagram.md` — Mermaid diagrams (high-level + detailed) and resource summary table
- `docs/architecture/overview.md` — OpenClaw technical characteristics (port, health endpoints, persistent state path)
- `docs/architecture/security.md` — Entra ID authentication flow and EasyAuth implementation details

---

## File Structure to Produce

```
infra/
├── main.bicep                        # Root orchestrator — deploys all modules in correct order
├── main.bicepparam                   # Default parameter values (prod)
├── modules/
│   ├── log-analytics.bicep           # Log Analytics Workspace + Application Insights
│   ├── virtual-network.bicep         # VNet with subnets (snet-aca, snet-pe)
│   ├── key-vault.bicep               # Key Vault + Private Endpoint + secrets
│   ├── storage.bicep                 # Storage Account + File Share + Private Endpoint
│   ├── container-registry.bicep      # Azure Container Registry + Private Endpoint
│   ├── container-app-environment.bicep  # Container Apps Environment (VNet-integrated)
│   ├── container-app.bicep           # Container App (OpenClaw) + volume mount + EasyAuth
│   └── entra-app-registration.bicep  # Entra ID App Registration + Service Principal via deploymentScript
├── environments/
│   ├── dev/
│   │   └── dev.bicepparam            # Dev overrides (smaller SKUs, relaxed settings)
│   └── prod/
│       └── prod.bicepparam           # Prod overrides
```

---

## Resource Specifications

### 1. Log Analytics Workspace + Application Insights

| Property | Value |
|---|---|
| AVM Module | `br/public:avm/res/operational-insights/workspace` |
| Resource Name | `law-openclaw-{environment}` |
| SKU | `PerGB2018` |
| Retention | 30 days (dev) / 90 days (prod) |
| Application Insights | Connected to this workspace, name: `ai-openclaw-{environment}` |
| AVM Module (App Insights) | `br/public:avm/res/insights/component` |

**Deploy this first** — other resources reference the workspace ID.

---

### 2. Virtual Network

| Property | Value |
|---|---|
| AVM Module | `br/public:avm/res/network/virtual-network` |
| Resource Name | `vnet-openclaw-{environment}` |
| Address Space | `10.0.0.0/16` |
| Subnet: `snet-aca` | `10.0.0.0/23` — delegated to `Microsoft.App/environments` |
| Subnet: `snet-pe` | `10.0.2.0/24` — for Private Endpoints (no delegation) |

**Subnet delegation:** `snet-aca` **must** have delegation `Microsoft.App/environments` for Container Apps Environment VNet integration.

**Network Security Group (NSG):** Create a basic NSG on `snet-pe` to restrict traffic. `snet-aca` gets its NSG managed by Container Apps.

---

### 3. Azure Key Vault

| Property | Value |
|---|---|
| AVM Module | `br/public:avm/res/key-vault/vault` |
| Resource Name | `kv-openclaw-{environment}` |
| SKU | `standard` |
| Soft Delete | Enabled, 7 days retention |
| Purge Protection | Enabled (prod), Disabled (dev) |
| RBAC Authorization | `true` (use Azure RBAC, not access policies) |
| Public Network Access | `Disabled` |
| Private Endpoint | On `snet-pe`, private DNS zone `privatelink.vaultcore.azure.net` |
| Secrets to create | `gateway-token` (generate random), `entra-client-secret` (from App Registration output), `provider-api-keys` (placeholder — user populates later) |

**Role Assignment:** The Container App's system-assigned managed identity needs `Key Vault Secrets User` role on this Key Vault.

---

### 4. Storage Account + File Share

| Property | Value |
|---|---|
| AVM Module | `br/public:avm/res/storage/storage-account` |
| Resource Name | `stopenclawprod` / `stopenclawdev` (globally unique, no hyphens) |
| SKU | `Standard_LRS` (dev) / `Standard_ZRS` (prod) |
| Kind | `StorageV2` |
| HTTPS Only | `true` |
| Minimum TLS | `TLS1_2` |
| Public Network Access | `Disabled` |
| Private Endpoint | On `snet-pe`, private DNS zone `privatelink.file.core.windows.net` |
| File Share | Name: `openclaw-data`, quota: `5` GB |

**Important:** The Container Apps Environment needs the storage account name and key to mount this as a volume. Store the storage key in Key Vault and reference it from the Container App environment storage configuration.

---

### 5. Azure Container Registry

| Property | Value |
|---|---|
| AVM Module | `br/public:avm/res/container-registry/registry` |
| Resource Name | `acropenclaw{environment}` (globally unique, alphanumeric only) |
| SKU | `Basic` (dev) / `Standard` (prod — supports Private Endpoint) |
| Admin User | `Disabled` |
| Public Network Access | `Enabled` for Basic (Private Endpoint requires Premium), or `Disabled` for Premium |
| Anonymous Pull | `Disabled` |

**Role Assignment:** The Container App's system-assigned managed identity needs `AcrPull` role on this registry.

**Note on SKU and Private Endpoints:** Private Endpoint for ACR requires **Premium** SKU. For cost optimization, if the user chooses Basic/Standard, skip the ACR Private Endpoint and use managed identity-based pull instead (still secure — no admin credentials). Document this trade-off. If the user wants full private networking, use Premium SKU + Private Endpoint on `snet-pe` with DNS zone `privatelink.azurecr.io`.

---

### 6. Container Apps Environment

| Property | Value |
|---|---|
| AVM Module | `br/public:avm/res/app/managed-environment` |
| Resource Name | `cae-openclaw-{environment}` |
| Log Analytics | Connect to `law-openclaw-{environment}` workspace |
| VNet Integration | Internal: `false` (external ingress), Infrastructure Subnet: `snet-aca` |
| Zone Redundancy | `false` (dev) / `true` (prod) — only on Dedicated plan |
| Workload Profile | Consumption (default) |

**Storage mount:** Register the Azure File Share as a storage mount on the environment level:
- Storage name: `openclawstorage`
- Azure File share name: `openclaw-data`
- Storage account name + access key (from Key Vault)
- Access mode: `ReadWrite`

---

### 7. Container App (OpenClaw Gateway)

| Property | Value |
|---|---|
| AVM Module | `br/public:avm/res/app/container-app` |
| Resource Name | `ca-openclaw-{environment}` |
| Container Apps Environment | Reference `cae-openclaw-{environment}` |
| Managed Identity | System-Assigned = `true` |
| Ingress | External, target port: `18789`, transport: `auto` (HTTP + WebSocket), allow insecure: `false` |
| Min Replicas | `1` |
| Max Replicas | `3` |
| Container Image | `acropenclaw{environment}.azurecr.io/openclaw:latest` (placeholder — CI/CD updates the tag) |
| Container Resources | CPU: `0.5`, Memory: `1Gi` (dev) / CPU: `1.0`, Memory: `2Gi` (prod) |
| Volume Mount | Mount the environment storage `openclawstorage` at `/home/node/.openclaw` |
| Health Probes | Liveness: HTTP GET `/healthz` port `18789`, period 30s. Readiness: HTTP GET `/readyz` port `18789`, period 10s |
| Session Affinity | `sticky` (required for WebSocket connections) |
| Scale Rule | HTTP concurrent requests, default |

**Environment Variables on the container:**
- `OPENCLAW_GATEWAY_BIND` = `lan`
- `OPENCLAW_GATEWAY_TOKEN` = reference from Key Vault secret `gateway-token` (via Container App secret referencing Key Vault)
- `NODE_ENV` = `production`

**Registry configuration:** Use managed identity to pull from ACR (no admin credentials):
```
registries: [
  {
    server: 'acropenclaw{environment}.azurecr.io'
    identity: 'system'
  }
]
```

---

### 8. Entra ID App Registration + EasyAuth Configuration

This is the most complex part. Bicep **cannot natively** create Entra ID App Registrations (they are Microsoft Graph resources, not ARM resources). Use a **`Microsoft.Resources/deploymentScripts`** resource running Azure CLI to create and configure the Entra ID resources.

#### 8a. Deployment Script — Entra ID Setup

| Property | Value |
|---|---|
| Resource Type | `Microsoft.Resources/deploymentScripts` |
| Script Kind | `AzureCLI` |
| Azure CLI Version | `2.60.0` (or latest) |
| Managed Identity | A **User-Assigned Managed Identity** with `Application Administrator` role in Entra ID (required to create app registrations) |

**The script must perform these steps:**

```bash
# 1. Create the App Registration
az ad app create \
  --display-name "OpenClaw-{environment}" \
  --sign-in-audience AzureADMyOrg \
  --enable-id-token-issuance true \
  --web-redirect-uris "https://{CONTAINER_APP_FQDN}/.auth/login/aad/callback"

# 2. Create a client secret
CLIENT_SECRET=$(az ad app credential reset \
  --id $APP_ID \
  --display-name "OpenClaw-EasyAuth-Secret" \
  --query password -o tsv)

# 3. Create the Service Principal (Enterprise Application)
az ad sp create --id $APP_ID

# 4. Enable "User Assignment Required"
SP_ID=$(az ad sp show --id $APP_ID --query id -o tsv)
az ad sp update --id $SP_ID --set appRoleAssignmentRequired=true

# 5. Output the values needed for EasyAuth configuration
echo "{\"clientId\": \"$APP_ID\", \"clientSecret\": \"$CLIENT_SECRET\", \"tenantId\": \"$TENANT_ID\"}" > $AZ_SCRIPTS_OUTPUT_DIRECTORY/result.json
```

**Output:** The deployment script outputs `clientId`, `clientSecret`, and `tenantId`. These are consumed by:
- The Key Vault (store `clientSecret` as secret `entra-client-secret`)
- The Container App EasyAuth configuration

#### 8b. EasyAuth Configuration on the Container App

After the Container App is created and the Entra ID App Registration exists, configure EasyAuth. This is done via the `Microsoft.App/containerApps/authConfigs` sub-resource:

```bicep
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
          clientId: '<APP_REGISTRATION_CLIENT_ID>'
          clientSecretSettingName: 'microsoft-provider-authentication-secret'
          openIdIssuer: 'https://sts.windows.net/<TENANT_ID>/v2.0'
        }
        validation: {
          allowedAudiences: [
            'api://<APP_REGISTRATION_CLIENT_ID>'
          ]
        }
      }
    }
  }
}
```

**The Container App must have a secret** named `microsoft-provider-authentication-secret` with the value of the Entra ID client secret.

---

## Deployment Order (Dependencies)

The `main.bicep` must deploy resources in this order (respecting dependencies):

```
1. Log Analytics Workspace
2. Application Insights (depends on #1)
3. Virtual Network + Subnets
4. Key Vault + Private Endpoint + Private DNS Zone (depends on #3)
5. Storage Account + File Share + Private Endpoint + Private DNS Zone (depends on #3)
6. Container Registry + (optional Private Endpoint) (depends on #3)
7. Container Apps Environment (depends on #1, #3, #5 for storage mount)
8. Entra ID App Registration via Deployment Script (needs a User-Assigned MI with Graph permissions)
9. Container App + EasyAuth authConfig (depends on #6, #7, #8)
   - Role assignments: AcrPull on ACR, Key Vault Secrets User on KV
```

---

## Parameters (main.bicepparam)

The following parameters should be defined:

| Parameter | Type | Description | Example |
|---|---|---|---|
| `environment` | `string` | Environment name (dev/prod) | `'prod'` |
| `location` | `string` | Azure region | `'westeurope'` |
| `openClawImageTag` | `string` | OpenClaw image tag in ACR | `'2026.3.23'` |
| `containerCpu` | `string` | CPU cores for container | `'1.0'` |
| `containerMemory` | `string` | Memory for container | `'2Gi'` |
| `minReplicas` | `int` | Minimum container replicas | `1` |
| `maxReplicas` | `int` | Maximum container replicas | `3` |
| `fileShareQuotaGb` | `int` | File share size in GB | `5` |
| `logRetentionDays` | `int` | Log Analytics retention | `90` |
| `entraUserAssignedMiId` | `string` | Resource ID of User-Assigned MI for Entra ID deployment script | (provided by user) |
| `tags` | `object` | Resource tags | `{ project: 'openclaw', managedBy: 'bicep' }` |

---

## Private DNS Zones

For each Private Endpoint, create and link the corresponding Private DNS Zone to the VNet:

| Service | DNS Zone |
|---|---|
| Key Vault | `privatelink.vaultcore.azure.net` |
| Storage (Files) | `privatelink.file.core.windows.net` |
| ACR (if Premium) | `privatelink.azurecr.io` |

Use AVM module: `br/public:avm/res/network/private-dns-zone`

---

## Role Assignments Summary

| Principal | Resource | Role |
|---|---|---|
| Container App (system MI) | Azure Container Registry | `AcrPull` |
| Container App (system MI) | Azure Key Vault | `Key Vault Secrets User` |
| User-Assigned MI (for deployment script) | Entra ID (tenant level) | `Application Administrator` (or `Cloud Application Administrator`) |

---

## Naming Convention

Follow Azure naming conventions with the pattern: `{resource-abbreviation}-openclaw-{environment}`

| Resource | Abbreviation | Example (prod) |
|---|---|---|
| Resource Group | `rg` | `rg-openclaw-prod` |
| Virtual Network | `vnet` | `vnet-openclaw-prod` |
| Subnet | `snet` | `snet-aca-prod` |
| Key Vault | `kv` | `kv-openclaw-prod` |
| Storage Account | `st` | `stopenclawprod` |
| Container Registry | `acr` | `acropenclawprod` |
| Container Apps Env | `cae` | `cae-openclaw-prod` |
| Container App | `ca` | `ca-openclaw-prod` |
| Log Analytics | `law` | `law-openclaw-prod` |
| App Insights | `ai` | `ai-openclaw-prod` |
| Private Endpoint | `pe` | `pe-kv-openclaw-prod` |
| Private DNS Zone | (standard) | `privatelink.vaultcore.azure.net` |

---

## Tags

Apply these tags to **all** resources:

```bicep
var commonTags = {
  project: 'openclaw'
  environment: environment
  managedBy: 'bicep'
  repository: 'https://github.com/<org>/openclaw-azure'
}
```

---

## Important Constraints

1. **No application deployment** — The Bicep templates provision infrastructure only. The Container App uses a placeholder image (`acropenclaw{env}.azurecr.io/openclaw:latest`). The actual image push happens in the CI/CD pipeline (separate from this scope).
2. **Entra ID resources are not ARM** — Use `Microsoft.Resources/deploymentScripts` with Azure CLI to create App Registrations. This requires a User-Assigned Managed Identity with Entra ID admin permissions.
3. **User assignment is manual** — The Bicep templates create the App Registration and enable `appRoleAssignmentRequired=true`, but **assigning specific users/groups** must be done manually in the Entra Admin Center or via a separate script. Document this as a post-deployment step.
4. **Storage access key** — The Container Apps Environment storage mount requires the storage account access key. Retrieve it in the `main.bicep` using `listKeys()` function and pass it to the environment module.
5. **AVM module versions** — Always pin AVM modules to a specific version (check https://aka.ms/avm/bicep for latest). Example: `br/public:avm/res/key-vault/vault:0.9.0`.
6. **WebSocket support** — The Container App ingress transport must be set to `auto` (not `http`) to support WebSocket upgrade requests from OpenClaw.
7. **Session affinity** — Set `sticky sessions` on the Container App ingress so WebSocket connections are routed to the same replica.

---

## Post-Deployment Steps (Document for the user)

After `az deployment group create` completes:

1. **Assign users to the Enterprise Application** — In Entra Admin Center → Enterprise Applications → "OpenClaw-{environment}" → Users and groups → Add user/group.
2. **Push the OpenClaw image to ACR** — `docker pull ghcr.io/openclaw/openclaw:<tag>` then `docker tag ... acropenclaw{env}.azurecr.io/openclaw:<tag>` then `docker push ...`
3. **Populate API key secrets in Key Vault** — Add provider API keys (e.g., OpenAI, Anthropic) to the `provider-api-keys` secret in Key Vault.
4. **Verify EasyAuth** — Open the Container App URL in a browser and confirm redirect to Microsoft sign-in.

---

## Validation Checklist

When the Bicep templates are complete, verify:

- [ ] `az bicep build --file infra/main.bicep` compiles without errors
- [ ] All AVM modules are pinned to specific versions
- [ ] All resources have `commonTags` applied
- [ ] Key Vault has RBAC authorization enabled (not access policies)
- [ ] Storage Account has public access disabled + private endpoint
- [ ] Container App ingress is HTTPS-only with `allowInsecure: false`
- [ ] Container App has health probes configured (`/healthz`, `/readyz`)
- [ ] Container App pulls from ACR using managed identity (no admin credentials)
- [ ] EasyAuth `authConfig` redirects unauthenticated requests to login
- [ ] Private DNS Zones are linked to the VNet
- [ ] Role assignments exist for Container App MI → ACR (AcrPull) and KV (Key Vault Secrets User)
- [ ] `main.bicep` exposes all required outputs listed in the Bicep Outputs section below
- [ ] Every module file follows the naming and folder conventions in the Output File Map

---

## Bicep Outputs

`main.bicep` **must** expose the following outputs. Use **exactly** these names and types — downstream CI/CD and operational scripts depend on them.

### main.bicep outputs

| Output Name | Type | Description | Source |
|---|---|---|---|
| `resourceGroupName` | `string` | Name of the resource group | Parameter echo |
| `vnetName` | `string` | Virtual Network resource name | VNet module |
| `vnetId` | `string` | Virtual Network resource ID | VNet module |
| `containerAppEnvironmentName` | `string` | Container Apps Environment name | CAE module |
| `containerAppName` | `string` | Container App resource name | Container App module |
| `containerAppFqdn` | `string` | Container App fully qualified domain name (HTTPS URL) | Container App module |
| `containerRegistryName` | `string` | ACR name (e.g. `acropenclawprod`) | ACR module |
| `containerRegistryLoginServer` | `string` | ACR login server (e.g. `acropenclawprod.azurecr.io`) | ACR module |
| `keyVaultName` | `string` | Key Vault resource name | Key Vault module |
| `keyVaultUri` | `string` | Key Vault URI (e.g. `https://kv-openclaw-prod.vault.azure.net/`) | Key Vault module |
| `storageAccountName` | `string` | Storage Account name | Storage module |
| `fileShareName` | `string` | Azure File Share name (`openclaw-data`) | Storage module |
| `logAnalyticsWorkspaceId` | `string` | Log Analytics Workspace resource ID | Log Analytics module |
| `appInsightsConnectionString` | `string` | Application Insights connection string | App Insights module |
| `entraAppClientId` | `string` | Entra ID App Registration Client ID | Deployment Script output |
| `containerAppManagedIdentityPrincipalId` | `string` | Container App system-assigned MI principal ID | Container App module |

### Module-level outputs

Each module must output the values that `main.bicep` needs to wire into dependent modules and into its own output block. At minimum:

| Module File | Required Outputs |
|---|---|
| `log-analytics.bicep` | `workspaceId`, `workspaceName`, `workspaceCustomerId`, `workspaceSharedKey` |
| `virtual-network.bicep` | `vnetId`, `vnetName`, `subnetAcaId`, `subnetPeId` |
| `key-vault.bicep` | `keyVaultName`, `keyVaultId`, `keyVaultUri` |
| `storage.bicep` | `storageAccountName`, `storageAccountId`, `fileShareName`, `storageAccountKey` (marked `@secure()`) |
| `container-registry.bicep` | `registryName`, `registryId`, `registryLoginServer` |
| `container-app-environment.bicep` | `environmentId`, `environmentName`, `defaultDomain` |
| `container-app.bicep` | `containerAppName`, `containerAppId`, `containerAppFqdn`, `managedIdentityPrincipalId` |
| `entra-app-registration.bicep` | `clientId`, `tenantId` |

Mark any sensitive output with `@secure()` decorator (e.g. `storageAccountKey`, `workspaceSharedKey`).

---

## Output File Map — Exact Folder and Naming

**All Bicep files MUST be placed in the `infra/` folder** under the workspace root (`c:\00_SourceCode\DevDaysPresentation\infra\`). Use **exactly** the file names and paths below. Do not deviate from this structure.

```
infra/
│
│   # ── Root orchestrator ──
├── main.bicep                              # Deploys all modules; exposes all outputs above
├── main.bicepparam                         # Default parameter file (prod values)
│
│   # ── Modules (one per resource group) ──
├── modules/
│   ├── log-analytics.bicep                 # Log Analytics Workspace
│   ├── app-insights.bicep                  # Application Insights (separate from log-analytics)
│   ├── virtual-network.bicep               # VNet + subnets + NSGs
│   ├── private-dns-zones.bicep             # All Private DNS Zones + VNet links
│   ├── key-vault.bicep                     # Key Vault + PE + secrets
│   ├── storage.bicep                       # Storage Account + File Share + PE
│   ├── container-registry.bicep            # Azure Container Registry (+ PE if Premium)
│   ├── container-app-environment.bicep     # Container Apps Environment + storage mount
│   ├── container-app.bicep                 # Container App + health probes + volume + EasyAuth authConfig
│   └── entra-app-registration.bicep        # Deployment Script for Entra ID App Reg + SP
│
│   # ── Environment parameter overrides ──
├── environments/
│   ├── dev/
│   │   └── dev.bicepparam                  # Dev-specific values (smaller SKUs, shorter retention)
│   └── prod/
│       └── prod.bicepparam                 # Prod-specific values (ZRS storage, longer retention)
```

**File naming rules:**
- All `.bicep` files use **lowercase kebab-case** (e.g. `container-app-environment.bicep`, not `ContainerAppEnvironment.bicep`)
- All `.bicepparam` files use **lowercase** names matching their environment (e.g. `dev.bicepparam`, `prod.bicepparam`)
- Module files go in `infra/modules/` — not nested deeper
- Parameter files go in `infra/environments/{env}/`
- The root `main.bicep` and `main.bicepparam` go directly in `infra/`

**Deployment command (for reference — not part of the agent's scope):**

```bash
# Deploy prod
az deployment group create \
  --resource-group rg-openclaw-prod \
  --template-file infra/main.bicep \
  --parameters infra/environments/prod/prod.bicepparam

# Deploy dev
az deployment group create \
  --resource-group rg-openclaw-dev \
  --template-file infra/main.bicep \
  --parameters infra/environments/dev/dev.bicepparam
```
