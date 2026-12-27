// Assistants toolbar menu and the one setup dialog for the local MCP connector (Claude, ChatGPT, Gemini, Grok and
// GitHub Copilot). Each assistant runs its own copy of the connector on its own port; the app connects to the ones the
// user turns on in the setup dialog. The menu itself shows only the AI design tools, status and "Set Up AI Assistants…".
// The web app's connector is mcp/server.mjs (run with Node); Landscape Logics for Windows bundles it as landscapelogics-mcp.exe.
import { useEffect, useRef, useState } from 'react';
import { MessageSquare, Wand2, Check, Copy, ExternalLink, Share2, Square, X, Settings2, RefreshCw, History, Plug } from 'lucide-react';
import {
  useAssistants,
  setAssistantEnabled,
  retryAssistant,
  type AssistantsState,
  type BridgeState,
} from './bridge';
import { describeAssistant, TONE_COLORS, type AssistantStatus, type AssistantTone } from './assistantStatus';
import { store, useStore } from '../app/store';
import { addClaudeDesktopConnectorNative, canAddClaudeDesktopConnector, getMcpHelperPathNative, isTauri } from '@landscapelogics/platform';
import { edition } from '@landscapelogics/edition';
import { Button, Dialog, StatusDot, TextInput } from '../ui/kit';
import { AnchoredMenu } from '../ui/AnchoredMenu';
import { ASSISTANT_IDS, ASSISTANT_NAMES as NAMES, setupApps, type AssistantId, type ConnectorLaunch } from './assistantSetup';
import { pairCommand } from './relayProtocol';
import type { McpRelayPairStatus } from '../cloud/functions';

function statusContext() {
  const hostedPage = typeof location !== 'undefined' && location.protocol === 'https:' && !isTauri();
  return { now: Date.now(), host: isTauri() ? ('windows' as const) : ('web' as const), hostedPage };
}

export function describe(st: BridgeState, which: keyof AssistantsState): AssistantStatus {
  return describeAssistant(st, NAMES[which], statusContext());
}

/** Re-renders every second while an assistant is on, so "working for 12 s" and "not found" stay current. */
function useTicker(on: boolean) {
  const [, tick] = useState(0);
  useEffect(() => {
    if (!on) return;
    const t = setInterval(() => tick((n) => n + 1), 1000);
    return () => clearInterval(t);
  }, [on]);
}

const TONE_RANK: Record<AssistantTone, number> = { busy: 4, error: 3, ok: 2, searching: 1, off: 0 };

/** Status block for one assistant: what is happening, and what to do about it. */
export function AssistantStatusBlock(p: { which: keyof AssistantsState; st: BridgeState; onSetUp?: () => void; compact?: boolean }) {
  const d = describe(p.st, p.which);
  // Retry and setup help only when the link itself is the problem, not when a connected assistant's action failed.
  const showActions = p.st.status !== 'connected' && (d.tone === 'error' || d.tone === 'searching');
  return (
    <div
      role="status"
      aria-live="polite"
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: 3,
        padding: p.compact ? '4px 8px 6px 30px' : '8px 10px',
        borderRadius: 6,
        fontSize: 12,
        background: p.compact ? undefined : d.tone === 'error' ? 'rgba(255,107,107,0.10)' : 'rgba(134,142,150,0.08)',
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: 6, fontWeight: 600 }}>
        <span style={{ width: 8, height: 8, borderRadius: 4, background: TONE_COLORS[d.tone], display: 'inline-block', flex: 'none' }} />
        {d.title}
      </div>
      <div style={{ opacity: 0.8, lineHeight: 1.35 }}>{d.detail}</div>
      {d.fix && <div style={{ opacity: 0.8, lineHeight: 1.35 }}>{d.fix}</div>}
      {showActions && (
        <div style={{ display: 'flex', gap: 6, marginTop: 2 }}>
          <button className="btn btn-sm btn-ghost" style={{ color: 'inherit', padding: '2px 6px' }} onClick={() => retryAssistant(p.which)}>
            <RefreshCw size={12} /> Retry now
          </button>
          {p.onSetUp && (
            <button className="btn btn-sm btn-ghost" style={{ color: 'inherit', padding: '2px 6px' }} onClick={p.onSetUp}>
              <Settings2 size={12} /> Set Up…
            </button>
          )}
        </div>
      )}
    </div>
  );
}

export function AssistantsButton(p: { dark?: boolean; align?: 'left' | 'right'; dropUp?: boolean }) {
  const all = useAssistants();
  const inEditor = useStore((s) => s.screen === 'editor' && !s.viewOnly);
  const [open, setOpen] = useState(false);
  const btnRef = useRef<HTMLButtonElement>(null);

  const enabled = ASSISTANT_IDS.filter((k) => all[k].enabled);
  const anyConnected = ASSISTANT_IDS.some((k) => all[k].status === 'connected');
  useTicker(enabled.length > 0);
  // The toolbar shows the assistant that most needs attention: working, then failing, then connected.
  const lead = enabled.map((k) => ({ k, d: describe(all[k], k) })).sort((a, b) => TONE_RANK[b.d.tone] - TONE_RANK[a.d.tone])[0];
  const dotColor = lead ? TONE_COLORS[lead.d.tone] : TONE_COLORS.off;
  const short: Record<AssistantTone, string> = { busy: 'working…', error: 'needs attention', ok: 'connected', searching: 'looking…', off: 'off' };
  // Problems and work in progress say what is happening ("Gemini not found", "Claude is rendering 3D…").
  const label = !lead ? 'Assistants' : lead.d.tone === 'error' || lead.d.tone === 'busy' ? lead.d.title : `${NAMES[lead.k]} ${short[lead.d.tone]}`;
  const openSetup = (which?: AssistantId) => {
    setOpen(false);
    openAssistantSetup(which);
  };

  return (
    <div className="assistants-wrap">
      <button
        ref={btnRef}
        type="button"
        className={'toolbar-pill assistants-btn' + (anyConnected ? ' connected' : '') + (open ? ' active' : '')}
        onClick={() => setOpen((v) => !v)}
        aria-haspopup="menu"
        aria-expanded={open}
        title={lead ? `${lead.d.title}. ${lead.d.detail}` : 'Design with Claude, ChatGPT, Gemini, Grok or GitHub Copilot'}
        aria-label={lead ? `Assistants: ${lead.d.title}` : 'Assistants'}
      >
        <MessageSquare size={14} />
        <StatusDot color={dotColor} size={7} />
        <span>{label}</span>
      </button>

      {open && (
        <AnchoredMenu
          anchorRef={btnRef}
          align={p.align ?? 'left'}
          className="assistants-menu"
          role="menu"
          ariaLabel="AI Assistants"
          onClose={() => setOpen(false)}
        >
          {inEditor && edition.AiDesignDialog && (
            <>
              <button
                type="button"
                role="menuitem"
                className="assistants-menu-item"
                onClick={() => {
                  setOpen(false);
                  store.set({ dialog: { kind: 'ai-design', data: { mode: 'proposals' } } });
                }}
              >
                <Wand2 size={14} />
                <span>AI Proposal Options…</span>
              </button>
              <button
                type="button"
                role="menuitem"
                className="assistants-menu-item"
                onClick={() => {
                  setOpen(false);
                  store.set({ dialog: { kind: 'ai-design', data: { mode: 'edit' } } });
                }}
              >
                <Wand2 size={14} />
                <span>Edit Design with AI…</span>
              </button>
              <button
                type="button"
                role="menuitem"
                className="assistants-menu-item"
                onClick={() => {
                  setOpen(false);
                  store.set({ dialog: { kind: 'ai-design', data: { mode: 'history' } } });
                }}
              >
                <History size={14} />
                <span>Saved AI Options &amp; Edits…</span>
              </button>
              <div className="ctx-sep" role="separator" />
            </>
          )}

          {enabled.map((k) => (
            <AssistantStatusBlock key={k} which={k} st={all[k]} onSetUp={() => openSetup(k)} compact />
          ))}

          <button type="button" role="menuitem" className="assistants-menu-item" onClick={() => openSetup()}>
            <Settings2 size={14} />
            <span>Set Up AI Assistants…</span>
            {enabled.length > 0 && <span className="assistants-count">{enabled.length} on</span>}
          </button>
        </AnchoredMenu>
      )}
    </div>
  );
}

/** Opens the setup dialog, on one assistant if given. The Windows Tools menu uses the same dialog. */
export function openAssistantSetup(which?: AssistantId) {
  store.set({ dialog: { kind: 'chatgpt', data: which ? { assistant: which } : undefined } });
}

const PATH_KEY = 'groundwork.connectorPath.v1';
const LAST_KEY = 'landscapelogics.assistantSetup.last.v1';

/** The setup dialog (kept under its old name, which the dialog switch and the Windows menu use). */
export function ChatGPTDialog({ onClose, initial }: { onClose: () => void; initial?: AssistantId }) {
  return <AssistantSetupDialog onClose={onClose} initial={initial} />;
}

/** Where the web app's connector lives on this computer, saved in this browser. */
function useConnectorPath() {
  const [path, setPath] = useState(() => {
    try {
      return localStorage.getItem(PATH_KEY) || '';
    } catch {
      return '';
    }
  });
  useEffect(() => {
    try {
      if (path.trim()) localStorage.setItem(PATH_KEY, path.trim());
      else localStorage.removeItem(PATH_KEY);
    } catch {
      /* ignore */
    }
  }, [path]);
  return [path, setPath] as const;
}

function onWindowsComputer() {
  return typeof navigator !== 'undefined' && /Win/i.test(navigator.userAgent);
}

/** One dialog for every assistant: pick it, follow its steps or copy its config, and see whether it's connected. */
function AssistantSetupDialog({ onClose, initial }: { onClose: () => void; initial?: AssistantId }) {
  const desktop = isTauri();
  const all = useAssistants();
  const projectName = useStore((s) => (s.screen === 'editor' ? s.project.name : ''));
  const dialogData = useStore((s) => s.dialog?.data) as { assistant?: AssistantId } | undefined;
  useTicker(ASSISTANT_IDS.some((k) => all[k].enabled));

  const [which, setWhich] = useState<AssistantId>(() => {
    const asked = initial ?? dialogData?.assistant;
    if (asked && ASSISTANT_IDS.includes(asked)) return asked;
    try {
      const last = localStorage.getItem(LAST_KEY) as AssistantId | null;
      if (last && ASSISTANT_IDS.includes(last)) return last;
    } catch {
      /* ignore */
    }
    return 'claude';
  });
  useEffect(() => {
    try {
      localStorage.setItem(LAST_KEY, which);
    } catch {
      /* ignore */
    }
  }, [which]);

  const [path, setPath] = useConnectorPath();
  const [helperPath, setHelperPath] = useState('%LOCALAPPDATA%\\Programs\\Landscape Logics\\landscapelogics-mcp.exe');
  useEffect(() => {
    if (desktop) void getMcpHelperPathNative().then(setHelperPath).catch(() => undefined);
  }, [desktop]);

  const launch: ConnectorLaunch = desktop
    ? { command: helperPath, args: [], serverName: 'landscapelogics-windows', windows: true }
    : { command: 'node', args: [path.trim() || '/path/to/landscapelogics/mcp/server.mjs'], serverName: 'landscapelogics', windows: onWindowsComputer() };

  const apps = setupApps(which, launch);
  const [appByAssistant, setAppByAssistant] = useState<Partial<Record<AssistantId, string>>>({});
  const app = apps.find((a) => a.id === appByAssistant[which]) ?? apps[0];

  const [copied, setCopied] = useState<string | null>(null);
  const st = all[which];
  const name = NAMES[which];
  const copyText = async (text: string, key: string) => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(key);
      setTimeout(() => setCopied((c) => (c === key ? null : c)), 2000);
      // Copying a config is the setup itself, so turn the assistant on: the app then connects as soon as it starts.
      // ChatGPT stays a deliberate "Share This Project".
      if (which !== 'chatgpt' && !st.enabled) setAssistantEnabled(which, true);
    } catch {
      store.toast('Could not copy to clipboard', 'error');
    }
  };

  const [claudeDesktop, setClaudeDesktop] = useState<{ busy: boolean; ok?: boolean; message?: string }>({ busy: false });
  const addToClaudeDesktop = async () => {
    setClaudeDesktop({ busy: true });
    try {
      const r = await addClaudeDesktopConnectorNative();
      setClaudeDesktop({ busy: false, ...r });
      if (r.ok && !all.claude.enabled) setAssistantEnabled('claude', true);
    } catch (e) {
      setClaudeDesktop({ busy: false, ok: false, message: e instanceof Error ? e.message : String(e) });
    }
  };
  const oneClickClaude = desktop && app.id === 'claude-desktop' && canAddClaudeDesktopConnector();

  const note = { fontSize: 12, color: 'var(--text-2)', lineHeight: 1.45 };
  const codeStyle = {
    margin: 0,
    padding: 10,
    borderRadius: 8,
    background: 'var(--bg)',
    color: 'var(--text)',
    border: '1px solid var(--border)',
    fontSize: 11.5,
    overflowX: 'auto' as const,
    whiteSpace: 'pre' as const,
  };

  const toggle =
    which === 'chatgpt' ? (
      st.enabled ? (
        <Button small icon={<Square size={13} />} onClick={() => setAssistantEnabled('chatgpt', false)}>
          Stop Sharing
        </Button>
      ) : (
        <Button small variant="primary" icon={<Share2 size={13} />} disabled={!projectName} onClick={() => setAssistantEnabled('chatgpt', true)}>
          Share This Project
        </Button>
      )
    ) : (
      <Button small variant={st.enabled ? 'default' : 'primary'} icon={<Plug size={13} />} onClick={() => setAssistantEnabled(which, !st.enabled)}>
        {st.enabled ? 'Turn Off' : 'Turn On'}
      </Button>
    );

  return (
    <Dialog
      title="Set Up AI Assistants"
      icon={<MessageSquare size={16} />}
      size="lg"
      onClose={onClose}
      foot={
        <Button variant="primary" onClick={onClose}>
          Done
        </Button>
      }
    >
      <div style={note}>
        Pick your assistant and add the Landscape Logics connector to it once. Every change it makes shows up live in your design and can be undone.
      </div>

      <div role="tablist" aria-label="Assistant" style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
        {ASSISTANT_IDS.map((k) => {
          const d = describe(all[k], k);
          return (
            <Button key={k} small active={k === which} role="tab" aria-selected={k === which} onClick={() => setWhich(k)} title={d.title}>
              <StatusDot color={TONE_COLORS[d.tone]} size={7} />
              {NAMES[k]}
            </Button>
          );
        })}
      </div>

      <div style={{ display: 'flex', alignItems: 'flex-start', gap: 8 }}>
        <div style={{ flex: 1, minWidth: 0 }}>
          {which === 'chatgpt' && !st.enabled ? (
            <div style={{ ...note, padding: '8px 10px' }}>
              {projectName ? <>Share This Project lets ChatGPT read and edit &quot;{projectName}&quot;.</> : 'Open a project to share it with ChatGPT.'}
            </div>
          ) : (
            <AssistantStatusBlock which={which} st={st} />
          )}
        </div>
        <div style={{ paddingTop: 4 }}>{toggle}</div>
      </div>

      {!desktop && (
        <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
          <strong style={{ fontSize: 12 }}>Connector on this computer</strong>
          <div style={note}>
            One-time: install Node.js 18 or newer, run <code>npm install</code> in the project&apos;s <code>mcp</code> folder, and enter where{' '}
            <code>server.mjs</code> is. The steps below fill it in.
          </div>
          <TextInput value={path} onChange={setPath} placeholder="/Users/you/Developer/landscapelogics/mcp/server.mjs" />
        </div>
      )}

      {!desktop && edition.cloud && (
        <RelayPairingPanel
          path={path.trim() || '/path/to/landscapelogics/mcp/server.mjs'}
          channel={which}
          hosted={typeof location !== 'undefined' && location.protocol === 'https:'}
          note={note}
          codeStyle={codeStyle}
          copied={copied}
          onCopy={copyText}
        />
      )}

      {apps.length > 1 && (
        <div role="tablist" aria-label={`${name} app`} style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
          {apps.map((a) => (
            <Button key={a.id} small variant="ghost" active={a.id === app.id} role="tab" aria-selected={a.id === app.id} onClick={() => setAppByAssistant((m) => ({ ...m, [which]: a.id }))}>
              {a.label}
            </Button>
          ))}
        </div>
      )}

      <div style={{ border: '1px solid var(--border)', borderRadius: 10, padding: 14, display: 'flex', flexDirection: 'column', gap: 10 }}>
        <strong style={{ fontSize: 13 }}>{app.label}</strong>
        {app.note && <div style={note}>{app.note}</div>}

        {oneClickClaude && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
            <div style={note}>Press the button once, then quit and reopen Claude Desktop. Your other Claude settings are kept, and the old file is backed up.</div>
            <div className="btn-row">
              <Button small variant="primary" disabled={claudeDesktop.busy} onClick={() => void addToClaudeDesktop()}>
                {claudeDesktop.busy ? 'Adding…' : claudeDesktop.ok ? 'Added to Claude Desktop' : 'Add to Claude Desktop'}
              </Button>
            </div>
            {claudeDesktop.message && <div style={{ fontSize: 12, color: claudeDesktop.ok ? undefined : 'var(--error-text, var(--danger))' }}>{claudeDesktop.message}</div>}
            <div style={{ ...note, opacity: 0.7 }}>Or set it up by hand:</div>
          </div>
        )}

        <ol style={{ margin: 0, paddingLeft: 18, display: 'flex', flexDirection: 'column', gap: 10 }}>
          {app.steps.map((step, i) => {
            const key = `${app.id}-${i}`;
            return (
              <li key={key} style={{ fontSize: 12 }}>
                <div style={{ ...note, marginBottom: step.code ? 6 : 0 }}>{step.text}</div>
                {step.code && (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                    <pre style={codeStyle}>{step.code}</pre>
                    <div className="btn-row">
                      <Button small icon={copied === key ? <Check size={13} /> : <Copy size={13} />} onClick={() => void copyText(step.code!, key)}>
                        {copied === key ? 'Copied' : (step.copyLabel ?? 'Copy')}
                      </Button>
                    </div>
                  </div>
                )}
              </li>
            );
          })}
        </ol>

        <a href={app.docs.url} target="_blank" rel="noreferrer" style={{ fontSize: 12, display: 'inline-flex', alignItems: 'center', gap: 4, color: 'var(--accent-bright)' }}>
          <ExternalLink size={12} /> {app.docs.label}
        </a>
      </div>

      {which !== 'chatgpt' && (
        <div style={{ ...note, opacity: 0.75 }}>Copying a config turns {name} on here, so Landscape Logics connects as soon as {name} starts the connector.</div>
      )}
      {!desktop && (
        <div className="tip" style={{ marginTop: 0 }}>
          On <code>https://app.landscapelogics.com</code>, pair this computer and start the connector with the pairing command. The cloud relay works in
          Safari, Chrome and other browsers. On this computer, <code>http://localhost:7520</code> still uses the local connection.
        </div>
      )}
    </Dialog>
  );
}

function RelayPairingPanel(p: {
  path: string;
  channel: AssistantId;
  hosted: boolean;
  note: { fontSize: number; color: string; lineHeight: number };
  codeStyle: Record<string, unknown>;
  copied: string | null;
  onCopy: (text: string, key: string) => Promise<void>;
}) {
  const [status, setStatus] = useState<McpRelayPairStatus | null>(null);
  const [token, setToken] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const refresh = async () => {
    try {
      const { mcpRelayPair } = await import('../cloud/functions');
      setStatus(await mcpRelayPair('status'));
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  };
  useEffect(() => {
    void refresh();
  }, []);

  const run = async (action: 'create' | 'revoke') => {
    setBusy(true);
    try {
      const { mcpRelayPair } = await import('../cloud/functions');
      const next = await mcpRelayPair(action);
      setStatus(next);
      setToken(next.token ?? null);
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };

  const command = token ? pairCommand(p.path, token, p.channel) : null;

  return (
    <div style={{ border: '1px solid var(--border)', borderRadius: 10, padding: 14, display: 'flex', flexDirection: 'column', gap: 8 }}>
      <strong style={{ fontSize: 13 }}>Cloud relay for https://app.landscapelogics.com</strong>
      <div style={p.note}>
        {p.hosted
          ? 'This page cannot open a local WebSocket (Safari blocks it, and Chrome asks for local-network permission). Pair this computer once. The pairing stays in ~/.landscapelogics/relay.json and only this account’s connector can use it. Revoke it here at any time.'
          : 'Optional on localhost. Use it when you want the hosted site; the local connection still works here without pairing.'}
      </div>
      {status?.set && !token && (
        <div style={p.note}>
          Paired{status.last4 ? ` (token ends in ${status.last4})` : ''}. Create a new token to pair this computer again; the old token stops working.
        </div>
      )}
      {token && command && (
        <>
          <div style={p.note}>Copy this token now. It is shown once. Then run the command so the connector saves it.</div>
          <pre style={p.codeStyle as never}>{token}</pre>
          <div className="btn-row">
            <Button small icon={p.copied === 'relay-token' ? <Check size={13} /> : <Copy size={13} />} onClick={() => void p.onCopy(token, 'relay-token')}>
              {p.copied === 'relay-token' ? 'Copied' : 'Copy Token'}
            </Button>
          </div>
          <pre style={p.codeStyle as never}>{command}</pre>
          <div className="btn-row">
            <Button small icon={p.copied === 'relay-cmd' ? <Check size={13} /> : <Copy size={13} />} onClick={() => void p.onCopy(command, 'relay-cmd')}>
              {p.copied === 'relay-cmd' ? 'Copied' : 'Copy Pairing Command'}
            </Button>
          </div>
        </>
      )}
      {error && <div style={{ fontSize: 12, color: 'var(--error-text, var(--danger))' }}>{error}</div>}
      <div className="btn-row">
        <Button small variant="primary" disabled={busy} onClick={() => void run('create')}>
          {status?.set ? 'Create New Pairing Token' : 'Create Pairing Token'}
        </Button>
        {status?.set && (
          <Button small disabled={busy} onClick={() => void run('revoke')}>
            Revoke Pairing
          </Button>
        )}
      </div>
    </div>
  );
}
