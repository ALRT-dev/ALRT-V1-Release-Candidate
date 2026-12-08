import 'package:hazard_app/features/family/views/screens/family_sos_list_edit_screen.dart';
import 'package:hazard_app/features/family/services/family_location_service.dart';
import 'package:hazard_app/features/family/services/sos_api.dart';
import 'package:hazard_app/features/family/services/location_fix.dart';
import 'package:hazard_app/features/family/views/screens/family_invite_screen.dart';
import 'package:hazard_app/features/family/utils/sos_preview.dart';
import 'package:hazard_app/features/family/utils/sos_timing.dart';
import 'package:hazard_app/features/subscription/utils/access_refusal.dart';
import 'package:hazard_app/features/subscription/views/widgets/access_refusal_sheet.dart';
import 'dart:async';
import 'package:hazard_app/features/family/models/family_models.dart';
import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:hazard_app/features/home/views/screens/home_screen.dart';
import 'package:hazard_app/features/home/providers/home_tab_provider.dart';
import 'package:hazard_app/features/home/enums/home_tab_types.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:hazard_app/features/family/providers/family_provider.dart';
import 'package:hazard_app/features/family/views/screens/family_sos_lists_screen.dart';
import 'package:hazard_app/features/family/views/widgets/family_colors.dart';
import 'package:hazard_app/others/app_colors.dart';
import 'package:hazard_app/features/shared/services/emergency_number.dart';
import 'package:hazard_app/features/shared/extensions/context_extension.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Hold-to-send Family SOS. Sends a location snapshot + SOS to the circle only -
/// ALRT never contacts authorities; this screen states that and tells the
/// sender to call their local emergency number themselves if life or
/// property is in danger (product-owner instruction 2026-08-30 removed the
/// in-app one-tap call button).
class FamilySosScreen extends ConsumerStatefulWidget {
  const FamilySosScreen({super.key});

  static const route = '/family-sos';

  @override
  ConsumerState<ConsumerStatefulWidget> createState() =>
      _FamilySosScreenState();
}

class _FamilySosScreenState extends ConsumerState<FamilySosScreen>
    with SingleTickerProviderStateMixin {
  static const _holdDuration = Duration(seconds: 3);

  late final AnimationController _holdController = AnimationController(
    vsync: this,
    duration: _holdDuration,
  );

  bool _sent = false;

  /// §28: the selected preset. Null = the implicit "Everyone" (whole
  /// circle). Pre-selects the default list once lists load, until the
  /// user explicitly picks a row.
  String? _selectedListId;
  bool _listTouched = false;

  /// The sender's explicit location choice (review follow-up): No
  /// location, Share location once, Share live location. Null until the
  /// phone has been asked where it is; then a visible, changeable default:
  /// live when there is a CURRENT fix and the person shares location in
  /// this group, otherwise No location. A last-known point is never
  /// chosen for them.
  SosLocationChoice? _choice;
  LocationFix? _fix;

  /// Exact pin or suburb only, for THIS SOS. Defaults to the group sharing
  /// setting; the sender can change it here (separate from group sharing).
  SosPrecisionChoice? _precision;

  /// The fix as it reads NOW: a point that was current when the screen
  /// opened is shown as last known, with its age, once it ages past the
  /// window. [_ticker] keeps the wording honest while the screen is open.
  LocationFix? get _fixNow => _fix?.at(_now());
  DateTime Function() get _now => ref.read(providerOfLocationClock);
  Timer? _ticker;

  /// What the sender saw when they started holding: a last-known point
  /// shown with its age counts as explicitly accepted for "Once".
  bool _acceptedLastKnown = false;

  /// The fix kind the screen actually last painted (set every build, in
  /// [_locationChoiceBuilder]). A fix ages between repaints - [_fixNow] is
  /// recomputed fresh every time it's read, so calling it again at the
  /// instant the hold starts can already read "last known" even though
  /// the screen still shows the older "current" wording from its last
  /// paint. Starting the hold must be judged against what was actually
  /// shown, not a value recomputed at that instant (finding 6, review of
  /// 28bdec1).
  LocationFixKind? _shownFixKind;

  /// Set when the send had to go without the chosen point (it went stale
  /// and no fresh fix came), so the sent screen says so.
  String? _sentLocationNote;

  /// Who the backend says the SOS reaches now (the send re-checks).
  SosPreview? _preview;
  bool _previewFailed = false;
  String? _previewKey;

  bool get _liveLocationEnabled => _choice == SosLocationChoice.live;

  @override
  void initState() {
    super.initState();
    _holdController.addStatusListener((status) {
      if (status == AnimationStatus.completed) _fireSos();
    });
    Future.microtask(() async {
      await ref.read(providerOfFamily.notifier).loadSosLists();
      _loadPreview();
    });
    _resolveFix();
    _ticker = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _resolveFix() async {
    final fix = await ref.read(providerOfFamilyLocationService).resolveFix();
    if (!mounted) return;
    final level = ref.read(providerOfFamily).circle?.me?.sharingLevel;
    final sharesHere =
        level == FamilySharingLevel.precise ||
        level == FamilySharingLevel.approximate;
    setState(() {
      _fix = fix;
      _choice ??= fix.isCurrent && sharesHere
          ? SosLocationChoice.live
          : SosLocationChoice.none;
      _precision ??= SosPrecisionChoice.defaultFor(level);
    });
  }

  Future<void> _loadPreview() async {
    final key = _selectedListId ?? '';
    _previewKey = key;
    final result = await ref
        .read(providerOfSosApi)
        .preview(sosListId: _selectedListId);
    if (!mounted || _previewKey != key) return;
    setState(() {
      _preview = result.isSuccess ? result.success : null;
      _previewFailed = result.isFailure;
    });
  }

  @override
  void dispose() {
    _returnTimer?.cancel();
    _ticker?.cancel();
    _holdController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final memberCount = ref.watch(
      providerOfFamily.select((s) => (s.circle?.others.length ?? 0)),
    );
    final circleName = ref.watch(
      providerOfFamily.select((s) => s.circle?.name ?? 'your group'),
    );
    // One group per list: only lists for THIS group are offered, plus old
    // lists that need repair (so they can be opened and fixed).
    final circleId = ref.watch(providerOfFamily.select((s) => s.circle?.id));
    final sosLists = ref
        .watch(providerOfFamily.select((s) => s.sosLists))
        .where(
          (l) =>
              l.needsRepair != null ||
              l.circleId == null ||
              l.circleId == circleId,
        )
        .toList();
    // Global app: the local emergency number, never a hard-coded 000.
    final emergencyNumber = ref.watch(providerOfEmergencyNumber);

    // Default list preselected until the user picks one themselves.
    if (!_listTouched && _selectedListId == null) {
      final defaultList = sosLists
          .where((l) => l.isDefault && l.needsRepair == null)
          .firstOrNull;
      if (defaultList != null) _selectedListId = defaultList.id;
    }
    final selectedList = sosLists
        .where((l) => l.id == _selectedListId)
        .firstOrNull;
    final others = ref.watch(
      providerOfFamily.select((s) => s.circle?.others ?? const <FamilyMember>[]),
    );
    final preview = sosPreview(
      others: others,
      list: selectedList,
      live: _liveLocationEnabled,
    );
    final blocker = _sent
        ? null
        : _blockerBuilder(preview, sosLists, emergencyNumber);

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        // Scrolls on short phones / large text instead of overflowing.
        child: LayoutBuilder(
          builder: (final context, final constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  20.spMin,
                  16.spMin,
                  20.spMin,
                  12.spMin,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _sent ? 'SOS sent' : 'Send SOS to $circleName',
                      style: TextStyle(
                        color: _ink,
                        fontSize: 22.spMin,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    SizedBox(height: 8.spMin),
                    Text(
                      _sent
                          ? _sentLocationNote ?? switch (_choice) {
                              SosLocationChoice.live =>
                                'Your live location is now shared with '
                                    'the people this SOS went to. '
                                    '$kSosDurationLine',
                              SosLocationChoice.once =>
                                'The people this SOS went to were sent your '
                                    'location once. It won\'t update.',
                              _ =>
                                'The people this SOS went to were alerted '
                                    'without your location.',
                            }
                          // Owner, 8 Dec 2026: simplify the SOS screen.
                          : 'ALRT never contacts emergency services. In '
                                'danger? Call $emergencyNumber.',
                      style: TextStyle(
                        color: FamilyColors.v31Ink,
                        fontSize: 14.spMin,
                        height: 1.45,
                      ),
                    ),
                    if (!_sent) ...[
                      SizedBox(height: 16.spMin),
                      _previewBuilder(preview),
                      if (sosLists.isNotEmpty) ...[
                        SizedBox(height: 16.spMin),
                        _labelBuilder('WHO IT REACHES'),
                        _presetRowBuilder(
                          id: null,
                          name: 'Everyone in $circleName',
                          count: memberCount,
                        ),
                        for (final list in sosLists)
                          _presetRowBuilder(
                            id: list.id,
                            name: list.name,
                            count: list.memberIds.length,
                          ),
                      ],
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.symmetric(
                              horizontal: 4.spMin,
                              vertical: 8.spMin,
                            ),
                            foregroundColor: FamilyColors.indigo,
                          ),
                          onPressed: () =>
                              context.push(FamilySosListsScreen.route),
                          child: Text(
                            sosLists.isEmpty
                                ? 'Change who it reaches'
                                : 'Manage lists',
                            style: TextStyle(
                              fontSize: 13.spMin,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(height: 8.spMin),
                      _labelBuilder('YOUR LOCATION'),
                      SizedBox(height: 10.spMin),
                      _locationChoiceBuilder(),
                      SizedBox(height: 24.spMin),
                      blocker ?? _holdButtonBuilder(),
                      SizedBox(height: 12.spMin),
                      Text(
                        kSosDurationLine,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppColors.grey,
                          fontSize: 12.5.spMin,
                        ),
                      ),
                    ] else ...[
                      SizedBox(height: 32.spMin),
                      Center(child: _sentIndicatorBuilder()),
                      SizedBox(height: 32.spMin),
                    ],
                    SizedBox(height: 8.spMin),
                    TextButton(
                      // Returns to whichever screen this SOS was started from -
                      // today, always the Family hub's own SOS tile, since that's
                      // the only place this screen is reachable from.
                      onPressed: _sent ? _goToFamily : () => context.pop(),
                      style: TextButton.styleFrom(foregroundColor: _ink),
                      child: Text(
                        _sent ? 'Done' : 'Cancel',
                        style: TextStyle(
                          fontSize: 15.spMin,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The near-black of the mockup's selected controls and ink.
  static const _ink = AppColors.ink;

  Widget _labelBuilder(final String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 11.spMin,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.8,
        color: AppColors.sectionLabel,
      ),
    );
  }

  /// §28: large single-select rows - radio, name, count. No checkboxes,
  /// no expansion, no counting on this screen.
  Widget _presetRowBuilder({
    required final String? id,
    required final String name,
    required final int count,
  }) {
    final isSelected = _selectedListId == id;

    return GestureDetector(
      onTap: () {
        setState(() {
          _listTouched = true;
          _selectedListId = id;
          _preview = null;
          _previewFailed = false;
        });
        _loadPreview();
      },
      child: Container(
        width: double.infinity,
        margin: EdgeInsets.only(top: 8.spMin),
        padding: EdgeInsets.symmetric(
          horizontal: 14.spMin,
          vertical: 12.spMin,
        ),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14.spMin),
          border: Border.all(
            color: isSelected ? _ink : FamilyColors.v31Border,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 20.spMin,
              height: 20.spMin,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? _ink : FamilyColors.v31Border,
                  width: 2,
                ),
              ),
              child: isSelected
                  ? Container(
                      width: 10.spMin,
                      height: 10.spMin,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: _ink,
                      ),
                    )
                  : null,
            ),
            SizedBox(width: 10.spMin),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _ink,
                  fontSize: 15.spMin,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              '$count ${count == 1 ? 'person' : 'people'}',
              style: TextStyle(
                color: AppColors.grey,
                fontSize: 12.5.spMin,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// No location / Share once / Share live, with the phone's real location
  /// state above them. "Once" with live off is always labelled as a point
  /// being sent, never as "not shared".
  Widget _locationChoiceBuilder() {
    final fix = _fixNow;
    // Record what this build actually shows: onTapDown reads this instead
    // of recomputing the fix kind fresh at touch time (finding 6, review
    // of 28bdec1).
    _shownFixKind = fix?.kind;
    final unavailableReason = fix?.reason;
    final onceEnabled = fix != null && fix.hasPoint;
    final liveEnabled =
        fix != null &&
        unavailableReason != LocationUnavailableReason.servicesOff &&
        unavailableReason != LocationUnavailableReason.permissionDenied;
    final onceText = fix == null
        ? 'Checking your location…'
        : fix.isCurrent
        ? 'Where you are now, sent once. It won\'t update.'
        : fix.kind == LocationFixKind.lastKnown
        ? 'Your last known location, from ${fix.ageLabel}. It won\'t update.'
        : 'Not available: ${fix.statusLine}';
    final liveText = fix == null
        ? 'Checking your location…'
        : !liveEnabled
        ? 'Not available: ${fix.statusLine}'
        : fix.isCurrent
        ? 'Updates while your SOS runs.'
        : 'Your last known location is NOT used. Starts when your phone '
              'finds you.';

    final chosenText = switch (_choice) {
      null => 'Checking your location…',
      SosLocationChoice.none => 'Your SOS is sent without where you are.',
      SosLocationChoice.once => onceText,
      SosLocationChoice.live => liveText,
    };
    return Column(
      key: const Key('sos-location-choice'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          fix == null ? 'Checking your location…' : fix.statusLine,
          key: const Key('sos-location-status'),
          style: TextStyle(
            color: FamilyColors.v31Ink,
            fontSize: 12.5.spMin,
            fontWeight: FontWeight.w600,
          ),
        ),
        SizedBox(height: 8.spMin),
        // The three choices, worded as the locked rule names them (No
        // location / Share location once / Share live location), in one
        // compact row (owner, 8 Dec 2026: simplify the SOS screen).
        Container(
          padding: EdgeInsets.all(3.spMin),
          decoration: BoxDecoration(
            color: const Color(0xFFEFEFF2),
            borderRadius: BorderRadius.circular(16.spMin),
          ),
          child: Row(
            children: [
              _choicePill(SosLocationChoice.none, 'No location', enabled: true),
              SizedBox(width: 3.spMin),
              _choicePill(
                SosLocationChoice.once,
                'Share location once',
                enabled: onceEnabled,
              ),
              SizedBox(width: 3.spMin),
              _choicePill(
                SosLocationChoice.live,
                'Share live location',
                enabled: liveEnabled,
              ),
            ],
          ),
        ),
        SizedBox(height: 8.spMin),
        Text(
          chosenText,
          style: TextStyle(
            color: FamilyColors.v31Ink,
            fontSize: 12.5.spMin,
            height: 1.4,
          ),
        ),
        if (_choice == SosLocationChoice.once ||
            _choice == SosLocationChoice.live) ...[
          SizedBox(height: 10.spMin),
          Row(
            children: [
              _precisionChip(SosPrecisionChoice.exact, 'Exact'),
              SizedBox(width: 8.spMin),
              _precisionChip(SosPrecisionChoice.suburb, 'Suburb only'),
            ],
          ),
        ],
        if (fix != null && !fix.hasPoint) ...[
          SizedBox(height: 8.spMin),
          Text(
            'You can still send your SOS without location.',
            style: TextStyle(
              color: _ink,
              fontSize: 12.5.spMin,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    );
  }

  /// One segment of the location row: selected = white with an ink border.
  Widget _choicePill(
    final SosLocationChoice value,
    final String label, {
    required final bool enabled,
  }) {
    final selected = _choice == value;
    return Expanded(
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: InkWell(
          key: Key('sos-loc-${value.name}'),
          borderRadius: BorderRadius.circular(13.spMin),
          onTap: enabled && !_sent
              ? () => setState(() => _choice = value)
              : null,
          child: Container(
            constraints: BoxConstraints(minHeight: 46.spMin),
            padding: EdgeInsets.symmetric(horizontal: 6.spMin, vertical: 4.spMin),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(13.spMin),
              border: Border.all(
                color: selected ? _ink : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: TextStyle(
                color: _ink,
                fontSize: 12.5.spMin,
                height: 1.2,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Exact pin or suburb only, for this SOS only (group sharing is not
  /// changed). Starts at the group setting.
  Widget _precisionChip(final SosPrecisionChoice value, final String label) {
    final selected = _precision == value;
    return InkWell(
      key: Key('sos-precision-${value.name}'),
      borderRadius: BorderRadius.circular(16.spMin),
      onTap: _sent ? null : () => setState(() => _precision = value),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 14.spMin, vertical: 7.spMin),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16.spMin),
          border: Border.all(
            color: selected ? _ink : FamilyColors.v31Border,
            width: selected ? 2 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: _ink,
            fontSize: 12.5.spMin,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  /// Before sending: exactly who the backend says it reaches now, who is
  /// left out and why, and what location they get. Eligible is never
  /// presented as "delivered".
  Widget _previewBuilder(final LocalSosPreview local) {
    Widget line(final IconData icon, final String label, final String text) =>
        Padding(
          padding: EdgeInsets.symmetric(vertical: 4.spMin),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 2.spMin),
                child: Icon(icon, size: 16.spMin, color: _ink),
              ),
              SizedBox(width: 8.spMin),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$label ',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      TextSpan(text: text),
                    ],
                  ),
                  style: TextStyle(
                    color: FamilyColors.v31Ink,
                    fontSize: 13.spMin,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        );
    final p = _preview;
    final names = p == null
        ? local.recipientsLine
        : joinNames(p.recipients.map((r) => r.name).toList());
    final excluded = p?.excluded ?? const <SosPreviewPerson>[];
    final limited = p?.recipients.where((r) => r.deliveryLimited).toList() ??
        const <SosPreviewPerson>[];
    final fixNow = _fixNow;
    final suburb = _precision == SosPrecisionChoice.suburb
        ? ' Suburb only, never an exact pin.'
        : '';
    final locationLine = switch (_choice) {
      null => 'Checking…',
      SosLocationChoice.none => 'None.',
      SosLocationChoice.once =>
        fixNow?.kind == LocationFixKind.lastKnown
            ? 'Your last known location (${fixNow!.ageLabel}), once.$suburb'
            : 'Where you are now, once.$suburb',
      SosLocationChoice.live =>
        'Your live location, updating while the SOS runs.$suburb',
    };
    return Container(
      key: const Key('sos-preview'),
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 14.spMin, vertical: 10.spMin),
      decoration: BoxDecoration(
        color: AppColors.extraLightGrey,
        borderRadius: BorderRadius.circular(14.spMin),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line(
            LucideIcons.users,
            'Reaches',
            p == null && !_previewFailed
                ? '$names (checking who can receive it…)'
                : names.isEmpty
                ? 'no one yet'
                : names,
          ),
          if (_previewFailed)
            line(
              LucideIcons.info,
              'Not checked:',
              'ALRT will check who can receive it when you send.',
            ),
          if (excluded.isNotEmpty)
            line(
              LucideIcons.circleX,
              'Not included:',
              excluded
                  .map((e) => '${e.name} (${excludedReason(e.reason)})')
                  .join(', '),
            ),
          if (p?.preset?.state == 'outdated')
            line(
              LucideIcons.triangleAlert,
              'List out of date:',
              '${p!.preset!.removedCount} ${p.preset!.removedCount == 1 ? 'person has' : 'people have'} left since you made "${p.preset!.name}".',
            ),
          line(LucideIcons.mapPin, 'Location:', locationLine),
          if (limited.isNotEmpty)
            line(
              LucideIcons.bellOff,
              'May not be notified:',
              '${joinNames(limited.map((r) => r.name).toList())} (no phone '
                  'registered for alerts). They will see it in ALRT.',
            ),
          Padding(
            padding: EdgeInsets.only(top: 2.spMin),
            child: Text(
              'Notifications can be delayed or missed; ALRT can\'t promise '
              'delivery.',
              style: TextStyle(
                color: AppColors.grey,
                fontSize: 11.5.spMin,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// What replaces the hold button when an SOS can't go anywhere yet, or
  /// null when it can. Each case gets its own fix: invite people only when
  /// there are none; open the exact list when a list needs repair.
  Widget? _blockerBuilder(
    final LocalSosPreview local,
    final List<FamilySosList> lists,
    final String emergencyNumber,
  ) {
    final p = _preview;
    if (p == null) {
      // Not checked yet (or failed): only block when there is plainly
      // nobody else in the group. The send re-checks everything.
      return local.isEmpty ? _nobodyToReachBuilder(emergencyNumber) : null;
    }
    switch (p.state) {
      case SosPreviewState.ok:
      case SosPreviewState.senderNoAccess:
        return null;
      case SosPreviewState.noPeople:
        return _nobodyToReachBuilder(emergencyNumber);
      case SosPreviewState.noneEligible:
        return _blockPanel(
          key: 'sos-none-eligible',
          title: 'No one here can receive an SOS right now',
          body:
              'Everyone ${_selectedListId == null ? 'in this group' : 'on this list'} '
              'needs ALRT +, or a group plan that is active. If you are in '
              'immediate danger, call $emergencyNumber.',
          action: _selectedListId == null ? null : 'Edit this list',
          onAction: _selectedListId == null
              ? null
              : () => _openList(lists, _selectedListId!),
        );
      case SosPreviewState.presetInvalid:
        final preset = p.preset;
        return _blockPanel(
          key: 'sos-preset-invalid',
          title: '"${preset?.name ?? 'This list'}" needs fixing',
          body:
              '${preset?.state == 'empty' ? 'No one on it is in this group any more.' : 'It names people from another group.'} '
              'Edit it, or choose "Everyone" above. If you are in immediate '
              'danger, call $emergencyNumber.',
          action: 'Edit "${preset?.name ?? 'this list'}"',
          onAction: preset == null ? null : () => _openList(lists, preset.id),
        );
    }
  }

  /// Opens THIS list for editing (never a blank new list).
  Future<void> _openList(final List<FamilySosList> lists, final String id) async {
    final list = lists.where((l) => l.id == id).firstOrNull;
    if (list == null) {
      context.showErrorToast(message: 'That list could not be found.');
      return;
    }
    await context.push(
      FamilySosListEditScreen.route,
      extra: FamilySosListEditScreenArgs(list: list),
    );
    if (!mounted) return;
    await ref.read(providerOfFamily.notifier).loadSosLists();
    _loadPreview();
  }

  Widget _blockPanel({
    required final String key,
    required final String title,
    required final String body,
    final String? action,
    final VoidCallback? onAction,
  }) {
    return Container(
      key: Key(key),
      width: double.infinity,
      padding: EdgeInsets.all(16.spMin),
      decoration: BoxDecoration(
        color: FamilyColors.sosRedLight,
        borderRadius: BorderRadius.circular(16.spMin),
        border: Border.all(color: FamilyColors.sosRed.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _ink,
              fontSize: 17.spMin,
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: 6.spMin),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: FamilyColors.v31Ink,
              fontSize: 13.5.spMin,
              height: 1.4,
            ),
          ),
          if (action != null && onAction != null) ...[
            SizedBox(height: 12.spMin),
            FilledButton(
              onPressed: onAction,
              style: FilledButton.styleFrom(
                backgroundColor: _ink,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
              ),
              child: Text(action),
            ),
          ],
        ],
      ),
    );
  }

  /// No one to send to: say so before the hold, never after it.
  Widget _nobodyToReachBuilder(final String emergencyNumber) {
    return Container(
      key: const Key('sos-nobody'),
      width: double.infinity,
      padding: EdgeInsets.all(16.spMin),
      decoration: BoxDecoration(
        color: FamilyColors.sosRedLight,
        borderRadius: BorderRadius.circular(16.spMin),
        border: Border.all(color: FamilyColors.sosRed.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Text(
            'Add someone first',
            style: TextStyle(
              color: _ink,
              fontSize: 17.spMin,
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: 6.spMin),
          Text(
            'Your SOS needs at least one other person to reach. If you are '
            'in immediate danger, call $emergencyNumber.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: FamilyColors.v31Ink,
              fontSize: 13.5.spMin,
              height: 1.4,
            ),
          ),
          SizedBox(height: 12.spMin),
          FilledButton(
            onPressed: () => context.push(FamilyInviteScreen.route),
            style: FilledButton.styleFrom(
              backgroundColor: _ink,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
            ),
            child: const Text('Invite someone'),
          ),
        ],
      ),
    );
  }

  /// The 3-second hold, as an 80 px red pill. The fill creeps across as
  /// the hold progresses; letting go before the end cancels it.
  Widget _holdButtonBuilder() {
    return GestureDetector(
      key: const Key('sos-hold-button'),
      onTapDown: (_) {
        // What they see as they start holding is what they agree to: a
        // point already labelled "last known, N min ago" is accepted.
        // Judged against what the screen last actually painted
        // (_shownFixKind), not a value recomputed fresh at this instant -
        // a fix can go stale between repaints, and a touch that started
        // while the screen still read "current" must not silently count
        // as last-known acceptance (finding 6, review of 28bdec1).
        _acceptedLastKnown = _shownFixKind == LocationFixKind.lastKnown;
        HapticFeedback.mediumImpact();
        _holdController.forward(from: 0);
      },
      onTapUp: (_) => _cancelHold(),
      onTapCancel: _cancelHold,
      child: AnimatedBuilder(
        animation: _holdController,
        builder: (context, child) {
          return Container(
            height: 80.spMin,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(40.spMin),
              gradient: const LinearGradient(
                colors: [Color(0xFFEF4444), Color(0xFFB91C1C)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              boxShadow: [
                BoxShadow(
                  color: FamilyColors.sosRed.withValues(alpha: 0.35),
                  blurRadius: 24,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: _holdController.value,
                    heightFactor: 1,
                    child: const DecoratedBox(
                      decoration: BoxDecoration(color: Color(0x4DFFFFFF)),
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(LucideIcons.siren, color: Colors.white, size: 22.spMin),
                    SizedBox(width: 10.spMin),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _holdController.isAnimating
                              ? 'Keep holding to send'
                              : 'Hold for 3 seconds to send',
                          maxLines: 1,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 17.spMin,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _sentIndicatorBuilder() {
    return Container(
      width: 140.spMin,
      height: 140.spMin,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: FamilyColors.safeGreen,
      ),
      child: Icon(LucideIcons.check, color: Colors.white, size: 72.spMin),
    );
  }

  void _cancelHold() {
    if (_holdController.isAnimating) {
      _holdController.reverse();
    }
  }

  /// True from the moment the hold completes until the server has
  /// answered, so a second hold (or a stuck animation) can never raise a
  /// second SOS.
  bool _sending = false;

  /// The auto-return, kept so Done and dispose can cancel it: an
  /// un-cancelled timer once navigated a second time after Done and left
  /// the person on the map tab.
  Timer? _returnTimer;
  bool _navigated = false;

  void _fireSos() async {
    if (_sending || _sent) return;
    _sending = true;
    HapticFeedback.heavyImpact();
    final notifier = ref.read(providerOfFamily.notifier);
    FamilySosEvent? sos;
    try {
      final choice = _choice ?? SosLocationChoice.none;
      final fix = await _fixForSend(choice);
      sos = await notifier.triggerSos(
        sosListId: _selectedListId,
        location: choice,
        fix: fix,
        precision: _precision,
      );
      if (!mounted) return;
      if (sos == null) {
        // The answer may have been lost after the server acted. Ask before
        // offering a retry, so a retry can never raise a second SOS.
        sos = await notifier.findMyActiveSos();
        if (!mounted) return;
      }
    } finally {
      _sending = false;
    }
    if (sos != null) {
      setState(() => _sent = true);
      _returnToFamilyAfterSend();
    } else {
      _holdController.reset();
      // Nobody to reach, a list from another group, or no access here:
      // each gets its own answer. Only an unknown failure says "retry".
      final refusal = AccessRefusal.fromError(
        ref.read(providerOfFamily).sosTriggerState.error,
      );
      if (refusal != null) {
        await showAccessRefusalSheet(context, ref, refusal);
        return;
      }
      context.showErrorToast(
        message: 'Could not send the SOS. Check your connection and retry.',
      );
    }
  }

  /// The point to send, judged at the moment of sending (review of
  /// cb26a8d, finding 3). A fix that was current when the screen opened
  /// may have aged: then ALRT asks the phone again, briefly.
  /// - Live never starts from a stale point: without a fresh fix the SOS
  ///   goes live with no starting point, and points follow when the phone
  ///   finds the person.
  /// - Once sends an old point only if it was shown as "last known" with
  ///   its age before the hold began; otherwise it goes without location.
  /// SOS is never held back waiting for location.
  Future<LocationFix?> _fixForSend(final SosLocationChoice choice) async {
    if (choice == SosLocationChoice.none) return null;
    final now = _now();
    final fix = _fix;
    if (fix != null && fix.isCurrentAt(now)) return fix;
    LocationFix? fresh;
    try {
      fresh = await ref
          .read(providerOfFamilyLocationService)
          .resolveFix(timeout: const Duration(seconds: 4));
    } catch (_) {
      fresh = null;
    }
    if (fresh != null && fresh.isCurrentAt(_now())) {
      if (mounted) setState(() => _fix = fresh);
      return fresh;
    }
    if (choice == SosLocationChoice.live) {
      _sentLocationNote = null;
      return null;
    }
    if (_acceptedLastKnown && fix != null && fix.hasPoint) {
      return fix.at(_now());
    }
    _sentLocationNote =
        'Your location had become too old to send as "where you are now", '
        'so this SOS went without it.';
    return null;
  }

  /// Product decision 2026-09-09: once the server has confirmed the SOS,
  /// the sender goes straight back to the Family screen, where the red
  /// "Your SOS is active" strip and its Open action live. The tick shows
  /// for a moment; no further tap is needed (Done still works sooner).
  void _returnToFamilyAfterSend() {
    _returnTimer?.cancel();
    _returnTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted || !_sent) return;
      _goToFamily();
    });
  }

  /// Exactly once: choose the Family tab (the tab provider is kept alive,
  /// so the choice survives this screen going away), then leave. Leaving
  /// comes first in the try so a failure to set the tab can never leave
  /// the tick on screen.
  void _goToFamily() {
    if (_navigated) return;
    _navigated = true;
    _returnTimer?.cancel();
    try {
      ref.read(providerOfHomeTab.notifier).state = HomeTab.family;
    } catch (_) {
      // The tab is a courtesy; leaving the screen is the requirement.
    }
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(
        HomeScreen.route,
        extra: HomeScreenArgs(initialTab: HomeTab.family),
      );
    }
  }
}
