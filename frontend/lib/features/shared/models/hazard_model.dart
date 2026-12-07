import 'dart:ui';

import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hazard_app/features/shared/enums/ai_confidence_types.dart';
import 'package:hazard_app/features/shared/converters/date_time_converter.dart';
import 'package:hazard_app/features/shared/enums/category_image_type.dart';
import 'package:hazard_app/features/shared/enums/fire_status_types.dart';
import 'package:hazard_app/features/shared/enums/hazard_review_status_types.dart';
import 'package:hazard_app/features/shared/enums/hazard_severity_band_types.dart';
import 'package:hazard_app/features/shared/enums/hazard_severity_types.dart';
import 'package:hazard_app/features/shared/enums/hazard_vote_types.dart';
import 'package:hazard_app/features/shared/models/alrt_media_model.dart';
import 'package:hazard_app/features/shared/models/app_user_model.dart';
import 'package:hazard_app/features/shared/models/category_image_model.dart';
import 'package:hazard_app/features/shared/models/hazard_category_model.dart';
import 'package:hazard_app/features/shared/models/hazard_source_model.dart';
import 'package:hazard_app/features/shared/models/s3_media_model.dart';
import 'package:hazard_app/features/shared/utils/event_icon_assets.dart';
import 'package:hazard_app/features/shared/utils/native_impact_display.dart';

part 'hazard_model.freezed.dart';
part 'hazard_model.g.dart';

class AlertSourceUpdate {
  const AlertSourceUpdate(this.summary, this.at, this.isAgencyTime);
  final String summary;
  final DateTime at;
  final bool isAgencyTime;
  static AlertSourceUpdate? parse(dynamic value) {
    if (value is! Map || value['summary'] is! String) return null;
    final summary = (value['summary'] as String).trim();
    final agencyTime = value['sourceUpdatedAt'];
    final detectedTime = value['detectedAt'];
    final at = agencyTime is String
        ? DateTime.tryParse(agencyTime)
        : detectedTime is String
        ? DateTime.tryParse(detectedTime)
        : null;
    return summary.isEmpty || at == null
        ? null
        : AlertSourceUpdate(summary, at, agencyTime is String);
  }
}

@freezed
abstract class Hazard with _$Hazard {
  const Hazard._();

  bool get hasStructuredAgencyContent =>
      contentDetails?['schemaVersion'] == 1 && contentDetails?['facts'] is List;

  List<AlertSourceUpdate> get sourceUpdates {
    final rows = contentDetails?['sourceUpdates'];
    final values = rows is List ? rows : [contentDetails?['sourceUpdate']];
    return values
        .map(AlertSourceUpdate.parse)
        .whereType<AlertSourceUpdate>()
        .toList();
  }

  AlertSourceUpdate? get latestSourceUpdate => sourceUpdates.firstOrNull;

  String get displaySourceName {
    if (source?.id == 'waDfes') {
      return contentDetails?['issuingAgency'] ==
              'Parks and Wildlife Service (DBCA)'
          ? 'DBCA Parks and Wildlife'
          : 'DFES WA';
    }
    return source?.name?.trim() ?? 'Official source';
  }

  /// Presentation only: preserve the original agency title in the model.
  String get displayTitle {
    // Owner, 8 Dec 2026: "Advice:Bushfire" reads "Advice: Bushfire" (alerts
    // stored before the backend fix too). Times and links are untouched.
    final value = (title?.trim() ?? '').replaceAllMapped(
      RegExp(r'([A-Za-z]):(?=[A-Za-z])'),
      (m) => '${m[1]}: ',
    );
    if (value.isEmpty) return displayCategoryName;
    if (isUserReported) return value;
    final smokeReport = RegExp(
      r'^report of smoke\s+[-–—]\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(value);
    if (smokeReport != null) {
      return 'Smoke reported in ${_readablePlace(smokeReport[1]!)}';
    }
    final match = RegExp(
      r'^(bushfire|other fire|fire|structure fire|structural fire|vehicle fire|road crash|crash|grass fire|active alarm|fuel leak)( advice| watch and act| emergency warning)?\s+[-–—]\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(value);
    if (match == null) {
      final smoke = RegExp(
        r'^smoke alert\s+for\s+(.+)$',
        caseSensitive: false,
      ).firstMatch(value);
      if (source?.id == 'waDfes' && smoke != null) {
        final places = smoke[1]!
            .split(RegExp(r'\s+and surrounding areas', caseSensitive: false))
            .first;
        return 'Smoke alert in ${_readablePlace(places)}';
      }
      return value;
    }
    final kind = match[1]!.toLowerCase() == 'other fire'
        ? 'fire'
        : match[1]!.toLowerCase();
    final heading =
        '${kind[0].toUpperCase()}${kind.substring(1)}${match[2]?.toLowerCase() ?? ''}';
    final place = match[3]!;
    final calmPlace = place != place.toUpperCase()
        ? place
        : place
              .split(' ')
              .map(
                (word) => word.isEmpty
                    ? word
                    : word[0] + word.substring(1).toLowerCase(),
              )
              .join(' ');
    return '$heading in $calmPlace';
  }

  static final _awsTitle = RegExp(
    r'^(.+?)\s+(advice|watch and act|emergency warning)\b',
    caseSensitive: false,
  );

  /// The detail heading (owner, 17 November 2026): an Australian Warning
  /// System alert is headed by what it is and its level only, for example
  /// "Storm Advice" or "Bushfire Watch and Act". The place is under the map;
  /// status words such as "THREAT IS REDUCED" are in the source's own text.
  /// Lists and the map keep [displayTitle], which names the place.
  String get detailHeading {
    if (isAwsCompliant != true || isUserReported) return displayTitle;
    // Only the three AWS level words, whatever else the stored label holds.
    final word = RegExp(
      r'emergency warning|watch\s+(?:and|&)\s+act|advice',
      caseSensitive: false,
    ).firstMatch(displayWarningLevel ?? '')?[0]?.toLowerCase();
    if (word == null) return displayTitle;
    final level = word.startsWith('emergency')
        ? 'Emergency Warning'
        : word.startsWith('watch')
        ? 'Watch and Act'
        : 'Advice';
    final match = _awsTitle.firstMatch(title?.trim() ?? '');
    var kind = match?[1]?.trim() ?? displayCategoryName;
    if (kind.isEmpty) return displayTitle;
    if (kind.toLowerCase() == 'other fire') kind = 'Fire';
    if (kind == kind.toUpperCase()) kind = _readablePlace(kind);
    kind = '${kind[0].toUpperCase()}${kind.substring(1)}';
    return '$kind $level';
  }

  /// The action words an Australian Warning System title carries between
  /// its level and its place, in sentence case: "Threat is reduced" from
  /// "Storm Advice - THREAT IS REDUCED - parts of ...", "Monitor
  /// conditions", "Prepare to leave". Shown under [detailHeading]. Null
  /// when the agency gives none; ALRT never writes its own.
  String? get awsActionStatement {
    if (isAwsCompliant != true || isUserReported) return null;
    final parts = (title ?? '').trim().split(RegExp(r'\s+[-–—]\s+'));
    if (parts.length < 3) return null;
    final words = parts[1].trim();
    // A place or a sentence is not an action statement.
    if (words.isEmpty ||
        words.length > 40 ||
        RegExp(
          r'\b(for|in|near|parts of)\b',
          caseSensitive: false,
        ).hasMatch(words)) {
      return null;
    }
    final lower = words.toLowerCase();
    return '${lower[0].toUpperCase()}${lower.substring(1)}';
  }

  String get displayCategoryName {
    if (!isUserReported && source?.id == 'waDfes') {
      final incident = contentDetails?['sourceIncidentType'];
      if (incident is String && incident.trim().isNotEmpty) {
        return incident.trim();
      }
      final type = RegExp(
        r'^(active alarm|fuel leak)\s+[-–—]\s+',
        caseSensitive: false,
      ).firstMatch(title ?? '')?[1];
      if (type != null) {
        return '${type[0].toUpperCase()}${type.substring(1).toLowerCase()}';
      }
      if (RegExp(
        r'^smoke alert\b',
        caseSensitive: false,
      ).hasMatch(title ?? '')) {
        return 'Smoke alert';
      }
    }
    final value =
        category?.name?.trim() ?? category?.parent?.name?.trim() ?? 'Alert';
    return value.toLowerCase() == 'other fire' ? 'Fire' : value;
  }

  /// The agency warning level to show on the card. An Australian Warning
  /// System alert always states its level (owner, 9 November 2026): the
  /// extracted label first, then the record's native label, then the level
  /// its locked AWS band stands for. Non-AWS alerts show only a real label.
  String? get displayWarningLevel {
    final extracted = contentDetails?['nativeLevel'];
    if (extracted is String && extracted.trim().isNotEmpty) {
      return extracted.trim();
    }
    final native = nativeWarningLevel?.trim();
    if (native != null && native.isNotEmpty) return native;
    if (isAwsCompliant != true) return null;
    return switch (severityBand) {
      HazardSeverityBand.critical => 'Emergency Warning',
      HazardSeverityBand.action => 'Watch and Act',
      _ => 'Advice',
    };
  }

  /// Category navigation uses the owner's seven main groups. Incident names
  /// remain separate, for titles, exact hazard artwork and guidance matching.
  String get displayMainCategoryName {
    final mainId =
        category?.parentId ??
        category?.parent?.id ??
        category?.id ??
        categoryId;
    // An unknown parent shows the incident's own name, never a placeholder.
    return categoryPillNames[mainId] ?? displayCategoryName;
  }

  static String _readablePlace(String place) => place
      .split(' ')
      .map(
        (word) => word.isEmpty || word != word.toUpperCase()
            ? word
            : '${word[0]}${word.substring(1).toLowerCase()}',
      )
      .join(' ');

  const factory Hazard({
    /// The id of the hazard.
    final String? id,

    /// The title of the hazard.
    final String? title,

    /// The detailed description of the hazard.
    final String? description,

    /// The severity level of the hazard as per user input or source.
    final HazardSeverity? severity,

    /// The severity band of the hazard.
    final HazardSeverityBand? severityBand,

    /// The latitude of the hazard location.
    final double? latitude,

    /// The longitude of the hazard location.
    final double? longitude,

    /// The human-readable name of the hazard location.
    final String? locationName,

    /// The north-east latitude of the hazard bounding box.
    final double? northeastLat,

    /// The north-east longitude of the hazard bounding box.
    final double? northeastLng,

    /// The south-west latitude of the hazard bounding box.
    final double? southwestLat,

    /// The south-west longitude of the hazard bounding box.
    final double? southwestLng,

    /// The id of the category the hazard belongs to.
    final String? categoryId,

    /// The category the hazard belongs to.
    final HazardCategory? category,

    /// The fire status of the hazard (if applicable).
    ///
    /// If the hazard is not a fire-related hazard, this will be null.
    final FireStatus? fireStatus,

    /// The source details of the hazard.
    final HazardSource? source,

    /// The AI-generated summary of the hazard.
    final String? aiSummary,

    /// Published extraction and reviewed guidance. Profile choices stay local.
    final Map<String, dynamic>? contentDetails,
    final String? nativeWarningLevel,
    final String? jurisdictionCountry,

    /// The AI-determined confidence level of the hazard.
    final AIConfidence? aiConfidence,

    /// The things users can do to mitigate the hazard.
    final List<String>? callsToAction,

    /// Indicates whether the hazard follows AWS standards.
    final bool? isAwsCompliant,

    /// The user who reported the hazard.
    ///
    /// If source is provided, this may be null.
    final AppUser? reportedBy,

    /// The status of the hazard review.
    final HazardReviewStatus? reviewStatus,

    /// The feedback provided during the review of the hazard.
    final String? reviewFeedback,

    /// The id of the user who reviewed the hazard.
    ///
    /// If AI reviewed the hazard, this will be "ai",
    final String? reviewedById,

    /// The date and time when the hazard was reviewed.
    @DateTimeConverter() final DateTime? reviewedAt,

    /// The vote type (upvote or downvote) by the current user.
    final HazardVoteType? userVoteType,

    /// The total number of upvotes for the hazard.
    @Default(0) final int upvoteCount,

    /// The total number of downvotes for the hazard.
    @Default(0) final int downvoteCount,

    /// The number of independent community reports that corroborate this
    /// hazard (never official sources, never a stand-in for severity — see
    /// the "(x3)" corroboration indicator in the classification standard).
    @Default(0) final int corroborationCount,

    /// The confidence score of the hazard (from 0 to 100) to be used in the sorting order.
    final int? confidenceScore,

    /// The list of media files associated with the hazard.
    @Default(<S3Media>[]) final List<S3Media> medias,

    /// The list of medias that have been processed and are ready for displaying to the UI.
    ///
    /// This field is not included in JSON serialization/deserialization and is generated using [medias].
    @JsonKey(includeFromJson: false, includeToJson: false)
    @Default(<AlrtMedia>[])
    final List<AlrtMedia> processedMedias,

    /// The external link related to the hazard for more information.
    final String? link,

    /// The date and time when the hazard occurred.
    @DateTimeConverter() final DateTime? occurredAt,

    /// The date and time when the hazard was reported.
    @DateTimeConverter() final DateTime? createdAt,

    /// The date and time when the hazard was last updated.
    @DateTimeConverter() final DateTime? updatedAt,

    /// The date and time when the hazard expires.
    @DateTimeConverter() final DateTime? expiresAt,
  }) = _Hazard;

  /// The net vote count (upvotes - downvotes) for the hazard.
  int get voteCount => upvoteCount - downvoteCount;

  /// Indicates whether the hazard was reported by a user.
  bool get isUserReported => reportedBy != null;

  /// The backend source ids publishing GLOBAL HUMANITARIAN events: disasters
  /// rated for international humanitarian response, not Australian agency
  /// warnings. Today that is GDACS, whose scale (Red/Orange/Green) describes
  /// the likelihood of international aid, never personal danger, so it is
  /// carried verbatim and never mapped onto an AWS level word.
  ///
  /// This system may be retired later. Everything that makes the square
  /// exist hangs off this one set and [isGlobalHumanitarian] — empty the set
  /// and the shape stops being produced everywhere at once.
  // Folded into Official (product owner, 5 Oct 2026): GDACS now shows as a
  // diamond under the Official switch. Kept empty rather than deleted so the
  // square can be brought back by listing the source id here.
  static const globalHumanitarianSourceIds = <String>{};

  /// Whether this alert came from a global humanitarian feed (the square).
  bool get isGlobalHumanitarian {
    final id = source?.id;
    return id != null && globalHumanitarianSourceIds.contains(id);
  }

  /// Whether this alert came from the GDACS international humanitarian feed.
  /// GDACS colours (Green/Orange/Red) are never mapped onto the internal
  /// band system — they are carried verbatim via [nativeWarningLevel].
  bool get isGdacs => source?.id == 'gdacsGlobal';

  NativeImpactDisplay? get nativeImpactDisplay =>
      isUserReported || isAwsCompliant == true || isAlrtIntel
      ? null
      : NativeImpactDisplay.resolve(
          source?.id,
          displayWarningLevel,
          issuedTitle: title,
        );

  /// ALRT's own assessment: the shield.
  ///
  /// Driven entirely by the source registry the backend already keeps, so
  /// publishing intel is a matter of giving the source `shape: shield` in
  /// the admin portal, with nothing to change in the app. The shield never
  /// writes a band word and never restates or overrides an official
  /// warning; like every other shape it takes the band hexes.
  bool get isAlrtIntel => source?.shape == HazardSourceShape.shield;

  /// The shape this hazard renders as on the map. Uses the backend's source
  /// shape when available, otherwise falls back to the documented defaults:
  /// shield for ALRT Intel, square for global humanitarian, triangle for
  /// AWS, circle for user reports, diamond for everything else (official).
  HazardSourceShape get effectiveMapShape {
    final explicit = source?.shape;
    if (explicit == HazardSourceShape.square) return HazardSourceShape.diamond;
    if (explicit != null) return explicit;
    if (isAlrtIntel) return HazardSourceShape.shield;
    if (isGlobalHumanitarian) return HazardSourceShape.diamond;
    if (isUserReported) return HazardSourceShape.circle;
    if (isAwsCompliant == true) return HazardSourceShape.triangle;
    return HazardSourceShape.diamond;
  }

  /// Indicates whether the hazard has expired based on the current date and time.
  bool get isExpired {
    if (expiresAt == null) {
      return false;
    }
    return DateTime.now().isAfter(expiresAt!);
  }

  /// Gets the appropriate BitmapDescriptor for the hazard marker.
  ///
  /// Order: fire status, GDACS, the bundled event picture on its source
  /// frame (template icon, admin icon, category, parent), the category
  /// artwork the live app uses, and only then a bare shape × band pin.
  BitmapDescriptor? getMarkerBitmapDescriptor(
    Map<String, BitmapDescriptor> bitmapMap,
  ) {
    // A category's official diamond must never override the ALRT source's
    // shield, including when a published template chooses an event picture.
    if (!isUserReported && isAlrtIntel) {
      return bitmapMap['shape_shield_${(severityBand ?? HazardSeverityBand.info).name}'];
    }
    final overrideId = templateIconCategoryId;
    // Fire-status pins keep the category-specific treatment.
    // A planned burn keeps its own dotted diamond whatever its fire status.
    if (fireStatus != null &&
        isAwsCompliant == false &&
        categoryId != 'plannedBurn') {
      final fireKey = '${categoryId}_fireStatus_${fireStatus!.name}';
      final fireBitmap = bitmapMap[fireKey];
      if (fireBitmap != null) {
        return fireBitmap;
      }
    }

    // A planned burn is scheduled, not yet active: a white diamond with a
    // dotted edge (keyed `plannedBurn_pin`), so it reads as planned rather
    // than a solid urgency pin.
    if (categoryId == 'plannedBurn' || category?.id == 'plannedBurn') {
      final planned = bitmapMap['plannedBurn_pin'];
      if (planned != null) return planned;
    }

    final band = severityBand ?? HazardSeverityBand.info;

    final nativeArt = nativeImpactDisplay?.artName;
    if (nativeArt != null) {
      final nativeBitmap = bitmapMap[EventIconAssets.bitmapKey(nativeArt)];
      if (nativeBitmap != null) return nativeBitmap;
    }

    // GDACS: a diamond in the GDACS level colour (green, orange, red).
    if (source?.id == 'gdacsGlobal') {
      final name = gdacsArtName;
      final gdacsBitmap = name == null
          ? null
          : bitmapMap[EventIconAssets.bitmapKey(name)];
      if (gdacsBitmap != null) return gdacsBitmap;
    }

    // Event pictogram (bushfire, flood, crash...) on the source frame, in the
    // band colour. Own category first, then its parent. Falls through to the
    // live app's category artwork when there is no picture for this event.
    if (!isUserReported) {
      for (final name in eventArtCandidates) {
        final eventBitmap = bitmapMap[EventIconAssets.bitmapKey(name)];
        if (eventBitmap != null) return eventBitmap;
      }
    }

    // Official alerts wear the category artwork, as the live app does: the
    // band-coloured diamond (or national AWS triangle) with the hazard
    // pictogram inside. The plain shape × band pin carried no pictogram and
    // drew every official alert as the same grey triangle or diamond
    // (product owner, 14 Oct 2026: "match prod").
    if (!isUserReported) {
      for (final id in [
        if (overrideId != null) overrideId,
        if (categoryId != null) categoryId!,
      ]) {
        final artwork =
            bitmapMap['${id}_${band.name}${isAwsCompliant == true ? '_aws' : '_non_aws'}'];
        if (artwork != null) return artwork;
      }
    } else {
      final userArtwork = bitmapMap['${categoryId}_user'];
      if (userArtwork != null) return userArtwork;
    }

    // Last resort only: a bare shape × band pin when no artwork resolved.
    return bitmapMap['shape_${effectiveMapShape.name}_${band.name}'];
  }

  /// Exact event artwork candidates, shared by the map and every alert card.
  Iterable<String> get eventArtCandidates => EventIconAssets.candidates(
    isAws: isAwsCompliant == true,
    bandName: (severityBand ?? HazardSeverityBand.info).name,
    categoryId: categoryId ?? category?.id,
    parentId: category?.parentId ?? category?.parent?.id,
    templateIconCategoryId: templateIconCategoryId,
  );

  String? get gdacsArtName => EventIconAssets.gdacsName(
    title,
    categoryId: categoryId ?? category?.id,
    nativeLevel: displayWarningLevel,
  );

  /// The color associated with the hazard's severity band.
  Color get color {
    // If the hazard is user-reported, use the user report status color
    if (isUserReported) {
      final reportsStatus = reportedBy!.reportsStatus;
      return reportsStatus.color;
    }

    // If the hazard follows AWS standards, use AWS colors
    if (isAwsCompliant == true) {
      return severityBand?.colorAws ?? HazardSeverityBand.info.colorAws;
    }

    if (nativeImpactDisplay case final impact?) return impact.color;

    if (templateBandColor != null) return templateBandColor!;
    // Otherwise, use non-AWS colors
    return severityBand?.colorNonAws ?? HazardSeverityBand.info.colorNonAws;
  }

  /// The title associated with the hazard's severity.
  String get severityTitle {
    if (isAwsCompliant == true) {
      return severity?.titleAws ?? HazardSeverity.info.titleAws;
    }
    // Only AWS writes its level. Diamonds (official non-AWS) are colour-only
    // and community reports carry no severity rating, so no word here.
    return '';
  }

  /// The category image type of the hazard based on the severity and AWS compliance.
  CategoryImageType get categoryImageType {
    if (isUserReported) {
      return CategoryImageType.user;
    }

    if (fireStatus != null &&
        isAwsCompliant == false &&
        category?.id != 'plannedBurn') {
      final firestatus = switch (fireStatus!) {
        FireStatus.active => CategoryImageType.fireActive,
        FireStatus.beingControlled => CategoryImageType.fireBeingControlled,
        FireStatus.underControl => CategoryImageType.fireUnderControl,
        FireStatus.closed => CategoryImageType.fireClosed,
      };
      final hasImage = category?.categoryImageByType(firestatus) != null;
      if (hasImage) {
        return firestatus;
      }
    }

    if (isAwsCompliant == true) {
      return switch (severityBand) {
        HazardSeverityBand.info => CategoryImageType.advice,
        HazardSeverityBand.monitor => CategoryImageType.advice,
        HazardSeverityBand.action => CategoryImageType.watchAndAct,
        HazardSeverityBand.critical => CategoryImageType.emergency,
        _ => CategoryImageType.info,
      };
    }

    return switch (severityBand) {
      HazardSeverityBand.info => CategoryImageType.info,
      HazardSeverityBand.monitor => CategoryImageType.monitor,
      HazardSeverityBand.action => CategoryImageType.action,
      HazardSeverityBand.critical => CategoryImageType.critical,
      _ => CategoryImageType.info,
    };
  }

  /// The category image of the hazard.
  CategoryImage? get categoryImage =>
      category?.categoryImageByType(categoryImageType);

  /// A valid ALRT colour never recolours agency artwork or community reports.
  Color? get templateBandColor {
    if (isUserReported || isAwsCompliant == true) return null;
    final presentation = contentDetails?['presentation'];
    if (presentation is! Map || presentation['band'] != severityBand?.name) {
      return null;
    }
    final hex = presentation['bandColor'];
    if (hex is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)) {
      return null;
    }
    return Color(int.parse('FF${hex.substring(1)}', radix: 16));
  }

  String? get templateIconCategoryId {
    if (isUserReported || isAwsCompliant == true) return null;
    final presentation = contentDetails?['presentation'];
    final id = presentation is Map ? presentation['iconCategoryId'] : null;
    return id is String && id.isNotEmpty && id != categoryId ? id : null;
  }

  Map<String, String>? get publishedProfileGuidance {
    if (contentDetails == null) return null;
    if (contentDetails?['profileGuidancePolicy'] == 'bundledFallback') {
      return null;
    }
    final rows = contentDetails?['profileGuidance'];
    // No guidance list published at all (the template carries other
    // content only) is not an EMPTY published library: returning {} here
    // hid For You on every templated alert, the setup prompt included.
    // Only a published, empty list means "show nothing".
    if (rows is! List) return null;
    final result = <String, String>{};
    for (final row in rows) {
      if (row is! Map ||
          row['text'] is! String ||
          row['profileTags'] is! List) {
        continue;
      }
      for (final tag in row['profileTags'] as List) {
        if (tag is String) {
          final text = row['text'] as String;
          result.update(
            tag,
            (existing) => '$existing\n\n$text',
            ifAbsent: () => text,
          );
        }
      }
    }
    return result;
  }

  /// The fallback icon path for the hazard.
  String get fallbackIconPath {
    if (isAwsCompliant == true) {
      return 'assets/images/hazards/aws/other_${severityBand?.name ?? HazardSeverityBand.info.name}.png';
    }
    return 'assets/images/hazards/non_aws/other_${severityBand?.name ?? HazardSeverityBand.info.name}.png';
  }

  factory Hazard.fromJson(Map<String, dynamic> json) => _$HazardFromJson(json);
}
