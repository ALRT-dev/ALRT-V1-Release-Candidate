import { describe, expect, it } from "vitest";
import { tidyTitleSpacing } from "../utils/title_spacing.util.js";

describe("tidyTitleSpacing", () => {
  it("adds the space after a colon between words", () => {
    expect(tidyTitleSpacing("Advice:Bushfire WEST BUNDALEER - Return with Caution")).toBe(
      "Advice: Bushfire WEST BUNDALEER - Return with Caution",
    );
  });
  it("leaves times, links and spaced text alone", () => {
    expect(tidyTitleSpacing("Road closed until 10:30 pm")).toBe("Road closed until 10:30 pm");
    expect(tidyTitleSpacing("See https://cfs.sa.gov.au")).toBe("See https://cfs.sa.gov.au");
    expect(tidyTitleSpacing("Advice: Bushfire")).toBe("Advice: Bushfire");
  });
});
