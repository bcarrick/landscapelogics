// Manage access: admins add or remove the Google accounts that can sign in, and choose who else is an admin.
import { useEffect, useState } from 'react';
import { UserPlus, Users, Trash2, Crown } from 'lucide-react';
import { Button, Select } from './kit';
import { Modal } from './Dialogs';
import { store } from '../app/store';
import { useAuth, type Role } from '../cloud/auth';
import { OWNER_EMAIL } from '../cloud/firebase';
import { listAccess, grantAccess, revokeAccess, isValidEmail, type AccessEntry } from '../cloud/access';

const ROLE_OPTIONS = [
  { value: 'member', label: 'Member' },
  { value: 'admin', label: 'Admin' },
];

export function AccessDialog({ onClose }: { onClose: () => void }) {
  const me = (useAuth().user?.email ?? '').toLowerCase();
  const [people, setPeople] = useState<AccessEntry[] | null>(null);
  const [error, setError] = useState('');
  const [email, setEmail] = useState('');
  const [role, setRole] = useState<Role>('member');
  const [busy, setBusy] = useState(false);

  const load = () =>
    listAccess()
      .then(setPeople)
      .catch((e) => setError('Couldn’t load the access list: ' + (e instanceof Error ? e.message : String(e))));
  useEffect(() => void load(), []);

  const add = async () => {
    const e = email.trim().toLowerCase();
    if (!isValidEmail(e)) return setError('Enter a full Google email address, like name@gmail.com.');
    if (e === OWNER_EMAIL || people?.some((p) => p.email === e)) return setError(`${e} already has access.`);
    setBusy(true);
    setError('');
    try {
      await grantAccess(e, role);
      setEmail('');
      setRole('member');
      await load();
      store.toast(`${e} can now sign in`, 'success');
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    }
    setBusy(false);
  };

  const changeRole = async (p: AccessEntry, r: Role) => {
    try {
      await grantAccess(p.email, r);
      await load();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    }
  };

  const remove = async (p: AccessEntry) => {
    try {
      await revokeAccess(p.email);
      await load();
      store.toast(`Removed ${p.email}`, 'info', { label: 'Undo', run: () => void grantAccess(p.email, p.role).then(load) });
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    }
  };

  return (
    <Modal title="Manage access" onClose={onClose} foot={<Button variant="primary" onClick={onClose}>Done</Button>}>
      <p className="access-lead">
        <Users size={14} /> People sign in with Google using these addresses. Each person has their own private projects and clients.
      </p>

      <div className="access-add">
        <input
          className="input"
          type="email"
          placeholder="name@gmail.com"
          value={email}
          autoFocus
          onChange={(e) => setEmail(e.target.value)}
          onKeyDown={(e) => e.key === 'Enter' && void add()}
          aria-label="Email address to add"
        />
        <Select label="Role for the new person" value={role} onChange={(v) => setRole(v as Role)} options={ROLE_OPTIONS} />
        <Button variant="primary" icon={<UserPlus size={14} />} disabled={busy || !email.trim()} onClick={() => void add()}>
          Add
        </Button>
      </div>
      {error && (
        <div className="access-error" role="alert">
          {error}
        </div>
      )}

      <div className="access-list">
        <div className="access-row">
          <span className="access-email">
            {OWNER_EMAIL}
            {OWNER_EMAIL === me && <span className="access-you">you</span>}
          </span>
          <span className="access-owner">
            <Crown size={12} /> Owner
          </span>
        </div>
        {people === null && !error && <div className="access-empty">Loading…</div>}
        {people?.filter((p) => p.email !== OWNER_EMAIL).map((p) => (
          <div className="access-row" key={p.email}>
            <span className="access-email" title={p.addedBy ? `Added by ${p.addedBy}` : undefined}>
              {p.email}
              {p.email === me && <span className="access-you">you</span>}
            </span>
            <Select label={`Role for ${p.email}`} value={p.role} onChange={(v) => void changeRole(p, v as Role)} options={ROLE_OPTIONS} />
            <button
              className="icon-btn"
              title={p.email === me ? 'You can’t remove yourself' : `Remove ${p.email}`}
              aria-label={`Remove ${p.email}`}
              disabled={p.email === me}
              onClick={() => void remove(p)}
            >
              <Trash2 size={14} />
            </button>
          </div>
        ))}
        {people?.length === 0 && <div className="access-empty">No one else yet. Add a Google address above.</div>}
      </div>
      <p className="access-note">Admins can manage this list. Removing someone stops their next sign-in; their projects are kept.</p>
    </Modal>
  );
}
