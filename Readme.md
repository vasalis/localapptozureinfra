# Open WebUI on Azure Container Apps

Deploy [Open WebUI](https://github.com/open-webui/open-webui) on Azure Container Apps with Entra ID authentication, private networking, and Infrastructure as Code (Bicep).

## What This Deploys

| Resource | Purpose |
|---|---|
| Virtual Network | Private networking with subnets for Container Apps and Private Endpoints |
| Container Apps Environment | Managed hosting platform for the Open WebUI container |
| Container App | Runs the Open WebUI image with EasyAuth (Entra ID) |
| Azure Container Registry | Stores the Open WebUI container image |
| Key Vault | Stores the Entra app client secret and provider API keys |
| Storage Account | File share (available for future use) |
| Log Analytics + App Insights | Monitoring and diagnostics |
| Private DNS Zones | DNS resolution for private endpoints (ACR, KV, Storage) |
| Entra ID App Registration | OAuth app for EasyAuth authentication |

All resources are deployed using [Azure Verified Modules (AVM)](https://azure.github.io/Azure-Verified-Modules/) via Bicep.

## Prerequisites

- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) (2.60+) with Bicep CLI
- An Azure subscription
- **Global Administrator** or **Privileged Role Administrator** permissions (for the one-time bootstrap step)
- PowerShell 7+

## Deployment Steps

### Step 1 — Bootstrap (One-Time)

Create a User-Assigned Managed Identity with the **Application Administrator** Entra directory role. This MI is used by the deployment to create/manage the Entra ID App Registration.

```powershell
.\scripts\bootstrap.ps1 -ResourceGroupName "rg-openclaw-identity" `
                         -Location "westeurope" `
                         -ManagedIdentityName "mi-openclaw-entra-admin"
```

Copy the **MI Resource ID** from the output (format: `/subscriptions/.../Microsoft.ManagedIdentity/userAssignedIdentities/...`).

### Step 2 — Configure Parameters

Open the appropriate parameter file and paste the MI Resource ID:

- **Dev:** `infra/environments/dev/dev.bicepparam`
- **Prod:** `infra/environments/prod/prod.bicepparam`

Replace the placeholder:

```
param entraUserAssignedMiId = '<REPLACE-WITH-USER-ASSIGNED-MI-RESOURCE-ID>'
```

### Step 3 — Deploy

```powershell
.\scripts\deploy.ps1 -Environment dev -SourceImage "ghcr.io/open-webui/open-webui:latest"
```

The script handles everything automatically:
1. Creates the resource group
2. Deploys all infrastructure via Bicep
3. Imports the container image into ACR
4. Assigns the AcrPull role to the Container App's managed identity
5. Re-deploys to ensure the Container App picks up the image
6. Verifies the app is healthy

### Step 4 — Assign Users

After deployment, you must grant users access to the app:

1. Go to **Entra Admin Center** → **Enterprise Applications**
2. Find the app named `openclaw-{environment}` (e.g., `openclaw-dev`)
3. Go to **Users and groups** → **Add user/group**
4. Assign the users or groups that should have access

### Step 5 — Open the App

Navigate to the Container App URL printed at the end of the deployment. You'll be redirected to Microsoft login, and after sign-in, Open WebUI loads.

## Project Structure

```
infra/
  main.bicep                 # Root orchestrator (12 deployment steps)
  environments/
    dev/dev.bicepparam        # Dev environment parameters
    prod/prod.bicepparam      # Prod environment parameters
  modules/                    # One Bicep module per resource type
scripts/
  bootstrap.ps1               # One-time MI + Entra role setup
  deploy.ps1                  # Full deployment orchestration
docs/
  architecture/               # Architecture docs, diagrams, WAF assessment
  decisions/                  # Architecture Decision Records
```

## Known Limitations

- **Data persistence:** Open WebUI uses SQLite on ephemeral container storage. Data is lost on container restart. For production, configure PostgreSQL via Open WebUI's `DATABASE_URL` environment variable.
- **Chicken-and-egg:** The first deployment requires two Bicep runs — the container image can't be in ACR until ACR exists, but the Container App expects the image at creation time. The deploy script handles this automatically.
- **LLM provider:** Open WebUI needs an LLM backend (OpenAI, Anthropic, Ollama, etc.) configured after deployment through its admin UI.

---

## Demo Preparation

### Install GitHub Copilot

```
npm install -g @github/copilot
```

### Install Prerequisites

1. https://awesome-copilot.github.com/
2. https://github.com/github/awesome-copilot/tree/main/plugins/azure-cloud-development

### Install on VS Code

1. Set `chat.plugins.enabled` → `true`
2. https://code.visualstudio.com/docs/copilot/customization/agent-plugins
3. VS Code → Extensions
4. `@agentPlugins` → azure-cloud-development
