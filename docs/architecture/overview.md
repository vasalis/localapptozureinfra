# OpenClaw on Azure — Architecture Overview

## Project Context

**OpenClaw** is a personal AI assistant (Node.js/TypeScript) that runs as a long-lived **Gateway** process with a WebSocket control plane on port `18789`. It connects to multiple messaging channels (WhatsApp, Telegram, Slack, Discord, etc.) and provides a Control UI served directly from the Gateway.

### Key Technical Characteristics

| Characteristic | Detail |
|---|---|
| Runtime | Node.js 24 (recommended) or Node.js 22.16+ |
| Language | TypeScript (~88.6%) |
| Containerized | Yes — Dockerfile + docker-compose provided |
| Container Image | `ghcr.io/openclaw/openclaw:latest` |
| Gateway Port | `18789` (HTTP + WebSocket) |
| Health Endpoints | `/healthz` (liveness), `/readyz` (readiness) |
| Persistent State | `~/.openclaw/` (config, credentials, workspace, sessions) |
| Connection Model | Long-lived WebSocket connections (stateful) |
| Auth (built-in) | Token-based gateway auth (`OPENCLAW_GATEWAY_TOKEN`) |

## Requirements

1. **Azure Cloud Best Practices** — Follow Azure Well-Architected Framework (WAF) across all 5 pillars.
2. **Entra ID Access Control** — Only specific Entra ID users (or groups) may access the OpenClaw Gateway and Control UI.
3. **Secure by Default** — Zero-trust networking, encrypted data at rest/in transit, minimal attack surface.
4. **Operational Excellence** — Infrastructure as Code, CI/CD, monitoring, and alerting.

## Project Structure

```
├── docs/                          # Architecture (design-time)
│   ├── architecture/
│   │   ├── overview.md            # This file — project context & requirements
│   │   ├── architecture-diagram.md # Mermaid architecture diagram
│   │   ├── security.md            # Security design & Entra ID integration
│   │   └── waf-assessment.md      # WAF pillar assessment
│   └── decisions/
│       └── 001-compute-platform.md # ADR: compute platform selection
│
├── infra/                         # Implementation (deploy-time)
│   ├── main.bicep                 # Root Bicep template
│   ├── parameters.bicepparam      # Shared parameters
│   ├── modules/                   # Bicep modules (per resource)
│   └── environments/
│       ├── dev/                   # Dev environment overrides
│       └── prod/                  # Prod environment overrides
│
├── scripts/                       # Deployment & operational scripts
│   └── deploy.ps1
│
├── .github/workflows/             # CI/CD pipelines
│   └── deploy.yml
│
├── Prompts.md                     # Original scope / prompts
└── Readme.md
```
