/**
 * Australian Warning System level carried by an agency RSS item.
 *
 * Queensland Fire (and other AWS agencies on the generic RSS reader) publish
 * the level as the item's <category term="Advice">. Owner ruling, 9 Nov 2026:
 * an agency AWS warning on an alert card must always state its level, so the
 * level is kept as the alert's native level, not only pasted into its text.
 *
 * Returns the national wording, or null when the term is not an AWS level
 * (so a feed that uses category for something else is never mislabelled).
 */
export const awsLevelFromRssCategory = (
  term: string | null | undefined,
): "Advice" | "Watch and Act" | "Emergency Warning" | null => {
  const t = (term ?? "").trim().toLowerCase().replace(/\s+/g, " ");
  if (t === "advice") return "Advice";
  if (t === "watch and act" || t === "watch & act") return "Watch and Act";
  if (t === "emergency warning" || t === "emergency") return "Emergency Warning";
  return null;
};

/**
 * Feeds whose every item is a bushfire incident. When the text alone does not
 * match a more specific category, such an item is a bushfire, not "Other".
 */
export const BUSHFIRE_ONLY_RSS_PREFIXES: ReadonlySet<string> = new Set([
  "qldFire",
]);
