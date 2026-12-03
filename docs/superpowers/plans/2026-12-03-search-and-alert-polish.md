# Search and alert display repairs

**Goal:** Resolve the search keyboard/navigation trap, expose saved locations clearly, align hazard artwork and compact sharing without changing the owner's established alert order.

**Design:** Keep Flutter/Riverpod and the existing map, Places sheet and sharing services. A map search is a temporary modal: close its own focus before returning a selected place or opening Places; prevent its read-only launcher from regaining keyboard focus. Search errors must be recoverable and camera selection must survive map initialization. Saved locations get a labelled map shortcut and separate, explicit Alerts view controls rather than one ambiguous on/off pill. Parent category text/colour and hazard artwork remain separate.

Existing unrelated dirty changes are preserved. This is a code repair, not authorization to claim a production deployment. No credentials, billing, source instructions, privacy rules or live notifications change.

- [x] Reproduce the search close/selection keyboard leak with widget tests; cover cancel, drag dismissal, reopening and saved-place navigation.
- [x] Dismiss focus before modal transitions; queue selection camera moves using existing map-ready behavior. Cancel modal-owned debounce on disposal and show place-search failures with Retry.
- [x] Add labelled Saved locations map shortcut and explicit Map area / Saved locations controls with a Manage action in Alerts. Keep saved-location feed and map feed independent.
- [x] Compact Tell your people: one heading, outlined card, 48-point minimum action, smaller avatar, modest corners and preserved actions/privacy. Independent compact-share agent owns this work.
- [x] Share the existing hazard artwork resolver across map/list/detail, preserving official/AWS/community/ALRT shapes, parent labels and colours. Independent icon agent owns this work.
- [x] Run focused regressions, full Flutter suite and analyzer sequentially, render screenshots and review the combined diff. Record native iPhone verification limits honestly.

Review focus: keyboard focus after closing/reopening; navigation while search is still loading; long place/group names and large text; unavailable Places requests; differing source shape versus category icon. Existing worktree `int17` is already isolated. Prior owner instructions authorize these focused changes without a new design permission loop.

## Release base and added owner feedback

The last successfully uploaded iPhone build is from `b8420ed95bb21f1765e34aa5c76cc9dcd2070ce7` (`claude/test-release-24nov`). Its newer Follow restoration/push and Safety Profile changes are absent from the older integration checkout. The task's allowlisted changes were transferred onto that exact release base in the managed `alrt-dec03-search-display` worktree, branch `codex/dec03-search-alert-polish`; unrelated integration edits were not transferred. No backend deployment is part of this phone repair.

Owner's additional screenshots show USGS PAGER Green rendered yellow and a cloud used for an earthquake. Preserve USGS's explicit four-colour impact scale separately from GDACS's three-colour humanitarian scale, without labelling either as an AWS warning. Use one native-level colour and earthquake artwork across all views; missing/unknown data must not invent Green. Vehicle-fire artwork should identify fire rather than a generic exclamation placeholder.

Owner also needs to test onboarding on her iPhone with a dummy account. Existing email/password registration creates a fresh unonboarded account without mailbox verification, but its phone screen is unreachable. Add a clearly labelled DEV-flavour-only email sign-up entry and protected route reusing that flow. Production social-login entry and copy remain unchanged; no auth bypass, prefilled credentials, automatic test users or reset/deletion of the existing account.

First release-base verification before this additional feedback: 647 Flutter tests passed, 43 opt-in skips; analyzer reports only four pre-existing informational lints. Final verification must include the added native-impact and TEST-auth cases.


## Formatting by purpose (owner, 3 December)

- Descriptive category badges keep their category identity and hazard artwork; source-level badges carry only an actual source designation and its matching colour. Both use compact 8-point corners and wrap rather than clipping names.
- Passive Safety Profile tags use smaller 6-point corners and the cohort tint; selectable profile/category controls show selection explicitly and keep at least a 48-point touch target. Large text may grow their height.
- Follow and sharing actions use 10-point corners, a consistent minimum touch target and action wording. The Tell your people container stays compact and outlined.
- Long native impact badges use a separate full-width metadata line, preserving agency and Posted. Ordinary headers keep source and posted time on separate readable lines beside the badge; narrow/large-text layouts stack.
- Preserve the already approved alert order, source text, category taxonomy, profile matching and sharing callbacks. No backend or production changes are implied by this formatting pass.


## Final local verification (4 December)

- Full Flutter suite: 668 passed, 44 opt-in tests skipped. All eight real alert-detail render fixtures passed separately.
- Analyzer: no errors or warnings; the same four pre-existing informational lints remain. The five new formatting/accessibility tests passed again after modernising their semantics assertions.
- Live isolated TEST API: disposable reserved-domain account registration, login and incomplete-onboarding state verified; deletion requested only for that new account. No credentials are recorded here.
- Read-only code review found no introduced blocking regressions. Native iPhone map/keyboard and the new sign-up entry still require installing the new TestFlight build.
- Known separate issues are not represented as fixed: backend NT Permit Burn categorisation and reverse-geocoded plus-code location names; the existing category grid's hardware-keyboard support; production deployments and delivery/integration readiness.
