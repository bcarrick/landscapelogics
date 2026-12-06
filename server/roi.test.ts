import { describe, expect, it } from "vitest";
import { calculateRoi, ROI_DEFAULTS, type RoiInputs } from "../shared/roi";

describe("property-care admin time-value calculator", () => {
  it("uses the requested defaults and annual/monthly time values", () => {
    expect(ROI_DEFAULTS).toEqual({
      teamSize: 1,
      adminHoursPerPersonWeek: 5,
      reductionPercent: 25,
      hourlyValue: 35,
      workingWeeks: 48,
    });
    expect(calculateRoi(ROI_DEFAULTS)).toEqual({
      annualAdminHours: 240,
      annualHoursFreed: 60,
      annualRemainingHours: 180,
      annualTimeValue: 2100,
      monthlyHoursFreed: 5,
      monthlyTimeValue: 175,
    });
  });

  it("scales annual admin hours and value with team size", () => {
    expect(calculateRoi({ ...ROI_DEFAULTS, teamSize: 4 })).toEqual({
      annualAdminHours: 960,
      annualHoursFreed: 240,
      annualRemainingHours: 720,
      annualTimeValue: 8400,
      monthlyHoursFreed: 20,
      monthlyTimeValue: 700,
    });
  });

  it("returns no freed hours or time value for a zero reduction", () => {
    expect(calculateRoi({ ...ROI_DEFAULTS, reductionPercent: 0 })).toEqual({
      annualAdminHours: 240,
      annualHoursFreed: 0,
      annualRemainingHours: 240,
      annualTimeValue: 0,
      monthlyHoursFreed: 0,
      monthlyTimeValue: 0,
    });
  });

  it("returns zero time value when hourly value is zero", () => {
    const result = calculateRoi({ ...ROI_DEFAULTS, hourlyValue: 0 });
    expect(result.annualHoursFreed).toBe(60);
    expect(result.annualTimeValue).toBe(0);
    expect(result.monthlyTimeValue).toBe(0);
  });

  it("clamps values at the lower and upper bounds", () => {
    expect(
      calculateRoi({
        teamSize: -5,
        adminHoursPerPersonWeek: -1,
        reductionPercent: -20,
        hourlyValue: -10,
        workingWeeks: -3,
      })
    ).toEqual({
      annualAdminHours: 0,
      annualHoursFreed: 0,
      annualRemainingHours: 0,
      annualTimeValue: 0,
      monthlyHoursFreed: 0,
      monthlyTimeValue: 0,
    });

    const maximums = calculateRoi({
      teamSize: 100,
      adminHoursPerPersonWeek: 100,
      reductionPercent: 100,
      hourlyValue: 500,
      workingWeeks: 100,
    });
    expect(maximums).toEqual({
      annualAdminHours: 26000,
      annualHoursFreed: 19500,
      annualRemainingHours: 6500,
      annualTimeValue: 3900000,
      monthlyHoursFreed: 1625,
      monthlyTimeValue: 325000,
    });
  });

  it("rounds team size and working weeks to integers", () => {
    expect(
      calculateRoi({ ...ROI_DEFAULTS, teamSize: 2.6, workingWeeks: 10.4 })
    ).toEqual({
      annualAdminHours: 150,
      annualHoursFreed: 37.5,
      annualRemainingHours: 112.5,
      annualTimeValue: 1312.5,
      monthlyHoursFreed: 3.125,
      monthlyTimeValue: 109.375,
    });
  });

  it("uses each field's default for invalid and nonfinite values", () => {
    const invalidCases: Array<[keyof RoiInputs, unknown]> = [
      ["teamSize", Number.NaN],
      ["teamSize", Number.POSITIVE_INFINITY],
      ["teamSize", "2"],
      ["adminHoursPerPersonWeek", Number.NEGATIVE_INFINITY],
      ["adminHoursPerPersonWeek", null],
      ["reductionPercent", Number.NaN],
      ["hourlyValue", Number.POSITIVE_INFINITY],
      ["workingWeeks", Number.NEGATIVE_INFINITY],
      ["workingWeeks", undefined],
    ];

    for (const [field, invalid] of invalidCases) {
      const input = { ...ROI_DEFAULTS, [field]: invalid } as RoiInputs;
      expect(
        calculateRoi(input),
        `field ${field} with ${String(invalid)}`
      ).toEqual(calculateRoi(ROI_DEFAULTS));
    }
  });

  it("preserves fractional admin hours without rounding monetary results", () => {
    const result = calculateRoi({
      ...ROI_DEFAULTS,
      adminHoursPerPersonWeek: 2.5,
    });
    expect(result.annualAdminHours).toBe(120);
    expect(result.annualHoursFreed).toBe(30);
    expect(result.annualTimeValue).toBe(1050);
    expect(result.monthlyHoursFreed).toBe(2.5);
    expect(result.monthlyTimeValue).toBe(87.5);
  });

  it("uses the configured seasonal working weeks in the annual calculation", () => {
    const result = calculateRoi({ ...ROI_DEFAULTS, workingWeeks: 12 });
    expect(result.annualAdminHours).toBe(60);
    expect(result.annualHoursFreed).toBe(15);
    expect(result.annualTimeValue).toBe(525);
  });

  it("averages monthly outputs over all 12 months", () => {
    const result = calculateRoi({
      ...ROI_DEFAULTS,
      teamSize: 3,
      adminHoursPerPersonWeek: 4.25,
      workingWeeks: 37,
    });
    expect(result.monthlyHoursFreed * 12).toBeCloseTo(
      result.annualHoursFreed,
      12
    );
    expect(result.monthlyTimeValue * 12).toBeCloseTo(
      result.annualTimeValue,
      12
    );
  });
});
