// Homeowner feedback email: when a homeowner comments on, picks a favorite in, or approves an option in a proposal link
// (shares/{shareId}/feedback/{id}, packages/studio src/share/), the designer who owns the link gets an email.
// Pure (no Firebase), so it can be unit tested; the trigger is feedbackEmail in index.ts.
//
// Sending goes through one small EmailSender, chosen by EMAIL_PROVIDER and keyed by the Secret Manager secret
// EMAIL_API_KEY (read when a message is sent, so the function deploys and runs before any provider is set up:
// without a key it logs that email isn't set up and sends nothing).

/** The designer's switch, users/{uid}/preferences/notifications. Missing means on. */
export interface NotificationPrefs {
  feedbackEmail: boolean;
}

export function feedbackEmailOn(doc: unknown): boolean {
  const v = (doc as { feedbackEmail?: unknown } | null | undefined)?.feedbackEmail;
  return v !== false;
}

export interface FeedbackInput {
  kind: 'comment' | 'favorite' | 'approve';
  optionId: string;
  name: string;
  text: string;
}

export interface ShareInput {
  clientName: string;
  title: string;
  options: { id: string; label: string }[];
  revoked?: boolean;
}

export interface EmailMessage {
  to: string;
  subject: string;
  text: string;
  html: string;
}

/** Validates a feedback document as the trigger receives it; null when it isn't one we email about. */
export function parseFeedback(d: unknown): FeedbackInput | null {
  const f = d as Record<string, unknown> | null;
  if (!f || (f.kind !== 'comment' && f.kind !== 'favorite' && f.kind !== 'approve')) return null;
  const s = (v: unknown, max: number) => (typeof v === 'string' ? v.slice(0, max) : '');
  const out = { kind: f.kind, optionId: s(f.optionId, 200), name: s(f.name, 80), text: s(f.text, 2000) } as FeedbackInput;
  if (out.kind === 'comment' && !out.text.trim()) return null;
  if (out.kind === 'approve' && (!out.optionId || !out.name.trim())) return null;
  return out;
}

/** One line, no control characters (a homeowner's name goes in the subject). */
function oneLine(s: string, max: number): string {
  // eslint-disable-next-line no-control-regex
  const flat = s.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
  return flat.length > max ? flat.slice(0, max - 1).trimEnd() + '…' : flat;
}

export function escapeHtml(s: string): string {
  return s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);
}

/** The email a designer gets for one feedback entry. Links point only at our own app. */
export function buildFeedbackEmail(
  to: string,
  share: ShareInput,
  f: FeedbackInput,
  links: { proposal: string; app: string },
): EmailMessage {
  const who = oneLine(f.name, 60) || 'Your client';
  const client = oneLine(share.clientName, 80) || 'your client';
  const option = f.optionId ? oneLine(share.options.find((o) => o.id === f.optionId)?.label ?? '', 80) || 'an option' : '';
  const comment = f.text.trim();

  const subject =
    f.kind === 'approve'
      ? `${who} approved ${option} on ${client}’s proposal`
      : f.kind === 'favorite'
        ? `${who} picked ${option} on ${client}’s proposal`
        : `${who} left a comment on ${client}’s proposal`;
  const lead =
    f.kind === 'approve'
      ? `${who} approved ${option} on the proposal for ${client} and would like to go ahead.`
      : f.kind === 'favorite'
        ? `${who} picked ${option} as their favorite on the proposal for ${client}.`
        : `${who} left a comment on the proposal for ${client}${option ? `, about ${option}` : ''}.`;

  const text = [
    lead,
    '',
    ...(comment ? [comment.split('\n').map((l) => `> ${l}`).join('\n'), ''] : []),
    `See the proposal: ${links.proposal}`,
    `Open Landscape Logics: ${links.app}`,
    '',
    'All of their feedback is in the client’s Share with Homeowner window, and in each option’s activity log.',
    '',
    'You get this because homeowner feedback emails are on. Turn them off in Share with Homeowner.',
  ].join('\n');

  const p = 'margin:0 0 14px;font:15px/1.5 -apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;color:#1d2b22';
  const small = 'margin:18px 0 0;font:12px/1.5 -apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;color:#66736b';
  const button =
    'display:inline-block;padding:9px 16px;border-radius:6px;background:#2f6b45;color:#fff;text-decoration:none;font:600 14px -apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif';
  const html = [
    `<div style="max-width:560px;padding:8px">`,
    `<p style="${p}">${escapeHtml(lead)}</p>`,
    comment
      ? `<blockquote style="margin:0 0 16px;padding:10px 14px;border-left:3px solid #2f6b45;background:#f3f6f3;${p.replace('margin:0 0 14px;', '')};white-space:pre-wrap">${escapeHtml(comment)}</blockquote>`
      : '',
    `<p style="${p}"><a href="${escapeHtml(links.proposal)}" style="${button}">See the proposal</a>&nbsp;&nbsp;`,
    `<a href="${escapeHtml(links.app)}" style="color:#2f6b45;font:14px -apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif">Open Landscape Logics</a></p>`,
    `<p style="${small}">All of their feedback is in the client’s Share with Homeowner window, and in each option’s activity log.<br>`,
    `You get this because homeowner feedback emails are on. Turn them off in Share with Homeowner.</p>`,
    `</div>`,
  ].join('');

  return { to, subject: oneLine(subject, 160), text, html };
}

// ------------------------------------------------------------------ providers

export type EmailProvider = 'resend' | 'postmark' | 'sendgrid';
export const EMAIL_PROVIDERS: EmailProvider[] = ['resend', 'postmark', 'sendgrid'];

export interface EmailSender {
  send(message: EmailMessage): Promise<void>;
}

type Fetch = (url: string, init: { method: string; headers: Record<string, string>; body: string }) => Promise<{
  ok: boolean;
  status: number;
  text(): Promise<string>;
}>;

/** A sender for one provider's HTTP API. The key never appears in an error. */
export function createSender(provider: EmailProvider, apiKey: string, from: string, fetcher: Fetch = fetch as unknown as Fetch): EmailSender {
  const post = async (url: string, headers: Record<string, string>, body: unknown) => {
    const res = await fetcher(url, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(body) });
    if (!res.ok) {
      const detail = (await res.text().catch(() => '')).replaceAll(apiKey, '***').slice(0, 500);
      throw new Error(`${provider} answered ${res.status}: ${detail}`);
    }
  };
  switch (provider) {
    case 'resend':
      return {
        send: (m) =>
          post('https://api.resend.com/emails', { Authorization: `Bearer ${apiKey}` }, { from, to: [m.to], subject: m.subject, text: m.text, html: m.html }),
      };
    case 'postmark':
      return {
        send: (m) =>
          post(
            'https://api.postmarkapp.com/email',
            { 'X-Postmark-Server-Token': apiKey, Accept: 'application/json' },
            { From: from, To: m.to, Subject: m.subject, TextBody: m.text, HtmlBody: m.html, MessageStream: 'outbound' },
          ),
      };
    case 'sendgrid':
      return {
        send: (m) =>
          post(
            'https://api.sendgrid.com/v3/mail/send',
            { Authorization: `Bearer ${apiKey}` },
            {
              personalizations: [{ to: [{ email: m.to }] }],
              from: parseFrom(from),
              subject: m.subject,
              content: [
                { type: 'text/plain', value: m.text },
                { type: 'text/html', value: m.html },
              ],
            },
          ),
      };
  }
}

/** "Name <a@b.c>" or "a@b.c" as SendGrid's { email, name }. */
export function parseFrom(from: string): { email: string; name?: string } {
  const m = /^\s*(.*?)\s*<([^>]+)>\s*$/.exec(from);
  return m ? (m[1] ? { email: m[2], name: m[1].replace(/^"|"$/g, '') } : { email: m[2] }) : { email: from.trim() };
}

export function parseProvider(v: string): EmailProvider | null {
  const p = v.trim().toLowerCase();
  return (EMAIL_PROVIDERS as string[]).includes(p) ? (p as EmailProvider) : null;
}

/**
 * How many emails one link and one designer may trigger. Anyone with a link can add feedback, so this keeps a
 * spammed link from flooding the designer's inbox (or the provider's free quota). Feedback past a limit is still
 * saved and shown in the app; it just doesn't send an email.
 */
export const SHARE_EMAIL_LIMITS = [
  { name: 'per hour', windowSeconds: 3_600, max: 10 },
  { name: 'per day', windowSeconds: 86_400, max: 30 },
];
export const OWNER_EMAIL_LIMITS = [{ name: 'per day', windowSeconds: 86_400, max: 100 }];
