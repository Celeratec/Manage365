<p align="center">
  <img src="frontend/public/logo-light.png" alt="Manage365 Logo" height="80">
</p>

<h1 align="center">Manage365 v2</h1>

<p align="center">
  An enhanced Microsoft 365 multi-tenant management portal based on the <a href="https://cipp.app">CIPP</a> open-source project.
</p>

<p align="center">
  <strong>v2</strong> (release 6.1.44) &nbsp;·&nbsp; CIPP baseline <strong>11.4.0</strong> &nbsp;·&nbsp; successor to Manage365 v1 (v5.33.0)
</p>

---

> **Manage365 v2** is the monorepo successor to the two-repo v1 forks (`Celeratec/CIPP` + `Celeratec/CIPP-API`). Those forks are end of life. Frontend and backend live in this repository and deploy as a **single Linux container** on the [Craft](https://github.com/CyberDrain/Craft) runtime. Current release is **6.1.44** on CIPP baseline **11.4.0**. The first v2 release was **6.0.0** on CIPP baseline **10.8.5**. Production cutover has been run. Migration notes: [docs/upstream-sync/MONOREPO_MIGRATION_20260815.md](docs/upstream-sync/MONOREPO_MIGRATION_20260815.md). Cutover: [docs/upstream-sync/CUTOVER_RUNBOOK_20260815.md](docs/upstream-sync/CUTOVER_RUNBOOK_20260815.md).
>
> Manage365 is built on top of the [CyberDrain Improved Partner Portal (CIPP)](https://cipp.app). CIPP is actively developed and may implement similar features over time. Upstream changes are merged selectively to preserve Manage365-specific UI and workflows. See [Upstream Integration](#upstream-integration) below.

## What is Manage365?

Manage365 is a Microsoft 365 multi-tenant administration portal designed for Microsoft Partners and IT administrators. It provides a centralized interface for managing users, teams, SharePoint, Exchange, security, compliance, Intune, Dynamics 365, and more across all of your Microsoft 365 tenants.

**v2** inherits the full CIPP feature set and every Manage365 customization from v1, and adds native container hosting: EasyAuth with in-app CIPP Users / SSO, container management, and Craft-bridged orchestration — capabilities that were deferred on v1 because they were incompatible with Azure Static Web Apps + Function App slots.

Manage365 extends CIPP with deeper Teams, SharePoint, OneDrive, and Dynamics 365 management, centralized cross-tenant access governance, external collaboration controls, and tenant-level SharePoint and Teams policy management -- areas where day-to-day administration often requires switching between multiple Microsoft portals.

For information about the upstream CIPP project, visit [cipp.app](https://cipp.app) and [docs.cipp.app](https://docs.cipp.app).

## What's new in v2

| v1 (5.33.0) | v2 (6.0.0) |
|-------------|------------|
| Two repos (`CIPP` frontend + `CIPP-API` backend) | One monorepo (`frontend/` + `backend/`) |
| Azure Static Web App + Function App slots | Single Linux container (Azure App Service) on Craft |
| SWA role management | EasyAuth + in-app `allowedUsers` / CIPP Users / SSO |
| Processor-slot queues (`Start-CIPPProcessorQueue`) | Craft bridges (`Start-CIPPOrchestrator`, `Add-CippQueueMessage`) |
| Container / worker-health UI deferred | Native Super Admin container management |
| Local: SWA CLI + Azurite + multiple function hosts | `build/docker-compose-all.yml` (Azurite + Craft on :5196) |

Production cutover reuses the existing storage account and Key Vault — there is no data export/import. See the [cutover runbook](docs/upstream-sync/CUTOVER_RUNBOOK_20260815.md).

## Release 6.1.44 (December 2026)

**Security:** removed unused HaloPSA and Hudu integrations, closing a Strix HIGH finding on caller-chosen hosts (#124). Closed Strix critical/high authorization gaps (#116). `parse5` pinned to **8.1.1** (high-severity audit advisory) and `papaparse` bumped to **5.7.2** (#121, #122). CIPP baseline stays **11.4.0**.

**Fix:** guarded single-tenant `ExecTenantCPVRefresh` (#118). Outbound spam filter `tenantFilter` in body cannot override the gated tenant (#123). Purge legacy Function App version rows in settings (#117).

## Release 6.1.43 (December 2026)

**Feature:** outbound spam filter policy management (list/add/edit/remove/toggle) behind guarded tenant writes, with dedicated endpoints and Hosted*OutboundSpamFilter* cmdlets excluded from the generic Exchange allowlist (#113).

**Security:** Node.js pins bumped to **22.24.0** (#112). `css-what` pinned to **8.1.0** to close the selector injection advisory (#114). CIPP baseline stays **11.4.0**.

## Release 6.1.42 (December 2026)

**Feature:** `Set-HostedContentFilterPolicy` ASF settings are available through `ExecExoAllowlistedCmdlet` with Before/After snapshots, dry-run, and audit logging (ticket #3284453, #109).

**Fix:** `EditTransportRule` state normalization and result confirmation for guarded transport-rule edits (#108).

**Security:** `dompurify` bumped to **3.5.0** (direct dependency and Yarn resolution) to close the SAFE_FOR_TEMPLATES high advisory (#110). CIPP baseline stays **11.4.0**.

## Release 6.1.41 (December 2026)

**Security:** frontend yarn audit cleared to zero by pinning `minimatch` 11.0.10, `glob` 14.0.7, `cross-spawn` 7.1.2, `ws` 8.23.1, and related same-major remediations (`vite`, `undici`, `set-cookie-parser`, and others). Closes Dependabot alerts for quadratic `minimatch` compile and `glob` ignore brace expansion (#104).

**Feature:** guarded Graph writes can PATCH `policies/authorizationPolicy` for `allowedToUseSSPR` with delegated auth, path hardening, and before/after readback (#103).

**Fix:** Unified group member adds use POST `/members/$ref` so Graph no longer reports false success (#100). `Set-MalwareFilterPolicy` is allowed through the guarded Exchange path, with stronger After-read failure signaling and tests (#101, #102). CIPP baseline stays **11.4.0**.

## Release 6.1.40 (November 2026)

**Fix:** live `ExecEdiscoverySearch` uses a process-wide in-flight tenant lock and a global concurrency cap so estimate polls cannot stack across HTTP runspaces. CIPP baseline stays **11.4.0**. Internal build ticket **#3282130**.

## Release 6.1.39 (November 2026)

**Feature:** Purview eDiscovery stats-only search on a dedicated per-tenant Graph identity (`EdiscoverySearch` flag Enabled). Config/readiness, Cases UI migration onto the dedicated token, hold create/update/remove and case delete refused in v1, `ExecEdiscoverySearch` dryRun-default with counts-only responses. CIPP baseline stays **11.4.0**.

## Release 6.1.38 (November 2026)

**Fix:** ship `backend/version_latest.txt` into the container at `/app/API/version_latest.txt` and `/app/API/Config/version_latest.txt`. Production logs showed `Invoke-GetVersion` / `Invoke-GetCippAlerts` failing with "Cannot find path '/app/API/version_latest.txt'" because the Dockerfile never copied that file. CIPP baseline stays **11.4.0**.

## Release 6.1.37 (November 2026)

Claims CIPP baseline **11.4.0** after selective intake packs #81–#89 landed: Intune clarity, NHI/BEC, CA ops, SPO guest/storage, Exchange utils, BlockAllTenants auth, ZTA 3.1.0 identity, TenantGroupSelector (flag off by default), and container Sigstore attestation + digest pinning. Production first went live on `v6.1.37` digest `sha256:cf0eec3eaf77ceb438165d62bef7f58c8b09f15061b44d8d01a3b50361411da3` (`APP_VERSION=11.4.0`, commit `c3f07971d`).

## Release 6.1.36 (November 2026)

Ships the #3281675 and #3272074 draft stacks: `ListExoRequest` read-only `Test-*` checks, hardened `ExecAppRegistration` certificate path, transport-rule Mode/Priority allowlist + guarded envelope + `applyToAllMessages` guard, out-of-runtime app-only mailbox probe script, and Azure ARM reads/writes behind the **Azure ARM** flag (default off). Soft-delete and other guarded writes still require enabling **Guarded tenant writes** on the instance. CIPP baseline stays **11.2.1**.

## Release 6.1.35 (November 2026)

Mailbox folder removal is soft-delete only: Manage365 moves the folder to Deleted Items via Graph. Permanent delete is prohibited. Well-known/default folders, shared/linked/delegated calendars, folders already in Deleted Items, and search folders are refused. `ExecSoftDeleteMailboxFolder` and `ExecRestoreMailboxFolder` sit on **Guarded tenant writes** (preview/dryRun defaults true; ticket + reason required). Enabling that flag on an instance enables all endpoints on the flag. CIPP baseline stays **11.2.1**.

## Release 6.1.34 (November 2026)

**Fix:** `Get-CIPPExoAllowlistedCmdletPlan.ps1` and `Get-CIPPGraphWritePlan.ps1` now robustly resolve GuardedWrite allowlist JSON files in both source (Pester, local dev) and compiled/containerized layouts. Previously, the planners loaded `ExoCmdletAllowlist.json` and `GraphAllowlist.json` via `$PSScriptRoot '../../../../Config/GuardedWrites/...'`, which worked in the source tree but failed in production where the compiled module lands at `/app/API/Modules/CIPPCore` with Public/Private/Classes removed: the relative path resolved to `/Config/...` instead of `/app/API/Config/...`, leaving `$Allowlist` empty and causing every cmdlet to fail with "Cmdlet '...' is not on the allowlist" (Freshdesk #3280061, production v6.1.33 on image f0109d2c). A new private helper `Resolve-CIPPGuardedWriteConfigPath` tries `$env:CIPPRootPath/Config/<file>` first (set to `/app/API` in production), then falls back to candidates covering both layouts, using the first that exists. If no file is found or JSON parsing fails, a clear error is thrown instead of silently returning an empty allowlist. Pester tests verify resolution in source, simulated compiled, and `$env:CIPPRootPath`-driven scenarios, including Set-AcceptedDomain and Graph oauth2PermissionGrants acceptance, plus error handling for missing and malformed config files. CIPP baseline stays **11.2.1**.

## Release 6.1.33 (November 2026)

`ExecExoAllowlistedCmdlet` accepts `Set-AcceptedDomain` (Identity, DomainType) and `Set-DkimSigningConfig` (Identity, Enabled) with comprehensive input validation. Identity must be 1-253 characters with no leading or trailing whitespace and no control characters; validated as a domain name with labels up to 63 characters each. Injection characters (`;`, `|`, `` ` ``, `$()`, newlines, NUL), wildcards, and `%...%` tokens are rejected. DomainType is limited to Authoritative, InternalRelay, or ExternalRelay. Enabled coerces `true`/`false`/`1`/`0` strings to real booleans. Both parameters are required and reject arrays or dictionaries. Extra parameters including `-Confirm`, `-WhatIf`, `-ErrorAction`, and abbreviations are refused. `dryRun` calls only the corresponding `Get-*` cmdlet against Exchange Online and never executes `Set-*`. Ticket reference, audit logging, tenant scoping, and role-based access control (`Exchange.Security.ReadWrite`) remain enforced. CIPP baseline stays **11.2.1**.

## Release 6.1.32 (November 2026)

A full Conditional Access save stays on the beta policy endpoint and drops properties that schema does not accept, including `includeAgentActions`, `agents`, and `actionsAndDestinations`. Adding an excluded user no longer fails with Graph `1007`, and a block the request leaves out is still not cleared. A Graph client error is returned with Graph's status and message. `GetVersion` reports the running image tag from `version.json`. CIPP baseline stays **11.2.1**.

## Release 6.1.31 (November 2026)

A full Conditional Access save no longer PATCHes server fields from the beta policy GET. `ExecEditCAPolicyFull` drops `@odata` annotations other than `@odata.type`, read-only timestamps, `templateId`, `deletedDateTime`, and `partialEnablementStrategy`, and sends `authenticationStrength` as `{ id }` or null. One-item and empty assignment lists stay JSON arrays. A block the editor did not clear is left out of the body instead of being sent as null. A Graph schema error such as `1007` is returned in `Results`, and the sanitized body is written to the log. CIPP baseline stays **11.2.1**.

## Release 6.1.30 (November 2026)

Per-user MFA prefers an object ID. A UPN is resolved in one lookup and must match exactly one user. Formatted links open only credential-free http(s) URLs, and `follow-redirects` is 1.16.2. Teams federation `AllowSpecificExternal` keeps the domain list that was sent, reads it back, and returns 502 when the saved list does not match.

Guarded tenant writes publish the Exchange and Graph allowlists. Application role assignment is limited to Mail.Read, Calendars.Read, and Mail.ReadBasic. Delegated consent is Principal only. A new app secret is stored in Key Vault and can be read once within 24 hours. `ListMyApiRoles` returns the caller's roles. The permission cache includes the running commit, so a new role is visible without changing the CIPP baseline. The mail-filter writes sit on the same flag. The flag stays off in the repo, and a stored on or off choice is kept.

A PIM duration over 365 days, or an end date already in the past, returns 400 before PIM is called. Hudu tenant mapping can exclude or include password data for one tenant, and unsaved name matches stay when the server list refreshes. Baseline overview tiles open Alignment with the active baseline and stage. `minimatch` is 11.0.3 and `deepmerge` is 4.1.2. The dependency scan fails only on high or critical findings. CodeQL uses GitHub's default setup. CIPP baseline stays **11.2.1**.

## Release 6.1.29 (November 2026)

Application Settings shows the Manage365 release from `frontend/public/manage365-version.json`. That file stayed at 6.1.25 through the 6.1.26, 6.1.27, and 6.1.28 images, so the settings card kept saying 6.1.25. It now matches this release. CIPP baseline stays **11.2.1**.

## Release 6.1.28 (November 2026)

Allowlisted tenant writes stay off until the **Guarded tenant writes** flag is enabled. `ExecGraphWrite`, `ExecExoAllowlistedCmdlet`, `ExecTeamsAppUpload`, `ExecPermissionGrantPreApproval`, `ExecAppRegistration`, and `ExecSecurityDefaults` require a 6 to 8 digit ticket, support `WhatIf`, and write an audit row. App-registration secrets are stored in Key Vault and are not returned. Graph and Exchange calls are rejected unless they match `backend/Config/GuardedWrites`. Quarantine search accepts the Exchange date, sender, recipient, and type names and rejects a range longer than 30 days. A Conditional Access full save refuses to drop grant controls, session controls, conditions, or excluded users and groups unless `ConfirmRemoval` names those fields. Mailbox permission errors return 500 when every change fails and 207 when only some do. JIT admin push is sent only when CIPP-NG is on. The offboarding wizard can remove group ownership. CIPP baseline stays **11.2.1**.

## Release 6.1.27 (November 2026)

Managed tenants can change preset security policies, custom anti-spam, anti-phish, and anti-malware policies, inbound-connector Enhanced Filtering, mailbox junk senders, and Focused Inbox from Manage365. Each write snapshots the current configuration, requires a numeric ticket ID, supports `dryRun`, returns a rollback payload, and refuses a preset or custom policy change that weakens protection unless `allowWeakerProtection` is set. Adding a mailbox safe sender merges into the current list. A failure on that call returns 400. CIPP baseline stays **11.2.1**.

## Release 6.1.26 (November 2026)

Connection-filter and template IP blocks cannot include the tenant's own mail-relay addresses. GitHub Actions pins and workflow auth were tightened after the Aikido review. CIPP baseline stays **11.2.1**.

## Release 6.1.25 (October 2026)

Mailbox archive messages can be moved back to the primary mailbox. `ExecPerUserMFA` changes per-user MFA state. The frontend build is on Next 16.4.3. CIPP baseline stays **11.2.1**.

## Release 6.1.24 (October 2026)

Fixes live calendar permission list and edit (`ListCalendarPermissions`, `ExecEditCalendarPermissions`) after upstream `Resolve-CIPPFolderPermissionUser` replaced the `-User` parameter set. Restores grantee resolution, uses `Get-MailboxFolderPermission` with `-Identity` only on read, and picks Add vs Set from existing ACEs. CIPP baseline stays **11.2.1**.

## Release 6.1.23 (October 2026)

Adds eMudhra intermediate CA compromise audit runbook and read-only trust-store verification script (`docs/security/emudhra-ca-incident-2026.md`, `scripts/security/Test-EmudhraTrustStores.ps1`). CIPP baseline stays **11.2.1**.

## Release 6.1.22 (October 2026)

Pins build-time Node.js to **22.24.0** (Dec 9, 2026 Node.js security release; ticket #3285011) across engines, Docker frontend stages, dev compose, CI, and `.nvmrc`. CIPP baseline stays **11.2.1**.

## Release 6.1.21 (October 2026)

`ExecAppConsentRequest` reads the approval step with `approval?$expand=steps`. The step id is the user consent request id. When CIPP is not an assigned reviewer it denies the request with "Handled via per-user grant" and restores the admin consent policy. `ExecServicePrincipals` Create accepts `AppId` in the query string or the JSON body. CIPP baseline stays **11.2.1**.

## Release 6.1.20 (October 2026)

`ExecAppConsentRequest` closes a consent request CIPP cannot review by denying it with "Handled via per-user grant" and restoring the admin consent policy. It does not grant admin consent. CIPP baseline stays **11.2.1**.

## Release 6.1.19 (October 2026)

An application can be consented for named users without a tenant-wide grant. `ExecGrantAppToUsers` creates the service principal, requires assignment, and writes a Principal delegated grant. `AllPrincipals` is rejected. CIPP baseline stays **11.2.1**.

## Release 6.1.18 (October 2026)

Time-bound PIM role assignments and JIT Admin windows can run up to 365 days (`P365D`). A custom ISO 8601 duration or an explicit start and end is accepted, and anything longer or already in the past is rejected. Grant eligible assignment is available. The tenant's own PIM policy can still refuse a long assignment. CIPP baseline stays **11.2.1**.

## Release 6.1.17 (October 2026)

Selective absorb of CIPP **v11.1.0**, **v11.2.0**, and **v11.2.1**. AllTenants report reads page through the cache. CIPP-SAM credential refresh says a new secret can take 10 to 15 minutes. Action dialogs still open only http(s) links, and Teams phone assignment still adds a leading `+` when one is missing. Hudu, Halo, CIPPPwPush, the site recycle-bin reader, and the Manage365 nav stay. Baselines stay off. CIPP baseline is **11.2.1**.

## Release 6.1.16 (October 2026)

The queued recycle-bin empty status reads Craft with `GetRun` and `GetRuns`. The previous call used `GetRunStatus`, which the running Craft bridge does not have, so the status page failed before it could report progress. CIPP baseline stays **11.0.2**.

## Release 6.1.15 (October 2026)

Reading a site recycle bin now follows SharePoint's argument order: `pagingInfo`, then `rowLimit`, `isAscending`, `orderBy`, and `itemState`. The first page sends `pagingInfo=null` and `orderBy=0` (the default title sort). Later pages send `id`, `title`, and `searchValue`. CIPP baseline stays **11.0.2**.

## Release 6.1.14 (October 2026)

The first recycle-bin page no longer sends `pagingInfo=''`. SharePoint treats that empty string as an invalid search position. Later pages still send the token SharePoint returned. CIPP baseline stays **11.0.2**.

## Release 6.1.13 (October 2026)

Reading a site recycle bin posts `GetRecycleBinItems`. SharePoint rejects that method as a GET, which made the list, the summary, and the empty confirmation fail with 400. CIPP baseline stays **11.0.2**.

## Release 6.1.12 (October 2026)

Emptying a site recycle bin deletes items by id and checks the bin again before reporting success. A bin that is still not empty returns a partial or failed result instead of a false success. Bins over 250 items run in the background. The list and summary pages read past the first 500 items. The frontend image library is on sharp 0.35.5, Next is 16.4.0, and TipTap core is 3.31.4. CIPP baseline stays **11.0.2**.

## Release 6.1.11 (October 2026)

Selective intake from CIPP after 11.0.2. CIPP-SAM and CIPP-SSO credentials are managed from one Authentication tab. Certificate authentication stays off until the certificate can sign, and a rotation clears the shared token cache. macOS LAPS can be retrieved from Intune. GDAP invites reject roles that cannot be delegated. BEC investigations keep quiet runs, read older sign-ins from the audit log, and list only the caller's allowed tenants. Audit presets match secrets, certificates, and PIM role assignments as they are logged. Hidden form fields clear in production builds. The API spec matches the generator at 817 endpoints. CIPP baseline stays **11.0.2**.

## Release 6.1.10 (October 2026)

Duplicate menu entries left by the upstream merge are gone, including the second Intune section. The SharePoint sites page loads again. The help menu keeps License and Clear Cache and Reload. Standards alignment shows only the tenants the signed-in role is allowed to see. CIPP baseline stays **11.0.2**.

## Release 6.1.9 (October 2026)

Re-enabling ActiveSync, and the other mailbox protocol switches, now reaches Exchange. Those actions send a protocol name, and the API accepts that as well as the direct setting names. CIPP baseline stays **11.0.2**.

## Release 6.1.8 (October 2026)

The user Exchange page no longer crashes. Its section icons go through the shared icon registry. CIPP baseline stays **11.0.2**.

## Release 6.1.7 (October 2026)

Manage365 Users, Container Management, Custom Domains, Container Logs, and Worker Health stay available on a CIPP-NG container even when the stored super-admin flag is off. The API integration card uses the light and dark wordmarks. CIPP baseline stays **11.0.2**.

## Release 6.1.6 (October 2026)

Enabling MCP waits for the new CIPP-MCP app registration to finish replicating in Entra, and ignores a required permission that points at an app which no longer exists. CIPP baseline stays **11.0.2**.

## Release 6.1.5 (October 2026)

Two integration pages no longer crash. Sync jobs accept a non-list response, and the API client page imports its tooltip. Includes the 6.1.4 header badge. CIPP baseline stays **11.0.2**.

## Release 6.1.4 (October 2026)

Header badge only. The V2 mark is smaller, magenta, and no longer underlined. The logo still links home. CIPP baseline stays **11.0.2**.

## Release 6.1.3 (October 2026)

This is the first production release after the v1 forks. It keeps the 11.0.2 baseline and adds the upstream work that landed after that tag, plus the Manage365 fixes that did not survive the monorepo move.

**Since the two-repo v1 (5.33.0 on CIPP 10.8.5)**

- One repository and one Linux container replace the Static Web App and Function Apps. Storage, tables, blobs, queues, and Key Vault stayed.
- One Manage365 menu. The sponsor panel is gone. The sign-in screen says Manage365.
- Card and table toggle is back on list pages.
- EasyAuth, in-app users, SSO, and container management are native.

**In 6.1.3**

- Light and dark wordmarks, no oval plate. The top bar follows light and dark mode. An orange V2 badge marks the monorepo generation.
- MCP is on unless someone has turned the flag off. Create an API client with MCP Access Allowed, save it to Azure, and connect to `{ApiUrl}/api/ExecMcp?client={AppId}`. The Entra app name stays CIPP-MCP.
- Baselines replace classic Standards and Drift when the flag is on. They never run side by side. A fresh install with no classic Standards turns the flag on. An install that already has Standards keeps the flag off until it is enabled, then uses **Migrate from Standards** as report-only.
- New baseline standards: EISCDA pack, CIS foundation, Global Secure Access, Teams files, external meeting bots, mailbox default audit, Azure MFA push apps, shared mailbox creation, and group reviewer. The SAM app keeps Dynamics, BAP, and Power Platform and gains the two Global Secure Access roles.
- JIT admin approval in a tabbed layout. Open service-health issues on the dashboard. GCC message-trace fallback. Shared-mailbox license warning. Custom OneDrive shortcut names. Optional login hint on portal links. License-price import and export, including decimal prices. SharePoint version policy on existing libraries, and editing locked or classic sites. Vacation defaults that add users to groups for the vacation period. A 30-day BEC lookback for tenants with Entra ID P1 or P2. Failed API calls return a real status code, and a bulk action continues past a failed row. NinjaOne is an MSP vendor app.
- Left out of this intake: Hudu, Halo, CIPPPwPush, the baselines module split, the performance and worker rewrite, Craft live queue, Premium hosting, and frontend dependency bumps.
- Kept as Manage365 behavior: quarantine release, the guest mailbox permission retry, and license privilege messages.

---

## Features from CIPP (Upstream)

Manage365 includes the complete CIPP feature set:

### Identity Management
- User administration (create, edit, delete, offboard with orchestrator-based batch processing and scheduler-routed task tracking)
- Schedulable user edits — apply an edit now or schedule it for a future date via the task scheduler
- Policy-aware Temporary Access Pass creation (lifetime/usage options validated against the tenant's TAP policy)
- User form validation with field-level constraints (max length, required, pattern)
- User patching with manager and sponsor property support
- Vacation mode wizard with mailbox permissions, calendar delegation, and out-of-office scheduling with timezone-aware response formatting
- Offboarding wizard with dialog mode, table view for all tenant offboarding tasks, scheduler integration for proper task tracking and alerting, and custom tests
- Bulk guest invitation
- Risky users monitoring
- Group management with templates, group detail page, and deploy group template button
- Device management (Entra ID devices with NinjaOne enrichment, cross-linked to Intune)
- Per-user device view on the View User page (Entra device cards and Intune managed devices in one place)
- Role management and JIT Admin with usage location support and TAP lifetime policy bounds
- Reports: MFA (with role-targeted CA policy detection), inactive users, sign-in logs, Entra Connect, risk detections, BEC remediation
- BEC remediation checks include inbox-rule change auditing, sent-message review, and trusted/blocked sender changes (Manage365 implements the backend data collection for the sender check)
- Copilot & AI management pages

### Tenant Administration
- Multi-tenant management and configuration
- Upgraded tenant onboarding experience with type selection and Indirect Reseller Link support
- Alert configuration and audit logs (group membership change, Defender severity filtering, inactive users, TAP creation alerts)
- Alert snooze dialog and snoozed alerts management
- Dashboard Alerts card — active and snoozed alert instances at a glance with per-item snooze
- Secure Score monitoring (including AllTenants report via `ListSecureScoreReport`)
- Application management, consent requests, and app management policies
- App registration and enterprise app detail pages with permissions viewer
- GDAP relationship management with GDAP trace and AI Administrator role support
- Tenant group management with usage reporting
- Standards alignment and drift detection (including device registration local admin controls, CIS7 alignment, and CA template package tags)
- **Baselines** (preview) — desired-state engine that replaces classic Standards and Drift when enabled. Off while classic Standards templates exist (see [Baselines](#baselines-manage365-v2) below)
- Standards with custom variable support, requiredCapabilities filtering, and license capability presets
- Group-based licensing for security groups and templates
- Alert-only license exclusions (exclude licenses from alerting without removing them from standards checks)
- New standards: Restrict User Device Registration, AdminSSPR
- Standards dialog with enabled/disabled status filter and severity color mapping
- Best Practice Analyser and Domains Analyser (with DKIM selector rotation)
- Conditional Access policy management, templates, and vacation mode with authentication flow selection
- Licence reporting and management with granular control and dynamic license backfill
- CSP license reporting page for Cloud Solution Provider scenarios
- BitLocker recovery key search and caching
- Feature flags
- Reusable settings standards with templates
- Configuration backup with restore wizard (type-filtered restoration with row count reporting)
- GitHub import/export for templates and cache explorer
- Incident report and attachment options
- Log retention settings
- Dashboard v2: report toolbar, custom dashboards, responsive layout, and inline universal search (legacy Dashboard v1 removed; `/dashboardv1` redirects to v2)
- Report builder with templates and generated reports
- Executive report with menuItem variant support

### Security & Compliance
- Incident and alert management (including MDO alerts)
- Defender status, deployment, and TVM vulnerabilities
- Defender alerts with severity filtering
- Device compliance reporting
- Customer Lockbox
- eDiscovery case management with legal holds, content searches, and exports (see Manage365 features below)

### Endpoint Management
- Application management and deployment queue (including Win32/custom apps)
- Application assignment filter options
- Managed device administration with NinjaOne hardware enrichment (CPU, RAM, agent status)
- **BitLocker Key Search** — dedicated Device Management page for key lookup
- **MAA Requests** — Multi Admin Approval request visibility with handoff to Intune (approve/reject stay in-tenant)
- Device detail page with Intune policy setting descriptions (hover to see what each setting does) for both Settings Catalog and Administrative Templates
- DEP sync
- Autopilot device management, profiles, and status pages
- Configuration and compliance policies with templates
- Intune reusable settings deployment and templates with assignment verification
- App protection policies and assignment filters
- Script management
- Reports: device score analytics, work from anywhere, autopilot deployments, discovered apps

### Email & Exchange
- Mailbox administration (active, deleted, rules, permissions)
- Contact management with templates
- **Quarantine management** -- advanced Defender-style filtering, server-side pagination (default 7 days / 100 rows), bulk actions, CSV/JSON export, lazy detail metadata, and preserved EML preview, message trace, and Threat Explorer deep links (see [Quarantine Portal](#quarantine-portal-manage365-v5130) below)
- Restricted user management
- Tenant Allow/Block Lists
- Retention policies and tags
- Transport rules and connectors with templates
- Safe Links policies and templates
- Spam filter and connection filter management
- SendFromAlias standard (enable/disable)
- Resource management (rooms, equipment, room lists)
- Message trace, mailbox restores, message viewer
- Reports: mailbox statistics, activity, CAS settings, permissions, calendar permissions, mailbox forwarding, anti-phishing, malware filters, safe attachments, GAL
- Queue tracking for report generation

### Tools
- Graph Explorer with simple filter UI
- Universal Search v2 in the top navigation (Pages default on magnifier; Cmd+K for pages, Cmd+Shift+F for users) plus dashboard inline search
- Application approval workflow
- Tenant and IP lookup
- Domain health checks with AutoDiscover validation
- Dark web breach lookups (tenant and individual)
- Template library and community repositories
- Task scheduler with label-based action filtering
- Custom tests with result mode options (Auto, AlwaysPass, AlwaysInfo, AlwaysInvestigate)
- Guest account disable support with sign-in audit fallback
- Script editor improvements
- Super admin pages at `/cipp/advanced/super-admin/` plus native Authentication (CIPP Users / SSO) and Container Management

### Settings & Administration
- Application settings and integrations (including PWPush with CloudFlare Tunnel and default passphrase support)
- SIEM settings with SAS token generation for log table access
- SAM service principal lock configuration
- Setup wizard and onboarding
- Enhanced bookmark management with sidebar, drag-and-drop reordering, lock, and sort options
- Compact navigation mode for denser sidebar layout
- Resizable table columns across all data tables, with upstream table virtualization and column-cache optimizations while preserving Manage365 mobile card views
- Tenant selector hotlinks support customerId (GUID) and initialDomainName in addition to defaultDomainName
- PWA support with Chrome install option for desktop app experience
- Logbook with severity color mapping
- Custom data / directory extensions
- Super admin tools (tenant mode, function offloading, time settings, CIPP roles, SAM app roles/permissions, **SSO**, **CIPP Users**, **container management**)
- API client management with MCP access on by default (see [MCP Server](#mcp-server-manage365-v2) below)

---

## Features Unique to Manage365

The following capabilities have been developed specifically for Manage365 and are not available in upstream CIPP as of the date shown above.

### Visual Card Views & Modern UI

CIPP uses table-only views for listing data. Manage365 adds card view alternatives across every major list page -- Users, Groups, Teams, Mailboxes, Contacts, Devices, Applications, SharePoint Sites, OneDrive, and more. Cards surface key status badges, metadata, and up to 8 quick-action buttons directly on each item, so common tasks are one click away without opening a detail page. Standardized card widths, meaningful icons (OS-aware device icons, entity-type icons), and consistent badge design provide a polished, scannable interface. Card view loading is optimized to only show skeletons during initial data fetch; background refetches do not blank already-loaded cards.

### Mobile-Responsive Design

Comprehensive mobile responsiveness throughout the application: responsive data tables that adapt to screen size, mobile-friendly toolbars with compact controls, sticky wizard step buttons, a mobile tenant selector in the top navigation, and card views optimized for touch. The entire interface is usable on tablets and phones without horizontal scrolling.

### Applied Standards Enhancements

Manage365 extends upstream Applied Standards with license-aware compliance reporting:

- **Missing-license visibility** -- standards blocked by licensing show warnings and dedicated filter chips (License available / License not available)
- **Corrected scoring** -- combined compliance score uses ratio-based math (compliant + license-blocked vs scored standards) instead of additive percentages that could exceed 100%
- **Drift integration** -- drift-template types and `createDriftManagementActions` for accepted deviations and customer-specific overrides
- **Fork API compatibility** -- frontend normalizes `{ Results }` template responses so standards load reliably across API versions

### Enhanced Detail Pages

Manage365 extends upstream's detail pages with significantly richer, purpose-built interfaces for key entities:

- **SharePoint Sites** -- storage monitoring, member and administrator management (including non-group-connected sites), guest invitation with domain restriction diagnostics and one-click quick-fix, cross-linking to Teams, Create Team from Site, and direct file browser access
- **Teams** -- member/owner management, channel management (including private/shared channel members with per-channel file browsing), app management, interactive toggle-chip settings for member permissions, guest permissions, messaging, and fun settings, plus guest invitation with Teams-specific diagnostics and direct file browser access at both team and channel level
- **Groups** -- hero overview by group type, member/owner/contact management, editable properties, interactive toggle-chip settings, dynamic membership rule display, on-premises sync awareness, and add member to multiple groups at once from the groups list page (extends upstream's group page)
- **Mailboxes / User Exchange Tab** -- mailbox type identification, aliases, archive status, direct link to Exchange settings, clickable external mail restriction tiles (independently block/allow inbound or outbound external email with confirmation dialogs and consequence warnings), one-click spam block clearing when a mailbox has been flagged by Microsoft for suspected spam activity, and **interactive hold management** -- toggle Litigation Hold and Retention Hold on/off directly from the Exchange info card with confirmation dialogs, data loss warnings, and optional duration (days) for Litigation Hold; read-only holds (eDiscovery, In-Place, Compliance Tag, Purview Retention) display with Purview portal guidance
- **Contacts** -- editable properties form with on-premises sync awareness
- **Users (View User)** -- Entra device cards and Intune managed devices combined on one page (replaces the separate per-user devices tab)
- **Entra Devices** -- OS-aware hero, source presence chips (Entra, Intune, NinjaOne), NinjaOne hardware enrichment, quick actions (enable/disable, BitLocker, delete)
- **MEM Devices** -- compliance-colored hero, NinjaOne hardware enrichment, categorized quick actions (sync, reboot, rename, LAPS, BitLocker, retire, delete), NinjaOne data merged into device listings (extends upstream's device page)
- **Applications** -- assignment details, install experience, detection rules, and assignment quick actions

### Teams Business Voice Management

A comprehensive voice management section with dedicated pages for each component of the Teams telephony stack:

- **Phone Numbers** -- card and table views with assignment status, assigned user displayed prominently, number type, emergency location, and quick actions to assign/unassign users and set emergency locations
- **Call Queues** -- view all call queues with routing method, agent counts, overflow and timeout settings; detailed off-canvas view with agent list, conference mode, and music/greeting configuration
- **Auto Attendants** -- view all auto attendants with voice response status, operator, language, and timezone; detailed off-canvas view with business hours and after-hours call flows, menu options, and holiday schedules
- **Dial Plans** -- view all tenant dial plans with normalization rule counts; detailed off-canvas view with full rule list showing match patterns and translations

### File Management

- **Tenant-wide file search** -- search across all SharePoint sites and OneDrive accounts in a tenant using Microsoft's KQL syntax. Filter by file name, type, author, date, path, and more. Results include a copy-link button for sharing direct file URLs with end users, a browse-to-location button to jump into the file browser, and an open-in-SharePoint link. Built-in search tips guide users through KQL operators and combined filters.
- **File browser** for any user's OneDrive or SharePoint site -- navigate folders, download, rename, move, copy, delete files, and create folders without leaving the portal. Includes a location switcher to jump between SharePoint sites or OneDrive users without returning to the landing page. Direct "Browse Files" links are available from Team detail pages, individual channel rows, and SharePoint site detail pages, opening the file browser pre-loaded to the correct site.
- **Cross-drive transfer wizard** -- move or copy files and folders between OneDrive accounts and SharePoint sites with a visual destination browser. Supports single-item and bulk transfers with per-item progress tracking (pending, in progress, done, skipped, failed) displayed in a live status table.
- **Conflict resolution** -- three options when items already exist at the destination:
  - **Rename** (default) -- Graph API automatically appends a numeric suffix to avoid conflicts
  - **Replace** -- deletes the existing item at the destination before copying, ensuring a clean overwrite for both files and folders
  - **Skip duplicates** -- files that already exist at the destination are skipped; folders that already exist are intelligently merged rather than skipped entirely. A recursive comparison checks whether the destination folder's contents fully match the source. Fully matching folders are skipped instantly. Partially-copied folders are merged: only the missing files and subfolders are copied into place while already-existing items are left untouched. This enables resuming a previously interrupted transfer without re-copying everything.
- **Frontend pre-check optimization** -- when skip duplicates is selected, the destination contents are fetched once upfront and duplicate files are marked as skipped immediately in the UI without making individual backend calls, providing instant feedback before the transfer begins
- **Verified transfers** -- cross-drive copy and move operations poll the Graph API monitor URL for completion, then verify the destination item exists and matches the source in size before reporting success. For moves, the source is only deleted after verified copy completion to prevent data loss
- **Folder compare** -- side-by-side recursive comparison of any two folder locations (OneDrive or SharePoint). A two-panel dialog lets users pick a source and destination, then runs a depth-limited diff that returns every difference: items only in the source, items only in the destination, and files with differing sizes. Results are displayed in a flat table with status chips, size columns, and checkbox selection. Users can select any subset of differing items and copy them to the other location in bulk, with per-item progress tracking. Matching file counts are shown in summary chips so users can quickly gauge how much the two locations overlap
- **Temp file cleanup wizard** -- a guided 5-step wizard to find and remove temporary and junk files from SharePoint sites and OneDrive accounts:
  - **Flexible scope** -- scan a single SharePoint site, a specific user's OneDrive, all SharePoint sites, or all OneDrives in a tenant
  - **Configurable filters** -- select which file types to target: Office temp files (~$*), .TMP/.temp files, zero-byte files, system junk (Thumbs.db, .DS_Store, desktop.ini), and backup files (.bak, .old)
  - **Recursive scanning** -- searches all folders up to 10 levels deep with progress feedback
  - **File selection** -- review scan results in a searchable table with per-file checkboxes, bulk select/deselect, and type-based filtering
  - **Double verification** -- checkbox confirmation plus button click required before any deletion
  - **Safe deletion** -- files are moved to the SharePoint/OneDrive recycle bin (93-day recovery) rather than permanently deleted
  - **Detailed results** -- per-file success/failure status with actionable error messages

### SharePoint Admin Dashboard

A dedicated SharePoint dashboard under Teams & SharePoint > SharePoint > Dashboard providing at-a-glance visibility into tenant storage health and site administration:

- **Key Metrics** -- tenant storage used/total, total sites, total files, and inactive site count
- **Storage Charts** -- tenant quota donut (used vs free), storage breakdown by site type (Communication, Group-Connected, Classic), and top 10 sites by storage consumption as a bar chart
- **Storage Alerts** -- sites approaching storage limits (>75% and >90%) sorted by severity with colored chips
- **Inactive Sites** -- sites with no activity in 90+ days, sorted by storage used to help identify cleanup candidates
- **Sharing Configuration** -- tenant-level external sharing settings, default link type, resharing policy, and link expiration at a glance
- **Recently Created Sites** -- new sites from the last 30 days

Data is cached in the CIPP reporting database and refreshed daily during the scheduled cache cycle. A manual "Refresh Data" button triggers an on-demand cache update. The dashboard gracefully handles the first visit before any data is cached with a clear empty state and refresh prompt.

### SharePoint Recycle Bin

Manage and recover deleted SharePoint sites with retention tracking, visual expiration warnings, one-click restore, and permanent delete with appropriate safety warnings.

### Cross-Tenant Access & External Collaboration Governance

Centralized management of Microsoft Entra cross-tenant access policies, B2B collaboration settings, and external identity controls -- settings that are otherwise only manageable in the Entra portal and difficult to standardize across clients:

- **Overview Dashboard** with health scoring and policy summary
- **Default Policy Editor** for B2B Collaboration, Direct Connect, Inbound Trust, Tenant Restrictions v2, and Automatic User Consent
- **Partner Organizations** management with per-partner overrides and reverse tenant name lookup
- **External Collaboration Settings** for guest invite restrictions, guest access levels, and domain allow/deny lists
- **Configuration Health & Conflict Detection** -- automated analysis across all cross-tenant settings layers with specific recommendations and direct links to fix issues
- **Security Baseline Templates** -- create, apply, and reuse cross-tenant security configurations across tenants
- **Standards Integration** -- 9 new standards (12 total covering the full cross-tenant surface) enabling drift detection, automated remediation, and alerting through the existing CIPP Standards framework

### Tenant-Level Policy Management

Dedicated settings pages for policies that normally require switching between multiple Microsoft admin portals:

- **SharePoint Sharing Settings** -- external sharing level, domain restrictions, default link type, anonymous link controls, and resharing behavior
- **Teams Tenant Settings** -- federation and external access, guest access, cloud storage providers, meeting policy, messaging policy, and meeting background management, organized in a tabbed interface with per-section save. The meeting backgrounds tab lets administrators enable organization-wide custom backgrounds, view currently configured images, assign branding policies to individual users, and links directly to the Teams Admin Center for image upload (Microsoft does not expose a public API for background image upload). Includes image requirement guidance with dimension warnings.

### Cross-Service Context Clues

External access in Microsoft 365 is controlled by multiple independent settings layers (Cross-Tenant Access, Entra External Collaboration, SharePoint Sharing, Teams Federation) -- any one of which can block access. Manage365 adds contextual banners and cross-links throughout these settings pages so administrators can quickly identify which layer is causing an issue and navigate directly to it.

### Risk Coaching & Settings Safety

An inline risk coaching system that alerts administrators to potentially dangerous settings as they make changes. Over 30 risk rules across External Collaboration, Cross-Tenant Policy, SharePoint Sharing, Teams Settings, Offboarding Wizard, Transport Rules, and Alert Configuration highlight dangerous options, recommend safer alternatives, and require explicit confirmation before saving high-risk configurations. B2B direct connect settings include dedicated risk coaching that explains the security model -- direct connect users have no directory footprint and are not subject to Conditional Access unless inbound trust is configured -- and recommends partner-specific policies over opening the default.

### Access Type Coaching: Guest Access vs External Access

Microsoft 365 has two fundamentally different ways to collaborate with external users -- Guest Access (B2B Collaboration) and External Access (B2B Direct Connect) -- controlled by different settings layers with different capabilities and security implications. Manage365 adds consistent, context-aware coaching throughout the application so administrators understand which access type applies to what they're doing:

- **Inline chips** with educational tooltips replace generic "Guest" labels on member lists across Teams, SharePoint, and user management pages
- **Contextual banners** in all guest invitation and channel member dialogs explain which access type is being used, what it means, and which email types are supported (organizational vs personal)
- **Expandable info panels** on Teams channel detail, Cross-Tenant Access, and SharePoint pages provide a side-by-side comparison of both access types with characteristics, limitations, and links to the relevant settings pages
- **Standards helpText** for guest-related standards (Guest Invite, Teams Guest Access, External MFA Trust, SP Azure B2B) now clarifies which access type each standard controls
- **Backend messages** tag every success and error result with the access type label (e.g., "Guest Access — B2B Collaboration" or "External Access — B2B Direct Connect") so results are unambiguous
- **Actionable error guidance** when a personal email is entered for a shared channel explains why it's not supported and directs the user to use a private channel instead

All coaching content is driven by a single shared data layer (`accessTypes.js`) so terminology stays consistent across the entire application and can be updated in one place.

### Guest Invitation & Channel Member Diagnostics

Invite external guests directly from SharePoint site and Teams detail pages. Add external members to shared channels via B2B direct connect, or add guests with any email address (including personal emails like Gmail and Outlook.com) to private channels via B2B collaboration with automatic Email One-Time Passcode support. If an operation fails, the system automatically diagnoses the root cause -- checking cross-tenant access policies (B2B direct connect inbound/outbound), B2B domain restrictions, Teams guest access settings, Entra external collaboration settings, and SharePoint permissions -- and provides categorized, structured guidance with direct links to the relevant CIPP settings page. Microsoft internal error codes (e.g., "xTap") are translated to human-readable descriptions.

### Pre-flight Domain Validation & Email Intelligence

Real-time validation of guest email addresses before invitation, powered by a reusable domain intelligence API (`ExecValidateExternalDomain`). As administrators type an email address in any guest invitation dialog, the system:

- **Classifies the email domain** via OIDC discovery as consumer (Gmail, Yahoo, Outlook.com), organizational (another M365 tenant), or unresolvable
- **Checks for existing guest accounts** in the target tenant to avoid duplicate invitations
- **Evaluates tenant policies** across Entra External Collaboration, B2B domain allow/block lists, SharePoint sharing settings, Teams guest access, and Cross-Tenant Access policies
- **Returns a structured verdict** with pass/fail/warning status, recommended access type, and specific fix guidance for any blocking policies

Consumer domain detection is also integrated into the guest invite drawer and the Add Channel Member dialog for shared channels, where personal emails are blocked with an explanation of why shared channels require work/school accounts and a suggestion to use a private channel instead.

### Interactive Access Type Decision Tree

An interactive question-and-answer flow added to the `CippAccessTypeGuide` component (`variant="decision"`) helps administrators choose between Guest Access (B2B Collaboration) and External Access (B2B Direct Connect). Context-specific trees for SharePoint, Teams standard/private/shared channels, and a general-purpose flow guide users to the correct access type based on the external user's email type and the target resource, with clear lists of what is and isn't supported and concrete next steps.

### External Access Wizard

A multi-step guided wizard (`/teams-share/external-access`) that unifies the entire external user onboarding flow:

1. **Who** -- enter one or more guest email addresses with inline domain validation and real-time policy feedback
2. **Where** -- select the target resource (SharePoint site, Teams standard/private/shared channel) with context-aware access type recommendations; shared channel options are automatically hidden for personal email addresses
3. **Review** -- summary of guests, resource, access type, and any policy warnings before execution
4. **Execute** -- sends invitations with per-guest progress tracking and individual success/error results

### Sharing & Guest Troubleshooter

A comprehensive diagnostic tool (`/teams-share/troubleshooting/sharing-troubleshooter`) that performs a structured sequence of 10 checks to identify why an external user cannot access a shared resource:

1. Domain type classification (consumer vs organizational via OIDC)
2. Guest account existence in the tenant
3. Guest account status (enabled, disabled, pending acceptance)
4. Entra External Collaboration invite restrictions
5. Entra B2B domain allow/block lists
6. Email One-Time Passcode authentication method status
7. SharePoint tenant sharing settings and domain restrictions
8. Teams guest access configuration
9. Cross-Tenant Access policies (for organizational domains and shared channels)
10. Site-level membership verification (when a resource URL is provided)

Results are displayed in a visual timeline with color-coded pass/fail/warning status, detailed explanations, fix recommendations with links to the relevant settings page, and quick presets for common troubleshooting scenarios. The backend (`ExecSharingTroubleshoot`) returns a structured timeline that can be consumed by other components.

### SharePoint Document Library Sharing Links

A new backend endpoint (`ExecCreateSharingLink`) enables creation of sharing links for specific SharePoint drive items using the Microsoft Graph `createLink` API. Supports view, edit, and embed link types with anonymous, organization, or specific-people scopes, optional expiration dates, and password protection.

### Guest Lifecycle Dashboard

A dedicated guest user management page (`/identity/administration/guest-users`) providing visibility into all guest accounts across a tenant:

- **Summary cards** showing total guests and counts by status: Active, Stale (no sign-in for 90+ days), Pending Acceptance, Disabled, and Never Signed In
- **Status classification** computed from sign-in activity data via the Graph beta API
- **Filterable table** with one-click status filter buttons to quickly isolate problematic guests
- **Row actions** including re-invite for pending or stale guests

### Guest-Ready Bulk Configuration

A "Quick Setup: Guest-Ready Configuration" card on the Cross-Tenant Access page that configures a tenant for external guest collaboration in one click. Applies secure defaults across three services:

- **Entra:** Guest invite restrictions set to Admins and Guest Inviter role
- **SharePoint:** External sharing enabled for new and existing guests
- **Teams:** Guest access enabled

Includes a confirmation dialog showing exactly what will be changed and per-step success/error reporting.

### Enhanced Cross-Tenant Health Checks

Four new health checks (12-15) added to the Cross-Tenant Health endpoint:

- **Teams guest access** -- warns if guest access is disabled in Teams client configuration
- **Email OTP status** -- warns if Email One-Time Passcode authentication is not enabled, which blocks personal email guests
- **SharePoint/Entra sharing mismatch** -- detects when Entra allows guests but SharePoint sharing is disabled (or vice versa)
- **Domain restriction divergence** -- detects when Entra and SharePoint have mismatched allowed/blocked domain lists

### eDiscovery Case Management

End-to-end eDiscovery workflow for managing legal holds, content searches, and evidence exports directly from the portal -- eliminating the need to switch to the Microsoft Purview compliance portal or write PowerShell scripts for each client:

- **Case management** -- create, close, and reopen eDiscovery cases per tenant with status tracking, case metadata, and external ID support for correlating with legal matter numbers. Case delete is refused by Manage365 policy
- **Legal holds** -- place litigation holds on specific user mailboxes and SharePoint sites with optional KQL content queries to narrow the scope. Supports multiple content sources per hold and displays hold status with content source counts
- **Content searches** -- create KQL-based searches across Exchange, SharePoint, Teams, and OneDrive. Run search estimates to preview result counts and data volume. Search delete and purge are refused
- **Export and production** -- export creation and content downloads are disabled in Manage365 v1; the portal does not return export download URLs
- **Async operation tracking** -- long-running search estimates are handled asynchronously with automatic 5-second polling that stops when the operation completes or fails
- **Setup guidance** -- a proactive setup banner on the cases page points operators to `ListEdiscoveryReadiness`, a dedicated per-tenant eDiscovery app registration and certificate, and Purview `eDiscovery Manager` role group setup
- **Tier support** -- uses the Microsoft Graph eDiscovery Standard API (September 2025), which works for both E3 and E5 tenants. Phase 2 will add Premium-only features (custodian management, review sets, advanced export options) for E5 tenants

Built on app-only authentication (`eDiscovery.Read.All` and `eDiscovery.ReadWrite.All`) via a dedicated per-tenant eDiscovery app, not the CIPP SAM identity. Located under Security & Compliance > eDiscovery > Cases.

### Dynamics 365 Management

Read-only visibility into Power Platform / Dynamics 365 environments, users, security roles, business units, and solutions -- providing insight without needing the Power Platform Admin Center.

### NinjaOne Device Enrichment

When NinjaOne integration is configured, device views across the application are automatically enriched with hardware data (CPU, RAM, OS, agent status, last contact). Works across MEM Devices, Entra Devices, and per-user device views, with graceful degradation when NinjaOne is not available. Backend sync includes Entra-only fallback for non-Intune tenants, O(1) serial number indexing for device matching, and memory-optimized processing.

### Enhanced Error Messages & Permission Guidance

Structured error formatting throughout the application. The `FormattedResultText` renderer automatically detects and formats common error patterns: backend `Diagnostics:` sections are parsed into categorized items with `[Category]` chips and `CIPP Settings:` paths become clickable navigation buttons. SharePoint-specific error classification provides targeted diagnostics for token acquisition and access issues without misdirecting users to superadmin settings.

### Mailbox External Mail Restrictions

Control external email flow on a per-mailbox basis directly from the user's Exchange tab. Two independent toggles allow administrators to:

- **Block external inbound** -- sets `RequireSenderAuthenticationEnabled` so only internal (authenticated) senders can email the mailbox; external senders receive an NDR
- **Block external outbound** -- flags the mailbox via `CustomAttribute15` and auto-creates a tenant-wide transport rule that rejects messages sent to external recipients from any flagged mailbox

Each toggle includes a confirmation dialog with clear warnings about the consequences. Restrictions can be applied independently (inbound only, outbound only, or both) and reversed at any time. The current status is displayed as a visual tile on the Exchange info card alongside other mailbox settings.

### Email Troubleshooter

A unified email troubleshooting hub under Email & Exchange > Troubleshooting that combines message trace and quarantine management into a single search-diagnose-act workflow, eliminating the context-switching that previously required technicians to navigate between separate pages in different menus.

- **Unified search** -- a single search form queries both Exchange message trace and quarantine simultaneously, returning results in a tabbed interface with badge counts showing trace results and unreleased quarantine messages
- **Quick-filter presets** -- one-click chips for common searches: "Quarantined (24h)", "Failed Delivery (48h)", "All Recent (7d)" pre-fill the search form and execute immediately
- **Advanced filtering** -- shared quarantine filter panel with Message ID, subject (partial or exact), sender/recipient, sender/recipient domain, quarantine reason, release status, policy type/name, and message-trace-only sending IP filters
- **Contextual actions on trace results** -- View Delivery Details, View in Security Explorer, Allow Sender, Block Sender, Copy Message ID, and Release from Quarantine (appears only for quarantined messages) without leaving the page
- **Contextual actions on quarantine results** -- View Message (EML preview), View Message Trace, Release, Deny, Delete, Submit to Microsoft, Release & Allow Sender, Release & Add Allow Entry, Allow/Block Sender or Domain, and Copy Message ID
- **Cross-tab linking** -- clicking a "Quarantined" status chip in the trace tab switches to the quarantine tab and filters to the matching message
- **Bulk quarantine operations** -- select multiple quarantine entries and release, deny, release-and-allow, delete, submit to Microsoft, or block unique senders in one aggregated action with tiered confirmation guardrails (10+ and 50+ messages)
- **Delivery timeline visualization** -- an MUI Timeline-based detail panel replaces the plain table, showing color-coded delivery events (green for delivered, red for failed, amber for quarantined) with timestamps, event names, actions, and detail text
- **Partial failure resilience** -- the combined backend endpoint handles permission failures gracefully: if quarantine access is missing but trace works (or vice versa), partial results are shown with a guidance banner explaining which data source failed and how to fix it
- **Guest UPN encoding** -- sender and recipient addresses containing `#EXT#` are automatically encoded for Exchange Online API compatibility

The navigation is restructured with Troubleshooting as the first submenu under Email & Exchange, placing the most commonly used tools at the top. The standalone [Quarantine Management](#quarantine-portal-manage365-v5130) page remains available for all-tenant bulk monitoring and filtered export. Message Viewer and Mailbox Restores are relocated from Tools to Troubleshooting for better discoverability.

### Quarantine Portal (Manage365 v5.13.0)

Manage365 extends the upstream quarantine list with a Defender-style portal experience while preserving all existing quarantine, trace, EML preview, and allow/block workflows. Exchange Online PowerShell (`Get-QuarantineMessage`, `Release-QuarantineMessage`, etc.) is used throughout — not Microsoft Graph or Defender REST quarantine APIs.

**Quarantine Management page** (`/email/administration/quarantine`):

- **Server-side filters** mapped to supported `Get-QuarantineMessage` parameters: time range (default last 7 days), sender/recipient, exact subject, quarantine reason, release status, policy type/name, and message ID
- **Post-filters** for partial subject match and sender/recipient domain (applied after EXO returns results, with UI guidance when active)
- **Paginated grid** -- 100 rows per page with auto-pagination; `fetchAll=true` available for API consumers needing legacy full-dump behavior
- **Shared UI module** -- `src/components/CippComponents/quarantine/` provides filter panel, grid columns, detail panel, bulk toolbar, and row actions used by both Quarantine Management and Email Troubleshooter
- **Lazy detail metadata** -- extended message details and authentication summary load on row open via `GetMailQuarantineMessage` (not during initial grid load)
- **Export** -- filtered CSV or JSON download (up to 5,000 raw EXO rows, with truncation warning)
- **Bulk actions** -- release, deny, release & allow, delete, submit to Microsoft, block deduplicated senders, export selected rows
- **Preserved actions** -- EML preview, message trace, Threat Explorer deep link, preset column filters (Not Released / Released / Requested), and all row-level allow/block/release operations

**Backend:**

- `Build-CIPPQuarantineQueryParams.ps1` -- shared filter mapper, post-filters, EXO retry/backoff, display normalization
- `ListMailQuarantine`, `GetMailQuarantineMessage`, `ExportMailQuarantine`, extended `ExecQuarantineManagement`, `ExecEmailTroubleshoot`
- `ExecMailboxSafeSender` -- adds one mailbox safe sender by merging it into the current list (API only; no UI yet). `TrustedSendersToAdd` is not used; that parameter fails through the Exchange REST proxy.
- Mail filter writes -- `ExecPresetSecurityPolicy`, `ExecCustomMailFilterPolicy`, `ExecInboundConnectorEnhancedFiltering`, `ExecMailboxJunkConfiguration`, and `ExecFocusedInbox`. Each snapshots the current config, requires a numeric ticket ID, supports `dryRun`, returns a rollback payload, and refuses a preset or custom policy change that weakens protection unless `allowWeakerProtection` is set. See [docs/api-documentation/mail-filter-writes.md](docs/api-documentation/mail-filter-writes.md).
- Quarantine queries accept `StartReceivedDate`, `EndReceivedDate`, `SenderAddress`, `RecipientAddress`, and `QuarantineTypes`. The default window is still 7 days. A range longer than 30 days is rejected.
- Guarded tenant writes -- `ExecGraphWrite`, `ExecExoAllowlistedCmdlet`, `ExecTeamsAppUpload`, `ExecPermissionGrantPreApproval`, `ExecAppRegistration`, and `ExecSecurityDefaults`, plus `ListPermissionGrantPreApproval`, `ListSecurityDefaults`, and `ListUserAuthMethods`. Off until the Guarded tenant writes flag is enabled. See [docs/api-documentation/guarded-writes.md](docs/api-documentation/guarded-writes.md).
- AllTenants cache paginates up to 5 × 1,000 rows per tenant (30-day window)
- Feature matrix and API limits: [docs/upstream-sync/QUARANTINE_FEATURES.md](docs/upstream-sync/QUARANTINE_FEATURES.md)

**Not supported / limitations** (honest API limits, not faked in UI):

- Sender/recipient display name filtering (EXO list API)
- Sending IP on quarantine list (message trace only)
- Attachment/URL sandbox verdicts in list (EML preview when available)
- Threat Explorer in-app (external deep link only)
- Release to specific users and mailbox safe sender (backend/API only)

### Reliability & Performance Hardening (Manage365 v5.15.2)

A full-app reliability audit of both repos (frontend and API) with fixes for the highest-impact bugs found:

**Quarantine & email troubleshooting:**

- **Quarantine outage fixed (module export bug)** -- the quarantine helper functions (`Invoke-CippQuarantineExoRequest`, `Get-CippQuarantinePagedResults`, and friends) were co-located in one file, but CIPPCore exports functions by file basename only, so the upstream module split (entrypoints moving to CIPPHTTP/CIPPActivityTriggers) made them invisible to every quarantine endpoint -- breaking quarantine for all tenants with "The term 'Invoke-CippQuarantineExoRequest' is not recognized". Helpers are now one-function-per-file so they export correctly
- **Post-filter pagination no longer drops rows** -- when subject/domain post-filters are active, every match from a scanned Exchange page is kept (previously matches could be silently skipped when a page filled mid-scan), and "more pages" is reported correctly even when the raw-page scan limit is hit. Covered by new Pester regression tests
- **Bulk quarantine actions endpoint repaired** -- fixed a PowerShell parse error (`return switch`) that prevented `ExecQuarantineManagement` from loading at all, and missing message identities now return a clear 400 instead of an opaque failure
- **Accurate HTTP status codes** -- quarantine read endpoints previously returned 403 for every error (including Exchange throttling); only genuine authorization failures return 403 now, everything else is 500 so retries and monitoring behave correctly
- **All-tenants cache dedupe** -- cache rows now use deterministic keys (hash of tenant + quarantine identity) so re-running the sync upserts instead of inserting duplicates
- **Stale dialog data eliminated** -- opening a second message trace or EML preview no longer flashes the previous message's data while the new request loads

**Frontend:**

- **API result severity fixed** -- structured API results were almost always rendered as errors in dialogs and wizards due to a truthiness bug in `CippApiResults`; success results now display correctly
- **Wizard crash fixed** -- wizards with conditional steps (`showStepWhen`/`hideStepWhen`) could index past the visible step list and crash; navigation now clamps to the filtered list
- **React Query v5 compliance** -- the removed `keepPreviousData` option (silently ignored) is mapped to `placeholderData`, and is now opt-in to prevent cross-tenant data flashes
- **Tenant-scoped cache keys** -- alert configuration and Dynamics 365 pages now include the tenant in their query keys, eliminating stale cross-tenant data after tenant switches
- **OAuth popup cleanup** -- navigating away mid-authentication now tears down the `BroadcastChannel`, the 10-minute timeout, and device-code polling instead of leaking them
- **Quarantine page render performance** -- the filter form subscribes only to the fields it needs instead of re-rendering the whole page on every keystroke

**Backend:**

- **Mailbox details endpoint surfaces failures** -- `ListUserMailboxDetails` returned HTTP 200 with empty data when Exchange/Graph calls failed; it now returns a proper error, and the tenant-wide user list is fetched lazily (only when Send-on-Behalf or internal forwarding resolution needs it)
- **OData injection hardening** -- group lookups in SharePoint guest-invite and member endpoints escape single quotes in user-supplied identifiers
- **Repo hygiene** -- removed 53 stray macOS duplicate files across both repos, including two duplicated live API endpoints

### Organized Navigation

Deeply nested navigation menus that group related pages together, reducing menu length and making features easier to find -- External Access with External Access Wizard and Sharing Troubleshooter; Email & Exchange Troubleshooting with Email Troubleshooter, Quarantine, Message Viewer, and Mailbox Restores; Groups with Group Templates; Users with Offboarding Wizard, Risky Users, and Guest Users; Business Voice with Phone Numbers, Call Queues, Auto Attendants, and Dial Plans; File Management with File Search, File Browser, and File Transfer; and more.

### Bulk Domain Migration

Migrate users and groups from one domain to another in bulk -- a common need when clients rebrand or consolidate domains. Available from two entry points:

- **Users page** -- select users, choose "Change Domain" from bulk actions, pick the target domain, and migrate
- **Domains page** -- click "Migrate Users to This Domain" on any verified domain, select a source domain, then pick which users and groups to migrate

The migration changes each user's UPN and primary email to the new domain while automatically preserving the old email address as an alias so inbound mail delivery is not disrupted. Groups (M365 Groups, Distribution Lists, Mail-Enabled Security Groups) are supported with an opt-in toggle. Conflict detection checks for address collisions before making changes, and per-object results report exactly which items succeeded or failed.

### Integration Templates

A template-based system for creating app registrations in client tenants, designed to streamline the setup of third-party integrations like UniFi Identity, Datto, and similar services that require Microsoft Entra app credentials.

- **Prebuilt templates** -- ships with ready-to-use templates for common integrations (UniFi Identity included) with correct API permissions pre-configured
- **Custom templates** -- create your own templates for any integration, selecting from a curated list of common Microsoft Graph permissions
- **Multi-tenant deployment** -- deploy the same app registration to multiple client tenants in a single operation with orchestrator-based parallel processing
- **Credential display** -- after deployment, credentials (Application ID, Tenant ID, Client Secret) are displayed in a table with individual copy buttons, show/hide toggle for secrets, and a "Copy All" button for bulk export
- **CSV export** -- export all deployment results including credentials for record-keeping and documentation
- **Secret expiration** -- choose secret lifetime (90 days to 2 years) during deployment; longer expirations reduce maintenance overhead
- **Built-in template protection** -- prebuilt templates show a lock icon and can be duplicated but not modified or deleted, ensuring reliable defaults
- **Automatic admin consent** -- app role assignments are created automatically, granting the configured permissions without additional manual steps in the Entra portal

Located under Tenant Administration > Applications > Integration Templates.

### MCP Server (Manage365 v2)

Model Context Protocol (MCP) support for internal team use — expose CIPP's read-only API surface as tools for AI clients.

- **API client toggle** -- enable **MCP Access Allowed** per API client; warning copy explains the blast radius; table column shows which clients are MCP-enabled
- **MCP URL chip** -- Application Settings / API clients surface `…/api/ExecMcp` for connector configuration
- **Backend** -- `Invoke-ExecMcp` (Streamable-HTTP JSON-RPC), OpenAPI-projected `.Read` tools, `MCPAllowed` check against the ApiClients table, per-call RBAC via `New-CippCoreRequest`
- **Feature flag** -- `MCPServer` ships **on** (`EnabledWhen` `DefaultOn`). A later toggle on the Features page is remembered and wins. Confirm with `tools/list` and one `.Read` tools/call after the image that contains this default is deployed
- **Auth** -- MCP runs on the container EasyAuth path (v1's SWA audience workaround is gone)

Intake notes: [docs/upstream-sync/history-cipp/MCP_INTAKE_20260803.md](docs/upstream-sync/history-cipp/MCP_INTAKE_20260803.md) (v1 intake; still applies).

### Baselines (Manage365 v2)

**Baselines** are the desired-state engine from upstream. When the flag is on they replace classic Standards and Drift: those scheduled runs skip, and their pages hide. The two systems never run side by side. Native on Craft (orchestrator + Azure Tables).

- **Pages** -- Fleet overview, alignment, and templates under `/tenant/baselines`. **Migrate from Standards** copies existing templates and leaves the originals alone. Import as report-only, then turn on automatic fixing per standard after review.
- **Backend** -- baseline executors in `CIPPCore`, `Start-CIPPBaselineOrchestrator`, HTTP List/Add/Run/Stage/Override/Alignment APIs, and `backend/Config/BaselineStandards/**` definitions
- **Feature flag** -- `Baselines` stays **off** while classic Standards templates exist (`EnabledWhen` `NoClassicStandards`). An install with no classic templates turns it on. Enabling it does not migrate templates by itself.
- **6.1.3 standards** -- EISCDA, CIS foundation, Global Secure Access, Teams files, external meeting bots, mailbox default audit, Azure MFA push apps, shared mailbox creation, and group reviewer

Intake notes: [docs/upstream-sync/history-cipp/BASELINES_INTAKE_20260814.md](docs/upstream-sync/history-cipp/BASELINES_INTAKE_20260814.md). Checkpoint: [docs/upstream-sync/history-cipp/SYNC_20260814.md](docs/upstream-sync/history-cipp/SYNC_20260814.md).

### Backend Enhancements

- **Stack overflow protection** in Intune policy comparison with depth-tracking recursion and O(1) index-based lookups
- **Thorough mailNickname sanitization** in group creation (M365 spec compliance: extracts local part, removes forbidden characters, enforces 64-char limit)
- **Craft orchestration** -- `Start-CIPPOrchestrator` / `Add-CippQueueMessage` replace the v1 processor-slot queue model; fan-out/fan-in for DB cache collection stays on Azure Tables
- **Channel filesFolder batch-fetch** -- Teams detail API returns per-channel SharePoint siteId/driveId via Graph batch requests, enabling direct file browsing for private/shared channels with their own SharePoint sites
- **SharePoint REST auto-elevation** -- when adding members to non-group-connected sites (Communication, classic Team), the delegated token may lack site-level permissions. The endpoint now auto-elevates the SAM user to site collection admin via CSOM `SetSiteAdmin` (app-only admin API) and retries, with a final Graph API `drive/root/invite` fallback if CSOM is unavailable. Eliminates the manual "run CPV Refresh" step for most SharePoint member operations
- **Quarantine portal API (v5.13.0)** -- shared `Build-CIPPQuarantineQueryParams` helper with EXO retry/backoff, post-filter pagination metadata, export cap semantics, and Pester tests for query mapping and endpoint response shapes (`Tests/Tools`, `Tests/Endpoint`)
- **Selective user edit body** -- only sends properties that are explicitly set, preventing accidental field clearing during inline edits
- **License backfill integration** -- missing licenses show formatted names immediately with asynchronous API backfill for accurate display names
- **Applied Standards API hardening** -- `{ Results }` wrappers, `excludedTenants` corruption repair, missing `standards` key auto-init, live `TemplateList-Tags` expansion for Intune and CA partitions, and run-manually standards included in compare
- **Power Platform Administrator** role included in GDAP role sets

---

## Upstream Integration

Manage365 tracks the [CyberDrain CIPP monorepo](https://github.com/CyberDrain/CIPP) (the successor to the split `KelvinTegelaar/CIPP` and `KelvinTegelaar/CIPP-API` repos, whose intake history is archived under `docs/upstream-sync/history-cipp{,-api}/`). Upstream changes are merged **selectively** (cherry-pick / surgical port), not via wholesale merge or GitHub “Discard commits” sync.

**Formal process:** [docs/upstream-sync/PROCESS.md](docs/upstream-sync/PROCESS.md) — cadence, triage rules, checkpoint docs, version bump, and deploy checklist.

| Cadence | When | Focus |
|---------|------|--------|
| **Light delta** | Monthly | Low-risk bugfixes, JSON data, tests |
| **Major cycle** | Quarterly | Full delta inventory + dependency review |
| **Feature intake** | Backlog | New capabilities — design first. MCP ships on unless toggled off. Baselines stay off while classic Standards exist |
| **Hotfix** | As needed | Critical upstream security fixes |

Start a cycle: `./Tools/Start-UpstreamSyncCycle.ps1` (single repo — frontend and backend move together).

All intakes are **selective** — upstream fixes and improvements are ported surgically rather than merging whole files, so fork-specific behavior stays intact.

### Taken from upstream (v11.0.2 — October 2026)

Selective merge of v10.9.1, v10.10.3, and v11.0.2 onto the 6.0.0 monorepo. Checkpoint: [docs/upstream-sync/UPSTREAM_DELTA_20261005.md](docs/upstream-sync/UPSTREAM_DELTA_20261005.md).

| Intake | What changed |
|--------|----------------|
| **v10.9.1** | Mobile UI, role simple mode, report data-source controls. Manage365 quarantine portal kept |
| **v10.10.3** | Linux container Web App migration, MUI 9, Graph message trace, JIT/PIM. Cutover deletes file shares; storage account, tables, blobs, queues, and Key Vault stay. Production cutover has been run |
| **v11.0.2** | Baselines public beta and Security Simulator. The Baselines flag stays off while classic Standards exist, so Applied Standards keep running until someone enables Baselines. SAM manifest keeps Dynamics, BAP, and Power Platform |

### Taken from upstream after 11.0.2 (Manage365 6.1.3 — October 2026)

Selective intake of `upstream/dev` commits after tag v11.0.2. The baselines module was not split out. Hudu, Halo, CIPPPwPush, the worker rewrite, Craft live queue, and Premium hosting were not taken.

| Intake | What changed |
|--------|----------------|
| **Baseline standards** | EISCDA, CIS foundation, Global Secure Access, Teams files, meeting bots, mailbox audit, MFA push apps, shared mailbox, group reviewer, plus the small baseline fixes |
| **Identity** | JIT admin approval and a tabbed JIT layout. Vacation defaults and vacation group membership |
| **Dashboard and mail** | Open service-health issues. GCC message-trace fallback. Shared-mailbox license warning. Custom OneDrive shortcut names |
| **Portals and licensing** | Optional login hint. License-price CSV import and export, including decimal prices |
| **SharePoint** | Version policy on existing libraries. Edit locked and classic sites |
| **Security operations** | 30-day BEC lookback for Entra ID P1 or P2 |
| **API** | Accurate status codes. Bulk actions continue past a failed row |
| **NinjaOne** | NinjaOne MSP vendor app |
| **Manage365** | Light and dark logos, V2 badge, light-mode top bar, card/table toggle, MCP default on |

### Taken from upstream (v10.8.5 — August 2026)

| Intake | What changed |
|--------|----------------|
| **Major delta 10.8.5** (v5.33.0) | Secure Score report API + AllTenants helpers; Intune MAA requests + BitLocker search page; nested ListRoles / TABL; `ExecSetDefaultMFAMethod` API; ConversionTable / M365Licenses; selective standards hardening |
| **Baselines feature intake** (v5.33.0) | Full baselines engine + FE pages; FeatureFlags timer **off** by default — see [Baselines](#baselines-manage365-v2) |
| **Partial** | Branding list/presets APIs and community template catalog (Manage365 branding UI and full community-repos rewrite deferred) |

**Still deferred from the last v1 cycle (now mostly native in v2):** Node/jsdom engine bumps; full BEC/user-detail rewrite and Default MFA UI wire-up; Teams V2. SSO, CIPP Users, and container management are **native in v2**. Checkpoint: [docs/upstream-sync/history-cipp/SYNC_20260814.md](docs/upstream-sync/history-cipp/SYNC_20260814.md).

### Taken from upstream (v10.7.5 + MCP — August 2026)

| Intake | What changed |
|--------|----------------|
| **Light delta 10.7.5** (v5.31.0) | AzBobbyTables 3.6.2 + large-entity table wrappers; Intune template drift helpers; group `disableNesting`; device Add-to-Group; snooze reason; partner webhook hostname warning; audit log V2; SAM `RoleManagement.Read.Exchange` |
| **MCP feature intake** (v5.32.0) | ExecMcp stack + OpenAPI tool projection; API client `MCPAllowed` UI/API. Flag off by default — see [MCP Server](#mcp-server-manage365-v2) |

**Still deferred:** Teams V2 module migration. Container management / logs / worker health and instance SSO / CIPP Users are **native in v2**. Checkpoint: [docs/upstream-sync/history-cipp/SYNC_20260803.md](docs/upstream-sync/history-cipp/SYNC_20260803.md), [docs/upstream-sync/history-cipp/MCP_INTAKE_20260803.md](docs/upstream-sync/history-cipp/MCP_INTAKE_20260803.md).

### Taken from upstream (v10.6.1 intake series — July 2026)

The July 2026 cycle absorbed the upstream 10.6.x line as a major delta plus nine
dedicated feature intakes (checkpoint docs in `docs/upstream-sync/`):

| Intake | What changed |
|--------|----------------|
| **Copilot & AI** (v5.18.0) | Copilot & AI management pages and menu section |
| **SAM certificate auth** | Certificate-based SAM authentication support (API) |
| **SharePoint suite** (v5.19.0) | Upstream SharePoint improvements merged into fork's site management |
| **BEC UI family** (v5.20.0) | Compact accordion check cards, inbox-rule change auditing, Sent Messages check, Trusted & Blocked Senders check (fork implemented the missing backend data producer), updated PDF report; fork's rich page states preserved |
| **Exchange/Mailbox family** (v5.21.0) | Mailbox Access card, proxy-address drift (Source column), mail-enabled security groups in permission pickers, SMTP Auth chip on the Exchange info card, report-DB mailbox permissions page; guest-UPN retry logic preserved in `ExecModifyMBPerms` |
| **UserActions + nested groups** (v5.22.0) | Policy-aware TAP creation form, pre-selection + no-op guards on Sign-In State and Source of Authority actions, users-and-groups member picker for group edit (nested group memberships) |
| **MEM devices + component fixes** (v5.23.0) | Shared `CippIntuneDeviceActions` (built from the fork's richer action list) consumed by both device pages; defanged-URL rendering fix; bar-chart tooltip fix; AllTenants tenant-scoping fix on row actions; stale dialog results cleared on reopen |
| **Scheduled edit + dashboard alerts** (v5.24.0) | Dashboard Alerts card (active + snoozed alert instances with per-item snooze), schedulable user edits via new shared `Set-CIPPUser` (API), bulk API results rolled up per action with an X-of-Y summary alert |
| **Odds & ends** (v5.25.0) | Menu section permission fixes (Device Management, Transport, Spam Filter, Resource Management), top-nav tooltips + shortcut hints, Next.js build-trace skip (~67s → ~24s builds), dependency bumps (react-query family, apexcharts, mui-tiptap, reduxjs/toolkit, dompurify as direct dep) |

**Deferred from that v1 cycle:** Custom Test Alerting overhaul, Purview DLP standard,
Intune policy sync, Sherweb client changes, and assorted small items listed in
the checkpoint docs. The SSO/CIPP-users family and MCP were deferred then; both
are in v2 (SSO native; MCP on unless toggled off).

### Taken from upstream (v10.5 / v10.5.1 — June 2026)

| Area | What changed |
|------|----------------|
| **Applied Standards** | Corrected compliance scoring math (ratio-based combined score, capped at 100%); license-missing filter includes `LicenseAvailable: false` standards; template lookup respects `{ Results }` API wrappers; removed debug logging |
| **Policies Deployed** | CA template GUIDs resolve to display names via `ListCATemplates` |
| **Standards API** | Compare includes run-manually templates; `ExecStandardsRun` accepts `templateId` or `TemplateId`; CA `TemplateList-Tags` expand from the `CATemplate` partition |
| **Universal Search** | `CippUniversalSearchV2` in top nav (hybrid — frosted-glass header preserved); legacy `CippCentralSearch` removed |
| **Dashboard** | Dashboard v2 only; v1 and History tab removed with redirect |
| **CippDataTable** | Virtualization, schema-key column cache, regex filter fixes, off-canvas click guard — mobile card view and quick actions preserved |
| **Identity / Email** | Group-based licensing; alert-only license exclusions; quarantine deny fix; dual-schema CAS mailbox endpoint; autocomplete and report-builder `tenantFilter` fixes |
| **Auth / CI** | OAuth broadcast channel for reliable popup completion; superseded SWA deploy cancellation |
| **Dependencies** | Low-risk package bumps aligned with upstream 10.5.1 |

### Preserved Manage365 customizations

- Dual **Run Standard** actions and drift-template workflows on Applied Standards (not replaced with upstream single-action tenant selector)
- **LicenseAvailable** warnings and scoring UI on Applied Standards
- `createDriftManagementActions` and fork drift logic on Applied Standards / Policies Deployed
- `{ Results: ... }` API response wrappers and fork hardening in standards endpoints
- **CippDataTable** mobile card view, lazy-load pagination, and `mobileQuickActions`
- Dashboard inline universal search (mobile landing-page search kept alongside top-nav search)
- Fork `excludedTenants` corruption guards and missing `standards` key auto-init in `listStandardTemplates`

### Deferred (not merged)

Full-file replacements for Applied Standards, CippDataTable, top-nav, and `package.json` were skipped in v1 where they would remove the items above. In **v2**, worker health / container management and SSO / CIPP Users are native. MCP ships on unless a Features toggle has turned it off. Baselines stay off while classic Standards templates exist. Still deferred: Teams V2, Node engine bumps, full BEC/user UI rewrite, Default MFA UI wire-up, Hudu, Halo, and CIPPPwPush.

### Version tracking and out-of-date alerts

Manage365 tracks **two** version numbers:

| File | Purpose |
|------|---------|
| `frontend/public/manage365-version.json` | Manage365 fork release (shown as the primary version in Application Settings) |
| `frontend/public/version.json` | Upstream CIPP baseline absorbed — used by `GetVersion` / `GetCippAlerts` to suppress false "out of date" toasts. The container image build overwrites the exported copy from the `APP_VERSION` build arg. |

After each upstream intake, bump both and redeploy:

```powershell
./Tools/Update-Version.ps1 -UpstreamVersion 11.4.0 -Manage365Version 6.1.44
```

Then **build the container image with `APP_VERSION=<upstream baseline>` and deploy it** to the App Service container. Until redeployed, the settings page may still show old versions.

Out-of-date toast notifications compare your deployed `version.json` / `version_latest.txt` against the [CyberDrain CIPP monorepo](https://github.com/CyberDrain/CIPP) releases. They clear once your deployed baseline matches upstream (currently **11.4.0**).

### GitHub "Sync fork" button

This is **separate** from in-app version alerts. GitHub compares commit history between `Celeratec/Manage365` and `CyberDrain/CIPP`. Selective cherry-pick intake leaves the fork hundreds of commits "behind" upstream even when you have absorbed the relevant changes — GitHub will keep offering **Sync fork**.

Options:

1. **Ignore it** (recommended for day-to-day work) — the badge is cosmetic when you cherry-pick intentionally.
2. **Merge upstream periodically** — `git fetch upstream && git merge upstream/main` (resolve conflicts, preserve fork customizations). Clears the behind count but is a large merge.
3. **Do not use "Sync fork" → Discard commits** — that would overwrite Manage365-specific work.

---

## Technology Stack

- **Frontend:** React / Next.js 16 with Material-UI (MUI v7), static-exported (`frontend/`)
- **Backend:** PowerShell on the [Craft](https://github.com/CyberDrain/Craft) container runtime (`backend/`)
- **API:** Microsoft Graph API (including eDiscovery API), SharePoint Admin API, SharePoint REST API, Teams PowerShell cmdlets (via `New-TeamsRequest`, including meeting branding policy management), Power Platform BAP API, Dataverse Web API, NinjaOne API (via CIPP extension)
- **Hosting:** single Linux container (Azure App Service) with Azure Storage (tables/queues/blobs); Azurite + Docker Compose for local development (`build/`)
- **Auth:** Azure App Service EasyAuth with in-app user/role management
- **Data:** React Query for caching and state management

---

## Acknowledgments

Manage365 is built on the [CIPP](https://cipp.app) open-source project created by [Kelvin Tegelaar](https://github.com/KelvinTegelaar) and the CIPP community. We are grateful for their foundational work that makes this project possible.
