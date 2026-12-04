# Matt handover: admin, n8n and source-content audit — 5 December 2026

Checked approximately 07:41–07:47 Perth (4 December 23:41–23:47 UTC). This is a read-only audit. No production configuration, workflows, source records, prompt publications, credentials, user records, alerts, notifications or messages were changed. No workflows were executed. SQL used a read-only transaction; n8n SQLite was opened read-only with query-only mode. No secret values, user identities, alert bodies or device tokens were exported.

## Decision for handover

The production service is receiving many sources, but the current production backend is still the 1 November image, the new template pack is absent, and much of n8n is failing. The December phone source and the November admin deployment must not be presented as a completed production pipeline rollout. Admin can expose retained records using **All received**, but it cannot show alerts that failed upstream before storage.

## Repositories and evidence boundaries

- Current phone source inspected: `C:/Users/sarah/.codex/worktrees/alrt-dec03-search-display/int17`, clean worktree, branch `codex/dec03-search-alert-polish`, HEAD `2ee1f46` (4 December). All current-source references below use this root unless explicitly marked otherwise.
- Separate integration checkout: `C:/Users/sarah/ALRT-repos/int17`, HEAD `e850015` (25 November), with many pre-existing dirty backend/frontend/native files. It is not the December build source. In particular, dirty notification/Firebase/official-warning changes are not evidence of the installed app or a deployed backend.
- No nested AGENTS.md was found in either inspected repository. The existing `C:/Users/sarah/.codex/AGENTS.md` was empty.
- Historical evidence: `outputs/ALRT-release-status-16nov.md`, `outputs/ALRT-production-and-release-status-13nov.md`, `outputs/ALRT-alert-display-and-admin-prompts-review-05nov.md`. These are dated observations, not current acceptance. Fresh results below supersede them only for the specific facts checked.
- `docs/ENVIRONMENT_MAP.md` is an October inventory and contains stale production hosting/ports/version claims. Fresh nginx/container/database evidence takes precedence.

## Fresh production observations

AWS identity `sarah-cli` works; both production and n8n EC2 instances report SSM Online. Read commands used `i-0c7a10c5b1d74310d` (app/admin) and `i-0f84456f93b803036` (n8n).

| Component | Fresh evidence | Meaning / limit |
|---|---|---|
| Admin hosting | nginx `admin.safetyalrt.com`, root `/var/www/alrt-admin-panel`, resolves to `/home/ubuntu/alrt-admin-releases/fcd8caa-20261113`; public GET 200 | AWS-hosted November admin release. No authenticated screen or role acceptance performed. |
| Public API | `https://api.safetyalrt.com/api/test` 200 | Reachability only. |
| Backend | `rc_blue` image `sha256:9ff5ddba2c6f73522410f90be304f48ae190c6087e8ad60b0805523d780bcde1`, started 1 November 08:08:56 UTC, zero restarts, local port 3003 | Same image identity as November audit. That audit fingerprinted it to `29886e383f6d255b8209443ab7bd38088fadaff2`; source fingerprint was not repeated today. Other legacy/green containers are also running; do not assume any running container is the public upstream. |
| Database reached from rc_blue | `alrt_rc_db` | Current retained alert/configuration evidence is from the production RC database. |
| Production catalog API | unauthenticated `GET /api/webhook/categories` returns 404 | Current repository route is not demonstrated live. This is consistent with the old production image; no key was used. |
| Prompt configuration | Configuration updated 20 October 14:34 UTC; 22 prompt rows, all updated 20 October; six route families; **no `alertTemplatesV1` state and no published pack** | New repository extraction/library/routing behavior must not be called live. Stored prompt contents were fingerprinted and only rule booleans exported. Empty model strings are stored; effective provider/model fallback was not independently traced today. |
| Source registry | 18 sources; 41,523 retained source-linked alerts, 996 newly created in preceding 24h, 395 currently unexpired/accepted | These totals exclude community/source-null records and are not whole-database/admin totals. Receipt counts do not prove correctness or user delivery. |

Recent receipts/updates exist for ACT, DFES, GDACS, NSW traffic, RFS, SES, NT, QLD Fire, USGS, VicEmergency and WAQI. QLD Parks has recent receipts but zero currently accepted/unexpired alerts. CFS has seven retained records, none created/updated in 24h; its latest update remains **23 October**. BoM, Canada travel, Open-Meteo, QLD Traffic and Smartraveller have zero retained records in this database. Zero records can mean no eligible events, missing integration, source identity drift or upstream failure; this audit does not assign one cause without a source-specific trace.

Fresh evidence files (all under the audit workspace `C:/Users/sarah/Documents/Codex/2026-11-03/referenced-chatgpt-conversation-this-is-an`):

- `work/dec05-admin-host-read-ascii.result.json` — successful full host/database/configuration metadata, SSM `2e92ede9-c431-4eb4-bd2b-f96fb9a87517`.
- `work/dec05-admin-public-read.json` — public statuses and timestamps.
- `work/dec05-n8n-read.result.json` — published workflow metadata and 24h execution counts, SSM `393ff579-355d-440b-9672-8732efd48c6b`.
- `work/dec05-n8n-errors-read.result.json` — execution mode and latest error classification per workflow, SSM `8de7149b-0976-41d1-b156-d0f310fecb58`.
- `work/dec05-n8n-errors-v2-read.result.json` — fresh CFS published version/code fingerprints, SSM `b9101824-961f-4119-a3be-ab69ea9fd2ce`. CFS active version remains `07f25171-a18e-4a26-bc6e-764174d51ee4`; the Parse Categories, Transform to ALRT Schema and Build Webhook Payload SHA-256 hashes exactly match their saved 13 November code. The unsafe transform has therefore not merely been assumed unchanged from history.
- `work/dec05-pipeline-vpc-peering.json` — fresh empty VPC peering list.
- The earlier `work/dec05-admin-host-read.result.json` is an **incomplete local capture** because AWS CLI could not encode an emoji from dotenv startup output. Do not parse/use it; the ASCII-output repeat above succeeded. No production change was required.

## Actual n8n → API → database connection

Fresh n8n host has `n8nio/n8n:2.31.6` and `redis:7-alpine` containers. Its configured webhook origin is **`https://n8n.safetyalrt.com.au`**. That is configuration evidence, not a fresh external editor sign-in/tunnel acceptance.

**Queue clarification:** `EXECUTIONS_MODE` is unset (n8n regular default); queue Redis host/port variables are unset. The Redis container alone is not evidence that queue mode or a queue-worker delivery stage operates. Current ALRT webhook code is request → validate → summarize/post → Prisma writes and response; no Bull/BullMQ queue appears in that path/package. Do not diagram a verified ALRT webhook queue merely because Redis exists.

There are two source paths, plus hazardous legacy SQL paths:

1. Backend scheduled source ingestion → adapter/category/severity/extraction → Prisma → `alrt_rc_db` → API/admin/phone. Recent alert counts prove continued storage for many sources; they do not identify every producer.
2. n8n fetch/transform → **POST `https://api.safetyalrt.com/api/webhook/hazards`**, using Header Auth (`X-Webhook-Api-Key`) → backend validation and source lookup → shared `summarizeAndPostHazards` → Prisma/database → notification logic. Fresh published workflow metadata contains that URL for GDACS, travel/intelligence and multiple regional source workflows. Workflow metadata proves intended targets; success of a workflow does not prove it submitted an eligible alert or that a recipient received a notification.
3. Many published n8n source workflows first query PostgreSQL **Fetch Categories**. Fresh latest errors show timeouts there for SA CFS/SES, WA Main Roads, Western Power, VicTraffic, Transport Victoria, Tasmania, QLD Disaster, NT SecureNT and NZ hazards. Other SQL-dependent intelligence state lookups, correlator and expiry jobs also time out. The old SQL credential target `alrt_db` was established in November; it was **not decrypted/re-read today**. Preserve this distinction. Fresh peering list is empty and fresh failures are consistent with unresolved private connectivity.
4. Published **Hourly Alert Correlator** has SQL that inserts correlation groups and updates `Hazard`; **Hazard Expiry Sweeper** updates `Hazard`; several intelligence workflows write state tables. A global credential repoint or private network restoration could enable these writers. Review them before restoring connectivity. Do not point the shared SQL credential at `alrt_rc_db` as a blanket fix.

Fresh retained 24h execution statistics: **2,815 errors, 74 success records and five running records**. These include **1,408 Error Handler failures**, so they are execution records rather than unique lost-source-event counts. Its latest failures are at **Send email** with a credential/authentication classification. GDACS has 24 success records, GDELT 48, Daily Brief one and Travel one; this is limited workflow execution evidence. No SMTP message was sent by this audit.

Current repository also prepares a safer raw-feed workflow: `admin/src/lib/n8nWorkflow.ts:82` fetches source text unchanged and sends `POST /api/webhook/feeds/:sourceId`; server adapter/mapping handles it. The category catalog is authenticated and quota-protected. Neither generated workflow download nor repository presence proves it is installed or live. Downloading the legacy test workflow can create a dummy source; it was not invoked.

Exact current code: `backend/src/routes/webhook.route.ts`, `backend/src/controllers/webhook.controller.ts:29`, `backend/src/middlewares/webhook.middleware.ts`, `backend/src/services/ingestion.service.ts:486`, `backend/src/controllers/integration_catalog.controller.ts`, `admin/src/lib/n8nWorkflow.ts`, `admin/src/pages/SourceFeedsPage.tsx`, `admin/src/pages/WebhookKeysPage.tsx`.

## Admin visibility, prompts and category control

`admin/src/pages/AlertsPage.tsx:43` defaults to accepted/unexpired; **All received** clears status, includes expired and resets origin/search/page. Source ID filters remain intentional; clear them to inspect all sources. The page is paginated (50 rows/page). All received means all matching **retained** records, not every agency website event. `backend/src/controllers/admin/hazard.controller.ts:67` sets `isAdminRequest: true` and passes review/source/expiry filters; no user-facing accepted-only guard should be substituted for admin moderation.

`admin/src/pages/SourcesPage.tsx:98` explicitly says recorded feed observations do not verify n8n delivery, one successful check may cover only part of a source, and active counts are unexpired counts. Review last receipt, failure and source identity together. No authenticated live admin list, permission or pagination acceptance was done today.

The seven live parent categories match current enum/seed identifiers (`backend/src/services/hazard_category.service.ts:16`):

| ID | Live display name |
|---|---|
| `securityAndCrime` | Safety & Crime |
| `healthAndAir` | Health & Air |
| `weatherAndEnvironment` | Weather & Environment |
| `trafficAndTransport` | Transport & Traffic |
| `utilitiesAndInfrastructure` | Utilities & Infrastructure |
| `communityInfo` | Community / Information |
| `other` | Other |

Categories are database records; the enum and seed are code defaults, not a live migration. Seeds initialise only when no categories exist, so editing seed keywords does not repair existing production rows. Adapter/keyword matching determines the child category; prompts must not choose severity, icon or colour. `backend/src/utils/ingestion.category.util.ts:96` defines priority and fallback, including `other` when unmatched. This is weaker than the aspirational quarantine requirement in `V1_SOURCE_PIPELINE.md`; do not claim unknown mappings are universally quarantined.

Draft-save, prompt-row edit and publish are separate operations. Current `backend/src/services/alert_templates.service.ts` reads configuration fresh, publishes a versioned snapshot of prompts/routes/pack, requires reason/revision checks, and keeps history. `getReleasePrompt` at line 203 chooses explicit template prompt, then source, category, AWS/non-AWS band routing from the saved release. Legacy prompt retrieval uses an in-process cache (`backend/src/services/ai-prompt.service.ts:23`). Existing saved alerts do not automatically regenerate when a prompt changes. Production currently has **no published template pack**, so the repository contract cannot be promoted by an admin-only static deployment.

## Facts, agency directions, ALRT practical advice and privacy

Current contract is at `backend/src/utils/agency_extraction.util.ts:266`; validation at line 300 onward. Facts must copy complete source sentences/lines, keep negation/conditions/numbers/places, omit repeated metadata and use fewer than 2–4 points when evidence is thin. Agency instructions retain full paragraphs, conditions, exceptions and original wording. Separately supplied source instruction blocks are preserved. Do not fabricate or reattribute guidance.

**Current December source differs from the older November report:** `alrtSafetyAdvice` at line 394 now permits model-generated ALRT advice after guards, as well as reviewed-library fallback. It removes model numbers/movement directions and duplicates, limits to 2–4 total when agency directions are sparse, allows at most two additional points when agency has at least two, and omits advice for non-active alert types. `selectLibraryGuidance` (`backend/src/utils/alert_templates.util.ts:276`) requires approved/reviewed/referenced rows with exact category/jurisdiction/band matching. It caps rows, but does not guarantee a minimum. Therefore **universal practical 2–4 point coverage is not proven**; filtering can legitimately leave fewer. Do not repeat the outdated blanket claim that all model advice is rejected.

Agency instructions and ALRT advice have separate fields/labels: `officialActions` vs `alrtSuggestions`; admin `admin/src/components/AlertContentSections.tsx` labels “What the agency says to do” and “ALRT safety advice”, with the latter explicitly general ALRT guidance. Profile guidance is separately selected. Dedicated ACT/DFES/NSW traffic/USGS templates and other deterministic paths coexist with model extraction (`backend/src/services/hazard.service.ts:643` onward), so editing one prompt does not fix every feed or screen.

**Official locations:** preserve source-provided street names, road names, street numbers and precise official incident coordinates; official evidence is public. **Community reports:** a separate pipeline limits other viewers to suburb/locality coordinate precision, strips reporter identities/status-sensitive metadata, and removes precise coordinates and reporter IDs from push payloads. Own-report/admin moderation access has a distinct authorised purpose. Exact sources: `backend/src/utils/agency_extraction.util.ts:268`, `backend/src/utils/hazard.util.ts:529` (`withPublicCoords`), `backend/src/utils/hazard.util.ts:1476` (`toPublicReporter`), `backend/src/services/notification.service.ts:299` (`pushSafeHazard`). These are source contracts, not a fresh production penetration/privacy acceptance.

Source shape and category/severity are separate: `backend/src/utils/source_registry.util.ts:40` uses AWS triangle, official diamond, community circle and ALRT Intel shield; current GDACS is diamond with its native level scale. Do not copy the older audit’s rounded-square GDACS claim into the December handover. Community does not borrow official artwork or severity colouring. Root audit owns native widget/watch/device verification.

## NT Permit Burn and plus-code labels remain open

- `backend/src/utils/ingestion.util.ts:1968` NT parser builds text from `_eventtype`/`Fire Type` and passes it through generic category inference. There is no explicit **Permit Burn → plannedBurn** mapping here. `backend/src/services/hazard_category.service.ts:348` seed planned-burn keywords include “planned burn”, “hazard reduction”, “controlled burn”, “prescribed burn”, “burn off”, “planned event”; **“permit burn” is absent**. Live category keyword rows/individual alert mapping were not exported, so this establishes an unresolved code/seed risk and previously reported defect, not a fresh claim that a specific production record is wrong. Add a source-specific alias with fixture/real-source review, then reconcile live DB keywords deliberately.
- `backend/src/services/google_map.service.ts:11` reverse geocoding returns the first result’s `formatted_address` without filtering plus-code result types. It can therefore store a plus code instead of a useful place. No geocoding request was made today. Preserve valid official street names while choosing locality/route/admin-area results; do not apply community privacy stripping to all official locations.
- Both are explicitly excluded from the December phone repair in `docs/superpowers/plans/2026-12-03-search-and-alert-polish.md:44` and audit `work/dec03-polish-pr-body.md`. Do not list either as fixed by `2ee1f46` or a new phone upload.

## Production blockers and assigned handover work

| Priority / owner | Concrete task | Acceptance evidence required |
|---|---|---|
| P0 Matt/backend release owner | Pin reviewed backend source and additive migrations; promote through TEST with backups/rollback and one scheduler owner. Current old production image lacks current pipeline/template/API features. | Live image/source/schema fingerprint, correct nginx upstream, TEST and production smoke, scheduler ownership and rollback record. |
| P0 Matt/n8n owner | Review each published workflow and legacy SQL writer before connectivity changes. Prefer protected catalog/raw-feed API migration over broad DB access. Resolve legacy DB/source identity mismatch individually. | Per-workflow diff/version backup, correct source ID/license/adapter, category catalog receipt, real input → validated stored output trace, safe duplicate/update/expiry behavior. |
| P0 content/backend owner | Repair CFS transform before re-enabling its full path: transform fabricates instructions/reassurance, truncates source text, conflates CFS/MFS under source `cfs`, and batches with `replaceExisting` then `ignoreExisting`. Fresh published code hashes match the reviewed November version. | Complete original source facts/instructions, correct publisher identity and lifecycle, empty-feed/partial-batch/update/expiry fixtures, fresh accepted receipts. Full transform: `work/n8n-cfs-transform-13nov-result.json`; fresh fingerprint: `work/dec05-n8n-errors-v2-read.result.json`. |
| P1 Matt/n8n owner | Fix error-handler email authentication and meaningful failure monitoring. Do not infer source health from n8n being online. | One separately authorised controlled mail delivery and visible per-source receipts/failure state; no secrets in logs. |
| P1 Sarah/content owner + Matt/backend | Review actual live prompt bodies/routes and relevant practical/profile advice; publish a tested version only after backend compatibility exists. Confirm generated-advice policy explicitly against current approved requirements. | Versioned snapshot/reason, hazard/category/jurisdiction/band coverage, no invented agency advice, genuine source-failure fallback tests. Existing alerts reviewed separately. |
| P1 Matt/backend | Fix explicit NT Permit Burn routing and plus-code address result choice. | Fixtures plus source-specific live/synthetic TEST trace; official roads retained; community privacy remains enforced. |
| P1 Sarah/admin acceptance | Read-only authenticated All received/current/source/expiry/pagination and role checks against production backend. | Named build/backend versions and counts/filters; upstream failures separately visible. No real alert creation needed for visibility inspection. |
| P1 product/device acceptance owner | Verify source shape/native level/category/advice/precise official vs community location across list/map/detail/push/widget/watch. | Installed native build evidence and controlled TEST acceptance; root audit owns build/device scope. |

No production release, source onboarding, prompt publish, network change, credential change, SMTP test or user-facing notification is authorised by this report alone. No complete production-readiness claim is supported.
