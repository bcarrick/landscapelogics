// Settings → Price list: the account's own installed unit prices. Estimates use a design's own price first, then
// this list, then the built-in defaults; website lead concepts are priced from it too (the leadDraft Cloud Function
// reads it from the account's settings). Kept in config.prices, which follows the account (accountSettings.ts).
import { useMemo, useState } from 'react';
import { store, useStore } from '../app/store';
import { DEFAULT_PRICES, cleanPrices } from '../data/smartData';
import { Button, Disclosure, SearchInput } from './kit';

const UNIT: Record<string, string> = { sqft: 'sq ft', lf: 'ft', ea: 'each', cuyd: 'cu yd' };

export function PriceListSettings() {
  const prices = useStore((s) => s.config.prices) ?? {};
  const [query, setQuery] = useState('');
  const defs = useMemo(() => Object.values(DEFAULT_PRICES).filter((d) => d.key !== 'object:allowance'), []);
  const own = Object.keys(cleanPrices(prices)).length;

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return defs;
    return defs.filter((d) => d.label.toLowerCase().includes(q) || d.key.toLowerCase().includes(q));
  }, [defs, query]);

  const set = (key: string, raw: string) => {
    const next = { ...prices };
    const v = Number(raw);
    if (raw.trim() === '' || !Number.isFinite(v) || v < 0 || v === DEFAULT_PRICES[key].price) delete next[key];
    else next[key] = Math.round(v * 100) / 100;
    store.set((s) => ({ config: { ...s.config, prices: cleanPrices(next) } }));
  };

  return (
    <Disclosure
      title="Price list"
      summary={own > 0 ? `${own} custom price${own === 1 ? '' : 's'}` : `${defs.length} built-in defaults`}
      defaultOpen={false}
    >
      <div className="settings-hint">
        Your installed prices for estimates and for the concept drafts on website leads. A design’s own prices (Data → Estimate) still win.
        {own > 0 ? ` ${own === 1 ? '1 price is' : `${own} prices are`} your own; the rest are the built-in defaults.` : ' All prices are the built-in defaults.'}
      </div>
      <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
        <SearchInput value={query} onChange={setQuery} placeholder="Filter price list…" className="grow" />
        {own > 0 && (
          <Button small variant="ghost" onClick={() => store.set((s) => ({ config: { ...s.config, prices: {} } }))}>
            Use defaults
          </Button>
        )}
      </div>
      <table className="price-list" aria-label="Price list">
        <tbody>
          {filtered.map((d) => (
            <tr key={d.key}>
              <td>{d.label}</td>
              <td>
                <span className="price-list-cell">
                  $<input
                    className="input tabular-nums"
                    type="number"
                    min={0}
                    step="any"
                    aria-label={`${d.label} price per ${UNIT[d.unit] ?? d.unit}`}
                    placeholder={String(d.price)}
                    value={prices[d.key] ?? ''}
                    onChange={(e) => set(d.key, e.target.value)}
                  />
                  <span className="settings-hint">/ {UNIT[d.unit] ?? d.unit}</span>
                </span>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </Disclosure>
  );
}
