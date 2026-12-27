// Settings → AI Routing: run each AI feature on Vertex AI Gemini or on the designer's own OpenAI-compatible endpoint
// (LiteLLM on a Mac Studio, say). The routing choice is saved to the account (users/{uid}/preferences/aiRouting) and
// read by every AI Cloud Function, so it applies on the web, Windows, Mac and Field alike. The endpoint's address
// and key are kept on the server (Secret Manager); the app shows the address and the key's last 4 characters only.
import { useEffect, useRef, useState } from 'react';
import { useAuth } from '../cloud/auth';
import {
  AI_FEATURES,
  GEMINI_AUTO,
  GEMINI_MODELS,
  GEMINI_MODEL_LABELS,
  LOCAL_MODEL_PATTERN,
  LOCAL_TIMEOUT_CHOICES,
  baseUrlProblem,
  clearLocalEndpoint,
  canConfigureAiRouting,
  fetchLocalEndpoint,
  formatMs,
  getAiRouting,
  localModelChoices,
  localTimeoutFor,
  saveAiRouting,
  saveLocalEndpoint,
  testAiRouting,
  withFeature,
  type AiFeature,
  type AiRouting,
  type AiRoutingTestResult,
  type LocalEndpointStatus,
  type ReasoningEffort,
} from '../cloud/aiRouting';
import { Button, Disclosure, Row, Select, Toggle } from './kit';
import { store } from '../app/store';

type SaveState = 'idle' | 'saving' | 'saved' | 'error';

function LocalModelInput(p: { value: string; choices: string[]; feature: AiFeature; onCommit: (v: string) => void }) {
  const [text, setText] = useState(p.value);
  useEffect(() => setText(p.value), [p.value]);
  const listId = `ai-local-models-${p.feature}`;
  const commit = () => {
    const v = text.trim();
    if (v === p.value) return;
    if (!LOCAL_MODEL_PATTERN.test(v)) {
      setText(p.value);
      store.toast('Model names use letters, numbers and . _ : / @ + - only.', 'error');
      return;
    }
    p.onCommit(v);
  };
  return (
    <>
      <input
        className="input ai-route-model"
        aria-label="Local model"
        list={listId}
        spellCheck={false}
        value={text}
        onChange={(e) => setText(e.target.value)}
        onBlur={commit}
        onKeyDown={(e) => e.key === 'Enter' && (e.currentTarget as HTMLInputElement).blur()}
      />
      <datalist id={listId}>
        {p.choices.map((m) => (
          <option key={m} value={m} />
        ))}
      </datalist>
    </>
  );
}

function TestResults({ result }: { result: AiRoutingTestResult }) {
  const l = result.local;
  const g = result.gemini;
  const localLine = !l.configured
    ? 'Local: no endpoint saved yet.'
    : l.chat?.ok
      ? `Local (${l.chat.model}): answered in ${formatMs(l.chat.latencyMs)}${l.chat.jsonOk === false ? ', but not as the JSON asked for' : ''}.`
      : `Local: ${l.chat?.error ?? l.error ?? l.modelsError ?? 'no answer'}`;
  const modelsLine = l.configured
    ? l.models && l.models.length
      ? `${l.models.length} model${l.models.length === 1 ? '' : 's'} found (/models in ${formatMs(l.modelsLatencyMs)}).`
      : l.modelsError
        ? `Couldn’t list models: ${l.modelsError}`
        : 'The endpoint listed no models.'
    : '';
  const geminiLine = g ? (g.ok ? `Gemini (${g.model}): answered in ${formatMs(g.latencyMs)}.` : `Gemini: ${g.error ?? 'no answer'}`) : '';
  return (
    <div className="ai-route-test" role="status" data-testid="ai-routing-test">
      <div className={l.chat?.ok ? 'ok' : 'bad'}>{localLine}</div>
      {modelsLine && <div className="settings-hint">{modelsLine}</div>}
      {geminiLine && <div className={g?.ok ? 'ok' : 'bad'}>{geminiLine}</div>}
      {l.chat?.ok && g?.ok && (
        <div className="settings-hint">
          {l.chat.latencyMs <= g.latencyMs
            ? `Local was ${formatMs(g.latencyMs - l.chat.latencyMs)} faster.`
            : `Gemini was ${formatMs(l.chat.latencyMs - g.latencyMs)} faster.`}
        </div>
      )}
    </div>
  );
}

export function AIRoutingSettings() {
  const auth = useAuth();
  const uid = auth.status === 'signed-in' ? auth.user?.uid ?? null : null;
  const allowed = canConfigureAiRouting(auth.user?.email);
  const [prefs, setPrefs] = useState<AiRouting | null>(null);
  const [endpoint, setEndpoint] = useState<LocalEndpointStatus | null>(null);
  const [url, setUrl] = useState('');
  const [key, setKey] = useState('');
  const [busy, setBusy] = useState<'' | 'save' | 'clear' | 'test'>('');
  const [error, setError] = useState('');
  const [saveState, setSaveState] = useState<SaveState>('idle');
  const [test, setTest] = useState<AiRoutingTestResult | null>(null);
  const [models, setModels] = useState<string[]>([]);
  const saveSeq = useRef(0);

  useEffect(() => {
    if (!uid || !allowed) return;
    let cancelled = false;
    getAiRouting(uid)
      .then((p) => !cancelled && setPrefs(p))
      .catch((e) => !cancelled && setError((e as Error).message));
    fetchLocalEndpoint()
      .then((s) => {
        if (cancelled) return;
        setEndpoint(s);
        setUrl(s.baseUrl ?? '');
      })
      .catch((e) => !cancelled && setError((e as Error).message));
    return () => {
      cancelled = true;
    };
  }, [uid, allowed]);

  if (!allowed) return null;

  if (!uid) {
    return (
      <>
        <div className="settings-group">AI routing</div>
        <div className="settings-hint">Sign in to choose where each AI feature runs.</div>
      </>
    );
  }

  const update = (next: AiRouting) => {
    setPrefs(next);
    setSaveState('saving');
    const seq = ++saveSeq.current;
    saveAiRouting(uid, next)
      .then((saved) => {
        if (seq !== saveSeq.current) return;
        setPrefs(saved);
        setSaveState('saved');
      })
      .catch((e) => {
        if (seq !== saveSeq.current) return;
        setSaveState('error');
        setError((e as Error).message);
      });
  };

  const saveEndpoint = async () => {
    setBusy('save');
    setError('');
    try {
      const s = await saveLocalEndpoint(url, key ? key : undefined);
      setEndpoint(s);
      setUrl(s.baseUrl ?? url);
      setKey('');
      store.toast('Local AI endpoint saved', 'success');
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy('');
    }
  };

  const removeKeyOnly = async () => {
    if (!endpoint?.baseUrl) return;
    setBusy('save');
    setError('');
    try {
      setEndpoint(await saveLocalEndpoint(endpoint.baseUrl, ''));
      store.toast('API key removed', 'success');
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy('');
    }
  };

  const clearEndpoint = async () => {
    setBusy('clear');
    setError('');
    try {
      const s = await clearLocalEndpoint();
      setEndpoint(s);
      setUrl('');
      setKey('');
      setTest(null);
      setModels([]);
      store.toast('Local AI endpoint removed', 'success');
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy('');
    }
  };

  const runTest = async () => {
    setBusy('test');
    setError('');
    try {
      const r = await testAiRouting();
      setTest(r);
      if (r.local.models?.length) setModels(r.local.models);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy('');
    }
  };

  const configured = !!endpoint?.configured;
  const urlProblem = url.trim() ? baseUrlProblem(url) : null;
  const urlChanged = url.trim() !== (endpoint?.baseUrl ?? '');
  const localInUse = prefs ? AI_FEATURES.filter((f) => prefs.features[f.id].route === 'local').length : 0;
  const saveLabel = saveState === 'saving' ? 'Saving…' : saveState === 'saved' ? 'Saved to your account' : saveState === 'error' ? 'Not saved' : '';

  return (
    <>
      <div className="ll-form-group">
        <div className="ll-form-group-head">
          <span>AI Routing</span>
          {saveLabel && <span className="settings-group-note" role="status" data-testid="ai-routing-save">{saveLabel}</span>}
        </div>
        <div className="settings-hint">
          Choose where each AI feature runs: Google Gemini, or your own OpenAI-compatible server (such as LiteLLM on a
          Mac Studio). Your choice follows your account to every Landscape Logics app.
        </div>

        <div className="settings-subgroup">Local endpoint</div>
        <Row label="Address" hint="Your server’s OpenAI-compatible base URL, like https://llm.example.com/v1">
          <input
            className="input"
            type="url"
            spellCheck={false}
            autoComplete="off"
            aria-label="Local AI endpoint address"
            placeholder="https://llm.example.com/v1"
            value={url}
            onChange={(e) => setUrl(e.target.value)}
          />
        </Row>
        <Row label="API key" hint="Kept on the Landscape Logics server, never on this device">
          <input
            className="input"
            type="password"
            autoComplete="off"
            spellCheck={false}
            aria-label="Local AI endpoint API key"
            placeholder={endpoint?.keySet ? `Saved, ending in ${endpoint.last4}` : 'Optional, like sk-…'}
            value={key}
            onChange={(e) => setKey(e.target.value)}
          />
        </Row>
        <div className="btn-row ai-route-actions">
          <Button small variant="primary" disabled={!!busy || !url.trim() || !!urlProblem || (!urlChanged && !key)} onClick={() => void saveEndpoint()}>
            {busy === 'save' ? 'Saving…' : 'Save'}
          </Button>
          <Button small disabled={!!busy || !configured} onClick={() => void runTest()} data-testid="ai-routing-test-button">
            {busy === 'test' ? 'Testing…' : 'Test & Refresh Models'}
          </Button>
          {endpoint?.keySet && (
            <Button small variant="ghost" disabled={!!busy} onClick={() => void removeKeyOnly()}>
              Remove key
            </Button>
          )}
          {configured && (
            <Button small variant="danger" disabled={!!busy} onClick={() => void clearEndpoint()}>
              {busy === 'clear' ? 'Removing…' : 'Remove endpoint'}
            </Button>
          )}
        </div>
        <div className="settings-hint" role="status" data-testid="ai-local-status">
          {urlProblem
            ? urlProblem
            : !endpoint
              ? error ? '' : 'Checking…'
              : configured
                ? `Saved: ${endpoint.baseUrl}${endpoint.keySet ? `, key ending in ${endpoint.last4}` : ', no key'}. A home server needs a public HTTPS address, such as a Cloudflare or Tailscale tunnel.`
                : 'No local endpoint yet. Every feature runs on Gemini until you add one. A home server needs a public HTTPS address, such as a Cloudflare or Tailscale tunnel.'}
        </div>
        {test && <TestResults result={test} />}
      </div>

      {prefs && (
        <>
          <Disclosure
            title="Fallback, Reasoning & Timeout"
            summary={`${prefs.fallbackToGemini ? 'Gemini fallback on' : 'No fallback'} · ${prefs.localReasoningEffort} · ${Math.round(prefs.localTimeoutMs / 1000)}s`}
            defaultOpen={false}
          >
            <Row label="Fall back to Gemini if local is offline" hint="If your server is asleep, slow or answers badly, Gemini answers instead">
              <Toggle value={prefs.fallbackToGemini} onChange={(v) => update({ ...prefs, fallbackToGemini: v })} />
            </Row>
            <Row label="Local reasoning effort" hint="Low keeps proposals and leads quick on thinking models">
              <Select
                label="Local reasoning effort"
                value={prefs.localReasoningEffort}
                onChange={(v) => update({ ...prefs, localReasoningEffort: v as ReasoningEffort })}
                options={[
                  { value: 'low', label: 'Low (fastest)' },
                  { value: 'medium', label: 'Medium' },
                  { value: 'high', label: 'High (slowest)' },
                ]}
              />
            </Row>
            <Row label="Local timeout" hint="How long to wait for your server before falling back">
              <Select
                label="Local timeout"
                value={String(prefs.localTimeoutMs)}
                onChange={(v) => update({ ...prefs, localTimeoutMs: Number(v) })}
                options={[...new Set([...LOCAL_TIMEOUT_CHOICES, prefs.localTimeoutMs])].sort((a, b) => a - b).map((ms) => ({ value: String(ms), label: `${Math.round(ms / 1000)} s` }))}
              />
            </Row>
            <div className="settings-hint">
              Proposals wait {formatMs(localTimeoutFor('designGenerate', prefs.localTimeoutMs))}; summaries, lead reading and replies wait{' '}
              {formatMs(localTimeoutFor('summarizeNotes', prefs.localTimeoutMs))}, so Gemini can still answer in time.
            </div>
          </Disclosure>

          <div className="ll-form-group">
            <div className="ll-form-group-head">
              <span>Per-Feature Model Routing</span>
              <span className="settings-group-note tabular-nums">{localInUse} local · {AI_FEATURES.length - localInUse} Gemini</span>
            </div>
            <div className="ai-route-table" role="table" aria-label="Where each AI feature runs">
              <div className="ai-route-head" role="row">
                <span role="columnheader">Feature</span>
                <span role="columnheader">Gemini</span>
                <span role="columnheader">Local</span>
                <span role="columnheader">Model</span>
              </div>
              {AI_FEATURES.map((f) => {
                const r = prefs.features[f.id];
                const local = r.route === 'local';
                return (
                  <div className="ai-route-row" role="row" key={f.id} data-testid={`ai-route-${f.id}`}>
                    <span className="ai-route-feature" role="cell">
                      <span className="ai-route-label">{f.label}</span>
                      <span className="settings-hint">{f.description}</span>
                      {local && !configured && endpoint && (
                        <span className="ai-route-warn">
                          {prefs.fallbackToGemini ? 'No local endpoint saved, so this runs on Gemini for now.' : 'No local endpoint saved, so this shows an error until you add one or turn on fallback.'}
                        </span>
                      )}
                    </span>
                    <span role="cell">
                      <input
                        type="radio"
                        name={`ai-route-${f.id}`}
                        aria-label={`${f.label} on Gemini`}
                        checked={!local}
                        onChange={() => local && update(withFeature(prefs, f.id, { route: 'gemini' }))}
                      />
                    </span>
                    <span role="cell" title={configured ? undefined : 'Save a local endpoint above first'}>
                      <input
                        type="radio"
                        name={`ai-route-${f.id}`}
                        aria-label={`${f.label} on your local endpoint`}
                        checked={local}
                        disabled={!configured && !local}
                        onChange={() => !local && update(withFeature(prefs, f.id, { route: 'local' }))}
                      />
                    </span>
                    <span role="cell">
                      {local ? (
                        <LocalModelInput
                          feature={f.id}
                          value={r.localModel}
                          choices={localModelChoices(models, r.localModel)}
                          onCommit={(v) => update(withFeature(prefs, f.id, { localModel: v }))}
                        />
                      ) : (
                        <Select
                          label={`${f.label} Gemini model`}
                          value={r.geminiModel}
                          onChange={(v) => update(withFeature(prefs, f.id, { geminiModel: v }))}
                          options={[GEMINI_AUTO, ...GEMINI_MODELS].map((m) => ({ value: m, label: GEMINI_MODEL_LABELS[m] ?? m }))}
                        />
                      )}
                    </span>
                  </div>
                );
              })}
            </div>
            {!configured && endpoint && <div className="settings-hint">Save a local endpoint above to enable the Local option.</div>}
            {localInUse > 0 && !prefs.fallbackToGemini && (
              <div className="settings-hint ai-route-warn">Fallback is off: if your server is unreachable, {localInUse === 1 ? 'that feature' : 'those features'} will show an error instead of using Gemini.</div>
            )}
          </div>
        </>
      )}
      {error && <div className="settings-hint" role="alert">{error}</div>}
    </>
  );
}
