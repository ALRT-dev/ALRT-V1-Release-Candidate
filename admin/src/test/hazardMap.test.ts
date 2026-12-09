import { describe, expect, it, vi } from "vitest";
import { bandColour, hasPosition, loadAllCurrentHazards } from "../lib/hazardMap";
import type { AdminHazard } from "../api/types";

const hazard = (over: Partial<AdminHazard>): AdminHazard =>
  ({ id: "h", title: "t", latitude: -31.9, longitude: 115.8, severityBand: "monitor", ...over }) as AdminHazard;

describe("hazard map helpers", () => {
  it("colours each level like the app and falls back to grey", () => {
    expect(bandColour("critical")).toBe("#C8102E");
    expect(bandColour("action")).toBe("#E8622A");
    expect(bandColour(undefined)).toBe("#8E8E93");
  });

  it("only places alerts with a real position", () => {
    expect(hasPosition(hazard({}))).toBe(true);
    expect(hasPosition(hazard({ latitude: null }))).toBe(false);
    expect(hasPosition(hazard({ latitude: 0, longitude: 0 }))).toBe(false);
  });

  it("pages through current, accepted alerts until a short page", async () => {
    const full = Array.from({ length: 100 }, (_, i) => hazard({ id: `a${i}` }));
    const fetchPage = vi
      .fn()
      .mockResolvedValueOnce(full)
      .mockResolvedValueOnce([hazard({ id: "last" })]);
    const result = await loadAllCurrentHazards({ userReported: false }, fetchPage);
    expect(result.hazards).toHaveLength(101);
    expect(result.truncated).toBe(false);
    expect(fetchPage).toHaveBeenNthCalledWith(1, { reviewStatus: "accepted", userReported: false, page: 1, pageSize: 100 });
    expect(fetchPage).toHaveBeenNthCalledWith(2, expect.objectContaining({ page: 2 }));
  });
});
