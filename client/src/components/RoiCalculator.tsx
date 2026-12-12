import { useState, type CSSProperties } from "react";
import {
  ArrowUpRight,
  Calculator,
  Check,
  Clock3,
  Info,
  RotateCcw,
  Sprout,
  Users,
} from "lucide-react";
import { calculateRoi, ROI_DEFAULTS, type RoiInputs } from "@shared/roi";

const money = new Intl.NumberFormat("en-US", {
  style: "currency",
  currency: "USD",
  maximumFractionDigits: 0,
});
const hours = new Intl.NumberFormat("en-US", { maximumFractionDigits: 1 });

type RangeFieldProps = {
  id: string;
  label: string;
  help: string;
  value: number;
  min: number;
  max: number;
  step?: number;
  display: string;
  onChange: (value: number) => void;
};

function RangeField({
  id,
  label,
  help,
  value,
  min,
  max,
  step = 1,
  display,
  onChange,
}: RangeFieldProps) {
  return (
    <div className="roi-field">
      <div className="roi-field-label">
        <label htmlFor={id}>{label}</label>
        <output htmlFor={id}>{display}</output>
      </div>
      <p id={`${id}-help`}>{help}</p>
      <input
        id={id}
        type="range"
        min={min}
        max={max}
        step={step}
        value={value}
        aria-valuetext={display}
        aria-describedby={`${id}-help`}
        onChange={e => onChange(e.target.valueAsNumber)}
        style={
          {
            "--range-progress": `${((value - min) / (max - min)) * 100}%`,
          } as CSSProperties
        }
      />
    </div>
  );
}

export default function RoiCalculator({ onLaunch }: { onLaunch: () => void }) {
  const [inputs, setInputs] = useState<RoiInputs>({ ...ROI_DEFAULTS });
  const [period, setPeriod] = useState<"year" | "month">("year");
  const result = calculateRoi(inputs);
  const divisor = period === "year" ? 1 : 12;
  const timeValue = result.annualTimeValue / divisor;
  const timeFreed = result.annualHoursFreed / divisor;
  const baseline = result.annualAdminHours / divisor;
  const remaining = result.annualRemainingHours / divisor;
  const field = (name: keyof RoiInputs, value: number) =>
    setInputs(current => ({ ...current, [name]: value }));
  const reset = () => {
    setInputs({ ...ROI_DEFAULTS });
    setPeriod("year");
  };

  return (
    <section
      id="calculator"
      className="roi-section section-width section-space"
      aria-labelledby="roi-heading"
    >
      <div className="roi-heading-row">
        <div>
          <span className="eyebrow">YOUR BUSINESS. YOUR NUMBERS.</span>
          <h2 id="roi-heading">
            What's less admin
            <br />
            <span>really worth to you?</span>
          </h2>
        </div>
        <p>
          A few hours can add up.
          <br />
          Explore the potential value of getting some back.
        </p>
      </div>
      <div className="roi-layout">
        <div className="roi-controls">
          <div className="roi-controls-heading">
            <span>
              <Calculator size={19} />
              Build your estimate
            </span>
            <button type="button" onClick={reset}>
              <RotateCcw size={13} />
              Reset
            </button>
          </div>
          <div
            className="roi-presets"
            role="group"
            aria-label="Start with an illustrative business example"
          >
            <span>START WITH AN EXAMPLE</span>
            <div>
              <button
                type="button"
                aria-pressed={inputs.teamSize === 1}
                onClick={() => setInputs({ ...ROI_DEFAULTS })}
              >
                <Sprout size={14} />
                Solo operator
              </button>
              <button
                type="button"
                aria-pressed={inputs.teamSize === 3}
                onClick={() => setInputs({ ...ROI_DEFAULTS, teamSize: 3 })}
              >
                <Users size={14} />
                Small crew
              </button>
            </div>
          </div>
          <RangeField
            id="roi-team"
            label="People handling admin"
            help="Count everyone whose admin time you're including."
            value={inputs.teamSize}
            min={1}
            max={25}
            display={`${inputs.teamSize} ${inputs.teamSize === 1 ? "person" : "people"}`}
            onChange={v => field("teamSize", v)}
          />
          <RangeField
            id="roi-admin"
            label="Admin hours per person, per week"
            help="Time spent organizing jobs and customer details."
            value={inputs.adminHoursPerPersonWeek}
            min={0}
            max={20}
            step={0.5}
            display={`${hours.format(inputs.adminHoursPerPersonWeek)} h`}
            onChange={v => field("adminHoursPerPersonWeek", v)}
          />
          <RangeField
            id="roi-reduction"
            label="Admin time you think you could cut"
            help="Your assumption—not a measured Landscape Logics result."
            value={inputs.reductionPercent}
            min={0}
            max={75}
            step={5}
            display={`${inputs.reductionPercent}%`}
            onChange={v => field("reductionPercent", v)}
          />
          <RangeField
            id="roi-rate"
            label="What is an hour of your time worth?"
            help="Use your own time value, in USD. Not a revenue forecast."
            value={inputs.hourlyValue}
            min={0}
            max={200}
            step={5}
            display={`${money.format(inputs.hourlyValue)} / h`}
            onChange={v => field("hourlyValue", v)}
          />
          <div className="roi-season">
            <div>
              <label htmlFor="roi-weeks">Working weeks per year</label>
              <p>Adjust for your season and time off.</p>
            </div>
            <select
              id="roi-weeks"
              value={inputs.workingWeeks}
              onChange={e => field("workingWeeks", Number(e.target.value))}
            >
              {Array.from({ length: 52 }, (_, i) => i + 1).map(week => (
                <option key={week} value={week}>
                  {week} {week === 1 ? "week" : "weeks"}
                </option>
              ))}
            </select>
          </div>
        </div>
        <div className="roi-results">
          <div className="roi-results-top">
            <span>
              <span />
              ILLUSTRATIVE ESTIMATE
            </span>
            <div
              className="roi-period"
              role="group"
              aria-label="Display estimate by period"
            >
              <button
                type="button"
                aria-pressed={period === "month"}
                onClick={() => setPeriod("month")}
              >
                Monthly
              </button>
              <button
                type="button"
                aria-pressed={period === "year"}
                onClick={() => setPeriod("year")}
              >
                Yearly
              </button>
            </div>
          </div>
          <p className="roi-result-label">Potential value of time freed up</p>
          <div className="roi-big-result">
            <output
              aria-live="polite"
              aria-atomic="true"
              aria-label={`Estimated ${period === "year" ? "annual" : "monthly"} time value in US dollars`}
            >
              {money.format(timeValue)}
            </output>
            <span>/ {period}</span>
          </div>
          <p className="roi-value-explainer">
            Time you could put back into your day.
            <br />
            Not a promise of extra income.
          </p>
          <div className="roi-result-stats">
            <div>
              <Clock3 size={19} />
              <strong>
                {hours.format(timeFreed)}
                <small>hours</small>
              </strong>
              <span>potentially freed / {period}</span>
            </div>
            <div>
              <Check size={19} />
              <strong>
                {inputs.reductionPercent}
                <small>%</small>
              </strong>
              <span>your assumed reduction</span>
            </div>
          </div>
          <div
            className="roi-comparison"
            role="img"
            aria-label={`Estimated admin time per ${period}: ${hours.format(baseline)} hours before and ${hours.format(remaining)} hours after your assumed reduction.`}
          >
            <div className="roi-bar-label">
              <span>Admin time today</span>
              <strong>
                {hours.format(baseline)} h / {period}
              </strong>
            </div>
            <div className="roi-bar-track">
              <span
                className="roi-bar-before"
                style={{ width: baseline > 0 ? "100%" : "0%" }}
              />
            </div>
            <div className="roi-bar-label">
              <span>With your assumed reduction</span>
              <strong>
                {hours.format(remaining)} h / {period}
              </strong>
            </div>
            <div className="roi-bar-track">
              <span
                className="roi-bar-after"
                style={{
                  width:
                    baseline > 0 ? `${100 - inputs.reductionPercent}%` : "0%",
                }}
              />
            </div>
          </div>
          <details className="roi-method">
            <summary>
              See how it's calculated
              <Info size={13} />
            </summary>
            <div>
              <p>
                {inputs.teamSize} {inputs.teamSize === 1 ? "person" : "people"}{" "}
                × {hours.format(inputs.adminHoursPerPersonWeek)} admin
                hours/week × {inputs.workingWeeks} working weeks ×{" "}
                {inputs.reductionPercent}% ={" "}
                <strong>
                  {hours.format(result.annualHoursFreed)} hours freed/year.
                </strong>
              </p>
              <p>
                {hours.format(result.annualHoursFreed)} hours ×{" "}
                {money.format(inputs.hourlyValue)}/hour ={" "}
                <strong>
                  {money.format(result.annualTimeValue)} of annual time value.
                </strong>{" "}
                Monthly estimates are annual totals divided by 12, including
                seasonal downtime.
              </p>
              <p>
                This is gross time value, not profit, cash savings, or a
                percentage ROI. It excludes setup time, any software costs,
                taxes, and other operating costs.
              </p>
            </div>
          </details>
          <button
            type="button"
            className="button button-lime roi-launch"
            onClick={onLaunch}
          >
            Help us build a simpler workday
            <ArrowUpRight size={17} />
          </button>
        </div>
      </div>
      <p className="roi-disclaimer">
        <Info size={14} />
        <span>
          Example assumptions, not guaranteed savings. Actual results depend on
          your workflow and adoption. Landscape Logics's time savings have not been
          measured. Your inputs stay in this page and aren't collected or saved.
        </span>
      </p>
    </section>
  );
}
