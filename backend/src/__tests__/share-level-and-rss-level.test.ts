/**
 * Owner rulings checked here (December 2026 blocker fixes):
 *  - an agency AWS level carried in an RSS item's category (Queensland Fire)
 *    is kept as the alert's native level (9 Nov 2026);
 *  - a shared alert writes a level word only for an AWS alert, in the
 *    agency's wording; non-AWS and community alerts get no word;
 *  - the share page's link preview points at the share page itself, not at
 *    safetyalrt.com/a/{id}, which does not exist.
 */
import { describe, it, expect, vi } from "vitest";

vi.mock("@prisma/client", () => ({
  HazardReviewStatus: { accepted: "accepted" },
}));

const hazardRow: Record<string, unknown> = {};
vi.mock("../utils/prisma_client.util.js", () => ({
  default: { hazard: { findUnique: vi.fn(async () => hazardRow) } },
}));
vi.mock("../services/configuration.service.js", () => ({
  getSeverityLabels: vi.fn(async () => ({
    emergency: "Emergency Warning",
    watchAndAct: "Watch and Act",
    advice: "Advice",
    default: "Alert",
  })),
}));
vi.mock("../services/share_card.service.js", () => ({ renderShareCard: vi.fn() }));
vi.mock("../services/password_reset.service.js", () => ({
  confirmPasswordReset: vi.fn(),
  isPasswordResetTokenValid: vi.fn(),
}));
vi.mock("../utils/hazard.util.js", () => ({ withPublicCoords: (h: unknown) => h }));

import { awsLevelFromRssCategory } from "../utils/rss_warning_level.util.js";
import {
  shareLevelLabel,
  shareAlertPageController,
  formatIssuedAt,
  SHARE_LOCAL_TIME_JS,
} from "../controllers/public.controller.js";

describe("AWS level from an RSS category", () => {
  it("reads the three national levels", () => {
    expect(awsLevelFromRssCategory("Advice")).toBe("Advice");
    expect(awsLevelFromRssCategory(" watch and act ")).toBe("Watch and Act");
    expect(awsLevelFromRssCategory("Emergency Warning")).toBe("Emergency Warning");
  });
  it("ignores anything that is not an AWS level", () => {
    expect(awsLevelFromRssCategory("Going")).toBeNull();
    expect(awsLevelFromRssCategory("")).toBeNull();
    expect(awsLevelFromRssCategory(undefined)).toBeNull();
  });
});

describe("level word on a shared alert", () => {
  it("non-AWS alerts get no word", async () => {
    expect(
      await shareLevelLabel({ isAwsCompliant: false, nativeWarningLevel: null, severity: "advice" }),
    ).toBe("");
  });
  it("AWS alerts use the agency's own level", async () => {
    expect(
      await shareLevelLabel({ isAwsCompliant: true, nativeWarningLevel: "Watch and Act", severity: "advice" }),
    ).toBe("Watch and Act");
  });
  it("an AWS alert with no level outside the three gets no word", async () => {
    expect(
      await shareLevelLabel({ isAwsCompliant: true, nativeWarningLevel: null, severity: "info" }),
    ).toBe("");
  });
});

describe("share page", () => {
  let ua = "";
  const render = async (row: Record<string, unknown>, userAgent = "") => {
    ua = userAgent;
    Object.assign(hazardRow, {
      id: "nswTransport-1",
      title: "Crash Car",
      description: "Crash",
      aiSummary: "A crash on the M1.",
      severity: "advice",
      severityBand: "monitor",
      callsToAction: [],
      locationName: "Sydney",
      reviewStatus: "accepted",
      expiresAt: null,
      occurredAt: new Date("2026-12-01T00:00:00Z"),
      updatedAt: new Date("2026-12-01T00:00:00Z"),
      isAwsCompliant: false,
      nativeWarningLevel: null,
      source: { name: "Live Traffic NSW" },
      category: { name: "Crash", color: null },
      ...row,
    });
    let html = "";
    const res: any = {
      setHeader: vi.fn(),
      status: vi.fn(() => res),
      send: vi.fn((body: string) => {
        html = body;
      }),
    };
    await shareAlertPageController(
      {
        params: { id: "nswTransport-1" },
        get: (h: string) => (h === "host" ? "api-test.safetyalrt.com" : ua),
      } as any,
      res,
      vi.fn(),
    );
    return html;
  };

  it("a non-AWS alert shows no level word anywhere", async () => {
    const html = await render({});
    expect(html).not.toMatch(/ADVICE|>Advice<|Advice:/);
    expect(html).toContain("<title>Crash Car | Safety ALRT</title>");
  });

  it("an AWS alert states its level", async () => {
    const html = await render({ isAwsCompliant: true, nativeWarningLevel: "Emergency Warning", severity: "emergency" });
    expect(html).toContain("Emergency Warning: Crash Car");
  });

  it("the preview link points at this share page", async () => {
    const html = await render({});
    expect(html).toContain('og:url" content="https://api-test.safetyalrt.com/share/alert/nswTransport-1"');
    expect(html).not.toContain("safetyalrt.com/a/");
  });

  it("store links are live and the button follows the phone", async () => {
    const iphone = await render({}, "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0)");
    expect(iphone).toContain('open-cta" href="https://apps.apple.com/app/id6753893705"');
    const android = await render({}, "Mozilla/5.0 (Linux; Android 15)");
    expect(android).toContain('open-cta" href="https://play.google.com/store/apps/details?id=com.safetyalrt.alrt"');
    expect(android).not.toContain("safetyalrt.com/get");
  });

  it("does not repeat a level the agency title already starts with", async () => {
    const html = await render({
      title: "Bushfire Watch and Act - MONITOR CONDITIONS - Bodallin",
      isAwsCompliant: true,
      nativeWarningLevel: "Bushfire Watch and Act",
      severity: "watchAndAct",
    });
    expect(html).toContain("<title>Bushfire Watch and Act - MONITOR CONDITIONS - Bodallin | Safety ALRT</title>");
  });

  it("times show in the reader's own zone, with a labelled fallback", async () => {
    const html = await render({});
    expect(html).toContain('<time data-local datetime="2026-12-01T00:00:00.000Z">');
    expect(html).toContain('<script src="/share/local-time.js" defer></script>');
    // Fallback and previews name their zone instead of an unlabelled time.
    expect(formatIssuedAt(new Date("2026-12-01T00:00:00Z"))).toMatch(/AEDT|GMT\+11/);
    // The browser script formats with the device's zone (undefined locale and zone).
    expect(SHARE_LOCAL_TIME_JS).toContain("Intl.DateTimeFormat(undefined");
    expect(SHARE_LOCAL_TIME_JS).not.toContain("timeZone:");
  });
});
