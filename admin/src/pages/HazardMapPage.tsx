import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import L from "leaflet";
import "leaflet/dist/leaflet.css";
import { useApiQuery } from "../hooks/useApiQuery";
import { LoadingState, ErrorState } from "../components/AsyncState";
import { HazardDetailModal } from "../components/HazardDetailModal";
import type { AdminHazard, HazardSeverityBand } from "../api/types";
import {
  BAND_LABELS,
  BAND_ORDER,
  bandColour,
  hasPosition,
  loadAllCurrentHazards,
} from "../lib/hazardMap";

type Origin = "" | "official" | "community";

const escapeHtml = (s: string) =>
  s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);

/**
 * Hazard map: every current alert on a map, coloured by level. Brought
 * across from the original admin console (owner, 9 Dec 2026). Read only:
 * click a dot for the alert's details.
 */
export const HazardMapPage = () => {
  const [origin, setOrigin] = useState<Origin>("");
  const [bands, setBands] = useState<Record<HazardSeverityBand, boolean>>({
    info: true,
    monitor: true,
    action: true,
    critical: true,
  });
  const [selected, setSelected] = useState<AdminHazard | null>(null);

  const fetcher = useCallback(
    () =>
      loadAllCurrentHazards({
        userReported: origin === "" ? undefined : origin === "community",
      }),
    [origin],
  );
  const { data, error, loading, refetch } = useApiQuery(fetcher, [origin]);

  const all = data?.hazards ?? [];
  const placed = useMemo(() => all.filter(hasPosition), [all]);
  const shown = useMemo(
    () => placed.filter((h) => bands[h.severityBand ?? "info"] ?? true),
    [placed, bands],
  );
  const counts = useMemo(() => {
    const c: Record<HazardSeverityBand, number> = { info: 0, monitor: 0, action: 0, critical: 0 };
    for (const h of placed) c[h.severityBand ?? "info"] = (c[h.severityBand ?? "info"] ?? 0) + 1;
    return c;
  }, [placed]);

  const mapEl = useRef<HTMLDivElement | null>(null);
  const map = useRef<L.Map | null>(null);
  const layer = useRef<L.LayerGroup | null>(null);
  const fittedFor = useRef<string>("");

  useEffect(() => {
    if (!mapEl.current || map.current) return;
    const m = L.map(mapEl.current, { worldCopyJump: true }).setView([-27, 134], 4);
    L.tileLayer("https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png", {
      maxZoom: 18,
      attribution: "&copy; OpenStreetMap contributors",
    }).addTo(m);
    layer.current = L.layerGroup().addTo(m);
    map.current = m;
    return () => {
      m.remove();
      map.current = null;
      layer.current = null;
    };
  }, []);

  useEffect(() => {
    const group = layer.current;
    const m = map.current;
    if (!group || !m) return;
    group.clearLayers();
    // Draw the most serious last so they sit on top.
    const ordered = [...shown].sort(
      (a, b) => BAND_ORDER.indexOf(a.severityBand ?? "info") - BAND_ORDER.indexOf(b.severityBand ?? "info"),
    );
    for (const h of ordered) {
      const marker = L.circleMarker([h.latitude as number, h.longitude as number], {
        radius: h.severityBand === "critical" ? 9 : h.severityBand === "action" ? 8 : 6,
        color: "#ffffff",
        weight: 1.5,
        fillColor: bandColour(h.severityBand),
        fillOpacity: 0.9,
        dashArray: h.reportedById ? "3 2" : undefined,
      });
      const source = h.source?.name ?? (h.reportedById ? "Community report" : "Unknown source");
      marker.bindTooltip(
        `<strong>${escapeHtml(h.title)}</strong><br/>${escapeHtml(source)}${h.locationName ? ` · ${escapeHtml(h.locationName)}` : ""}`,
      );
      marker.on("click", () => setSelected(h));
      marker.addTo(group);
    }
    // Zoom to the alerts once per filter set, not on every redraw.
    const key = `${origin}|${shown.length > 0}`;
    if (shown.length > 0 && fittedFor.current !== key) {
      fittedFor.current = key;
      const bounds = L.latLngBounds(shown.map((h) => [h.latitude as number, h.longitude as number] as [number, number]));
      m.fitBounds(bounds.pad(0.05), { maxZoom: 10 });
    }
  }, [shown, origin]);

  const missing = all.length - placed.length;

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Hazard Map</h1>
          <p>Every current alert, coloured by level. Click a dot for details. Dashed edge = community report.</p>
        </div>
        <button type="button" className="btn" onClick={refetch} disabled={loading}>
          {loading ? "Loading..." : "Refresh"}
        </button>
      </div>

      <div className="card" style={{ marginBottom: 12, display: "flex", flexWrap: "wrap", gap: 16, alignItems: "center" }}>
        <label>
          Show{" "}
          <select value={origin} onChange={(e) => setOrigin(e.target.value as Origin)} aria-label="Alert origin">
            <option value="">All alerts</option>
            <option value="official">Official only</option>
            <option value="community">Community only</option>
          </select>
        </label>
        {BAND_ORDER.map((band) => (
          <label key={band} style={{ display: "inline-flex", alignItems: "center", gap: 6 }}>
            <input
              type="checkbox"
              checked={bands[band]}
              onChange={(e) => setBands((b) => ({ ...b, [band]: e.target.checked }))}
            />
            <span
              aria-hidden="true"
              style={{ width: 12, height: 12, borderRadius: 6, background: bandColour(band), display: "inline-block" }}
            />
            {BAND_LABELS[band]} ({counts[band]})
          </label>
        ))}
        <span style={{ color: "var(--color-text-muted)", fontSize: 13 }}>
          {shown.length} on the map
          {missing > 0 ? ` · ${missing} without a location` : ""}
          {data?.truncated ? " · showing the first 3,000" : ""}
        </span>
      </div>

      {error ? <ErrorState error={error} onRetry={refetch} /> : null}
      {loading && !data ? <LoadingState /> : null}
      <div
        ref={mapEl}
        className="card"
        style={{ height: "calc(100vh - 260px)", minHeight: 420, padding: 0, overflow: "hidden" }}
        data-testid="hazard-map"
      />

      {selected && <HazardDetailModal hazard={selected} onClose={() => setSelected(null)} />}
    </div>
  );
};
