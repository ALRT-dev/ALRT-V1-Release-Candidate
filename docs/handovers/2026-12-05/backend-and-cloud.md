# Fresh backend/cloud audit for Matt — 5 December 2026

Evidence window: approximately 07:37–07:50 Australia/Perth (4 December 23:37–23:50 UTC). Scope: existing AWS profiles, Sydney production resources, remote read-only Docker/SQL/SQLite inspection, public GETs, and a TCP connectivity probe. No deployment, migration, configuration change, restart, workflow execution, purchase, or notification delivery was performed. Remote audit scripts were executed through AWS Systems Manager. Credential values, tokens, personal records and coordinates were excluded from output.

## Release assessment

Do not call the full production service healthy or the new app/backend a matched release. The HTTP API responds, but the production force-update policy has an incorrect Apple destination, much of n8n ingestion is failing, four backend processes run scheduled ingestion concurrently, and the proposed source revision has not been deployed to production. TEST's public API responds but its private runtime cannot be freshly inspected with the expired local TEST SSO session.

| Priority | Fresh finding | Required next action |
|---|---|---|
| P1 | Production `/api/app/version-policy` returns iOS minimum **1.0.5 / build 52** and Apple ID **6741049564**. The separate fresh Apple audit identifies the actual AU live ALRT listing as **6753893705 / 1.0.2**. | Review the intended minimum against versions genuinely available in the stores; correct the destination and policy through an approved, reversible change. Do not infer a newer TestFlight build is publicly downloadable. |
| P1 | n8n last 24h: **2,816 errors, 74 successes, 4 running**. **1,408 errors are the Error Handler itself**; remaining errors include many safety/traffic/source workflows. Recent non-handler failures stop at Postgres **Fetch Categories**. | Restore the intended private database network path and review intended database/schema before resuming/retesting affected workflows. Repair Error Handler email credentials separately. Do not blindly replay accumulated executions. |
| P1 | n8n resolves RDS to **172.31.46.89**; TCP5432 times out after 5 seconds. n8n is in `10.0.0.0/16`; RDS/API is in `172.31.0.0/16`. No VPC peering exists and the inspected route tables contain no route joining those VPCs. Its credential targets **alrt_db**, whereas the live API uses **alrt_rc_db**. | Confirm which database the published workflows should read. Design and review the network/database correction; a public-IP database security-group allowance alone does not create a route to private RDS. The missing route is a supported cause of the timeout, not proof that all workflows share one cause. |
| P1 | Production source/package/schema fingerprints exactly match **29886e383f6d255b8209443ab7bd38088fadaff2** (1 Nov), not candidate **2ee1f46b51f39baca33f69d37a1244d2967d5b0d**. Candidate backend differs in **117 files**, including four migrations. | Treat a backend rollout as a separate reviewed release with backup, restore verification, migration review, smoke tests and rollback. An app upload alone does not deliver these backend fixes. |
| P2 | Each of `rc_blue`, `rc_green`, `app_blue`, `app_green` recorded **96 scheduled hazard-sync starts in 24h**. Only `rc_blue` receives nginx API traffic. | Establish one scheduler owner or an appropriate distributed lock; verify all background jobs before stopping or changing a standby container. Do not assume a standby is inactive. |
| P2 | Production ingestion webhook logs last24h: **377 HTTP200**, **121 HTTP429**. Some n8n workflows succeed while others fail. | Examine source-specific quotas, batching, retries and deduplication; validate recovery source by source. HTTP429 is observed rejection, not proof that every rejected item was lost. |
| P2 | Billing is enabled and expects PRODUCTION, but RevenueCat receipt table contains only **one ignored SANDBOX TEST event**, received20Oct; **zero events in last24h**. | Obtain an approved purchase→webhook→entitlement→restore/refund acceptance record before claiming paid production journeys work. Current configuration alone is insufficient. |
| P2 | RDS is private/encrypted with7day backups, but **single-AZ** and **deletion protection off**. API host root disk **82% used**. | Review availability, deletion safeguards and disk growth within an approved infrastructure change. Current state is a resilience risk, not an observed outage. |

## Verified architecture and runtime

Production AWS account **082258816984**, region **ap-southeast-2**. Profiles `sarah-cli` and `safetyalrt` currently resolve to IAM user `sarah-cli`. `default` fails `InvalidClientTokenId`; `alrt-test` fails `Token has expired and refresh failed`. No interactive login was attempted. Sarah's working identity does not establish Matt's access.

| Component | Fresh observed state |
|---|---|
| API host | `safety-alrt-prod`, EC2`i-0c7a10c5b1d74310d`, t3.medium; running, SSMOnline; system/instance/EBS checks allOK. PublicIP15.135.57.148; privateIP172.31.44.222. |
| API routing | nginx `alrt_backend` upstream **127.0.0.1:3003**, Docker`rc_blue` port9000. Production`/api/test`200. Admin/API nginx server names both refer to this upstream. This probe does not exercise authenticated app journeys. |
| Active API image | `rc_blue`: `sha256:9ff5ddba2c6f73522410f90be304f48ae190c6087e8ad60b0805523d780bcde1`, started1Nov08:08:56Z, restartCount0. `rc_green` also running since1Nov; older app pair since20Oct; all four restartCount0. |
| Database | RDS`alrt-app-db-dev` (name is historical; actually used by production), PostgreSQL15.17, available, encrypted, private, port5432. Live RC database **alrt_rc_db**. Migration ledger121 non-rolled-back rows; latest finished timestamp20Oct21:58:47Z. Latest restorable time4Dec23:37:20Z. Automated encrypted snapshots through4Dec19:00Z are available; no fresh restore exercise performed. |
| Ingestion host | `safety-alrt-n8n-instance`, EC2`i-0f84456f93b803036`, t3.small; running, SSMOnline, all instance checksOK. n8n`2.31.6` and Redis7-alpine containers healthy/up4weeks. n8n restartCount0; root disk62%; no swap. Container health is not workflow health. |
| n8n registry |44 workflows;28 marked active. Published-version identifiers present for active workflows. `BoM Australia` marked inactive yet has96 recent failed executions; reconcile actual scheduler/version registration before relying on its toggle. |
| Firebase | Production credential metadata is `service_account`, target project **alrt-a6539**. Preserve this project; the app and production sender depend on it. No Firebase IAM policy change was made. TEST sender/IAM state is not freshly verified. |
| Monitoring | Listed CloudWatch metric alarms are `CloudTrailConfigChange` and `safety-alrt-n8n-high-cpu`, bothOK. This list contains no API/ingestion-failure alarm. Datadog/security Lambda functions exist; their external coverage and alert receipt were not tested. Listed EventBridge rules do not contain source ingestion schedules. Source jobs are in-process/backend and n8n. |

### Backend source/deployment reconciliation

Fresh `rc_blue` source tree **a2102b1dc8b2f149e0c64e55e4e240392fe731f2**,289files; package blob **a90a7c220915e974b6ee4813cafad210837423ef**; Prisma schema blob **c8e33ff2dbe5d68b1a00001b8382fb84e95fd639**. All three equal `git rev-parse 29886e3:backend/src`, `:backend/package.json`, `:backend/prisma/schema.prisma` in the candidate repository. This is strong deployed-source evidence; a container build provenance attestation and compiled-output equivalence were not checked.

Candidate backend source tree is **4161cd8764fc93a36c77ebdd7bbf9f2e3d75d26a**. Additional migration directories:

- `20261116000000_retire_smartraveller`
- `20261116100000_safety_intelligence`
- `20261116100100_draft_sources`
- `20261124100000_follow_update_pushes`

Do not run migration or seed scripts as an audit step. In particular the candidate's source registry/assurance/template/current-alert improvements cannot be described as already live.

### Source freshness

Production database source aggregates show recent updates for ACTESA, WA DFES, GDACS, NSWTraffic, NSWRFS, NSWSES, NT Fire/Rescue, QLD Fire, QLD Parks, USGS, VicEmergency and WAQI. Many last updates are around23:30Z on4Dec. Therefore native ingestion is still producing data even while many n8n workflows fail.

BoM, Canada travel, Open-Meteo, QLDTraffic and Smartraveller have no Hazard rows in the inspected RC database. CFS has7 historical rows, last updated23Oct, with no current accepted row or24h update. Zero rows alone do not prove each source should be enabled: the deployed source registry, current intended licensing and replacement pipeline need review. `QLD_TRAFFIC_API_KEY` is not configured in the active API process. Exact per-source counts/timestamps are retained in `dec05-prod-runtime.json`.

The main n8n ingestion key is active and last used4Dec23:00:57Z, total27,804requests. An older ingestion key remains active but was last used21Oct. No key material was retrieved or rotated.

### Billing configuration, safely projected

`BILLING_ENABLED=true`; `RC_EXPECTED_ENVIRONMENT=PRODUCTION`; allowed app IDs **appbff7425a27**, **appd3e61acd3b**. Webhook authorization and RevenueCat secret API key are present; their values were never printed. Redis URL is absent in API runtime (separate n8n Redis exists).

| Store product ID | Backend tier |
|---|---|
| alrt_individual_monthly | individual |
| alrt_family_monthly | family |
| alrt_group20_monthly | group20 |
| alrt_group50_monthly | group50 |

`RC_PRODUCT_TIERS` uses the code's documented comma-separated `product:tier` format. The initial generic JSON probe produced an audit-only parseError; the corrected parser verifies the four mappings above. This is **not** a malformed production configuration. RevenueCat dashboard webhook filters are outside this AWS/runtime read and must be reconciled with the separate billing audit.

## TEST and limits

Fresh public GETs: `https://api-test.safetyalrt.com/api/test`200, version-policy returns allnull minimums/URLs for both platforms. TEST private runtime, current image/source, database/migration state, billing flags, scheduled-job switch and Firebase permission cannot be freshly asserted because local `alrt-test` SSO has expired. Historical account **488658242173** / instance **i-0045a41694e315d45** are handover pointers, not today's verified runtime. Renew the existing TEST session in the operator's own environment, confirm account with STS, then inspect before deploying.

No new account sign-in, phone journey, push delivery, SOS/check-in/location sharing flow, purchase, restoration, refund, external monitoring notification, or database restore was exercised in this domain audit. Root's source/build test results are separate evidence.

## Matt's operating entry points

1. Use Matt's own AWS access; verify account and region before any operation. Production is082258816984; TEST is historically488658242173. Never copy Sarah's CLI credentials or a Firebase service account key into the handover.
2. Production read entry: `aws sts get-caller-identity --profile <Matt-profile>` and SSM to the exact production instance above. Prefer SSM over changing SSH firewall rules. Existing security-group descriptions mention Matt, but do not prove his current IP or IAM access.
3. Establish exact release tuples: mobile source+build number+APIenvironment; backend source+image+database+migration ledger; admin source+publishedasset. Currently these are not a matched candidate release.
4. Fix the forced-update policy through an approved plan first; then review n8n's intended database/network and scheduler ownership. Keep **alrt-a6539** and existing production Firebase registrations intact.
5. Before a backend rollout: review four migrations/data effects, take backup and verify a restore, preserve current image/upstream and rollback procedure, rehearse on verified TEST, check fresh logs/source freshness and run explicitly approved app acceptance flows. No operation in this list has been performed by this audit.

## Reproducible evidence

All files below are in this report's `work` directory and contain projected metadata rather than credentials:

- `dec05-aws-inventory.cjs`: commands/projections; `dec05-ec2.json`, `dec05-rds.json`, `dec05-ssm.json`, `dec05-securitygroups.json`, `dec05-alarms.json`, `dec05-lambda.json`, `dec05-rules.json` include query arguments and timestamps.
- `dec05-api-public.json`: timestamped public endpoint bodies/statuses.
- `dec05-prod-runtime.sh`/`.json`: SSMcommand64591ebf-9dd5-483a-80aa-52aa90a62f74; active images, source fingerprints, source counts, presence-only config, Firebase project metadata.
- `dec05-prod-extra.sh`/`.json`: SSMcommand ee82ced1-ad78-497f-bf47-63409355f6da; nginx upstream, scheduler counts, correctly parsed billing and webhook aggregates.
- `dec05-n8n-runtime.sh`/`.json`: SSMcommand56e8ffc3-aa3e-4584-8d1b-897a61228509; SQLite opened readOnly with query_only pragma; no workflow changes.
- `dec05-n8n-extra.sh`/`.json`: SSMcommand19f81084-94fd-4e68-acfa-167a6f0d752f; only decrypted connection metadata emitted, no password or username.
- `dec05-n8n-tcp.sh`/`.json`: SSMcommand248f1129-bf7a-4ce9-8b27-999d28263949; DNS+TCP probe only.
- `dec05-route-tables.json`, `dec05-vpc-peering.json`: fresh private-network topology projections.

CLI on this Windows host needs `AWS_CLI_OUTPUT_ENCODING=utf-8` and `PYTHONUTF8=1` for Unicode-containing JSON output. The first output attempt failed encoding, then was safely fetched again; server-side audit succeeded. SSMrequest files contain scripts only, not credentials. This report supersedes older November backend/runtime statements wherever they differ.


## Final limited safety checks (07:48 Perth)

At23:48:03Z, production FCM **validate-only** request succeeded against the existing Firebase sender, with `delivered:false`. The Firebase Admin SDK's explicit dryRun argument was `true`; no device token was queried and no notification was delivered. This verifies current server-side permission/validation for the test topic, not a real device's token registration or receipt. SSMcommand `9dd0b754-d8ed-4052-a30a-97990bc6a580`; script/output `dec05-prod-safety.sh` / `dec05-prod-safety.json`.

Aggregate SQL at23:48:02Z found **0 expired member-location rows retaining coordinates/label more than10minutes past expiry**, and **0 ended SOS rows retaining coordinates/label** in `alrt_rc_db`. No coordinate values or personal rows were retrieved. These are useful current retention checks, not complete proof of every privacy path or historic deletion.

The same read counted933 log lines containing "error" in rc_blue's last60minutes. Category counters are overlapping heuristic line matches, not unique incidents or definitive causes; retain them as triage evidence only. Do not interpret HTTP/API reachability or a successful FCM dry-run as proof that ingestion or end-to-end app flows pass.
