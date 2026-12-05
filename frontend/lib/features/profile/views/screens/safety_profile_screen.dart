import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:go_router/go_router.dart';
import 'package:hazard_app/features/home/views/screens/home_screen.dart';
import 'package:hazard_app/features/profile/models/safety_cohort.dart';
import 'package:hazard_app/features/profile/providers/safety_profile_provider.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_control_style.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:hazard_app/features/notification/views/widgets/accessible_alerts_section.dart';

/// What the chip says for [cohort] on this screen. Display only: the
/// persisted id and the stored label never change. "Older adult" reads
/// "Older person"; "Visiting Australia" reads "Visitor" (ALRT is a global
/// app, so the chip no longer names one country).
String safetyCohortDisplayLabel(final SafetyCohort cohort) => switch (cohort) {
  SafetyCohort.older => 'Older person',
  SafetyCohort.visitor => 'Visitor',
  _ => cohort.label,
};

/// The safety profile: coarse cohort chips that tailor For You guidance.
///
/// Everything ticked here stays on the phone; nothing is sent to a server.
/// Cohorts speak to a situation, never an assumed limitation.
class SafetyProfileScreen extends ConsumerWidget {
  const SafetyProfileScreen({super.key, this.isOnboarding = false});

  /// During onboarding the screen leads with what it is for and offers a
  /// way past it, because a profile nobody understands is worse than none.
  final bool isOnboarding;

  static const route = '/safety-profile';
  static const onboardingRoute = '/onboarding/safety-profile';

  static const _ink = Color(0xFF232326);
  static const _inkSoft = Color(0xFF75757E);

  /// The V3 section-label rust used across the app.
  static const _sectionLabel = Color(0xFFB84500);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(providerOfSafetyProfile);

    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F6),
      appBar: isOnboarding
          ? null
          : AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              leading: IconButton(
                onPressed: () => context.pop(),
                icon: const Icon(LucideIcons.chevronLeft, color: _ink),
              ),
            ),
      bottomNavigationBar: isOnboarding ? _onboardingFooter(context) : null,
      // During onboarding there is no app bar to push content clear of the
      // status bar and notch, so the top of the banner was sitting under
      // them. The app bar does that job on the settings route, so the top
      // inset is only needed on the onboarding one.
      body: SafeArea(
        top: isOnboarding,
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(18.spMin, 6.spMin, 18.spMin, 28.spMin),
          children: [
            _heroBuilder(),
            Container(
              padding: EdgeInsets.all(13.spMin),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14.spMin),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(LucideIcons.lock, size: 16.spMin, color: _inkSoft),
                  SizedBox(width: 10.spMin),
                  Expanded(
                    child: Text(
                      'Stays on your phone. It is never sent to ALRT or '
                      'anyone else.',
                      style: TextStyle(
                        fontSize: 12.spMin,
                        height: 1.55,
                        color: _inkSoft,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: 16.spMin),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'THIS ALERT SEASON, MY HOUSEHOLD INCLUDES',
                    style: TextStyle(
                      fontSize: 10.5.spMin,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                      color: _sectionLabel,
                    ),
                  ),
                ),
                // Ticking something should visibly land, so the count is
                // right beside the label rather than left to be guessed.
                if (selected.isNotEmpty)
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: 9.spMin,
                      vertical: 3.spMin,
                    ),
                    decoration: BoxDecoration(
                      color: _sectionLabel.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(
                        AlertControlStyle.badgeRadius.spMin,
                      ),
                    ),
                    child: Text(
                      '${selected.length} selected',
                      style: TextStyle(
                        fontSize: 10.5.spMin,
                        fontWeight: FontWeight.w800,
                        color: _sectionLabel,
                      ),
                    ),
                  ),
              ],
            ),
            SizedBox(height: 10.spMin),
            Wrap(
              spacing: 9.spMin,
              runSpacing: 9.spMin,
              children: [
                for (final cohort in SafetyCohort.values)
                  _chipBuilder(
                    ref,
                    cohort,
                    isSelected: selected.contains(cohort),
                  ),
              ],
            ),
            SizedBox(height: 20.spMin),
            // How urgent alerts reach you lives with the profile that drives
            // it: ticking Deaf or Vision here is what turns these on.
            const AccessibleAlertsSection(),
            SizedBox(height: 18.spMin),
            Text(
              'Tick as many or as few as apply. Guidance for other groups stays '
              'one tap away on every alert, so nothing is hidden from you.',
              style: TextStyle(
                fontSize: 11.5.spMin,
                height: 1.55,
                color: _inkSoft,
              ),
            ),
            SizedBox(height: 12.spMin),
            Text(
              'Guidance covers 27 hazard types, from bushfires and floods to '
              'heatwaves, snakes and boil-water notices. A few alert types '
              '(police operations, crashes, road closures, events) show no '
              'card by design: no genuine group difference, no line.',
              style: TextStyle(
                fontSize: 11.5.spMin,
                height: 1.55,
                color: _inkSoft,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chipBuilder(
    final WidgetRef ref,
    final SafetyCohort cohort, {
    required final bool isSelected,
  }) {
    void toggle() => ref.read(providerOfSafetyProfile.notifier).toggle(cohort);
    final radius = BorderRadius.circular(AlertControlStyle.badgeRadius.spMin);
    return Semantics(
      button: true,
      selected: isSelected,
      label: _displayLabel(cohort),
      onTap: toggle,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: isSelected ? cohort.tintBg : Colors.white,
          borderRadius: radius,
          border: Border.all(
            color: isSelected ? cohort.tintInk : const Color(0xFFE3E1E8),
            width: isSelected ? 1.6 : 1,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            onTap: toggle,
            excludeFromSemantics: true,
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 12.spMin,
                  vertical: 8.spMin,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // The cohort's colour is its permanent identity, so it shows
                    // before it is picked too: the row reads as a palette you can
                    // scan, not a wall of identical grey pills.
                    if (isSelected)
                      Icon(
                        LucideIcons.check,
                        size: 14.spMin,
                        color: cohort.tintInk,
                      )
                    else
                      Container(
                        width: 10.spMin,
                        height: 10.spMin,
                        decoration: BoxDecoration(
                          color: cohort.tintBg,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: cohort.tintInk.withValues(alpha: 0.55),
                            width: 1.4,
                          ),
                        ),
                      ),
                    SizedBox(width: 7.spMin),
                    Flexible(
                      child: Text(
                        _displayLabel(cohort),
                        style: TextStyle(
                          fontSize: 13.spMin,
                          fontWeight: isSelected
                              ? FontWeight.w700
                              : FontWeight.w600,
                          color: isSelected ? cohort.tintInk : _ink,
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

  /// The heading: who this is for, and what ticking something changes. The
  /// old dark banner is gone; the small white lock note below carries the
  /// privacy promise.
  Widget _heroBuilder() {
    return Padding(
      padding: EdgeInsets.fromLTRB(2.spMin, 10.spMin, 2.spMin, 16.spMin),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Who are we looking out for?',
            style: TextStyle(
              fontSize: 26.spMin,
              fontWeight: FontWeight.w700,
              color: _ink,
              height: 1.15,
            ),
          ),
          SizedBox(height: 8.spMin),
          Text(
            'Tick anything that applies to you or the people you care for. '
            'Alerts will show the advice that matters to you first.',
            style: TextStyle(
              fontSize: 14.spMin,
              height: 1.5,
              color: _inkSoft,
            ),
          ),
        ],
      ),
    );
  }

  /// Display names that differ from the stored cohort label. The id and
  /// stored label are untouched; only what the chip says changes.
  String _displayLabel(final SafetyCohort cohort) =>
      safetyCohortDisplayLabel(cohort);

  Widget _onboardingFooter(final BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(18.spMin, 8.spMin, 18.spMin, 10.spMin),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 54.spMin,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE8622A),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16.spMin),
                  ),
                ),
                onPressed: () => _finishOnboardingStep(context),
                child: Text(
                  'Save my profile',
                  style: TextStyle(
                    fontSize: 16.spMin,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            SizedBox(height: 6.spMin),
            TextButton(
              onPressed: () => _finishOnboardingStep(context),
              child: Text(
                'Skip: show all guidance equally',
                style: TextStyle(
                  fontSize: 13.spMin,
                  color: _inkSoft,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The profile is already saved on every tap, so both buttons simply
  /// move on. Skipping is a real choice, not a penalty.
  void _finishOnboardingStep(final BuildContext context) {
    context.go(HomeScreen.route);
  }
}
