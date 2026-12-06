import { describe, expect, it, vi } from "vitest";
import type { HazardCategory } from "@prisma/client";

// These services are outside this parser; prevent database/geocoder startup.
vi.mock("../services/google_map.service.js", () => ({ convertAddressToLatLng: vi.fn(), convertLatLngToAddress: vi.fn() }));
vi.mock("../services/ingestion.service.js", () => ({ ExternalSourceId: { ntFireAndRescue: "ntFireAndRescue" }, getLocationsFromText: vi.fn() }));
vi.mock("../services/hazard_category.service.js", () => ({ MainCategoryId: { other: "other" } }));
import { parseNTFireAndRescueToHazards } from "../utils/ingestion.util.js";

const parent = { id: "weatherAndEnvironment", keywords: [] };
const category = (id: string, keywords: string[]) => ({ id, keywords, isFireRelated: true, parent });
const categories = [
  category("plannedBurn", ["planned burn", "prescribed burn", "burn off"]),
  category("bushfire", ["bushfire", "grass and scrub fire"]),
  category("otherFire", ["fire alarm"]),
  { id: "other", keywords: [], isFireRelated: false, parent: null },
] as unknown as (HazardCategory & { parent: HazardCategory | null })[];

const parse = (eventType: string, extra: Record<string, string> = {}) => parseNTFireAndRescueToHazards({
  availableCategories: categories,
  data: { incidents: { features: [{
    type: "Feature", geometry: { type: "Point", coordinates: [130.9, -12.5] },
    properties: { _eventtype: eventType, _location: "IRONWOOD PL, GIRRAWEEN", _status: "active", _datenotified: "2026-12-05T08:00:00+09:30", "Alert Level": "Advice", ...extra },
  }] } },
});

describe("NT incident category selection", () => {
  it.each(["Permit Burn", "PERMIT BURN", "Permit   Burn"])("maps %s to Planned Burn using an existing category catalog", (eventType) => {
    const [hazard] = parse(eventType);
    expect(hazard?.category?.id).toBe("plannedBurn");
    expect(hazard?.nativeWarningLevel).toBe("Advice");
    expect(hazard?.title).toBe(`${eventType} - IRONWOOD PL, GIRRAWEEN`);
    expect(hazard?.locationName).toBe("IRONWOOD PL, GIRRAWEEN");
  });

  it("uses the incident type ahead of unrelated hazards mentioned in public advice", () => {
    expect(parse("Permit Burn", { "Advice to the Public": "Check the bushfire updates page." })[0]?.category?.id).toBe("plannedBurn");
  });

  it.each([["Grass and Scrub Fire", "bushfire"], ["Automatic Fire Alarm", "otherFire"], ["Unknown incident", "other"]])("keeps %s distinct", (type, expected) => {
    expect(parse(type)[0]?.category?.id).toBe(expected);
  });

  it("does not label a different incident as a planned burn because its advice mentions permits", () => {
    expect(parse("Grass and Scrub Fire", { "Advice to the Public": "Check permit burn conditions before lighting fires." })[0]?.category?.id).toBe("bushfire");
  });
});
