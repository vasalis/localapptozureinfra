# Entra ID Authentication — How It Works & How We Implement It

## What is Microsoft Entra ID? (Plain English)

**Microsoft Entra ID** (formerly Azure Active Directory / Azure AD) is Microsoft's cloud identity service. Think of it as the **"bouncer at the door"** for Microsoft cloud services.

If your organization uses Microsoft 365 (Outlook, Teams, SharePoint) or Azure, **you already have Entra ID** — it's the system that manages your user accounts, passwords, and permissions. Every `@yourcompany.com` account is an Entra ID identity.

**Key concept:** Instead of OpenClaw managing its own usernames/passwords, we delegate authentication to Entra ID — "Hey Microsoft, is this person who they say they are, and are they allowed in?"

---

## How Does This Lock Down OpenClaw to Specific Users?

The mechanism has **3 layers**, and together they satisfy your requirement of "only specific Entra ID users have access":

### Layer 1: App Registration (The Guest List)

We register OpenClaw as an **"application"** in your Entra ID tenant. This is like telling Microsoft: *"I have an app called OpenClaw — please manage who can sign into it."*

This creates:
- A **Client ID** (the app's unique identity)
- A **Client Secret** (a password the app uses to verify itself with Entra ID)
- A **Redirect URI** (where to send the user after they sign in)

### Layer 2: User Assignment (The VIP List)

On the App Registration, we enable a setting called **"User assignment required"**. This means:

> **Only users (or groups) explicitly assigned to this application can sign in.** Everyone else gets an "Access Denied" error.

This is the setting that directly fulfils your requirement. You control the VIP list:
- Assign individual users: `alice@yourcompany.com`, `bob@yourcompany.com`
- Or assign a **security group**: e.g., "OpenClaw Users" group — anyone in the group gets access, everyone else is blocked.

### Layer 3: EasyAuth (The Automatic Bouncer)

Both **Azure Container Apps** and **Azure App Service** have a built-in feature called **EasyAuth** (officially "Built-in Authentication"). This is a **sidecar/middleware** that sits **in front of** your container:

```mermaid
User's Browser
      │
      ▼
┌─────────────────────────────┐
│  EasyAuth Middleware        │  ← Azure-managed, runs BEFORE your app
│  (checks Entra ID token)    │
│                             │
│  ✅ Valid token + assigned   │──→ Forward request to OpenClaw container
│  ❌ No token or not assigned │──→ Redirect to Microsoft login page
│                             │     OR return 401 Unauthorized
└─────────────────────────────┘
```

**The critical point:** OpenClaw itself doesn't need ANY code changes. EasyAuth intercepts every HTTP request *before* it reaches the container. If the user isn't authenticated and assigned, they never reach OpenClaw at all.

---

## Step-by-Step: What Happens When a User Tries to Access OpenClaw

Here's the complete flow, from the user's perspective:

```
1. User opens browser → https://openclaw.yourdomain.com
                │
2. EasyAuth intercepts: "No auth cookie found"
                │
3. EasyAuth redirects → https://login.microsoftonline.com/...
                │
4. User sees Microsoft sign-in page
   (same page as when you log into Outlook/Teams)
                │
5. User enters credentials → Microsoft validates them
                │
6. Entra ID checks: "Is this user assigned to the OpenClaw app?"
   │
   ├── YES → Issues a token, redirects back to OpenClaw
   │         EasyAuth sets an auth cookie
   │         User sees the OpenClaw Control UI ✅
   │
   └── NO  → "AADSTS50105: You are not assigned to this application"
              User is blocked ❌
```

**On subsequent visits**, the browser has the auth cookie, so steps 3-5 are skipped — the user goes straight to OpenClaw.

---

## Implementation Plan (Both Options A and B)

The authentication setup is **identical** for Azure Container Apps (Option A) and Azure App Service (Option B), because they share the same EasyAuth engine.

### Step 1: Create the Entra ID App Registration

```bash
# Create the app registration
az ad app create \
  --display-name "OpenClaw-Production" \
  --sign-in-audience AzureADMyOrg

# Enable ID token issuance (required for EasyAuth)
az ad app update \
  --id <APP_ID> \
  --enable-id-token-issuance true

# Set the redirect URI (EasyAuth callback)
az ad app update \
  --id <APP_ID> \
  --web-redirect-uris "https://<YOUR_APP_URL>/.auth/login/aad/callback"

# Create a client secret
az ad app credential reset \
  --id <APP_ID> \
  --display-name "OpenClaw-EasyAuth-Secret"

# Create a service principal (Enterprise Application)
az ad sp create --id <APP_ID>
```

### Step 2: Restrict to Specific Users (User Assignment Required)

```bash
# Enable "User assignment required" on the Enterprise Application
az ad sp update \
  --id <SERVICE_PRINCIPAL_ID> \
  --set appRoleAssignmentRequired=true
```

Then in the **Entra Admin Center** (https://entra.microsoft.com):

1. Go to **Enterprise Applications** → find "OpenClaw-Production"
2. Click **Users and groups** → **Add user/group**
3. Select the specific users or a security group
4. Click **Assign**

Only these assigned users/groups can now sign in.

### Step 3: Enable EasyAuth on the Azure Resource

**For Azure Container Apps (Option A):**
```bash
az containerapp auth microsoft update \
  --name <CONTAINER_APP_NAME> \
  --resource-group <RESOURCE_GROUP> \
  --client-id <APP_ID> \
  --client-secret <CLIENT_SECRET> \
  --tenant-id <TENANT_ID> \
  --yes
```

**For Azure App Service (Option B):**
```bash
az webapp auth microsoft update \
  --name <APP_SERVICE_NAME> \
  --resource-group <RESOURCE_GROUP> \
  --client-id <APP_ID> \
  --client-secret <CLIENT_SECRET> \
  --tenant-id <TENANT_ID> \
  --yes
```

### Step 4: Set Authentication Behavior to "Require Authentication"

This ensures ALL requests must be authenticated — no anonymous access:

```bash
# For Container Apps
az containerapp auth update \
  --name <CONTAINER_APP_NAME> \
  --resource-group <RESOURCE_GROUP> \
  --unauthenticated-client-action RedirectToLoginPage

# For App Service
az webapp auth update \
  --name <APP_SERVICE_NAME> \
  --resource-group <RESOURCE_GROUP> \
  --unauthenticated-client-action RedirectToLoginPage
```

---

## How This Aligns With Your Requirements

| Your Requirement | How It's Fulfilled |
|---|---|
| **"Only specific Entra ID users have access"** | App Registration with **User Assignment Required = true**. Only users/groups you explicitly assign can sign in. Everyone else gets `AADSTS50105` (access denied). |
| **"Azure Cloud Best Practices"** | EasyAuth is Microsoft's recommended authentication pattern for Container Apps / App Service. It follows Zero Trust principles — identity verified before any traffic reaches the app. |
| **"Lock down the service"** | Three-layer defense: (1) EasyAuth blocks unauthenticated requests, (2) Entra ID validates identity, (3) User Assignment restricts to your VIP list. No code changes to OpenClaw needed. |

---

## What About OpenClaw's Own Gateway Token?

OpenClaw has its own authentication: the `OPENCLAW_GATEWAY_TOKEN`. This is a **separate, inner layer** of security:

- **EasyAuth** = the outer gate (who is allowed to reach the app at all)
- **Gateway Token** = the inner gate (OpenClaw's own API authentication)

Both work together. A user must pass Entra ID authentication *and* have the Gateway Token to fully control OpenClaw. This is **defense in depth** — a core Azure security best practice.

---

## Cost Implication

The Entra ID features needed for this setup are **included free** with any Azure subscription:

| Feature | License Required |
|---|---|
| App Registration | Free (included in Entra ID Free tier) |
| EasyAuth on Container Apps / App Service | Free (built into the platform) |
| User Assignment | Free (for individual user assignment) |
| Group-based Assignment | Entra ID P1 (included in Microsoft 365 Business Premium / E3+) |

If you only need to assign a few individual users, this costs $0 extra. If you want to assign an entire security group, you need Entra ID P1 (which you likely already have if you use M365 E3/E5).

---

## Summary: Why This Is the Right Approach

1. **No code changes to OpenClaw** — authentication is handled entirely at the platform level.
2. **Microsoft-managed security** — Microsoft maintains the OAuth2/OpenID Connect implementation, token validation, and session management.
3. **Granular control** — add/remove users or groups at any time from the Entra Admin Center without redeploying anything.
4. **Standard corporate SSO** — users sign in with the same Microsoft credentials they use for Outlook/Teams.
5. **Auditable** — every sign-in is logged in Entra ID sign-in logs for compliance.
