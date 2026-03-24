# OpenClaw on Azure — Architecture Diagram

## Decision

**Azure Container Apps** with Entra ID EasyAuth, backed by Azure File Share for persistent storage, monitored via Log Analytics, and deployed through GitHub Actions.

## High-Level Architecture

```mermaid
flowchart LR
    classDef user fill:#D4E6F1,stroke:#2874A6,stroke-width:2px,color:#1B4F72
    classDef identity fill:#F5CBA7,stroke:#CA6F1E,stroke-width:2px,color:#784212
    classDef azure fill:#AED6F1,stroke:#2E86C1,stroke-width:2px,color:#1A5276
    classDef storage fill:#FAD7A0,stroke:#D68910,stroke-width:2px,color:#7E5109
    classDef monitor fill:#D2B4DE,stroke:#7D3C98,stroke-width:2px,color:#4A235A
    classDef cicd fill:#A9DFBF,stroke:#27AE60,stroke-width:2px,color:#1E8449
    classDef registry fill:#F9E79F,stroke:#B7950B,stroke-width:2px,color:#7D6608

    User["👤 User\n(Browser)"]:::user

    EntraID["🔐 Microsoft\nEntra ID"]:::identity

    subgraph Azure ["☁️ Azure"]
        direction TB
        ACR["📦 Container Registry\n(ACR)"]:::registry
        EasyAuth["🛡️ EasyAuth\n(Auth Middleware)"]:::azure
        ContainerApp["⚙️ Container App\n(OpenClaw Gateway)"]:::azure
        FileShare["💾 Azure Files\n(Persistent Storage)"]:::storage
        KeyVault["🔑 Key Vault\n(Secrets)"]:::storage
        LogAnalytics["📊 Log Analytics\n(Monitoring)"]:::monitor
    end

    GitHub["🚀 GitHub Actions\n(CI/CD)"]:::cicd

    User -->|"HTTPS"| EasyAuth
    EasyAuth <-->|"Authenticate"| EntraID
    EasyAuth -->|"Authorized\ntraffic only"| ContainerApp
    GitHub -->|"Build, scan\n& push image"| ACR
    ACR -->|"Pull image"| ContainerApp
    ContainerApp -->|"Mount"| FileShare
    ContainerApp -->|"Read secrets"| KeyVault
    ContainerApp -->|"Logs"| LogAnalytics
```

---

## Detailed Architecture (Reference)

```mermaid
flowchart TB
    %% ── Styling ──
    classDef user fill:#D4E6F1,stroke:#2874A6,stroke-width:2px,color:#1B4F72
    classDef entra fill:#F5CBA7,stroke:#CA6F1E,stroke-width:2px,color:#784212
    classDef network fill:#D5F5E3,stroke:#1E8449,stroke-width:2px,color:#145A32
    classDef compute fill:#AED6F1,stroke:#2E86C1,stroke-width:2px,color:#1A5276
    classDef storage fill:#FAD7A0,stroke:#D68910,stroke-width:2px,color:#7E5109
    classDef monitor fill:#D2B4DE,stroke:#7D3C98,stroke-width:2px,color:#4A235A
    classDef cicd fill:#A9DFBF,stroke:#27AE60,stroke-width:2px,color:#1E8449
    classDef registry fill:#F9E79F,stroke:#B7950B,stroke-width:2px,color:#7D6608

    %% ── Users & Identity ──
    subgraph USERS ["👤 Users"]
        U["Authorized Users\n(Browser / WebSocket Client)"]
    end

    subgraph IDENTITY ["🔐 Microsoft Entra ID"]
        AAD["Entra ID Tenant\n(Identity Provider)"]
        APP_REG["App Registration\n(Client ID + Secret)"]
        SP["Enterprise Application\n(User Assignment Required = true)"]
        ASSIGNED["Assigned Users / Groups\n(alice@company.com, bob@company.com)"]

        APP_REG --> SP
        SP --> ASSIGNED
    end

    %% ── Azure Resource Group ──
    subgraph RG ["📦 Resource Group: rg-openclaw-prod"]

        %% ── Networking ──
        subgraph NETWORK ["🌐 Networking"]
            VNET["Virtual Network\nvnet-openclaw"]
            SUBNET_ACA["Subnet: snet-aca\n(Container Apps Environment)"]
            SUBNET_PE["Subnet: snet-pe\n(Private Endpoints)"]

            VNET --> SUBNET_ACA
            VNET --> SUBNET_PE
        end

        %% ── Compute ──
        subgraph COMPUTE ["⚙️ Azure Container Apps"]
            ACA_ENV["Container Apps Environment\ncae-openclaw"]
            EASYAUTH["EasyAuth Sidecar\n(Built-in Auth Middleware)"]
            ACA_APP["Container App: ca-openclaw\nImage: acropenclaw.azurecr.io/openclaw:<version>\nPort: 18789\nMin replicas: 1 | Max: 3"]
            MI["Managed Identity\n(System-Assigned)"]

            ACA_ENV --> EASYAUTH
            EASYAUTH -->|"✅ Authenticated"| ACA_APP
            ACA_APP -.- MI
        end

        %% ── Storage ──
        subgraph STORAGE ["💾 Persistent Storage"]
            SA["Storage Account\nstopenclawprod\n(Encrypted at rest)"]
            FS["Azure File Share\nopenclaw-data\n(~/.openclaw/ mount)"]
            PE_SA["Private Endpoint\n(Storage → snet-pe)"]

            SA --> FS
            SA -.- PE_SA
        end

        %% ── Secrets ──
        subgraph SECRETS ["🔑 Secrets Management"]
            KV["Azure Key Vault\nkv-openclaw-prod"]
            PE_KV["Private Endpoint\n(Key Vault → snet-pe)"]
            SEC1["Secret: gateway-token"]
            SEC2["Secret: entra-client-secret"]
            SEC3["Secret: provider-api-keys"]

            KV --> SEC1
            KV --> SEC2
            KV --> SEC3
            KV -.- PE_KV
        end

        %% ── Monitoring ──
        subgraph MONITORING ["📊 Observability"]
            LAW["Log Analytics Workspace\nlaw-openclaw"]
            AI["Application Insights\nai-openclaw"]
            ALERTS["Alert Rules\n(Health probe failures,\nHigh error rate,\nContainer restarts)"]

            LAW --> AI
            LAW --> ALERTS
        end

    end

        %% ── Container Registry ──
        subgraph REGISTRY ["📦 Container Registry"]
            ACR["Azure Container Registry\nacropenclaw.azurecr.io\n(Basic SKU)"]
            PE_ACR["Private Endpoint\n(ACR → snet-pe)"]

            ACR -.- PE_ACR
        end

    end

    %% ── CI/CD ──
    subgraph CICD ["🚀 CI/CD"]
        GH["GitHub Repository"]
        GHA["GitHub Actions\nWorkflow: deploy.yml"]
        GHCR["ghcr.io/openclaw/openclaw\n(Upstream Source)"]

        GH --> GHA
        GHA -->|"1. Pull upstream image"| GHCR
    end

    %% ── Connections ──
    U -->|"HTTPS request"| EASYAUTH
    EASYAUTH -->|"Redirect unauthenticated\nto login"| AAD
    AAD -->|"Validate credentials\n+ check user assignment"| EASYAUTH
    EASYAUTH -->|"Forward authenticated\nrequest (HTTP headers)"| ACA_APP

    SUBNET_ACA --- ACA_ENV
    SUBNET_PE --- PE_SA
    SUBNET_PE --- PE_KV
    SUBNET_PE --- PE_ACR

    GHA -->|"2. Scan & push\nto ACR"| ACR
    GHA -->|"3. Deploy Bicep +\nUpdate container image"| ACA_APP
    ACA_APP -->|"Pull image"| ACR

    MI -->|"Access secrets"| KV
    MI -->|"Pull images"| ACR
    ACA_APP -->|"Mount volume"| FS
    ACA_APP -->|"Logs & metrics"| LAW

    %% ── Apply Styles ──
    class U user
    class AAD,APP_REG,SP,ASSIGNED entra
    class VNET,SUBNET_ACA,SUBNET_PE network
    class ACA_ENV,EASYAUTH,ACA_APP,MI compute
    class SA,FS,PE_SA storage
    class KV,PE_KV,SEC1,SEC2,SEC3 storage
    class ACR,PE_ACR registry
    class LAW,AI,ALERTS monitor
    class GH,GHA cicd
    class GHCR registry
```

## Authentication Flow (Sequence)

```mermaid
sequenceDiagram
    actor User as 👤 Authorized User
    participant Browser
    participant EasyAuth as EasyAuth Sidecar
    participant EntraID as Microsoft Entra ID
    participant OpenClaw as OpenClaw Container<br/>(port 18789)

    User->>Browser: Navigate to https://openclaw.example.com
    Browser->>EasyAuth: GET / (no auth cookie)
    EasyAuth->>Browser: 302 Redirect to login.microsoftonline.com
    Browser->>EntraID: Show Microsoft sign-in page
    User->>EntraID: Enter credentials

    EntraID->>EntraID: Validate credentials
    EntraID->>EntraID: Check User Assignment Required

    alt User IS assigned to the app
        EntraID->>Browser: 302 Redirect with auth code → /.auth/login/aad/callback
        Browser->>EasyAuth: GET /.auth/login/aad/callback?code=xxx
        EasyAuth->>EntraID: Exchange code for tokens
        EntraID-->>EasyAuth: ID token + access token
        EasyAuth->>EasyAuth: Set auth session cookie
        EasyAuth->>Browser: 302 Redirect to /
        Browser->>EasyAuth: GET / (with auth cookie)
        EasyAuth->>EasyAuth: Validate cookie, inject headers
        EasyAuth->>OpenClaw: Forward request with<br/>X-MS-CLIENT-PRINCIPAL-NAME<br/>X-MS-CLIENT-PRINCIPAL-ID
        OpenClaw-->>Browser: OpenClaw Control UI
    else User is NOT assigned
        EntraID->>Browser: AADSTS50105 — Access denied
    end

    Note over Browser,OpenClaw: Subsequent requests use the session cookie (no re-login)
    Browser->>EasyAuth: GET /api/... (with cookie)
    EasyAuth->>OpenClaw: Forward (authenticated)
    OpenClaw-->>Browser: Response

    Note over Browser,OpenClaw: WebSocket upgrade also passes through EasyAuth
    Browser->>EasyAuth: WS upgrade ws://.../:18789
    EasyAuth->>OpenClaw: Forward WS (authenticated)
    OpenClaw-->>Browser: WebSocket established ✅
```

## Resource Summary

| Resource | Name | Purpose |
|---|---|---|
| **Resource Group** | `rg-openclaw-prod` | Logical container for all resources |
| **Virtual Network** | `vnet-openclaw` | Network isolation, private communication |
| **Subnet (ACA)** | `snet-aca` | Hosts Container Apps Environment |
| **Subnet (PE)** | `snet-pe` | Private Endpoints for Storage + Key Vault |
| **Container Apps Environment** | `cae-openclaw` | Managed environment for container apps |
| **Container App** | `ca-openclaw` | OpenClaw Gateway (image from ACR) |
| **Container Registry** | `acropenclaw` | Azure Container Registry (Basic SKU) — mirrors & scans images |
| **EasyAuth** | (built-in) | Entra ID authentication middleware |
| **Managed Identity** | System-assigned | Passwordless access to Key Vault |
| **Storage Account** | `stopenclawprod` | Hosts file share for persistent data |
| **Azure File Share** | `openclaw-data` | Mounted as `~/.openclaw/` in container |
| **Key Vault** | `kv-openclaw-prod` | Stores gateway token, client secret, API keys |
| **Log Analytics** | `law-openclaw` | Centralized logging and diagnostics |
| **Application Insights** | `ai-openclaw` | Application performance monitoring |
| **Alert Rules** | (multiple) | Health probe failures, errors, container restarts |
| **Private Endpoints** | (Storage + KV + ACR) | Ensure storage/secrets/image pull traffic stays on VNet |
| **Entra ID App Registration** | `OpenClaw-Production` | OAuth2 app for EasyAuth |
| **Enterprise Application** | (auto-created) | User Assignment Required = true |

## WAF Pillar Alignment

| Pillar | How This Architecture Addresses It |
|---|---|
| **Security** | Entra ID EasyAuth (zero-trust auth), VNet integration, Private Endpoints (no public storage/KV/ACR), Managed Identity (no stored credentials), Key Vault for secrets, HTTPS-only ingress, ACR image scanning |
| **Reliability** | Health probes (`/healthz`, `/readyz`), min 1 replica (always-on), auto-restart on failure, Azure Files (LRS/ZRS redundancy), Alert Rules for automated incident detection |
| **Performance** | Consumption plan auto-scales 1→3 replicas, WebSocket session affinity, Azure Files low-latency mount, Container Apps KEDA scaling |
| **Cost Optimization** | Consumption-based pricing (pay-per-use), free EasyAuth, free managed certificates, single container (minimal footprint), alerts prevent runaway costs |
| **Operational Excellence** | Bicep IaC (repeatable deployments), GitHub Actions CI/CD (build → scan → push to ACR → deploy), Log Analytics centralized logging, Application Insights APM, separate dev/prod environments, pinned image versions in ACR |