# ADR-001: Compute Platform Selection for OpenClaw

## Status

**PROPOSED** — Awaiting decision

## Context

We need to deploy OpenClaw (a containerized Node.js Gateway with WebSocket support and persistent state) on Azure, locked down to specific Entra ID users. The platform must support:

- Long-lived container with WebSocket connections
- Persistent storage for config, credentials, and session data
- Built-in or easy Entra ID authentication integration
- Health check probes (`/healthz`, `/readyz`)
- HTTPS termination with custom domain support

## Options

### Comparison Table

| Criteria | **Option A: Azure Container Apps (ACA)** | **Option B: Azure App Service (Web App for Containers)** | **Option C: Azure Kubernetes Service (AKS)** |
|---|---|---|---|
| **Complexity** | Low — serverless container platform, minimal infra management | Low — PaaS with built-in container support | High — full Kubernetes cluster to manage |
| **WebSocket Support** | ✅ Native (session affinity configurable) | ✅ Native (ARR affinity) | ✅ Native (Ingress controller) |
| **Entra ID Auth** | ✅ Built-in EasyAuth — zero code changes | ✅ Built-in EasyAuth — zero code changes | ⚠️ Manual — requires configuring an ingress + OAuth2 proxy or app-level code |
| **Persistent Storage** | ✅ Azure Files volume mounts | ✅ Azure Files / local persistent storage | ✅ Persistent Volume Claims (Azure Disks/Files) |
| **Health Probes** | ✅ Liveness + readiness probes | ✅ Health check endpoint | ✅ Full probe support |
| **Scaling** | Auto-scale (0→N), KEDA-based rules | Manual or auto-scale (1→N) | Full HPA/VPA/KEDA, scales 0→N |
| **Cost (single instance)** | 💰 Very low — consumption plan, pay-per-use | 💰💰 Low-Medium — always-on plan (B1/P1v3) | 💰💰💰 Medium-High — cluster node costs even idle |
| **Networking** | VNet integration, private endpoints, internal-only ingress | VNet integration, private endpoints, access restrictions | Full VNet control, Network Policies, private cluster |
| **Custom Domain + TLS** | ✅ Built-in managed certificates | ✅ Built-in managed certificates | ⚠️ Requires cert-manager or App Gateway |
| **Monitoring** | Azure Monitor, Log Analytics, built-in metrics | Azure Monitor, App Insights, built-in diagnostics | Azure Monitor, Container Insights, Prometheus |
| **Ops Overhead** | Minimal — Microsoft manages the infrastructure | Minimal — Microsoft manages the platform | Significant — cluster upgrades, node pools, RBAC |
| **Maturity for Containers** | Purpose-built for containers & microservices | General PaaS adapted for containers | Enterprise-grade, full Kubernetes |

### Detailed Pros & Cons

#### Option A: Azure Container Apps (ACA) ⭐ Recommended

**Pros:**
- **Built-in Entra ID EasyAuth** — authenticates users at the platform level before traffic reaches OpenClaw. Zero code changes required. Can restrict to specific users/groups via Entra ID App Registration.
- **Consumption-based pricing** — pay only for resources used; ideal for a single-user or small-group personal assistant.
- **Native container support** — pulls directly from `ghcr.io/openclaw/openclaw`, supports Dockerfile builds.
- **Azure Files volume mounts** — persistent storage for `~/.openclaw/` config and workspace.
- **Managed TLS & custom domains** — free managed certificates.
- **Health probes** — natively supports liveness/readiness probes on `/healthz` and `/readyz`.
- **VNet integration** — can be deployed into a private VNet for zero-trust networking.
- **Minimal ops** — no cluster management, automatic patching.

**Cons:**
- Session affinity for WebSockets requires configuration (sticky sessions).
- Consumption plan has cold-start latency; Dedicated plan avoids this but costs more.
- Less fine-grained networking control compared to AKS.

---

#### Option B: Azure App Service (Web App for Containers)

**Pros:**
- **Built-in Entra ID EasyAuth** — same zero-code-change authentication as ACA.
- **Mature platform** — battle-tested PaaS, extensive documentation.
- **Always-on** — no cold start (on Basic tier and above).
- **Deployment slots** — blue/green deployments built-in.
- **WebSocket support** — well-tested with ARR affinity.

**Cons:**
- More expensive at idle — even the cheapest always-on plan (B1) costs ~$13/month.
- Less container-native — originally built for code deployments, container support added later.
- Scaling model is instance-based, not as granular as ACA.
- Premium plans needed for VNet integration.

---

#### Option C: Azure Kubernetes Service (AKS)

**Pros:**
- **Maximum control** — full Kubernetes API, Network Policies, pod security.
- **Enterprise-grade** — ideal for multi-service, multi-team workloads.
- **Ecosystem** — Helm, ArgoCD, Istio, any CNCF tool.

**Cons:**
- **Massive overkill** for a single container deployment.
- **No built-in EasyAuth** — must configure OAuth2 Proxy, Azure AD Pod Identity, or app-level auth.
- **High ops overhead** — cluster upgrades, node pool management, RBAC.
- **Highest cost** — minimum 1 node (~$60+/month for a Standard_B2s) even when idle.

## WAF Pillar Assessment Summary

| WAF Pillar | ACA | App Service | AKS |
|---|---|---|---|
| **Security** | ✅ EasyAuth + VNet + Managed Identity | ✅ EasyAuth + VNet + Managed Identity | ⚠️ Manual auth config |
| **Reliability** | ✅ Built-in replicas + health probes | ✅ Always-on + health checks | ✅ Pod replicas + self-healing |
| **Performance** | ✅ Auto-scale, low latency | ✅ Predictable, always-on | ✅ Full control |
| **Cost** | ✅ Best (consumption-based) | ⚠️ Moderate (always-on) | ❌ Highest (cluster overhead) |
| **Ops Excellence** | ✅ Minimal management | ✅ Minimal management | ⚠️ High management |

## Recommendation

**Option A: Azure Container Apps** is the recommended choice because:

1. It offers **built-in Entra ID EasyAuth** with zero code changes — the simplest path to restrict access to specific users.
2. It is **purpose-built for containers** and natively supports the OpenClaw Docker image.
3. It provides the **lowest cost** via consumption-based pricing.
4. It has **minimal operational overhead** while still supporting VNet integration, managed TLS, health probes, and persistent storage.
5. It aligns best across **all 5 WAF pillars** for this workload profile (single stateful container, small user base).

## Decision

**⏳ Pending your selection.** Please review the options above and let me know which option you'd like to proceed with (A, B, or C), and I'll create the full architecture diagram and implementation plan.
