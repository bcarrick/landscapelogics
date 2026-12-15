// Settings → Google Maps key: each person on the access list uses their own Google Maps Platform key, stored only on
// the server (Secret Manager, through the apiKeyStatus, setApiKey and clearApiKey functions). The app shows whether
// a key is set and its last 4 characters; it never reads the key back or saves it on this device.
import { useEffect, useState } from 'react';
import { useAuth } from '../cloud/auth';
import { clearApiKey, fetchApiKeyStatus, saveApiKey, type ApiKeyStatus } from '../cloud/functions';
import { Button, Row } from './kit';
import { store } from '../app/store';

const KEY_SHAPE = /^AIza[0-9A-Za-z_-]{35}$/;

export function MapsKeySettings() {
  const auth = useAuth();
  const signedIn = auth.status === 'signed-in';
  const [status, setStatus] = useState<ApiKeyStatus | null>(null);
  const [draft, setDraft] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    if (!signedIn) return;
    let cancelled = false;
    fetchApiKeyStatus()
      .then((s) => !cancelled && setStatus(s))
      .catch((e) => !cancelled && setError((e as Error)?.message ?? String(e)));
    return () => {
      cancelled = true;
    };
  }, [signedIn]);

  const run = async (job: () => Promise<ApiKeyStatus>, done: string) => {
    setBusy(true);
    setError('');
    try {
      setStatus(await job());
      setDraft('');
      store.toast(done, 'success');
    } catch (e) {
      setError((e as Error)?.message ?? String(e));
    } finally {
      setBusy(false);
    }
  };

  const trimmed = draft.trim();
  const statusText = !signedIn
    ? 'Sign in to set up your Google Maps key.'
    : !status
      ? error ? '' : 'Checking…'
      : status.set
        ? `Your key ending in ${status.last4} is set up.`
        : 'No key yet. Street View, Google Satellite, 3D views and the property map need one.';

  return (
    <>
      <div className="settings-group">Google Maps key</div>
      <div className="settings-hint">
        Street View, Google Satellite, 3D views and the property map use your own Google Maps Platform key, tied to
        your Google account. It is kept on the Landscape Logics server, not on this device.
      </div>
      <Row label="Status">
        <span className="settings-hint" role="status" data-testid="maps-key-status">{statusText}</span>
      </Row>
      {signedIn && (
        <Row label={status?.set ? 'Replace key' : 'Your key'} hint="Paste a Google Maps Platform API key (starts with AIza)">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <input
              className="input"
              type="password"
              autoComplete="off"
              spellCheck={false}
              aria-label="Google Maps API key"
              placeholder="AIza…"
              value={draft}
              onChange={(e) => setDraft(e.target.value)}
            />
            <Button
              small
              variant="primary"
              disabled={busy || !KEY_SHAPE.test(trimmed)}
              onClick={() => void run(() => saveApiKey(trimmed), 'Google Maps key saved')}
            >
              Save
            </Button>
            {status?.set && (
              <Button small variant="danger" disabled={busy} onClick={() => void run(clearApiKey, 'Google Maps key removed')}>
                Remove
              </Button>
            )}
          </div>
        </Row>
      )}
      {error && <div className="settings-hint" role="alert">{error}</div>}
    </>
  );
}
