// Settings → Website leads: the intake key a website form's script uses to send estimate requests into this
// account's Leads inbox (the leadIntake Cloud Function). The key is shown once, when it's made; the server keeps only
// its hash, and the app never saves it.
import { useEffect, useState } from 'react';
import { useAuth } from '../cloud/auth';
import { leadIntakeKey, type LeadIntakeKeyStatus } from '../cloud/functions';
import { Button, Row } from './kit';
import { store } from '../app/store';

const dateFmt = new Intl.DateTimeFormat(undefined, { dateStyle: 'medium', timeStyle: 'short' });

export function LeadIntakeSettings() {
  const auth = useAuth();
  const signedIn = auth.status === 'signed-in';
  const [status, setStatus] = useState<LeadIntakeKeyStatus | null>(null);
  const [shown, setShown] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    if (!signedIn) return;
    let cancelled = false;
    leadIntakeKey('status')
      .then((s) => !cancelled && setStatus(s))
      .catch((e) => !cancelled && setError((e as Error)?.message ?? String(e)));
    return () => {
      cancelled = true;
    };
  }, [signedIn]);

  const run = async (action: 'create' | 'revoke') => {
    setBusy(true);
    setError('');
    try {
      const s = await leadIntakeKey(action);
      setStatus(s);
      setShown(s.key ?? null);
      store.toast(action === 'create' ? 'Intake key made. Copy it now: it isn’t shown again.' : 'Intake key removed. Your form can’t send leads until you make a new one.', 'success');
    } catch (e) {
      setError((e as Error)?.message ?? String(e));
    } finally {
      setBusy(false);
    }
  };

  const copy = (text: string, what: string) => {
    void navigator.clipboard?.writeText(text).then(() => store.toast(`${what} copied`, 'success'), () => setError('Couldn’t copy. Select the text and copy it instead.'));
  };

  const statusText = !signedIn
    ? 'Sign in to connect your website form.'
    : !status
      ? error ? '' : 'Checking…'
      : status.set
        ? `Key ending in ${status.last4} is active${status.lastUsedAt ? `, last used ${dateFmt.format(new Date(status.lastUsedAt))}` : ', not used yet'}.`
        : 'No key yet. Make one to send your website form’s requests here.';

  return (
    <>
      <div className="settings-group">Website leads</div>
      <div className="settings-hint">
        Estimate requests from your own website form can land in Home → Leads, with AI reading the message and photos.
        The form keeps emailing you as it does now. Its script needs this address and an intake key.
      </div>
      <Row label="Status">
        <span className="settings-hint" role="status" data-testid="lead-key-status">{statusText}</span>
      </Row>
      {signedIn && status && (
        <Row label="Intake address">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, minWidth: 0 }}>
            <code className="settings-hint" style={{ overflowWrap: 'anywhere' }}>{status.url}</code>
            <Button small onClick={() => copy(status.url, 'Address')}>Copy</Button>
          </div>
        </Row>
      )}
      {shown && (
        <Row label="New key" hint="Shown once. Paste it into your form script’s LL_INTAKE_KEY property.">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8, minWidth: 0 }}>
            <code className="settings-hint" style={{ overflowWrap: 'anywhere' }} data-testid="lead-key-value">{shown}</code>
            <Button small variant="primary" onClick={() => copy(shown, 'Key')}>Copy</Button>
          </div>
        </Row>
      )}
      {signedIn && status && (
        <Row label={status.set ? 'Key' : 'Make a key'}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <Button small variant={status.set ? 'default' : 'primary'} disabled={busy} onClick={() => void run('create')}>
              {status.set ? 'Replace key' : 'Make intake key'}
            </Button>
            {status.set && (
              <Button small variant="danger" disabled={busy} onClick={() => void run('revoke')}>Remove</Button>
            )}
          </div>
        </Row>
      )}
      {status?.set && !shown && <div className="settings-hint">Replacing the key stops the old one at once, so update the form script right after.</div>}
      {error && <div className="settings-hint" role="alert">{error}</div>}
    </>
  );
}
