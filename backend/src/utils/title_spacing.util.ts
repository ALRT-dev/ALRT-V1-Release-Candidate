/**
 * Adds the missing space after a colon between words ("Advice:Bushfire" to
 * "Advice: Bushfire"). Leaves times (10:30), links (https://) and
 * already-spaced text alone.
 */
export const tidyTitleSpacing = (title: string): string =>
  title.replace(/([A-Za-z]):(?=[A-Za-z])/g, "$1: ");
