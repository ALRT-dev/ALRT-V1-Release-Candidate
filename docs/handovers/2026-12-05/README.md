# ALRT technical audit and handover for Matt

5 December 2026, Australia/Perth. Prepared for Sarah and Matt. This handover supersedes older operational and release summaries where they conflict with the dated evidence below.

## Release decision

The current phone candidate is suitable for controlled TEST acceptance. The complete production system is not ready to certify as working end to end. Production serves an older backend and admin release, much of n8n is failing, the production update policy points to the wrong Apple listing, and purchase and two-phone safety flows still need acceptance evidence. Uploading a phone build does not deploy the backend, migrate the database, publish prompts or repair n8n.

The application implementation reviewed is commit `2ee1f46b51f39baca33f69d37a1244d2967d5b0d` in `ALRT-dev/ALRT-V1-Release-Candidate`, branch `codex/dec03-search-alert-polish`. Subsequent handover-only commits do not change that application implementation. PR https://github.com/ALRT-dev/ALRT-V1-Release-Candidate/pull/47 contains the candidate. Use the exact commit recorded on each build run, rather than assuming a moving branch matches an installed app.

## Distribution and source identity

| Component | Verified identity | Practical meaning |
|---|---|---|
| Current app implementation | `2ee1f46`; Flutter 3.38.10; monorepo `frontend/` | Includes the search, saved-place, artwork, source-colour, compact sharing, formatting and DEV email-entry repairs. |
| Last completed iPhone TEST upload before this audit | ALRT Dev 1.0.5 (283), `com.safetyalrt.alrt.dev`; run 47207766782 | Upload and Apple processing succeeded. No physical-phone acceptance was performed by the audit. |
| New audit build | Use the new iOS Dev TestFlight run linked in the delivered release ledger | Build source SHA, build number, processing status and API environment must all be recorded. An initiated job is not an upload. |
| Existing Android TEST at audit start | Run 45370143601, 24 November, `b8420ed`, billing bypass | It predates December app repairs. A new Android TEST build is needed for source parity. |
| Public Apple app | ALRT 1.0.2, bundle `com.safetyalrt.alrt`, app ID `6753893705`; seller Safety alrt pty ltd | Fresh AU Apple lookup on 5 December. Public store version is separate from ALRT Dev. |
| Production backend | Fingerprints match `29886e383f6d255b8209443ab7bd38088fadaff2`; active image `9ff5ddba2c6f...`; started 1 November | Candidate backend changes are not live. |
| Production admin | AWS release `fcd8caa-20261113` | Static admin publication alone cannot install backend routes or change stored prompts. |

Build links: iOS workflow https://github.com/ALRT-dev/ALRT-V1-Release-Candidate/actions/workflows/ios-test-testflight.yml and Android TEST workflow https://github.com/ALRT-dev/ALRT-V1-Release-Candidate/actions/workflows/android-test.yml. Production workflows are separate. Do not substitute a production workflow for a TEST build.

## Production and TEST architecture

Production AWS account is `082258816984`, region `ap-southeast-2`. The live API is `https://api.safetyalrt.com`; admin is `https://admin.safetyalrt.com`. Fresh HTTP, SSM, nginx, container and database reads establish the following paths.

| Path or service | Current connection and evidence | Limit |
|---|---|---|
| App and admin to API | AWS EC2 `i-0c7a10c5b1d74310d`; nginx upstream `127.0.0.1:3003` to `rc_blue` | API test route returns 200. This is reachability, not complete feature acceptance. |
| API to data | Private encrypted RDS PostgreSQL 15.17, instance `alrt-app-db-dev`, actual database `alrt_rc_db` | Historical RDS resource name does not make it TEST. Single-AZ, deletion protection off; seven-day backups exist; restore not rehearsed today. |
| Native source ingestion | In-process scheduled adapters write alerts through the API service to Prisma/PostgreSQL | Multiple sources have recent receipts. Four running app containers each log scheduled ingestion, creating duplicate-worker risk. |
| n8n ingestion | Separate EC2 `i-0f84456f93b803036`; n8n 2.31.6 plus Redis; some workflows POST `/api/webhook/hazards` | Regular execution mode; no verified queue worker. Many workflows fail before reaching the webhook. |
| n8n legacy SQL | n8n in VPC `10.0.0.0/16`; RDS/API in `172.31.0.0/16`; credential points to legacy `alrt_db` | No connecting private route/peering; TCP 5432 times out. Some SQL nodes write Hazard/correlation state. A blanket credential repoint is unsafe. |
| Firebase push | Production sender targets `alrt-a6539` | Validate-only request succeeds; no push delivered by this audit. Preserve this project. Firebase is a Google service used by the AWS-hosted API, not an AWS replacement. |
| Billing | Production RevenueCat webhook and secret configured; production environment/app filtering configured | Only one ignored sandbox TEST event exists in the inspected receipt table; zero receipts in the preceding 24 hours. No paid production journey is established. |
| Maps and OAuth | Phone/native keys plus API proxy and OAuth handlers exist | Current signed TEST build configuration is present. Device SDK rendering, key restrictions and provider sign-in need acceptance. |
| Storage, email and monitoring | Existing AWS/storage/email/monitoring paths remain in source/runtime | n8n error-handler email fails. Full upload, mail delivery and monitoring-alert receipt were not exercised. |
| TEST API | `https://api-test.safetyalrt.com`; public health and scoped authenticated endpoints succeed | Local `alrt-test` SSO expired. Current private image, database and migration state cannot be certified from this session. Historical account 488658242173 is a pointer to reconfirm with STS. |
| TEST admin | Historically Cloudflare Pages at `alrt-v1-release-candidate.pages.dev`; local TEST admin build passes | Historical hosting/configuration is not today's authenticated deployment acceptance. Confirm the served bundle and relay origin before using it. |

Production admin root is `/var/www/alrt-admin-panel`, resolving to `/home/ubuntu/alrt-admin-releases/fcd8caa-20261113`. The active API image source/package/schema fingerprints all match `29886e3`. The candidate differs in 117 backend files and adds four migration directories: retire_smartraveller, safety_intelligence, draft_sources and follow_update_pushes (16 and 24 November). Production's migration ledger has 121 non-rolled-back rows and latest completion on 20 October. Review the exact SQL and data effects before migration; do not run seeds or migrations as an audit probe.

## Alert content and categorisation

The seven parent categories are Safety & Crime (`securityAndCrime`), Health & Air (`healthAndAir`), Weather & Environment (`weatherAndEnvironment`), Transport & Traffic (`trafficAndTransport`), Utilities & Infrastructure (`utilitiesAndInfrastructure`), Community / Information (`communityInfo`) and Other (`other`). Child hazard classification, severity and source-system artwork are separate concepts.

The phone candidate standardises descriptive category/source badges, passive profile tags and action buttons. Long labels wrap; source and Posted remain readable. Map/list/detail share event artwork. USGS PAGER Green/Yellow/Orange/Red remains distinct from the GDACS Green/Orange/Red international-impact scale. Native impact colours do not mean personal safety. AWS uses its designated triangle/levels, other official alerts a diamond, community a disc and ALRT assessment a shield.

The intended detail contract is relevant source-grounded What we know, practical What to do, selected Safety Profile guidance, Tell your people, original official text behind an expander, attribution, icon/category, posted/source-update information, location/distance and Follow. Preserve Sarah's approved order and privacy rules. Official source street names may be displayed; user-posted location/privacy rules remain separate.

What to do targets two to four practical points. Keep agency directions intact and attributed. ALRT guidance is a separately labelled fallback when agency instructions are sparse, never reattributed to the agency. Current extraction accepts guarded model advice as well as reviewed-library advice; movement/number and grounding checks apply. Current filtering can still leave fewer than two points, so universal coverage is not proven. Thin source evidence must not be padded with invented facts.

Production has 22 prompt rows last updated 20 October, no `alertTemplatesV1` state and no published template pack. Editing a draft is not publishing it, and publishing does not automatically regenerate stored alerts. Deterministic adapters and model extraction coexist; one prompt edit does not fix every source.

Specific unresolved defects: NT Permit Burn aliases are absent from the relevant mapping path; reverse geocoding can accept a plus-code formatted address; the published CFS n8n transform still matches the unsafe version previously reviewed. Changing category seeds will not update existing database category rows. Unknown classifications can fall back to Other; universal quarantine is not implemented.

Admin's All received view clears review/expiry filters for retained records and is paginated. Clear any source/search filters as appropriate. It cannot show an alert that failed before database storage. Source assurance, last receipt, source identity and failure history need inspection together.

## Feature and acceptance register

| Feature | Current implementation or evidence | Still required |
|---|---|---|
| Auth and onboarding | Apple/Google/Microsoft paths; guarded DEV-only email entry. Fresh disposable TEST registration/login and incomplete onboarding verified | Signed-phone sign-in/cancel/error, token refresh/relaunch, all onboarding steps and OS permissions. |
| Map and saved places | Search lifecycle and selection repairs; explicit Saved locations and Manage; automated regressions pass | Real native map/search, denied permissions, chosen-place camera and keyboard dismissal on iPhone/Android. |
| Alert detail and profile | Shared artwork, native colours, compact sharing, role-based formatting; eight rendered fixtures; local cohort matching | Representative live sources, large text, actual source instructions, every selected cohort, original link and source updates. |
| Follow and notifications | Server follow/list/unfollow, restore and update/level/end paths; TEST list route 200; production FCM validate-only success | Controlled TEST update delivers once to the intended device; foreground/background/terminated tap routing. |
| Family and sharing | Circles/invite codes, roles, targeted requests/check-ins, alert sharing and links implemented | Two-account join, exact audience, consent/no-location, revoked/expired links and free-join rules; no real messages sent today. |
| SOS and journeys | Consent, recipients, periodic points, extension/end and history paths; many automated tests | Two-phone background/offline/revoked-permission/expiry tests. Aggregate prod retention probe found no overdue member locations or ended SOS retaining locations, but is not full privacy certification. |
| Ready and learning | Plans/drills/summary routes; TEST GETs return 200; guide/progress paths exist | Create/edit/delete/relaunch and ownership tests with actual TEST users. Ready progress does not independently prove OS notification delivery or safety readiness. |
| Community and rewards | Screening, moderation, flag/block/corroboration, child-mode, XP/badge paths | Controlled TEST accepted/rewrite/reject/PII/AI-failure cases; unpublished data never leaks; accurate rewards and rate limits. |
| Phone widgets | Android source and iOS extension; iOS widget attached to signed DEV build | Add/pin, stale state, privacy and tap handling on phones. |
| Watches | Apple Watch and Wear source prototypes | Apple Watch is not attached to current Xcode target; Wear is a separate project. No packaged watch release or pairing acceptance is established. |
| Store access and app download | Public Apple listing verified; share-app production URL remains `/get`; TEST intentionally suppresses production app-download link | Real installed/uninstalled recipient and QR flows. Scripted `/get` 403 is inconclusive; historical 404 must not be declared repaired. |

## Subscription contract

Current monorepo implementation uses personal entitlement `individual`, offerings `personal` and `groups`, and group packages `family`, `group20`, `group50`. Joining remains free. Personal access controls personal saved places/Ask limits; group sponsorship does not upgrade the payer's or members' personal allowance. Free allows one extra saved place and three Ask questions/day; personal allows unlimited extra places and ten/day. Sponsored capacities are Family 6, Group 20, Group 50. Only the personal plan has a trial; eligible price/trial terms must come from the store.

Fresh production `RC_PRODUCT_TIERS`: `alrt_individual_monthly:individual`, `alrt_family_monthly:family`, `alrt_group20_monthly:group20`, `alrt_group50_monthly:group50`. Production expects PRODUCTION and allows RevenueCat apps `appbff7425a27` and `appd3e61acd3b`. Authorization is checked at `/api/revenuecat/webhook`; `/api/access` and reconcile decide backend access. No secret values are included here.

Older instructions naming entitlement `plus`, annual products, standalone frontendV2/askalrt or different allowance/seat counts are stale. The old Firebase Ask function is retired; current Ask uses the backend library/Bedrock path. Do not configure dashboards to stale instructions. Current catalog availability, prices, trial eligibility, agreements, Play base plans, webhook dashboard filter and actual sandbox purchase/restore/cancel/refund flow remain account/device acceptance gates.

## Verification on 5 December

| Check | Result | Boundary |
|---|---|---|
| Flutter full suite | 668 passed, 44 opt-in skipped | SDK 3.38.10; skipped checks are not passes. Generated compiler cache required a reversible rebuild before the successful run. |
| Flutter analyzer | No errors/warnings; four existing informational lints | Not an error-free lint report; exact diagnostics retained. |
| Backend tests | 433 passed across 50 files | Prisma client generation required after clean dependency install. Initial missing-client failures were environment setup, not an accepted pass. |
| Backend clean build | Blocked by missing ignored `serviceAccountKey.json` import | Do not put production credentials into Git. Refactor/inject secure build credentials and verify the actual release build. |
| Admin TEST build and lint | Build succeeds; lint exits zero with five warnings | Build is not deployment. |
| Admin tests | 107 passed across 23 files on single-worker rerun | Initial parallel run had one five-second timeout; timeout threshold was not relaxed. |
| TEST live smoke | Fresh account register/login/profile/incomplete onboarding; eight authenticated GET endpoints 200; own account deletion requested | No messages, reports, pushes or purchases were sent; no existing user's account changed. |
| Production checks | AWS/SSM/HTTP, active source fingerprints, data aggregates, topology, FCM validate-only and limited retention aggregates | No deployment, migration, restore, notification or purchase acceptance performed. |
| Dependency advisory scan | Backend 70 reported packages: 3 critical, 34 high, 13 moderate, 20 low. Admin two: one high, one moderate | `npm audit --omit=dev` against candidate lockfiles. Counts include transitive packages, not unique exploitable endpoints or a live-image exploit finding. |

Critical-labelled backend packages in the scan are protobufjs, proxy-addr and websocket-driver. Triage applicability and patch with regression checks. Several suggested fixes require major dependency changes; do not run `npm audit fix --force` as a production handover shortcut.

## Prioritised work for Matt

| Priority | Problem and impact | Owner and completion evidence |
|---|---|---|
| P1 | Production policy requires 1.0.5/build52, links to Apple ID 6741049564; matching public app is 6753893705/version1.0.2 | Matt and Sarah: agree supported public version, correct URL/minimum through a reviewed reversible change, test affected installed clients. |
| P1 | n8n private route/database mismatch; roughly 2,800 execution errors/24h, including 1,408 error-handler email failures | Matt: inspect readers and direct writers, choose intended schema, design private route, replace unsafe SQL integrations, repair email; test source by source without replaying old alerts blindly. |
| P1 | CFS stale/unsafe transform and incomplete source coverage | Matt: deploy verified source adapter/raw-feed path in TEST, preserve warning conditions and cancellations, demonstrate fresh eligible delivery. |
| P1 | Candidate/backend/admin/prompt pack not deployed as a matched release | Matt: review four migrations, restore rehearsal, TEST match, published template/routing validation and controlled rollback; then owner-approved production rollout. |
| P1 | Security scan and clean backend build gap | Matt: assess advisory reachability, patch in isolation, remove credential-file build coupling and rerun build/tests. |
| P1 | Push, purchases, Family safety and deep-link acceptance incomplete | Matt with designated TEST phones: capture audience, consent, payload tap, access reconciliation, restore/expiry and cleanup evidence. |
| P2 | Four scheduler processes; 121 webhook HTTP429 responses in 24h | Matt: single owner/lock, quota/backoff/deduplication tests, observe source freshness and queue/error metrics. |
| P2 | Permit Burn classification, plus-code locations and incomplete practical-advice coverage | Matt: repair at adapter/mapping/library layer, test stored-record migration/reprocessing separately and validate all seven parent filters. |
| P2 | TEST SSO expired; private runtime unknown | Matt/Sarah: renew own existing TEST login, confirm account via STS, inspect deployment/migrations/billing/push before any rollout. |
| P2 | Resilience and observability gaps | Matt: review API disk 82%, single-AZ/deletion protection, restore testing and API/ingestion alerting. These are risks, not an observed full outage. |
| P2 | Download/recipient path and watch expectations | Matt and website owner: device-check `/get` and links; treat watch packaging as separate unreleased work. |

## Access and secure transfer

Matt needs his own GitHub repository/team access; AWS production and TEST roles with SSM/log/deployment permissions appropriate to his job; App Store Connect developer/TestFlight access; Google Play Console access; RevenueCat project access; Google Cloud/Firebase and Maps/OAuth project access; admin portal role; n8n editor/API access; and relevant Cloudflare/website, email and monitoring access. A working Sarah CLI session or security-group description mentioning Matt does not prove his access.

Share account/project/app identifiers and secret names through the handover, not secret values. Use the organisation's approved vault/role grants for credentials. Preserve production Firebase `alrt-a6539`; do not create a replacement Firebase project merely because TEST IAM is unresolved. Do not copy Sarah's AWS access keys, service-account JSON, webhook secrets or store signing material into chat, Git or this package.

Useful operator checks, replacing the profile with Matt's own identity:

```powershell
aws sts get-caller-identity --profile <Matt-profile>
git clone https://github.com/ALRT-dev/ALRT-V1-Release-Candidate.git
Set-Location ALRT-V1-Release-Candidate
git checkout codex/dec03-search-alert-polish
git rev-parse HEAD
gh pr view 47 --repo ALRT-dev/ALRT-V1-Release-Candidate
```

The current Windows workspace is `C:/Users/sarah/.codex/worktrees/alrt-dec03-search-display/int17`. Another checkout, `C:/Users/sarah/ALRT-repos/int17`, has older HEAD `e850015` and pre-existing uncommitted work. Do not copy its dirty backend/native files into the release or clean them destructively. Review them separately with Sarah.

## Acceptance and rollout sequence

1. Freeze the exact phone/backend/admin/template versions and API environment. Install the new ALRT Dev build; use the DEV-only new-account entry with a fresh reserved-domain address and unique test password. A new account does not reset OS permission choices or all device-local preferences.
2. Exercise sign-in/onboarding, map search keyboard, selected place, saved places, alert categories/artwork/levels, source wording/expander, profile guidance and Follow on iPhone and Android. Record device/OS/build and failures.
3. Use two designated TEST accounts/phones for invites, alert share/check-in, no-location, SOS/journey audience/expiry, notification delivery and links. Do not test safety messages against real family members without an explicit test audience.
4. Record one complete platform-sandbox purchase/restore/cancel/expiry and one group-binding trace through store, RevenueCat, webhook, database and `/api/access`. A test unlock or RevenueCat Test Store is not proof of a real store purchase flow.
5. Repair the update-policy destination, n8n/source and scheduler issues through reviewed changes. Reconcile original source coverage and prompt/template publication. Avoid destructive replay or broad credential repointing.
6. Rehearse backend migration/deploy/rollback on verified TEST. Before production, preserve database backups/current image/upstream/admin assets; review migrations and the rollback limits of data changes. Do not assume changing nginx back rolls back schema/data.
7. Submit public store changes only after the matched release and acceptance gates pass. Verify rollout/version-policy destination from a fresh device. Monitor source freshness, error rates, failed webhooks, push errors, billing events and disk use afterward.

## Supporting evidence and limitations

The delivered package contains three detailed domain reports, curated redacted evidence, exact verification commands/results and a distribution ledger. The backend/admin/n8n reads were captured around 07:37-07:50 Perth on 5 December; rolling 24-hour execution totals differ slightly between snapshots. No complete penetration test, source-license review, legal/financial certification, real-device test or disaster-recovery restore was performed. These limitations affect launch readiness and must remain attached to the handover.

The principal public primary references are https://apps.apple.com/au/app/alrt/id6753893705, https://itunes.apple.com/lookup?id=6753893705&country=au, the GitHub PR/build URLs above, and advisory URLs in the retained npm reports. Local historical November reports are context only; the dated fresh evidence takes precedence.
