import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_control_style.dart';
import 'package:hazard_app/features/shared/views/widgets/alert_footer_card.dart';

/// Source facts, official actions and ALRT safety advice render separately.
class AgencyContentSections extends StatelessWidget {
  const AgencyContentSections({
    super.key,
    required this.content,
    this.sourceName,
    this.officialIntro,
    this.severityColor,
    this.warningLevel,
    this.showOriginalSource = true,
    this.whatToDoTrailing,
    this.whatToDoFooter,
  });
  final Map<String, dynamic> content;

  /// Shown at the bottom, inside the What to do box: the safety guide link
  /// (owner, 17 November 2026), so the next step sits with the advice.
  final Widget? whatToDoFooter;
  final String? sourceName;
  final String? officialIntro;
  final Color? severityColor;
  final bool showOriginalSource;

  /// Sits on the right of the WHAT TO DO label: the alert's Follow pill
  /// (owner review, 17 November 2026: Follow lives in What to do, not the
  /// top bar).
  final Widget? whatToDoTrailing;

  /// The agency warning level for this alert ([Hazard.displayWarningLevel]).
  /// An AWS warning always states its level, even when extraction left the
  /// stored label empty.
  final String? warningLevel;

  List<String> _lines(String key) {
    final value = content[key];
    return value is List
        ? value.whereType<String>().where((x) => x.trim().isNotEmpty).toList()
        : [];
  }

  /// One section in the Detail board's language: a white card (radius 18),
  /// the V3 orange label, an optional grey line under it, dotted lines.
  Widget _section(
    String title,
    List<String> lines, {
    String? subtitle,
    Widget? trailing,
    Widget? footer,
  }) =>
      Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            // Facts (what we know, the warning level, the affected area)
            // are blue-grey; advice is orange (owner, 9 November 2026).
            color: title == 'WHAT TO DO' || title == 'AGENCY INSTRUCTIONS'
                ? const Color(0xFFE7813C)
                : const Color(0xFF799AB5),
            width: 1.5,
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0F000000),
              blurRadius: 3,
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: const Color(0xFFB84500),
                      fontSize: AlertControlStyle.smallSize.spMin,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                if (trailing != null) trailing,
              ],
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: AlertControlStyle.smallSize.spMin,
                  color: const Color(0xFF5C5C66),
                ),
              ),
            ],
            const SizedBox(height: 8),
            for (final text in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child:
                    (text == 'ALRT safety advice' ||
                        text == 'Agency instructions' ||
                        text.endsWith(' advises'))
                    ? Text(
                        text,
                        style: TextStyle(
                          fontSize: AlertControlStyle.smallSize.spMin,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF5C5C66),
                        ),
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            margin: const EdgeInsets.only(top: 7),
                            decoration: BoxDecoration(
                              color: severityColor ?? const Color(0xFFFF7900),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              text,
                              style: TextStyle(
                                fontSize: AlertControlStyle.bodySize.spMin,
                                height: 1.5,
                                fontWeight: FontWeight.w400,
                                color: const Color(0xFF1A1A22),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ?footer,
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final facts = _lines('facts'), areas = _lines('affectedAreas');
    final actions = _lines('officialActions'),
        suggestions = _lines('alrtSuggestions');
    final typedIncident = content['extractionMethod'] == 'dfes-incident-fields';
    final originalSource =
        content['originalSourceText'] ?? content['sourceDescription'];
    final agency =
        (content['issuingAgency'] is String
                ? content['issuingAgency'] as String
                : sourceName)
            ?.trim() ??
        '';
    // Facts already come from grounded extraction; do not repeat a generated intro.
    // One alert display (owner review, 13 November 2026): the affected area
    // is one line inside What we know, not a card some alerts have and
    // others do not.
    final factLines = facts.take(4).toList();
    if (areas.isNotEmpty && !typedIncident && factLines.length < 4) {
      final named = areas.take(6).join(', ');
      final mentioned = factLines.any(
        (fact) => fact.toLowerCase().contains(areas.first.toLowerCase()),
      );
      if (!mentioned) {
        factLines.add(
          areas.length > 6 ? 'Areas: $named and more.' : 'Areas: $named.',
        );
      }
    }
    final limitations = content['sourceLimitations'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The level is on the pill at the top of every alert, so there is
        // no separate warning card here (owner review, 13 November 2026).
        ...[
          _section(
            'WHAT WE KNOW',
            factLines.isNotEmpty
                ? factLines
                : [
                    'Verified details could not be extracted here. Open the official source for the original report.',
                  ],
            subtitle:
                agency.isNotEmpty &&
                    !factLines.any((text) => text.contains(' by $agency.'))
                ? 'Reported by $agency'
                : null,
          ),
          if (limitations is String && limitations.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Text(
                limitations,
                style: TextStyle(
                  fontSize: AlertControlStyle.smallSize.spMin,
                  height: 1.5,
                  color: const Color(0xFF5C5C66),
                ),
              ),
            ),
        ],
        _section(
          'WHAT TO DO',
          [
            if (actions.isNotEmpty) ...[
              agency.isEmpty ? 'Agency instructions' : '$agency advises',
              ...actions.take(4),
            ],
            // Owner, 9 November 2026 (evening), reconfirmed 13 November:
            // What to do holds two to four points; ALRT safety advice tops
            // up thin agency advice and is always labelled as ALRT's, below
            // the agency's own lines.
            if (suggestions.isNotEmpty && actions.length < 4) ...[
              'ALRT safety advice',
              ...suggestions.take(actions.length >= 2 ? 2 : 4 - actions.length),
            ],
            if (actions.isEmpty && suggestions.isEmpty)
              content['sourceAdviceStatus'] == 'not-in-incident-feed'
                  ? 'This incident feed contains no agency instructions. Open the source for any newer warning or advice.'
                  : 'Agency instructions are not available in this view. Check the original source details for the full information.',
          ],
          subtitle: suggestions.isNotEmpty && actions.length < 4
              ? 'ALRT safety advice is general guidance, separate from agency instructions.'
              : null,
          trailing: whatToDoTrailing,
          footer: whatToDoFooter,
        ),
        if (actions.length > 4)
          Card(
            elevation: 0,
            color: Colors.white,
            child: ExpansionTile(
              title: Text('More agency instructions (${actions.length - 4})'),
              children: [
                _section('AGENCY INSTRUCTIONS', actions.skip(4).toList()),
              ],
            ),
          ),
        if (showOriginalSource && originalSource is String)
          AgencyOriginalSourceDetails(text: originalSource),
      ],
    );
  }
}

class AgencyOriginalSourceDetails extends StatelessWidget {
  const AgencyOriginalSourceDetails({super.key, required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => text.trim().isEmpty
      ? const SizedBox.shrink()
      : AlertFooterCard(
          icon: LucideIcons.fileText,
          title: 'Original agency text',
          children: [Text(text)],
        );
}
