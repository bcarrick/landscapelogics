export type RoiInputs = {
  teamSize: number;
  adminHoursPerPersonWeek: number;
  reductionPercent: number;
  hourlyValue: number;
  workingWeeks: number;
};

export const ROI_DEFAULTS: RoiInputs = {
  teamSize: 1,
  adminHoursPerPersonWeek: 5,
  reductionPercent: 25,
  hourlyValue: 35,
  workingWeeks: 48,
};

function normalizeBounded(
  value: number,
  fallback: number,
  minimum: number,
  maximum: number,
  integer = false
): number {
  if (typeof value !== "number" || !Number.isFinite(value)) return fallback;
  const bounded = Math.min(maximum, Math.max(minimum, value));
  return integer ? Math.round(bounded) : bounded;
}

export function calculateRoi(input: RoiInputs) {
  const teamSize = normalizeBounded(
    input.teamSize,
    ROI_DEFAULTS.teamSize,
    1,
    25,
    true
  );
  const adminHoursPerPersonWeek = normalizeBounded(
    input.adminHoursPerPersonWeek,
    ROI_DEFAULTS.adminHoursPerPersonWeek,
    0,
    20
  );
  const reductionPercent = normalizeBounded(
    input.reductionPercent,
    ROI_DEFAULTS.reductionPercent,
    0,
    75
  );
  const hourlyValue = normalizeBounded(
    input.hourlyValue,
    ROI_DEFAULTS.hourlyValue,
    0,
    200
  );
  const workingWeeks = normalizeBounded(
    input.workingWeeks,
    ROI_DEFAULTS.workingWeeks,
    1,
    52,
    true
  );

  const annualAdminHours = teamSize * adminHoursPerPersonWeek * workingWeeks;
  const annualHoursFreed = (annualAdminHours * reductionPercent) / 100;
  const annualRemainingHours = annualAdminHours - annualHoursFreed;
  const annualTimeValue = annualHoursFreed * hourlyValue;

  return {
    annualAdminHours,
    annualHoursFreed,
    annualRemainingHours,
    annualTimeValue,
    monthlyHoursFreed: annualHoursFreed / 12,
    monthlyTimeValue: annualTimeValue / 12,
  };
}
