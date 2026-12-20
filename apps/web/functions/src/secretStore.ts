// KeyStore on Secret Manager (see userKeys.ts). The functions' service account needs Secret Manager Secret Accessor
// (to read) and Secret Version Manager (to set and clear) on each user's secret; scripts/provision-user-key.sh grants
// both. It is not allowed to create secrets, so a person without a slot gets api-key-slot-missing.
import { HttpsError } from 'firebase-functions/v2/https';
import type { SecretManagerServiceClient } from '@google-cloud/secret-manager';
import { API_KEY_SLOT_MISSING, type KeyStore } from './userKeys.js';

const NOT_FOUND = 5;
const PERMISSION_DENIED = 7;
const FAILED_PRECONDITION = 9;

function grpcCode(error: unknown): unknown {
  return (error as { code?: unknown })?.code;
}

export class SecretManagerKeyStore implements KeyStore {
  private client: SecretManagerServiceClient | null = null;

  /**
   * slotMissing is what a write says when the person has no secret yet (the functions may not create one): the
   * Maps key's wording by default, or the local AI endpoint's (aiLocalConfig.ts).
   */
  constructor(
    private project: () => string,
    private slotMissing: { message: string; code: string } = {
      message: 'Your account has no API key slot yet. Ask the Landscape Logics owner to set one up for you.',
      code: API_KEY_SLOT_MISSING,
    },
  ) {}

  private async sm(): Promise<SecretManagerServiceClient> {
    if (!this.client) {
      const { SecretManagerServiceClient } = await import('@google-cloud/secret-manager');
      this.client = new SecretManagerServiceClient();
    }
    return this.client;
  }

  private secret(id: string): string {
    return `projects/${this.project()}/secrets/${id}`;
  }

  async read(id: string): Promise<string | null> {
    const sm = await this.sm();
    try {
      // write() and clear() keep at most one enabled version, and it is always the newest.
      const [version] = await sm.accessSecretVersion({ name: this.secret(id) + '/versions/latest' });
      const data = version.payload?.data;
      if (!data) return null;
      return typeof data === 'string' ? data : Buffer.from(data).toString('utf8');
    } catch (error) {
      const code = grpcCode(error);
      // No secret, or its newest version is disabled (cleared).
      if (code === NOT_FOUND || code === FAILED_PRECONDITION) return null;
      throw error;
    }
  }

  private async enabledVersions(id: string): Promise<string[]> {
    const sm = await this.sm();
    const [versions] = await sm.listSecretVersions({ parent: this.secret(id), filter: 'state:ENABLED' });
    return versions.map((v) => v.name ?? '').filter(Boolean);
  }

  async write(id: string, key: string): Promise<void> {
    const sm = await this.sm();
    let added: string;
    try {
      const [version] = await sm.addSecretVersion({ parent: this.secret(id), payload: { data: Buffer.from(key, 'utf8') } });
      added = version.name ?? '';
    } catch (error) {
      const code = grpcCode(error);
      if (code === NOT_FOUND || code === PERMISSION_DENIED) {
        throw new HttpsError('failed-precondition', this.slotMissing.message, { code: this.slotMissing.code });
      }
      throw error;
    }
    for (const name of await this.enabledVersions(id)) {
      if (name !== added) await sm.disableSecretVersion({ name });
    }
  }

  async clear(id: string): Promise<boolean> {
    const sm = await this.sm();
    let names: string[];
    try {
      names = await this.enabledVersions(id);
    } catch (error) {
      if (grpcCode(error) === NOT_FOUND) return false;
      throw error;
    }
    for (const name of names) await sm.disableSecretVersion({ name });
    return names.length > 0;
  }
}
