import { listHazards } from "../api/resources";
import type { AdminHazard, HazardSeverityBand } from "../api/types";

/** Level colours, the same as the app: grey, yellow, orange, red. */
export const BAND_COLOURS: Record<HazardSeverityBand, string> = {
  info: "#8E8E93",
  monitor: "#E5B800",
  action: "#E8622A",
  critical: "#C8102E",
};

export const BAND_LABELS: Record<HazardSeverityBand, string> = {
  info: "Info",
  monitor: "Monitor / Advice",
  action: "Action / Watch and Act",
  critical: "Critical / Emergency Warning",
};

export const BAND_ORDER: HazardSeverityBand[] = ["info", "monitor", "action", "critical"];

export const bandColour = (band: HazardSeverityBand | null | undefined): string =>
  (band && BAND_COLOURS[band]) ?? BAND_COLOURS.info;

/** Alerts that can go on a map (they have a real position). */
export const hasPosition = (h: AdminHazard): boolean =>
  typeof h.latitude === "number" &&
  typeof h.longitude === "number" &&
  Number.isFinite(h.latitude) &&
  Number.isFinite(h.longitude) &&
  !(h.latitude === 0 && h.longitude === 0);

const PAGE_SIZE = 100; // the server's maximum
const MAX_PAGES = 30; // up to 3,000 alerts on the map

/**
 * Every current alert the server would list (accepted, not expired), page by
 * page until a short page comes back. `fetchPage` is injectable for tests.
 */
export const loadAllCurrentHazards = async (
  options: { userReported?: boolean } = {},
  fetchPage: typeof listHazards = listHazards,
): Promise<{ hazards: AdminHazard[]; truncated: boolean }> => {
  const hazards: AdminHazard[] = [];
  for (let page = 1; page <= MAX_PAGES; page++) {
    const batch = await fetchPage({
      reviewStatus: "accepted",
      userReported: options.userReported,
      page,
      pageSize: PAGE_SIZE,
    });
    hazards.push(...batch);
    if (batch.length < PAGE_SIZE) return { hazards, truncated: false };
  }
  return { hazards, truncated: true };
};
