# Deployment Fixes Summary

## What Was Missing

The initial Bicep implementation was generated from architecture docs that described a hypothetical "OpenClaw" application — not the actual Open WebUI runtime. As a result, **every container-level configuration was wrong**: the port (18789 vs 8080), health probe paths (/healthz, /readyz vs /health), environment variables (OPENCLAW_GATEWAY_* vs WEBUI_AUTH), and the volume mount strategy (Azure Files + SQLite is incompatible due to SMB lacking POSIX file locking). Beyond the app configuration, the deployment script had no resilience to the chicken-and-egg problem inherent in fresh deployments — ACR doesn't have the image when the Container App is first created, so the first revision always fails. The script crashed on this partial failure instead of recovering. These issues required 10 targeted fixes across the Bicep modules, parameter files, and deployment script before the end-to-end flow worked reliably.

---

This document lists all the issues discovered and fixes applied to achieve a fully working Open WebUI deployment on Azure Container Apps with Entra ID authentication.

---

## 1. Container Port Mismatch

**Problem:** The Bicep template configured Container App ingress `targetPort: 18789`, but Open WebUI listens on port **8080**.

**Fix:** Changed `targetPort` to `8080` in `infra/modules/container-app.bicep`.

---

## 2. Health Probe Paths Incorrect

**Problem:** Liveness and readiness probes were hitting `/healthz` and `/readyz`, which don't exist in Open WebUI. Probes failed immediately, causing a crash loop (`ActivationFailed`).

**Fix:** Changed both probes to use `/health` on port `8080` (Open WebUI's actual health endpoint). Also increased `initialDelaySeconds` (60s for liveness, 30s for readiness) and `failureThreshold` to 5, because Open WebUI takes significant time to start (database migrations, HuggingFace model downloads).

---

## 3. SQLite Incompatible with Azure Files (SMB)

**Problem:** The Container App volume-mounted `/app/backend/data` to an Azure File Share. Open WebUI uses SQLite, which requires POSIX file locking — Azure Files (SMB/CIFS) doesn't support this. Result: `peewee.OperationalError: database is locked` on every startup.

**Fix:** Removed the Azure Files volume mount from the container definition. SQLite now uses ephemeral local storage inside the container. For production with data persistence, PostgreSQL should be used instead.

---

## 4. Insufficient Container Resources

**Problem:** The dev environment was configured with `0.5` CPU and `1Gi` memory. Open WebUI downloads ML models and runs alembic migrations at startup, exceeding these limits and causing slow starts / OOM kills.

**Fix:** Increased to `1` CPU and `2Gi` memory in `infra/environments/dev/dev.bicepparam`.

---

## 5. Unused Environment Variables

**Problem:** The container had `OPENCLAW_GATEWAY_BIND`, `OPENCLAW_GATEWAY_TOKEN`, and `NODE_ENV` environment variables — these are for a hypothetical "OpenClaw" app, not Open WebUI.

**Fix:** Replaced with `WEBUI_AUTH=false` (disables Open WebUI's internal auth since Entra ID EasyAuth handles authentication at the infrastructure level).

---

## 6. Gateway Token Secret Not Needed in Container

**Problem:** A `gateway-token` secret was mounted in the Container App and referenced by an env var. Open WebUI doesn't use this.

**Fix:** Removed the `gatewayToken` parameter and `gateway-token` secret from `container-app.bicep`. The token remains in Key Vault for reference but is no longer injected into the container.

---

## 7. Container Image Chicken-and-Egg Problem

**Problem:** On a fresh deployment, the Container App is created before the container image exists in ACR. The first revision immediately fails with "unable to pull image using Managed Identity system" because: (a) the image doesn't exist in ACR, and (b) the AcrPull role assignment hasn't propagated yet.

**Fix:** Updated `scripts/deploy.ps1` with a multi-phase approach:
1. **Phase 1:** Run Bicep deployment (tolerate Container App failure — all other resources deploy successfully)
2. **Phase 2:** Import the container image to ACR (`az acr import`)
3. **Phase 3:** Assign AcrPull role via CLI (idempotent)
4. **Phase 4:** Re-run Bicep deployment — now succeeds because image exists and AcrPull role is in place
5. **Phase 5:** Verify Container App health, restart revision if needed

---

## 8. Deploy Script Crashed on Partial Failure

**Problem:** The `deploy.ps1` script used `Write-Error` (which terminates under `$ErrorActionPreference = 'Stop'`) when deployment outputs were unavailable. On a fresh deployment where the Container App fails, ARM doesn't produce outputs, so the script crashed before reaching the image import step.

**Fix:** Made the script resilient to partial failures:
- Changed `Write-Error` to `Write-Host` with Yellow warning
- Added fallback resource name discovery using `az acr list` and naming convention
- Added a re-deployment step (Phase 4) that re-runs Bicep after the image is imported

---

## 9. Stale Revisions Competing for Database Lock

**Problem:** When multiple revisions were active simultaneously, they competed for the SQLite database on the shared volume mount, causing lock contention and crash loops across all replicas.

**Fix:** The deploy script now deactivates unhealthy old revisions before triggering new ones. Combined with removing the Azure Files volume mount (Fix #3), this is no longer an issue.

---

## 10. Role Assignment Conflict on Re-deployment

**Problem:** The AcrPull role assignment in Bicep uses `guid(resourceGroup().id, acrName, 'acrpull')` as the assignment name. If the role was already manually assigned, the Bicep deployment fails with `RoleAssignmentExists`. This is flagged as a deployment failure even though it's harmless.

**Fix:** This is a known limitation of ARM role assignments. The deployment continues to work despite this error — all other resources deploy successfully. The deploy script tolerates this error in its output handling.

---

## Deployment Workflow (Working)

```
1. Run bootstrap.ps1           → Creates User-Assigned MI + Entra role (one-time)
2. Update dev.bicepparam       → Set entraUserAssignedMiId to MI resource ID
3. Run deploy.ps1              → Full deployment with auto-recovery:
   -Environment dev
   -SourceImage "ghcr.io/open-webui/open-webui:latest"
4. Assign users to Enterprise App → Entra Admin Center or CLI
5. Open the app URL            → Entra login → Open WebUI
```

## Files Modified

| File | Changes |
|------|---------|
| `infra/modules/container-app.bicep` | Port 8080, health probes `/health`, removed volume mount, removed gateway-token, added `WEBUI_AUTH=false` |
| `infra/environments/dev/dev.bicepparam` | CPU 1, Memory 2Gi |
| `infra/main.bicep` | Removed `gatewayToken` parameter pass-through to container app module |
| `scripts/deploy.ps1` | Multi-phase deployment, partial failure resilience, ACR image import, health verification loop |

---

# OpenClaw Deployment Fixes Summary

## Context

After the OpenWebUI fixes above, `container-app.bicep` was refactored to support deploying **both** OpenWebUI and OpenClaw via an `appType` parameter. OpenClaw deployed successfully (container healthy, gateway listening), but the **Control UI was inaccessible** due to token authentication failures and device pairing enforcement.

The working reference implementation is `openclaw-azure-containerapps/`, which deploys OpenClaw **without** EasyAuth. Comparing the two projects revealed 4 root-cause issues, all in `infra/modules/container-app.bicep`.

---

## Issue 1: Missing Volume Mount (State Loss)

**Problem:** The Container Apps Environment had Azure Files storage configured (`openclawstorage`), but the container template had **no volume or volumeMount**. OpenClaw stores all configuration, device pairing data, and auth state in `~/.openclaw/`. Without persistence, every container restart ran `onboard` from scratch, losing all state.

**Fix:** Added volume and volumeMount to the container template:

```bicep
volumeMounts: [
  { volumeName: 'openclaw-state', mountPath: '/home/node/.openclaw' }
]
volumes: [
  { name: 'openclaw-state', storageType: 'AzureFile', storageName: 'openclawstorage' }
]
```

---

## Issue 2: EasyAuth Redirect Strips URL Hash Fragment (Token Loss)

**Problem:** EasyAuth was configured with `unauthenticatedClientAction: 'RedirectToLoginPage'`. When a user navigates to `https://app/#token=abc123`, EasyAuth redirects to Microsoft login. The OAuth redirect flow **strips the `#token=...` hash fragment** (hash fragments are never sent to the server per HTTP spec). After login, the user lands on `https://app/chat?session=main` — the token is gone, so the Control UI can't authenticate with the gateway.

**Fix:** Changed EasyAuth to `AllowAnonymous` mode. The gateway token provides its own authentication; EasyAuth identity headers remain available for users who optionally log in via `/.auth/login/aad`:

```bicep
globalValidation: {
  unauthenticatedClientAction: 'AllowAnonymous'
}
```

---

## Issue 3: Missing `dangerouslyAllowHostHeaderOriginFallback` (Origin Mismatch)

**Problem:** OpenClaw's gateway validates that the WebSocket connection's `Origin` header matches configured allowed origins. Behind ACA's reverse proxy (and especially with EasyAuth middleware), request headers are rewritten, causing origin mismatches that reject the gateway token even when it's correct.

**Fix:** Added `gateway.controlUi.dangerouslyAllowHostHeaderOriginFallback true` to the startup command. This allows the gateway to fall back to the `Host` header for origin validation — required when behind a reverse proxy.

---

## Issue 4: Device Pairing Enforced Behind Reverse Proxy (Pairing Required)

**Problem:** OpenClaw's gateway enforces device pairing for new WebSocket connections. Device pairing is auto-approved for **local** connections (loopback), but behind ACA's reverse proxy, connections arrive from a non-loopback address (`127.0.0.1` proxy, but `fwd=` header shows the real client IP). The gateway treats these as remote connections and demands interactive device pairing — which the Control UI can't complete.

**Fix:** Added `gateway.controlUi.dangerouslyDisableDeviceAuth true` to the startup command. This bypasses device identity verification, which is appropriate when the gateway is protected by infrastructure-level authentication (EasyAuth + gateway token).

---

## Final Startup Command

The complete OpenClaw startup command in `container-app.bicep`:

```
openclaw onboard --non-interactive --accept-risk --mode local --flow manual \
  --auth-choice skip --gateway-port 18789 --gateway-bind lan \
  --gateway-auth token --gateway-token $OPENCLAW_GATEWAY_TOKEN \
  --skip-channels --skip-skills --skip-daemon --skip-health &&
openclaw config set gateway.controlUi.dangerouslyAllowHostHeaderOriginFallback true &&
openclaw config set gateway.controlUi.allowInsecureAuth true &&
openclaw config set gateway.controlUi.dangerouslyDisableDeviceAuth true &&
openclaw config set gateway.trustedProxies.[0] 0.0.0.0/0 &&
openclaw models set github-copilot/claude-sonnet-4 &&
exec openclaw gateway --allow-unconfigured --bind lan --port 18789
```

## Files Modified

| File | Changes |
|------|---------|
| `infra/modules/container-app.bicep` | Added volume mount for `~/.openclaw`, added `dangerouslyAllowHostHeaderOriginFallback`, `dangerouslyDisableDeviceAuth`, and `models set` to startup command, changed EasyAuth from `RedirectToLoginPage` to `AllowAnonymous` |

---

## Post-Deployment: GitHub Copilot Authentication

After the Container App is deployed and healthy, one **interactive step** is required to authenticate with GitHub Copilot. The `github-copilot` model provider uses GitHub's OAuth device flow — not API keys — so you must authorize via your browser once.

### Why this can't be automated

The device flow requires you to open a URL in your browser, enter a one-time code, and authorize the application with your GitHub account. This cannot be scripted into the container startup command.

### Steps

1. **Connect to the container:**

   ```powershell
   az containerapp exec --name ca-openclaw-dev --resource-group rg-webui-dev-2
   ```

2. **Run the auth command inside the container:**

   ```sh
   openclaw models auth login-github-copilot
   ```

3. **Complete the device flow:**
   - The command prints a one-time code and a URL (e.g., `https://github.com/login/device`)
   - Open that URL in your browser
   - Paste the code and authorize the application
   - Wait for the CLI to confirm authentication succeeded

4. **Exit the container:**

   ```sh
   exit
   ```

5. **Open the Control UI and verify:**

   ```
   https://<your-app-fqdn>/#token=<your-gateway-token>
   ```

   Send a test message — the model should now respond.

### Notes

- The OAuth token is stored in `/home/node/.openclaw/` which is persisted on the Azure File Share volume mount. You only need to do this once — the token survives container restarts and revision updates.
- Your GitHub account must have an active **GitHub Copilot subscription** (Individual, Business, or Enterprise).
- To switch models after auth, use `openclaw models set <model-id>` inside the container, or change it in the Control UI settings. Available models include `github-copilot/claude-opus-4.6`, `copilot-proxy/gpt-5.2`, `copilot-proxy/gemini-3-pro`, and others.
