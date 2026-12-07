import { tidyTitleSpacing } from "../utils/title_spacing.util.js";
import { withSourceHistory } from '../utils/source_history.util.js';
import { withAiTracking, describeExtraction, FIXED_TEMPLATE_SOURCE_IDS } from "../utils/ai_usage.util.js";
import { TEMPLATE_FIRST_SOURCE_IDS } from "../utils/template_first.util.js";
import {CFS_CAP_URL,fetchCFSCap,readCFSCapCancellations} from '../utils/cfs_cap.util.js';
import {
  HazardReviewStatus,
  HazardSeverity,
  HazardSeverityBand,
  Prisma,
  type Hazard,
  type HazardCategory,
} from "@prisma/client";
import {
  parseCFSCapToHazards,
  parseGeoJsonToHazards,
  parseNTFireAndRescueToHazards,
  parseRSSFeedToHazards,
  populateHazardWithGeocoding,
  cleanupGeocodingCache,
  convertHazardDataWithRelationsToCreateInput,
  parseWAQIToHazards,
  enrichWaqiDominantPollutants,
  parseUVIndexAndPollenToHazards,
  getGeocodingCacheSize,
  parseWAWarningsToHazards,
  parseWAIncidentsToHazards,
  cleanupLocationExtractionCache,
  getCachedLocationExtraction,
  setCachedLocationExtraction,
  parseUSGSEarthquakeToHazards,
  parseQLDTrafficToHazards,
  parseQLDParkToHazards,
  parseSESToHazards,
} from "../utils/ingestion.util.js";
import * as crypto from "crypto";
import prisma from "../utils/prisma_client.util.js";
import { getTemplateRegistry, type TemplateRelease } from './alert_templates.service.js';
import { resolveTemplate, chooseTemplateBand, selectLibraryGuidance, templateCountry, templateRegion } from '../utils/alert_templates.util.js';
import { agencyExtractionFallback } from '../utils/agency_extraction.util.js';
import { isAlwaysOnOfficialWarning } from '../utils/official_warning.util.js';
import { alertCurrency, boundedExpiry, guardNonWarningCategory, type Currency } from '../utils/alert_currency.util.js';
import { summarizeHazard } from "./hazard.service.js";
import { sendPushNotificationAboutNewHazard } from "./notification.service.js";
import { sendSocketEventAboutHazardToSubscribers } from "./socket.service.js";
import { SocketEvent } from "../models/socket_event_types.js";
import {
  buildHazardInclude,
  getHazardExpiryDateFromSeverity,
} from "../utils/hazard.util.js";
import {
  calculateConfidenceScore,
  type HazardForConfidenceCalculation,
} from "./confidence_score.service.js";
import { config } from "../utils/config.js";
import {
  getAllSubHazardCategories,
  SubCategoryId,
} from "./hazard_category.service.js";
import { SyncHazardsFromExternalSourceOption } from "../enums/sync_hazards_from_external_source_option_types.js";
import type { HazardDataWithRelations } from "../models/hazard_data_with_relations_interface.js";
import { executePrompt, processBatchWithRateLimit } from "./ai.service.js";
import { getAIPromptConfiguration } from "./configuration.service.js";
import { getPromptById } from "./ai-prompt.service.js";
import { HttpError } from "../models/http_error.js";
import {
  invalidateHazardListCaches,
  hazardContentHash,
  wasContentNotified,
  markContentNotified,
} from "./hazard_cache.service.js";
import { notifyFamiliesAboutNewHazard } from "./family_alert.service.js";
import { recordSourceFetchResult } from "./hazard_source.service.js";

export enum ExternalSourceId {
  rfs = "rfs",
  bom = "bom",
  nswTransport = "nswTransport",
  actEs = "actEs",
  cfs = "cfs",
  viceFire = "viceFire",
  qldFire = "qldFire",
  ntFireAndRescue = "ntFireAndRescue",
  waqi = "waqi",
  openMeteo = "openMeteo",
  waDfes = "waDfes",
  nswSes = "nswSes",
  earthquakeUsgs = "earthquakeUsgs",
  qldTraffic = "qldTraffic",
  qldPark = "qldPark",
  canadaGovTra = "canadaGovTra",
  gdacsGlobal = "gdacsGlobal",
}

// Configuration for hazard sources
interface ExternalSource {
  id: ExternalSourceId;

  apiUrl?: string | undefined;
  apiUrls?: string[] | undefined;
  fetchOptions?: RequestInit | undefined;

  preCheck?:
    | (() => Promise<
        boolean | { skip: true; message?: string | undefined } | undefined
      >)
    | undefined;

  parseFunction: (
    responseData?: any,
  ) => HazardDataWithRelations[] | Promise<HazardDataWithRelations[]>;

  /**
   * Optional severity band filter configuration.
   * If provided, only hazards with these severity bands will be created.
   * However, if an existing hazard drops below the minimum severity, it will be updated to reflect the change.
   */
  severityBandFilter?:
    | {
        /** Minimum severity bands to create new hazards (e.g., ['monitor', 'action', 'critical']) */
        minimumSeverityBands: HazardSeverityBand[];
      }
    | undefined;
}

/**
 * Syncs hazards from different sources to the database.
 *
 * Fetches data from all configured sources, summarizes it using AI, and stores new hazards in the database.
 * Sends notifications for newly created hazards.
 */
export const syncHazardsFromDifferentSources = async ({
  sourceIds,
  syncOption = SyncHazardsFromExternalSourceOption.ignoreExisting,
}: {
  sourceIds?: string[] | undefined;
  syncOption?: SyncHazardsFromExternalSourceOption;
}): Promise<Hazard[]> => {
  try {
    // Clean up expired cache entries
    cleanupGeocodingCache();

    const availableCategories = await getAllSubHazardCategories();

    const australiaBounds = "-44.0,112.0,-10.0,154.0";
    const australiaLocations = [
      { name: "Sydney", lat: -33.8688, lon: 151.2093 },
      { name: "Melbourne", lat: -37.8136, lon: 144.9631 },
      { name: "Brisbane", lat: -27.4698, lon: 153.0251 },
      { name: "Perth", lat: -31.9505, lon: 115.8605 },
      { name: "Adelaide", lat: -34.9285, lon: 138.6007 },
      { name: "Canberra", lat: -35.2809, lon: 149.13 },
      { name: "Hobart", lat: -42.8821, lon: 147.3272 },
      { name: "Darwin", lat: -12.4634, lon: 130.8456 },
      { name: "Gold Coast", lat: -28.0167, lon: 153.4 },
      { name: "Newcastle", lat: -32.9283, lon: 151.7817 },
    ];

    const externalSources: ExternalSource[] = [
      {
        id: ExternalSourceId.rfs,
        apiUrl: "https://www.rfs.nsw.gov.au/feeds/majorIncidents.json",
        parseFunction: (responseData: any) =>
          parseGeoJsonToHazards({
            data: responseData,
            availableCategories,
            idPrefix: ExternalSourceId.rfs,
            dateFormat: "DD/MM/YYYY",
          }),
      },
      // ...Object.values(AustralianStates).map((state) => ({
      //   id: ExternalSourceId.bom,
      //   name: "BoM",
      //   url: "https://www.bom.gov.au",
      //   imageUrl: "",
      //   apiUrl: AustralianStateBomAPIs[state],
      //   parseFunction: () =>
      //     parseBOMFeedToHazards({
      //       url: AustralianStateBomAPIs[state],
      //       availableCategories,
      //       australianState: state,
      //     }),
      // })),
      {
        id: ExternalSourceId.nswTransport,
        apiUrls: [
          "https://api.transport.nsw.gov.au/v1/live/hazards/incident/open",
          "https://api.transport.nsw.gov.au/v1/live/hazards/majorevent/open",
        ],
        fetchOptions: {
          headers: {
            Authorization: `apikey ${config.nswTransportApi.apiKey}`,
          },
        },
        parseFunction: (responseData: any) =>
          parseGeoJsonToHazards({
            data: responseData,
            availableCategories,
            idPrefix: ExternalSourceId.nswTransport,
          }),
      },
      {
        id: ExternalSourceId.actEs,
        apiUrl: "https://esa.act.gov.au/feeds/currentincidents.xml",
        parseFunction: () =>
          parseRSSFeedToHazards({
            url: "https://esa.act.gov.au/feeds/currentincidents.xml",
            idPrefix: ExternalSourceId.actEs,
            availableCategories,
          }),
      },
      {
        id: ExternalSourceId.cfs,
        apiUrl: CFS_CAP_URL,
        parseFunction: async () => {
          const xml=await fetchCFSCap();
          const cancellations=readCFSCapCancellations(xml);
          const previousHazards=cancellations.length?await prisma.hazard.findMany({where:{sourceId:'cfs',id:{in:cancellations.map(x=>x.id)}},include:{category:true,source:true}}):[];
          return parseCFSCapToHazards({xml,availableCategories,previousHazards});
        },
      },
      {
        id: ExternalSourceId.viceFire,
        apiUrl: "https://data.emergency.vic.gov.au/Show?pageId=getIncidentRSS",
        parseFunction: () =>
          parseRSSFeedToHazards({
            url: "https://data.emergency.vic.gov.au/Show?pageId=getIncidentRSS",
            idPrefix: ExternalSourceId.viceFire,
            availableCategories,
          }),
      },
      {
        id: ExternalSourceId.qldFire,
        apiUrl:
          "https://publiccontent.gis.psba.qld.gov.au/content/Feeds/BushfireCurrentIncidents/bushfireAlert.xml",
        parseFunction: () =>
          parseRSSFeedToHazards({
            url: "https://publiccontent.gis.psba.qld.gov.au/content/Feeds/BushfireCurrentIncidents/bushfireAlert.xml",
            idPrefix: ExternalSourceId.qldFire,
            availableCategories,
          }),
      },
      {
        id: ExternalSourceId.ntFireAndRescue,
        apiUrl: "https://www.pfes.nt.gov.au/incidentmap/json/incidents.json",
        parseFunction: (responseData: any) =>
          parseNTFireAndRescueToHazards({
            data: responseData,
            availableCategories,
          }),
      },
      {
        id: ExternalSourceId.waqi,
        apiUrl: `https://api.waqi.info/map/bounds/?latlng=${australiaBounds}&token=${config.waqiApi.apiToken}`,
        severityBandFilter: {
          minimumSeverityBands: [
            HazardSeverityBand.action,
            HazardSeverityBand.critical,
          ],
        },
        parseFunction: async (responseData: any) => {
          if (!responseData.data || responseData.data.length === 0) {
            console.log("No WAQI data found for Australia.");
            return [];
          }
          await enrichWaqiDominantPollutants(
            responseData.data,
            config.waqiApi.apiToken,
          );

          const airQualityAlertCategory = availableCategories.find(
            (cat) => cat.id === "airQualityAlert",
          );
          if (!airQualityAlertCategory) {
            console.log(
              "Air Quality Alert category not found, skipping WAQI hazards.",
            );
            return [];
          }

          return parseWAQIToHazards({
            data: responseData.data,
            category: airQualityAlertCategory,
          });
        },
      },
      {
        id: ExternalSourceId.openMeteo,
        apiUrls: australiaLocations.map((location) => {
          const apiUrl =
            "https://air-quality-api.open-meteo.com/v1/air-quality";
          const params = new URLSearchParams({
            latitude: location.lat.toString(),
            longitude: location.lon.toString(),
            current:
              "uv_index,birch_pollen,grass_pollen,olive_pollen,ragweed_pollen",
            timezone: "auto",
          });
          return `${apiUrl}?${params.toString()}`;
        }),
        severityBandFilter: {
          minimumSeverityBands: [
            HazardSeverityBand.monitor,
            HazardSeverityBand.action,
            HazardSeverityBand.critical,
          ],
        },
        parseFunction: (responseData: any) => {
          const pollenCategory = availableCategories.find(
            (cat: HazardCategory) => cat.id === SubCategoryId.pollen,
          );
          const uvCategory = availableCategories.find(
            (cat: HazardCategory) => cat.id === SubCategoryId.uvAlert,
          );
          if (!pollenCategory || !uvCategory) {
            console.log(
              "Pollen or UV Index category not found, skipping Open-Meteo hazards.",
            );
            return [];
          }

          return parseUVIndexAndPollenToHazards({
            data: responseData,
            uvCategory,
            pollenCategory,
          });
        },
      },
      {
        id: ExternalSourceId.waDfes,
        apiUrl: "https://api.emergency.wa.gov.au/v1/rss/warnings",
        parseFunction: () =>
          parseWAWarningsToHazards({
            url: "https://api.emergency.wa.gov.au/v1/rss/warnings",
            availableCategories,
          }),
      },
      {
        id: ExternalSourceId.waDfes,
        apiUrl: "https://api.emergency.wa.gov.au/v1/rss/incidents",
        parseFunction: () =>
          parseWAIncidentsToHazards({
            url: "https://api.emergency.wa.gov.au/v1/rss/incidents",
            availableCategories,
          }),
      },
      {
        id: ExternalSourceId.nswSes,
        apiUrl:
          "https://hazardwatch.gov.au/feed/v1/nswses-cap-au-active-warnings.atom.xml",
        parseFunction: () =>
          parseSESToHazards({
            url: "https://hazardwatch.gov.au/feed/v1/nswses-cap-au-active-warnings.atom.xml",
            availableCategories,
          }),
      },
      {
        id: ExternalSourceId.earthquakeUsgs,
        apiUrl:
          "https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/all_hour.geojson",
        parseFunction: (responseData: any) => {
          const earthquakeCategory = availableCategories.find(
            (cat) => cat.id === SubCategoryId.earthquake,
          );
          if (!earthquakeCategory) {
            console.log(
              "Earthquake category not found, skipping USGS Earthquake hazards.",
            );
            return [];
          }

          return parseUSGSEarthquakeToHazards({
            data: responseData,
            earthquakeCategory,
          });
        },
      },
      // QLD Traffic requires QLD_TRAFFIC_API_KEY; without it the source is
      // skipped entirely rather than calling out with a bad URL.
      ...(config.qldTrafficApi.apiKey
        ? [
            {
              id: ExternalSourceId.qldTraffic,
              apiUrl: `https://api.qldtraffic.qld.gov.au/v2/events?apikey=${config.qldTrafficApi.apiKey}`,
              parseFunction: (responseData: any) =>
                parseQLDTrafficToHazards({
                  data: responseData,
                  availableCategories,
                }),
            },
          ]
        : []),
      {
        id: ExternalSourceId.qldPark,
        apiUrl: "https://parks.qld.gov.au/xml/rss/parkalerts.xml",
        parseFunction: () =>
          parseQLDParkToHazards({
            url: "https://parks.qld.gov.au/xml/rss/parkalerts.xml",
            availableCategories,
          }),
      },
    ].filter((sourceConfig) =>
      sourceIds && sourceIds.length > 0
        ? sourceIds.includes(sourceConfig.id)
        : true,
    );

    // Step 1: Fetch all hazards from all sources simultaneously
    console.log(
      `---------------------------------------> Fetching hazards from ${externalSources.length} sources...`,
    );

    const allHazardData = await Promise.all(
      externalSources.map(async (externalSource) => {
        try {
          const hazards = await fetchHazardsFromSource(externalSource);

          console.log(
            `---------------------------------------> Fetched ${hazards.length} hazards from ${externalSource.id}`,
          );
          return hazards;
        } catch (error) {
          console.error(`Error fetching from ${externalSource.id}:`, error);
          return [];
        }
      }),
    ).then((results) => results.flat());

    console.log(
      `---------------------------------------> Total hazards fetched from all sources: ${allHazardData.length}`,
    );

    if (allHazardData.length === 0) {
      console.log(
        "---------------------------------------> No hazards to process",
      );
      return [];
    }

    // // Step 2: Process all hazards together with summarizeAndPostHazards
    const severityBandFilters = new Map<
      ExternalSourceId,
      HazardSeverityBand[]
    >();
    externalSources.forEach((source) => {
      if (source.severityBandFilter) {
        severityBandFilters.set(
          source.id,
          source.severityBandFilter.minimumSeverityBands,
        );
      }
    });

    const createdHazards = await summarizeAndPostHazards({
      hazardDatas: allHazardData,
      syncOption,
      severityBandFilters,
    });

    console.log(
      `---------------------------------------> Successfully processed ${
        createdHazards.length
      } total hazards from all sources. Geocoding cache size: ${getGeocodingCacheSize()}`,
    );
    return createdHazards;
  } catch (error) {
    console.error("Error during hazard sync from different sources:", error);
    return [];
  }
};

/**
 * Summarizes and posts hazards to the database.
 * Sends notifications for newly created hazards.
 *
 * Race condition (concurrent webhooks with same hazard): When multiple requests
 * try to create the same hazard, we use create-then-update-on-conflict (P2002).
 * Only the request that actually inserts the row sends notifications; the
 * other(s) update the row and skip notifications to avoid duplicates.
 *
 * @param hazardDatas Array of hazard data to be summarized and posted.
 * @param syncOption The sync option to use for existing hazards.
 * @param severityBandFilters Map of source IDs to their severity band filter configurations.
 * @param calledFromWebhook Optional flag to indicate if called from webhook for enhanced logging.
 * @returns Array of created Hazard objects.
 */
export const summarizeAndPostHazards = async ({
  hazardDatas,
  syncOption,
  severityBandFilters,
  calledFromWebhook = false,
}: {
  hazardDatas: HazardDataWithRelations[];
  syncOption: SyncHazardsFromExternalSourceOption;
  severityBandFilters: Map<ExternalSourceId, HazardSeverityBand[]>;
  calledFromWebhook?: boolean;
}): Promise<Hazard[]> => {
  try {
    console.log(
      `---------------------------------------> Processing ${hazardDatas.length} hazards with rate limiting...`,
    );

    // Step 1: Check for existing hazards and prepare for geocoding based on sync option
    const hazardsToProcess: Array<{
      hazardData: HazardDataWithRelations;
      isUpdate: boolean;
    }> = [];

    const priorSourceDetails = new Map<string, unknown>();
    const currencyById = new Map<string, Currency>();
    let expiredVicIncident = false;
    let otherCategory: HazardCategory | null | undefined;
    let templateRelease: TemplateRelease | null = null;
    try { templateRelease = (await getTemplateRegistry()).published; }
    catch (error) { console.error("Template registry unavailable; continuing existing source classification.", error); }
    for (const hazardData of hazardDatas) {
      if (!hazardData.id) continue;
      if(templateRelease&&hazardData.source&&!(hazardData.category?.id==='airQualityAlert' && hazardData.source.id==='waqi')){
        const resolved=resolveTemplate(templateRelease.pack,{country:templateCountry(hazardData.jurisdictionCountry,hazardData.source),sourceId:hazardData.source.id});
        hazardData.severityBand=chooseTemplateBand(resolved.settings,{isAws:hazardData.isAwsCompliant??false,severity:hazardData.severity??null,nativeLevel:hazardData.nativeWarningLevel??null,sourceLifecycle:hazardData.sourceLifecycle,description:hazardData.description,fallback:hazardData.severityBand??HazardSeverityBand.info}).band;
      }

      try {
        hazardData.sourceContentHash = hazardContentHash({
          ...(hazardData.sourceLifecycle?{sourceLifecycle:hazardData.sourceLifecycle}:{}),
          title: hazardData.title, description: hazardData.description,
          instructions: hazardData.sourceInstructionBlocks ?? [],
          nativeLevel: hazardData.nativeWarningLevel ?? null,
          country: hazardData.jurisdictionCountry ?? null,
          severity: hazardData.severity ?? null, band: hazardData.severityBand ?? null,
          occurredAt: hazardData.occurredAt ?? null, expiresAt: hazardData.expiresAt ?? null,
          locationName: hazardData.locationName ?? null,
          latitude: hazardData.latitude ?? null, longitude: hazardData.longitude ?? null,
          templateVersion: templateRelease?.version ?? 0,
        });
        // Owner, 8 Dec 2026: "Advice:Bushfire" is stored as "Advice:
        // Bushfire". Done after the content hash so existing alerts are not
        // treated as changed (no extra follow pushes).
        if (hazardData.title) hazardData.title = tidyTitleSpacing(hazardData.title);
        const existing = await prisma.hazard.findUnique({
          where: { id: hazardData.id },
        });

        // A resolution is an update to an existing incident, never a new
        // alert. Consume it before filters, geocoding, AI and notifications.
        if (hazardData.source?.id === ExternalSourceId.viceFire &&
            hazardData.sourceLifecycle === "resolved") {
          const now = new Date();
          if (existing?.sourceId === ExternalSourceId.viceFire &&
              (!existing.expiresAt || existing.expiresAt > now)) {
            await prisma.hazard.update({where: {id: existing.id}, data: {expiresAt: now}});
            expiredVicIncident = true;
          }
          continue;
        }

        if (existing && existing.sourceId === hazardData.source?.id) priorSourceDetails.set(hazardData.id, existing.contentDetails);

        // Wrong icon guard (owner, 17 November 2026): a closure or notice
        // never takes a hazard category from words in its body.
        if (hazardData.category) {
          if (otherCategory === undefined) {
            // A failed lookup only switches the guard off for this run; it
            // never stops an alert being read.
            otherCategory = await Promise.resolve()
              .then(() => prisma.hazardCategory.findUnique({
                where: { id: "other" },
                include: { parent: true },
              }))
              .catch(() => null);
          }
          hazardData.category = guardNonWarningCategory({
            title: hazardData.title ?? "",
            category: hazardData.category,
            isAwsCompliant: hazardData.isAwsCompliant ?? false,
            headlineNamesCategory: (category, title) => {
              const text = title.toLowerCase();
              return [category.name, ...(category.keywords ?? [])]
                .filter(Boolean)
                .some((word) => text.includes(word.toLowerCase()));
            },
            fallback: (otherCategory ?? null) as typeof hazardData.category | null,
          });
        }

        // Old and outdated guard (owner, 17 November 2026; ruling T10): the
        // clock is the agency's own time, and an alert the agency has not
        // changed for three days is removed, even while a feed keeps
        // republishing it.
        const sameSourceRecord = existing && existing.sourceId === hazardData.source?.id ? existing : null;
        const currency = alertCurrency({
          title: hazardData.title ?? "",
          description: hazardData.description ?? "",
          nativeLevel: hazardData.nativeWarningLevel ?? null,
          sourceId: hazardData.source?.id ?? null,
          occurredAt: hazardData.occurredAt ? new Date(hazardData.occurredAt) : null,
          existing: sameSourceRecord,
          now: new Date(),
        });
        currencyById.set(hazardData.id, currency);
        if (currency.staleAt.getTime() <= Date.now()) {
          if (existing && (!existing.expiresAt || existing.expiresAt.getTime() > Date.now())) {
            await prisma.hazard.update({
              where: { id: existing.id },
              data: { expiresAt: currency.staleAt },
            });
            console.log(
              `[${hazardData.source?.id}] Not changed by the agency since ${currency.changedAt.toISOString()}, removing:`,
              hazardData.title,
            );
          } else {
            console.log(
              `[${hazardData.source?.id}] Skipping outdated alert (agency time ${currency.changedAt.toISOString()}):`,
              hazardData.title,
            );
          }
          continue;
        }

        // Check if this source has severity band filtering configured
        const sourceId = hazardData.source?.id as ExternalSourceId;
        const minimumSeverityBands = sourceId
          ? severityBandFilters.get(sourceId)
          : undefined;
        const hasSeverityFilter = minimumSeverityBands !== undefined;
        const currentSeverityBand =
          hazardData.severityBand || HazardSeverityBand.info;

        // Apply severity filter logic
        if (hasSeverityFilter && !isAlwaysOnOfficialWarning(hazardData)) {
          const meetsMinimumSeverity =
            minimumSeverityBands.includes(currentSeverityBand);

          // Skip new hazards that don't meet minimum severity
          if (!existing && !meetsMinimumSeverity) {
            console.log(
              `[${hazardData.source?.id}] Skipping hazard with severity ${currentSeverityBand} (below minimum):`,
              hazardData.title,
            );
            continue;
          }

          // Expire existing hazards if they drop below minimum severity
          if (existing && !meetsMinimumSeverity) {
            if (currentSeverityBand === existing.severityBand) {
              console.log(
                `[${hazardData.source?.id}] Skipping hazard with severity ${currentSeverityBand} (below minimum):`,
                hazardData.title,
              );
              continue;
            }

            console.log(
              `[${hazardData.source?.id}] Hazard severity downgraded to ${currentSeverityBand}, expiring:`,
              hazardData.title,
            );
            await prisma.hazard.update({
              where: { id: existing.id },
              data: {
                expiresAt: new Date(Date.now() - 1000), // Set to 1 second in the past
                description: hazardData.description,
                severityBand: currentSeverityBand,
              },
            });
            continue;
          }
        }

        // Handle existing hazards based on sync option
        if (existing) {
          if (
            syncOption === SyncHazardsFromExternalSourceOption.ignoreExisting
          ) {
            if (existing.sourceContentHash === hazardData.sourceContentHash) {
              console.log(
                `${
                  hasSeverityFilter ? `[${hazardData.source?.id}] ` : ""
                }Hazard already exists, ignoring:`,
                hazardData.title,
              );
              continue;
            }

            if (calledFromWebhook) {
              console.log(
                `${
                  hasSeverityFilter ? `[${hazardData.source?.id}] ` : ""
                }[Webhook] Hazard content changed, updating:`,
                hazardData.title,
              );
              console.log("---> Old description:", existing.description);
              console.log("---> New description:", hazardData.description);
            } else {
              console.log(
                `${
                  hasSeverityFilter ? `[${hazardData.source?.id}] ` : ""
                }Hazard content changed, updating:`,
                hazardData.title,
              );
            }

            hazardsToProcess.push({
              hazardData,
              isUpdate: true,
            });
          } else if (
            syncOption === SyncHazardsFromExternalSourceOption.deleteExisting
          ) {
            console.log(
              `${
                hasSeverityFilter ? `[${hazardData.source?.id}] ` : ""
              }Deleting existing hazard to recreate:`,
              hazardData.title,
            );
            await prisma.hazard.delete({
              where: { id: hazardData.id },
            });
            hazardsToProcess.push({
              hazardData,
              isUpdate: false,
            });
          } else if (
            syncOption === SyncHazardsFromExternalSourceOption.replaceExisting
          ) {
            console.log(
              `${
                hasSeverityFilter ? `[${hazardData.source?.id}] ` : ""
              }Replacing existing hazard:`,
              hazardData.title,
            );
            hazardsToProcess.push({
              hazardData,
              isUpdate: true,
            });
          }
        } else {
          // New hazard - add to processing list
          console.log(
            `${
              hasSeverityFilter
                ? `[${hazardData.source?.id}] Creating new hazard with severity ${currentSeverityBand}:`
                : "Creating new hazard:"
            }`,
            hazardData.title,
          );
          hazardsToProcess.push({
            hazardData,
            isUpdate: false,
          });
        }
      } catch (error) {
        console.log("Error checking existing hazard:", error);
      }
    }

    if (expiredVicIncident) await invalidateHazardListCaches();
    if (hazardsToProcess.length === 0) {
      return [];
    }

    // Step 2: Geocode hazards sequentially to avoid overloading geocoding service
    const geocodedHazards: Array<{
      hazardData: HazardDataWithRelations;
      isUpdate: boolean;
    }> = [];

    for (const { hazardData, isUpdate } of hazardsToProcess) {
      try {
        const populatedHazard = await populateHazardWithGeocoding(hazardData);

        if (!populatedHazard.latitude || !populatedHazard.longitude) {
          console.log(
            "Hazard missing coordinates after geocoding, skipping:",
            populatedHazard.title,
          );
          continue;
        }

        geocodedHazards.push({
          hazardData: populatedHazard,
          isUpdate,
        });
      } catch (error) {
        console.log("Error during geocoding:", error);
      }
    }

    if (geocodedHazards.length === 0) {
      console.log("No hazards left after geocoding");
      return [];
    }

    // Step 3: Process each hazard individually (summarize -> post) with rate limiting
    const createdHazards = await processBatchWithRateLimit(
      geocodedHazards,
      async ({ hazardData, isUpdate }) => {
        try {
          // Colliding-ID sources alternate a row between a handful of contents
          // and pollers re-send unchanged feeds, so notify per (id, content)
          // rather than per update.
          const notifiedHash = hazardContentHash({
            id: hazardData.id,
            title: hazardData.title,
            description: hazardData.description,
            // A level change on the same id is an escalation, not a
            // re-send: it must be allowed to push again.
            severity: hazardData.severity ?? null,
            severityBand: hazardData.severityBand ?? null,
            isAwsCompliant: hazardData.isAwsCompliant ?? false,
            sourceInstructions: hazardData.sourceInstructionBlocks ?? [],
            nativeWarningLevel: hazardData.nativeWarningLevel ?? null,
          });
          const alreadyNotified = isUpdate
            ? await wasContentNotified(notifiedHash)
            : false;

          // Summarize the hazard with AI.  If the AI call fails (service
          // down, model error, malformed response) fall back to the raw source
          // data so the hazard is still created and users are still alerted.
          // R-03: previously a summarisation failure threw, the outer catch
          // returned null, and the hazard was silently dropped.
          let summarized: Awaited<ReturnType<typeof summarizeHazard>>;
          let extraction: { extractionMethod: string; extractionRef: string };
          const traceExtraction = (aiCalls: number, failed = false) => describeExtraction({
            aiCalls, failed, sourceId: hazardData.source?.id ?? null, templateVersion: templateRelease?.version ?? null,
            templateFirstSourceIds: TEMPLATE_FIRST_SOURCE_IDS, fixedTemplateSourceIds: FIXED_TEMPLATE_SOURCE_IDS,
          });
          try {
            const tracked = await withAiTracking(() => summarizeHazard({
              templateRelease,
              jurisdictionCountry:hazardData.jurisdictionCountry,
              nativeWarningLevel:hazardData.nativeWarningLevel,
              sourceActions: hazardData.sourceInstructionBlocks ?? [],
              useDummy: false,
              title: hazardData.title,
              description: hazardData.description,
              locationName: hazardData.locationName,
              category: hazardData.category!,
              source: hazardData.source!,
              isAwsCompliant: hazardData.isAwsCompliant ?? false,
              severityBand: hazardData.severityBand || HazardSeverityBand.info,
            }));
            summarized = tracked.result;
            extraction = traceExtraction(tracked.aiCalls);
          } catch (aiError) {
            extraction = traceExtraction(0, true);
            console.error(
              `AI summarisation failed for "${hazardData.title}", using raw source data:`,
              aiError,
            );
            // Mirror what summarizeHazard returns for useDummy: true —
            // pass the original text through without AI enrichment.
            summarized = {
              title: hazardData.title,
              summary: hazardData.description,
              callsToAction: Array.isArray(hazardData.callsToAction) ? hazardData.callsToAction : [],
              confidence: "low" as const,
            };
            if (templateRelease && hazardData.source && hazardData.category) {
              const country = templateCountry(hazardData.jurisdictionCountry, hazardData.source);
              const band = hazardData.severityBand ?? HazardSeverityBand.info;
              const {settings} = resolveTemplate(templateRelease.pack, {country, sourceId: hazardData.source.id});
              const sourceActions = hazardData.sourceInstructionBlocks ?? [];
              const sourceText = [hazardData.title, hazardData.description, hazardData.nativeWarningLevel ?? '', ...sourceActions].filter(Boolean).join('\n\n');
              const fallback = agencyExtractionFallback({sourceText, sourceTitle: hazardData.title, sourceDescription: hazardData.description, sourceActions, nativeWarningLevel: hazardData.nativeWarningLevel, agency: hazardData.source.name, allowAgencyNumbers: settings.allowAgencyNumbers, templateVersion: templateRelease.version, ...selectLibraryGuidance(templateRelease.pack, {categoryId: hazardData.category.id, parentCategoryId: hazardData.category.parentId, country, region: templateRegion(hazardData.source), band})});
              summarized = {...fallback, contentDetails: {...fallback.contentDetails, presentation: {band, bandColor: settings.bandColors[band], iconCategoryId: hazardData.isAwsCompliant ? hazardData.category.id : (settings.iconCategoryId ?? hazardData.category.id), agencyArtwork: hazardData.isAwsCompliant ?? false}}};
            }
          }

          // Calculate confidence score for ingested hazard (official source)
          let confidenceScore = 75; // Default high score for official sources
          try {
            const hazardForCalculation: HazardForConfidenceCalculation = {
              severity: hazardData.severity || HazardSeverity.unknown,
              aiConfidence: summarized.confidence,
              upvoteCount: 0,
              downvoteCount: 0,
              createdAt: new Date(),
              reportedBy: null, // Official sources don't have reporters
            };

            confidenceScore = calculateConfidenceScore(hazardForCalculation);
          } catch (error) {
            console.error(
              "Error calculating confidence score for ingested hazard:",
              error,
            );
            confidenceScore = 75; // Fallback for official sources
          }

          let expiresAt = hazardData.expiresAt;
          if (!expiresAt) {
            // If no expiry provided, set based on severity
            expiresAt = getHazardExpiryDateFromSeverity(
              hazardData.severity || HazardSeverity.unknown,
            );
          }
          // Never later than three days after the agency's last change.
          const currency = currencyById.get(hazardData.id!);
          if (currency) expiresAt = boundedExpiry(expiresAt ? new Date(expiresAt) : null, currency);
          const withCurrency = (details: unknown): Prisma.InputJsonObject | typeof Prisma.DbNull =>
            currency && details && typeof details === "object" && !Array.isArray(details)
              ? ({
                  ...(details as Record<string, unknown>),
                  sourceChangedAt: currency.changedAt.toISOString(),
                  ...(currency.statedAt ? { agencyIssuedAt: currency.statedAt.toISOString() } : {}),
                } as Prisma.InputJsonObject)
              : (details as Prisma.InputJsonObject | typeof Prisma.DbNull);

          // Prepare the hazard data with AI summary
          const finalHazardData: HazardDataWithRelations = {
            ...hazardData,
            // The time shown is the agency's own issue time when it states
            // one, never a feed's republish date.
            ...(currency ? { occurredAt: currency.shownAt } : {}),
            title: summarized.title || hazardData.title,
            aiSummary: templateRelease?summarized.summary:(hazardData.aiSummary || summarized.summary),
            contentDetails: withCurrency(hazardData.source?.id === 'waDfes' ? withSourceHistory(
              (summarized.contentDetails ?? {}) as unknown as Record<string, unknown>,
              priorSourceDetails.get(hazardData.id!),
              {sourceId:hazardData.source!.id,eventId:hazardData.id!,title:hazardData.title,
                description:hazardData.description,nativeLevel:hazardData.nativeWarningLevel ?? null,
                channel:hazardData.isAwsCompliant || hazardData.nativeWarningLevel ? 'warning' : 'incident',
                instructions:hazardData.sourceInstructionBlocks ?? []},
              new Date(),
            ) as unknown as Prisma.InputJsonObject : summarized.contentDetails ?? Prisma.DbNull),
            aiConfidence: summarized.confidence,
            extractionMethod: extraction.extractionMethod,
            extractionRef: extraction.extractionRef,
            callsToAction: templateRelease?summarized.callsToAction:Array.isArray(hazardData.callsToAction)
              ? hazardData.callsToAction
              : Array.isArray(summarized.callsToAction)
                ? summarized.callsToAction
                : [],
            reviewStatus: HazardReviewStatus.accepted,
            reviewedAt: new Date(),
            confidenceScore,
            confidenceScoreCalculatedAt: new Date(),
            ...(expiresAt && { expiresAt }),
          };

          // Immediately post the hazard after summarization
          if (!finalHazardData.id) {
            console.log("Hazard missing ID, skipping:", finalHazardData.title);
            return null;
          }

          const createInput =
            convertHazardDataWithRelationsToCreateInput(finalHazardData);
          let createdHazard: Hazard;
          /** True only when we inserted a new row. False when we updated (e.g. lost race to another request). */
          let actuallyCreated: boolean;

          if (
            syncOption === SyncHazardsFromExternalSourceOption.deleteExisting &&
            !isUpdate
          ) {
            // For deleteExisting option, when isUpdate is false, it means we deleted the existing record
            // so we should create a new one
            try {
              createdHazard = await prisma.hazard.create({
                data: createInput,
                include: buildHazardInclude(),
              });
              actuallyCreated = true;
            } catch (createError: unknown) {
              if (
                createError &&
                typeof createError === "object" &&
                "code" in createError &&
                (createError as { code: string }).code === "P2002"
              ) {
                // Another request created this hazard first (race condition) – update and do not notify
                createdHazard = await prisma.hazard.update({
                  where: { id: finalHazardData.id },
                  data: createInput,
                  include: buildHazardInclude(),
                });
                actuallyCreated = false;
                console.log(
                  "[Race condition] Hazard already created by another request, updated without re-notifying:",
                  finalHazardData.title,
                );
              } else {
                throw createError;
              }
            }
          } else if (!isUpdate) {
            // New hazard: try create first so only one request sends notifications
            try {
              createdHazard = await prisma.hazard.create({
                data: createInput,
                include: buildHazardInclude(),
              });
              actuallyCreated = true;
            } catch (createError: unknown) {
              if (
                createError &&
                typeof createError === "object" &&
                "code" in createError &&
                (createError as { code: string }).code === "P2002"
              ) {
                // Another request created this hazard first (race condition) – update and do not notify
                createdHazard = await prisma.hazard.update({
                  where: { id: finalHazardData.id },
                  data: createInput,
                  include: buildHazardInclude(),
                });
                actuallyCreated = false;
                console.log(
                  "[Race condition] Hazard already created by another request, updated without re-notifying:",
                  finalHazardData.title,
                );
              } else {
                throw createError;
              }
            }
          } else {
            // Updating an existing hazard (replaceExisting or content change)
            createdHazard = await prisma.hazard.upsert({
              where: { id: finalHazardData.id },
              create: createInput,
              update: createInput,
              include: buildHazardInclude(),
            });
            actuallyCreated = false;
          }

          console.log(
            `${actuallyCreated ? "Created" : "Updated"} hazard:`,
            finalHazardData.title,
          );

          // Send "new hazard" notifications when we created the row or did a genuine update.
          // When we lost a race (P2002), we only updated – skip to avoid duplicate notifications.
          // Updates whose content already triggered a notification stay silent.
          if (actuallyCreated || (isUpdate && !alreadyNotified)) {
            sendPushNotificationAboutNewHazard(createdHazard);
            sendSocketEventAboutHazardToSubscribers({
              hazard: createdHazard,
              socketEvent: SocketEvent.newHazard,
            });
            // Alert family circles with members or saved places nearby.
            // Only on genuine creation — updates would re-notify circles.
            if (actuallyCreated) {
              notifyFamiliesAboutNewHazard(createdHazard);
            }
            await markContentNotified(notifiedHash);
          }

          return createdHazard;
        } catch (error) {
          console.error(
            `Error processing hazard "${hazardData.title}":`,
            error,
          );
          return null;
        }
      },
      25, // Process 25 at a time
      2000, // Wait 2 seconds between batches
    );

    // Filter out null results to get the final list of created hazards
    const validCreatedHazards = createdHazards.filter(
      (h): h is NonNullable<typeof h> => h !== null,
    );

    console.log(`Successfully processed ${validCreatedHazards.length} hazards`);

    if (validCreatedHazards.length > 0) {
      await invalidateHazardListCaches();
    }

    return validCreatedHazards;
  } catch (error) {
    console.error("Error during hazard summarization and posting:", error);
    return [];
  }
};

/**
 * Generic helper function to fetch hazards from an external source.
 * Handles common patterns: upsert source, fetch data, parse, and map with IDs.
 */
const fetchHazardsFromSource = async <T = any>(
  externalSource: ExternalSource,
): Promise<HazardDataWithRelations[]> => {
  const {
    id: sourceId,
    apiUrl,
    apiUrls,
    fetchOptions,
    parseFunction,
    preCheck,
  } = externalSource;

  try {
    // Run pre-check if provided
    if (preCheck) {
      const checkResult = await preCheck();
      if (typeof checkResult === "object" && checkResult.skip) {
        if (checkResult.message) {
          console.warn(checkResult.message);
        }
        return [];
      }
    }

    // Ensure the source exists before creating hazards
    const source = await prisma.hazardSource.findUnique({
      where: { id: sourceId },
    });
    if (!source) {
      throw new Error(
        `Hazard source with ID ${sourceId} not found in database.`,
      );
    }

    // A source an admin has suspended or retired in the registry is not
    // ingested. Sources with no registry status are treated as active.
    if (
      source.lifecycleStatus === "suspended" ||
      source.lifecycleStatus === "retired" ||
      // A draft source has its pipeline built but its licence is not yet
      // confirmed, so nothing is ingested (owner, 16 Nov 2026).
      (source.lifecycleStatus as string) === "draft"
    ) {
      console.warn(
        `Skipping ${sourceId}: lifecycle status is ${source.lifecycleStatus}.`,
      );
      return [];
    }

    // Handle single URL
    if (apiUrl) {
      // Check if parseFunction is async (RSS feeds)
      if (parseFunction.length === 0) {
        const hazards = await (
          parseFunction as () => Promise<HazardDataWithRelations[]>
        )();
        await recordSourceFetchResult(sourceId, {
          ok: true,
          hazardCount: hazards.length,
        });
        return hazards.map((hazard) => ({
          ...hazard,
          source: source,
          id: hazard.id || generateHazardId(hazard),
        }));
      }

      // Standard JSON API fetching. Bound the request so one hung external
      // feed can't stall the whole scheduled sync (Node fetch has no default).
      const response = await fetch(apiUrl, {
        ...fetchOptions,
        signal: AbortSignal.timeout(20000),
      });
      if (!response.ok) {
        throw new Error(
          `Failed to fetch ${sourceId} data: ${response.statusText}`,
        );
      }

      const data = await response.json();
      // Awaited: a parser may be async (WAQI reads station feeds first).
      const hazards = await (
        parseFunction as (
          data: T,
        ) => HazardDataWithRelations[] | Promise<HazardDataWithRelations[]>
      )(data);
      await recordSourceFetchResult(sourceId, {
        ok: true,
        hazardCount: hazards.length,
      });

      return hazards.map((hazard) => ({
        ...hazard,
        source: source,
        id: hazard.id || generateHazardId(hazard),
      }));
    }

    // Handle multiple URLs
    if (apiUrls && apiUrls.length > 0) {
      let failedUrls = 0;
      let lastUrlError = "";
      const hazardsPromises = apiUrls.map(async (singleUrl) => {
        try {
          const response = await fetch(singleUrl, {
            ...fetchOptions,
            signal: AbortSignal.timeout(20000),
          });
          if (!response.ok) {
            throw new Error(
              `Failed to fetch ${sourceId} data from ${singleUrl}: ${response.statusText}`,
            );
          }

          const data = await response.json();
          const hazards = await (
            parseFunction as (
              data: T,
              source?: any,
            ) => HazardDataWithRelations[] | Promise<HazardDataWithRelations[]>
          )(data, source);

          return hazards.map((hazard) => ({
            ...hazard,
            source: source,
            id: hazard.id || generateHazardId(hazard),
          }));
        } catch (error) {
          console.error(`Error fetching ${sourceId} from ${singleUrl}:`, error);
          failedUrls += 1;
          lastUrlError = error instanceof Error ? error.message : String(error);
          return [];
        }
      });

      const hazardsArrays = await Promise.all(hazardsPromises);
      const allHazards = hazardsArrays.flat();
      // Failing only when every feed failed; one bad feed of several is
      // reported as healthy so a partial outage does not hide the source.
      await recordSourceFetchResult(
        sourceId,
        failedUrls === apiUrls.length
          ? { ok: false, error: lastUrlError }
          : { ok: true, hazardCount: allHazards.length },
      );
      return allHazards;
    }

    return [];
  } catch (error) {
    console.error(`Error fetching ${sourceId} data:`, error);
    await recordSourceFetchResult(sourceId, {
      ok: false,
      error: error instanceof Error ? error.message : String(error),
    });
    return [];
  }
};

/**
 * Generates a deterministic hash for a hazard-like object.
 * Only uses stable fields (exclude timestamps, etc.)
 */
export const generateHazardId = (obj: HazardDataWithRelations): string => {
  // Create a stable copy with selected identifying fields
  const data = {
    title: obj.title,
    description: obj.description,
    latitude: obj.latitude,
    longitude: obj.longitude,
    severity: obj.severity,
  };

  // Convert to string and hash
  const str = JSON.stringify(data);
  return crypto.createHash("sha256").update(str).digest("hex").slice(0, 16);
};

/**
 * Extracts location names from a given text using AI.
 *
 * The AI analyzes the text and returns a list of region, district, area, or state names mentioned.
 * Results are cached to avoid redundant API calls for the same text.
 */
export const getLocationsFromText = async (text: string): Promise<string[]> => {
  // Clean up expired cache entries
  cleanupLocationExtractionCache();

  // Generate cache key from text
  const cacheKey = crypto.createHash("sha256").update(text).digest("hex");

  // Check cache first
  const cached = getCachedLocationExtraction(cacheKey);
  if (cached) {
    return cached.locations;
  }

  const { extractLocationPromptId } = await getAIPromptConfiguration();
  const { content: promptContent, model } = await getPromptById(
    extractLocationPromptId,
  );

  const userContent = `Extract locations from this text: "${text}"`;

  const content = await executePrompt({
    model: model,
    systemPromptContent: promptContent,
    userPromptContent: userContent,
    usage: { purpose: "locations" },
  });

  try {
    const aiResponse = JSON.parse(content) as { locations: string[] };

    // Store in cache
    setCachedLocationExtraction(cacheKey, aiResponse.locations);

    return aiResponse.locations;
  } catch (parseError) {
    console.error(
      "Failed to parse AI location extraction response:",
      parseError,
    );
    throw new HttpError(
      500,
      "AI location extraction failed: Invalid response format",
    );
  }
};
