# OpenClaw on Azure Container Apps

Deploy [OpenClaw](https://github.com/openclaw/openclaw) on Azure Container Apps with Entra ID authentication, private networking, and Infrastructure as Code (Bicep).

The same infrastructure can also run [Open WebUI](https://github.com/open-webui/open-webui) — just pass `-App openwebui` instead of `-App openclaw` at deploy time.

## What This Deploys

| Resource | Purpose |
|---|---|
| Virtual Network | Private networking with subnets for Container Apps and Private Endpoints |
| Container Apps Environment | Managed hosting platform for the container |
| Container App | Runs the container image with EasyAuth (Entra ID) |
| Azure Container Registry | Stores the container image |
| Key Vault | Stores the Entra app client secret and provider API keys |
| Storage Account | File share for persistent app state (e.g., OpenClaw's `~/.openclaw/` directory) |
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

**OpenClaw (default):**
```powershell
# First deployment (imports OpenClaw image into ACR)
.\scripts\deploy.ps1 -App openclaw -Environment dev -ImportImage -Location northeurope

# Subsequent deployments (image already in ACR)
.\scripts\deploy.ps1 -App openclaw -Environment dev
```

**Open WebUI (alternative):**
```powershell
# First deployment (imports OpenWebUI image into ACR)
.\scripts\deploy.ps1 -App openwebui -Environment dev -ImportImage -Location northeurope

# Subsequent deployments
.\scripts\deploy.ps1 -App openwebui -Environment dev
```

The script runs a clean two-phase deployment:

1. **Phase 1 (Foundation):** Deploys VNet, ACR, Key Vault, Storage, Container Apps Environment, Entra App Registration, DNS zones, and monitoring
2. **Imports** the container image into ACR (when `-ImportImage` is specified)
3. **Phase 2 (Application):** Deploys the Container App with app-specific config (port, probes, env vars) and EasyAuth
4. **Verifies** the Container App is healthy

This avoids the chicken-and-egg problem — ACR exists before the image is imported, and the image exists before the Container App is created.

Optional parameters:
- `-Location northeurope` — Override the Azure region
- `-ResourceGroupName "my-custom-rg"` — Override the default resource group name
- `-ImageTag "2026.3.1"` — Override the default image tag

### Step 4 — Assign Users

After deployment, you must grant users access to the app:

1. Go to **Entra Admin Center** → **Enterprise Applications**
2. Find the app named `openclaw-{environment}` (e.g., `openclaw-dev`)
3. Go to **Users and groups** → **Add user/group**
4. Assign the users or groups that should have access

### Step 5 — Authenticate GitHub Copilot (OpenClaw Only)

OpenClaw uses GitHub's OAuth device flow to authenticate with GitHub Copilot models. This is an interactive one-time step that cannot be automated.

1. **Connect to the container:**

   ```powershell
   az containerapp exec --name ca-openclaw-dev --resource-group rg-openclaw-dev
   ```

2. **Run the auth command inside the container:**

   ```sh
   openclaw models auth login-github-copilot
   ```

3. **Complete the device flow:**
   - The command prints a one-time code and a URL (`https://github.com/login/device`)
   - Open that URL in your browser, paste the code, and authorize the application
   - Wait for the CLI to confirm authentication succeeded

4. **Exit the container:**

   ```sh
   exit
   ```

> **Note:** The OAuth token is persisted on the Azure File Share volume mount (`/home/node/.openclaw/`), so it survives container restarts. Your GitHub account must have an active **GitHub Copilot subscription**.

### Step 6 — Open the App

Navigate to the Container App URL printed at the end of the deployment. You'll be redirected to Microsoft login, and after sign-in, the app loads.

For OpenClaw, you can also access the Control UI at the URL printed by the deploy script (includes the gateway token).

## Project Structure

```
infra/
  main.bicep                 # Foundation infrastructure (VNet, ACR, KV, CAE, Entra, etc.)
  app.bicep                  # Application deployment (Container App + role assignments)
  environments/
    dev/dev.bicepparam        # Dev environment parameters
    prod/prod.bicepparam      # Prod environment parameters
  modules/                    # One Bicep module per resource type
scripts/
  bootstrap.ps1               # One-time MI + Entra role setup
  deploy.ps1                  # Two-phase deployment orchestration
docs/
  architecture/               # Architecture docs, diagrams, WAF assessment
  decisions/                  # Architecture Decision Records
```

## Known Limitations

- **Data persistence (OpenWebUI):** OpenWebUI uses SQLite on ephemeral container storage by default — data is lost on container restart. For production, configure a persistent database via the app's `DATABASE_URL` environment variable. OpenClaw persists its data to an Azure File Share mount, so its state survives restarts.
- **LLM provider:** For OpenClaw, authenticate GitHub Copilot via Step 5 above or configure other providers through the Control UI. For OpenWebUI, configure an LLM backend (OpenAI, Anthropic, Ollama, etc.) through the admin UI after deployment.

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
