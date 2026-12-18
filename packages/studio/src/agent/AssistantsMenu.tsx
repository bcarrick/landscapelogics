// Assistants toolbar menu (Claude, ChatGPT, Gemini) and the setup dialog for the local MCP connector. Each
// assistant runs its own copy of the connector on its own port; the app connects to the ones the user turns on here.
// The web app's connector is mcp/server.mjs (run with Node); Landscape Logics for Windows bundles it as landscapelogics-mcp.exe.
import { useEffect, useRef, useState } from 'react';
import { MessageSquare, Sparkles, Wand2, Check, Copy, ExternalLink, Share2, Square, X, Settings2, RefreshCw, History } from 'lucide-react';
import {
  useAssistants,
  setBridgeEnabled,
  setGeminiEnabled,
  shareProjectWithChatGPT,
  stopSharingWithChatGPT,
  retryAssistant,
  type AssistantsState,
  type BridgeState,
} from './bridge';
import { describeAssistant, TONE_COLORS, type AssistantStatus, type AssistantTone } from './assistantStatus';
import { store, useStore } from '../app/store';
import { addClaudeDesktopConnectorNative, canAddClaudeDesktopConnector, getMcpHelperPathNative, isTauri } from '@landscapelogics/platform';
import { edition } from '@landscapelogics/edition';
import { Button, TextInput } from '../ui/kit';

const NAMES: Record<keyof AssistantsState, string> = { claude: 'Claude', chatgpt: 'ChatGPT', gemini: 'Gemini' };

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
  const { claude, chatgpt, gemini } = all;
  const inEditor = useStore((s) => s.screen === 'editor' && !s.viewOnly);
  const [open, setOpen] = useState(false);
  const wrapRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const onDown = (e: MouseEvent) => {
      if (wrapRef.current && !wrapRef.current.contains(e.target as Node)) setOpen(false);
    };
    window.addEventListener('mousedown', onDown);
    return () => window.removeEventListener('mousedown', onDown);
  }, [open]);

  const anyConnected = claude.status === 'connected' || chatgpt.status === 'connected' || gemini.status === 'connected';
  const anyEnabled = claude.enabled || chatgpt.enabled || gemini.enabled;
  useTicker(anyEnabled);
  // The toolbar shows the assistant that most needs attention: working, then failing, then connected.
  const order: (keyof AssistantsState)[] = ['claude', 'chatgpt', 'gemini'];
  const lead = order
    .filter((k) => all[k].enabled)
    .map((k) => ({ k, d: describe(all[k], k) }))
    .sort((a, b) => TONE_RANK[b.d.tone] - TONE_RANK[a.d.tone])[0];
  const dotColor = lead ? TONE_COLORS[lead.d.tone] : TONE_COLORS.off;
  const short: Record<AssistantTone, string> = { busy: 'working…', error: 'needs attention', ok: 'connected', searching: 'looking…', off: 'off' };
  // Problems and work in progress say what is happening ("Gemini not found", "Claude is rendering 3D…").
  const label = !lead ? 'Assistants' : lead.d.tone === 'error' || lead.d.tone === 'busy' ? lead.d.title : `${NAMES[lead.k]} ${short[lead.d.tone]}`;
  const openSetup = () => {
    setOpen(false);
    store.set({ dialog: { kind: 'chatgpt' } });
  };

  return (
    <div ref={wrapRef} style={{ position: 'relative' }}>
      <button
        className={'btn btn-sm ' + (p.dark ? 'btn-ghost' : '')}
        style={
          p.dark
            ? {
                color: 'var(--text)',
                borderColor: 'var(--border-strong)',
                background: anyConnected ? 'rgba(81,207,102,0.18)' : 'var(--panel-2)',
              }
            : undefined
        }
        onClick={() => setOpen((v) => !v)}
        title={lead ? `${lead.d.title}. ${lead.d.detail}` : 'Connect ChatGPT or Claude to design in Landscape Logics'}
        aria-label={lead ? `Assistants: ${lead.d.title}` : 'Assistants'}
      >
        <MessageSquare size={14} />
        <span style={{ width: 8, height: 8, borderRadius: 4, background: dotColor, display: 'inline-block' }} />
        {label}
      </button>

      {open && (
        <div
          style={{
            position: 'absolute',
            ...(p.align === 'left' ? { left: 0 } : { right: 0 }),
            ...(p.dropUp ? { bottom: 'calc(100% + 6px)' } : { top: 'calc(100% + 6px)' }),
            minWidth: 230,
            maxWidth: 340,
            background: 'var(--panel)',
            color: 'var(--text)',
            border: '1px solid var(--border-strong)',
            borderRadius: 8,
            boxShadow: '0 10px 30px rgba(0,0,0,0.4)',
            padding: 6,
            zIndex: 200,
            display: 'flex',
            flexDirection: 'column',
            gap: 4,
          }}
        >
          {inEditor && edition.AiDesignDialog && (
            <>
              <button
                className="btn btn-sm btn-ghost"
                style={{ justifyContent: 'flex-start', color: 'var(--text)' }}
                onClick={() => {
                  setOpen(false);
                  store.set({ dialog: { kind: 'ai-design', data: { mode: 'proposals' } } });
                }}
              >
                <Wand2 size={14} />
                AI Proposal Options…
              </button>
              <button
                className="btn btn-sm btn-ghost"
                style={{ justifyContent: 'flex-start', color: 'var(--text)' }}
                onClick={() => {
                  setOpen(false);
                  store.set({ dialog: { kind: 'ai-design', data: { mode: 'edit' } } });
                }}
              >
                <Wand2 size={14} />
                Edit Design with AI…
              </button>
              <button
                className="btn btn-sm btn-ghost"
                style={{ justifyContent: 'flex-start', color: 'var(--text)' }}
                onClick={() => {
                  setOpen(false);
                  store.set({ dialog: { kind: 'ai-design', data: { mode: 'history' } } });
                }}
              >
                <History size={14} />
                Saved AI Options &amp; Edits…
              </button>
              <div style={{ height: 1, background: 'var(--border)', margin: '2px 4px' }} />
            </>
          )}

          <button
            className="btn btn-sm btn-ghost"
            style={{ justifyContent: 'flex-start', color: 'var(--text)' }}
            onClick={() => {
              setBridgeEnabled(!claude.enabled);
              setOpen(false);
            }}
          >
            <Sparkles size={14} />
            {claude.enabled ? 'Disconnect Claude' : 'Connect Claude'}
            {claude.status === 'connected' && <span style={{ marginLeft: 'auto', fontSize: 11, color: 'var(--success-text, #51cf66)' }}>Live</span>}
          </button>
          {claude.enabled && <AssistantStatusBlock which="claude" st={claude} onSetUp={openSetup} compact />}

          <button
            className="btn btn-sm btn-ghost"
            style={{ justifyContent: 'flex-start', color: 'var(--text)' }}
            onClick={() => {
              setGeminiEnabled(!gemini.enabled);
              setOpen(false);
            }}
          >
            <Sparkles size={14} />
            {gemini.enabled ? 'Disconnect Gemini (Antigravity)' : 'Connect Gemini (Antigravity)'}
            {gemini.status === 'connected' && <span style={{ marginLeft: 'auto', fontSize: 11, color: 'var(--success-text, #51cf66)' }}>Live</span>}
          </button>
          {gemini.enabled && <AssistantStatusBlock which="gemini" st={gemini} onSetUp={openSetup} compact />}

          {chatgpt.enabled && (
            <button
              className="btn btn-sm btn-ghost"
              style={{ justifyContent: 'flex-start', color: 'var(--error-text, #ff8787)' }}
              onClick={() => {
                stopSharingWithChatGPT();
                setOpen(false);
              }}
            >
              <Square size={14} />
              Stop Sharing with ChatGPT
            </button>
          )}
          {chatgpt.enabled && <AssistantStatusBlock which="chatgpt" st={chatgpt} onSetUp={openSetup} compact />}

          <div style={{ height: 1, background: 'var(--border)', margin: '2px 4px' }} />

          <button
            className="btn btn-sm btn-ghost"
            style={{ justifyContent: 'flex-start', color: 'var(--text)' }}
            onClick={openSetup}
          >
            <Settings2 size={14} />
            Set Up Assistants…
            {chatgpt.enabled && <span style={{ marginLeft: 'auto', fontSize: 11, color: 'var(--success-text, #51cf66)' }}>Active</span>}
          </button>
        </div>
      )}
    </div>
  );
}

const PATH_KEY = 'groundwork.connectorPath.v1';
type CopyKey = 'claude-desktop' | 'claude-code' | 'codex' | 'gemini';


export function ChatGPTDialog({ onClose }: { onClose: () => void }) {
  return isTauri() ? <WindowsConnectorSetup onClose={onClose} /> : <NodeConnectorSetup onClose={onClose} />;
}

/** Setup for the web app: the connector is mcp/server.mjs in this project, run with Node. */
function NodeConnectorSetup({ onClose }: { onClose: () => void }) {
  const projectName = useStore((s) => (s.screen === 'editor' ? s.project.name : ''));
  const { claude, chatgpt, gemini } = useAssistants();
  useTicker(claude.enabled || chatgpt.enabled || gemini.enabled);
  const [path, setPath] = useState(() => {
    try {
      return localStorage.getItem(PATH_KEY) || '';
    } catch {
      return '';
    }
  });
  const [copied, setCopied] = useState<CopyKey | null>(null);

  useEffect(() => {
    try {
      if (path.trim()) localStorage.setItem(PATH_KEY, path.trim());
      else localStorage.removeItem(PATH_KEY);
    } catch {
      /* ignore */
    }
  }, [path]);

  const server = path.trim() || '/path/to/landscapelogics/mcp/server.mjs';
  const q = (v: string) => (/\s/.test(v) ? `"${v}"` : v);
  const mcpJson = (name: string, args: string[]) => JSON.stringify({ mcpServers: { [name]: { command: 'node', args: [server, ...args] } } }, null, 2);

  const claudeDesktop = mcpJson('landscapelogics', []);
  const claudeCode = `claude mcp add landscapelogics -- node ${q(server)}`;
  const codex = ['[mcp_servers.landscapelogics]', 'command = "node"', `args = [${JSON.stringify(server)}, "--client", "chatgpt"]`].join('\n');
  const geminiCfg = mcpJson('landscapelogics', ['--client', 'gemini']);

  const copyText = async (text: string, which: CopyKey) => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(which);
      setTimeout(() => setCopied((c) => (c === which ? null : c)), 2000);
    } catch {
      store.toast('Could not copy to clipboard', 'error');
    }
  };

  const CopyBtn = ({ which, text, label }: { which: CopyKey; text: string; label: string }) => (
    <Button small icon={copied === which ? <Check size={13} /> : <Copy size={13} />} onClick={() => void copyText(text, which)}>
      {copied === which ? 'Copied' : label}
    </Button>
  );
  const Code = ({ children }: { children: string }) => (
    <pre style={{ margin: 0, padding: 8, borderRadius: 6, background: '#14171c', color: '#dbe4ee', fontSize: 11, overflowX: 'auto', whiteSpace: 'pre' }}>{children}</pre>
  );
  const card = { border: '1px solid var(--border)', borderRadius: 8, padding: 12, display: 'flex', flexDirection: 'column' as const, gap: 8 };
  const head = { display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 };
  const note = { fontSize: 12, opacity: 0.85 };

  return (
    <div className="modal-back" onPointerDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="modal wide" style={{ maxWidth: 660 }}>
        <div className="modal-head">
          <MessageSquare size={16} />
          <span className="grow">Design with AI Assistants</span>
          <button className="icon-btn" onClick={onClose} aria-label="Close">
            <X size={16} />
          </button>
        </div>

        <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
          <div style={note}>
            Claude, ChatGPT (Codex) and Gemini (Antigravity) can design in Landscape Logics through the connector in this project&apos;s{' '}
            <code>mcp/</code> folder. The assistant starts the connector on your computer; you turn the assistant on here, and every change it makes appears
            live and can be undone. One-time setup: install Node.js 18+, then run <code>npm install</code> in the <code>mcp</code> folder.
          </div>

          <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
            <strong style={{ fontSize: 12 }}>Connector location on this computer</strong>
            <TextInput value={path} onChange={setPath} placeholder="/Users/you/Developer/landscapelogics/mcp/server.mjs" />
            <div style={{ fontSize: 11, opacity: 0.7 }}>Fills in the setup snippets below. Saved in this browser only.</div>
          </div>

          <div style={card}>
            <div style={head}>
              <strong style={{ fontSize: 13 }}>1. Claude (Desktop or Code)</strong>
              <Button small variant={claude.enabled ? 'default' : 'primary'} onClick={() => setBridgeEnabled(!claude.enabled)}>
                {claude.enabled ? 'Disconnect Claude' : 'Connect Claude'}
              </Button>
            </div>
            <AssistantStatusBlock which="claude" st={claude} />
            <div style={note}>
              Claude Desktop: <b>Settings → Developer → Edit Config</b>, add this to <code>mcpServers</code>, and restart Claude.
            </div>
            <Code>{claudeDesktop}</Code>
            <div style={note}>Claude Code: run this once in a terminal.</div>
            <Code>{claudeCode}</Code>
            <div className="btn-row">
              <CopyBtn which="claude-desktop" text={claudeDesktop} label="Copy Desktop Config" />
              <CopyBtn which="claude-code" text={claudeCode} label="Copy Claude Code Command" />
            </div>
          </div>

          <div style={card}>
            <div style={head}>
              <strong style={{ fontSize: 13 }}>2. ChatGPT (Codex)</strong>
              {chatgpt.enabled ? (
                <Button small icon={<Square size={13} />} onClick={stopSharingWithChatGPT}>
                  Stop Sharing
                </Button>
              ) : (
                <Button small variant="primary" icon={<Share2 size={13} />} onClick={shareProjectWithChatGPT}>
                  Share This Project
                </Button>
              )}
            </div>
            {chatgpt.enabled ? <AssistantStatusBlock which="chatgpt" st={chatgpt} /> : <div style={note}>{projectName ? <>Not sharing &quot;{projectName}&quot; with ChatGPT</> : 'Open a project to share it with ChatGPT'}</div>}
            <div style={note}>
              Add the connector to Codex in <code>~/.codex/config.toml</code> (used by the Codex CLI, IDE extension and app), or as a STDIO server with command{' '}
              <code>node</code> and these arguments in ChatGPT&apos;s MCP settings.
            </div>
            <Code>{codex}</Code>
            <div className="btn-row">
              <CopyBtn which="codex" text={codex} label="Copy Codex Config" />
            </div>
          </div>

          <div style={card}>
            <div style={head}>
              <strong style={{ fontSize: 13 }}>3. Gemini (Antigravity)</strong>
              <Button small variant={gemini.enabled ? 'default' : 'primary'} icon={<Sparkles size={13} />} onClick={() => setGeminiEnabled(!gemini.enabled)}>
                {gemini.enabled ? 'Disconnect Gemini' : 'Connect Gemini'}
              </Button>
            </div>
            <AssistantStatusBlock which="gemini" st={gemini} />
            <div style={note}>
              Add this to Antigravity&apos;s <code>mcp_config.json</code> (MCP servers → Manage → View raw config).
            </div>
            <Code>{geminiCfg}</Code>
            <div className="btn-row">
              <CopyBtn which="gemini" text={geminiCfg} label="Copy Antigravity Config" />
            </div>
          </div>

          <div className="tip" style={{ marginTop: 0 }}>
            The connector also serves Landscape Logics at <code>http://localhost:7520</code>, which connects most reliably. On the hosted site, allow the
            browser&apos;s prompt to access apps on your device if it asks.
          </div>
        </div>

        <div className="modal-foot">
          <Button variant="primary" onClick={onClose}>
            Done
          </Button>
        </div>
      </div>
    </div>
  );
}

/** Setup for Landscape Logics for Windows: the connector is the landscapelogics-mcp.exe helper the installer bundles. */
function WindowsConnectorSetup({ onClose }: { onClose: () => void }) {
  const projectName = useStore((s) => (s.screen === 'editor' ? s.project.name : ''));
  const { claude, chatgpt, gemini } = useAssistants();
  useTicker(claude.enabled || chatgpt.enabled || gemini.enabled);
  const [helperPath, setHelperPath] = useState('%LOCALAPPDATA%\\Programs\\Landscape Logics\\landscapelogics-mcp.exe');
  const [copied, setCopied] = useState<'tunnel' | 'path' | 'claude' | 'gemini' | null>(null);
  const [claudeDesktop, setClaudeDesktop] = useState<{ busy: boolean; ok?: boolean; message?: string }>({ busy: false });
  const addToClaudeDesktop = async () => {
    setClaudeDesktop({ busy: true });
    try {
      setClaudeDesktop({ busy: false, ...(await addClaudeDesktopConnectorNative()) });
    } catch (e) {
      setClaudeDesktop({ busy: false, ok: false, message: e instanceof Error ? e.message : String(e) });
    }
  };

  useEffect(() => {
    void getMcpHelperPathNative().then(setHelperPath).catch(() => undefined);
  }, []);

  const tunnelCommand = [
    '$env:CONTROL_PLANE_TUNNEL_ID = Read-Host "Tunnel ID"',
    '$env:CONTROL_PLANE_API_KEY = Read-Host "Tunnel runtime key"',
    `$groundworkHelper = '${helperPath}'`,
    'tunnel-client init --sample sample_mcp_stdio_local --profile groundwork `',
    '  --tunnel-id "$env:CONTROL_PLANE_TUNNEL_ID" `',
    '  --mcp-command "`"$groundworkHelper`" --client chatgpt"',
    'tunnel-client doctor --profile groundwork --explain',
    'tunnel-client run --profile groundwork',
  ].join('\n');

  const claudeCodeCommand = `claude mcp add landscapelogics-windows -- "${helperPath}"`;
  const antigravityConfig = JSON.stringify(
    {
      mcpServers: {
        'landscapelogics-windows': {
          command: helperPath,
          args: ['--client', 'gemini'],
        },
      },
    },
    null,
    2,
  );

  const copyText = async (text: string, which: 'tunnel' | 'path' | 'claude' | 'gemini') => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(which);
      setTimeout(() => setCopied((c) => (c === which ? null : c)), 2000);
    } catch {
      store.toast('Could not copy to clipboard', 'error');
    }
  };

  return (
    <div className="modal-back" onPointerDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="modal wide" style={{ maxWidth: 640 }}>
        <div className="modal-head">
          <MessageSquare size={16} />
          <span className="grow">Connect ChatGPT &amp; AI Assistants</span>
          <button className="icon-btn" onClick={onClose} aria-label="Close">
            <X size={16} />
          </button>
        </div>

        <div className="modal-body" style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'space-between',
              padding: '10px 12px',
              borderRadius: 8,
              background: chatgpt.enabled ? 'rgba(47,158,68,0.12)' : 'rgba(134,142,150,0.1)',
              border: '1px solid var(--border)',
              gap: 10,
            }}
          >
            <div style={{ fontSize: 13 }}>
              <strong>{chatgpt.enabled ? `Sharing "${projectName}" with ChatGPT` : projectName ? `Not currently sharing "${projectName}" with ChatGPT` : 'Open a project to share it with ChatGPT'}</strong>
              <div style={{ fontSize: 12, opacity: 0.75, marginTop: 2 }}>
                ChatGPT can inspect, edit (with full undo history), and render the shared project.
              </div>
            </div>
            {chatgpt.enabled ? (
              <Button small icon={<Square size={13} />} onClick={stopSharingWithChatGPT}>
                Stop Sharing
              </Button>
            ) : (
              <Button small variant="primary" icon={<Share2 size={13} />} onClick={shareProjectWithChatGPT}>
                Share This Project
              </Button>
            )}
          </div>
          {chatgpt.enabled && <AssistantStatusBlock which="chatgpt" st={chatgpt} />}

          <div style={{ border: '1px solid var(--border)', borderRadius: 8, padding: 12, display: 'flex', flexDirection: 'column', gap: 8 }}>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
              <strong style={{ fontSize: 13 }}>Claude (Desktop or Code)</strong>
              <Button small variant={claude.enabled ? 'default' : 'primary'} onClick={() => setBridgeEnabled(!claude.enabled)}>
                {claude.enabled ? 'Disconnect Claude' : 'Connect Claude'}
              </Button>
            </div>
            <AssistantStatusBlock which="claude" st={claude} />
            {canAddClaudeDesktopConnector() ? (
              <>
                <div style={{ fontSize: 12, opacity: 0.85 }}>
                  Claude Desktop: press the button once, then quit and reopen Claude. Your other Claude settings are kept, and the old file is backed up. Claude Code: copy the setup command below and run it once.
                </div>
                <div className="btn-row">
                  <Button small variant="primary" disabled={claudeDesktop.busy} onClick={() => void addToClaudeDesktop()}>
                    {claudeDesktop.busy ? 'Adding…' : claudeDesktop.ok ? 'Added to Claude Desktop' : 'Add to Claude Desktop'}
                  </Button>
                </div>
                {claudeDesktop.message && (
                  <div style={{ fontSize: 12, color: claudeDesktop.ok ? undefined : 'var(--danger, #e5484d)' }}>{claudeDesktop.message}</div>
                )}
              </>
            ) : (
              <div style={{ fontSize: 12, opacity: 0.85 }}>
                Claude Code: copy the setup command below and run it once. Claude Desktop: add the helper path below as an MCP server under Settings → Developer → Edit Config.
              </div>
            )}
          </div>

          <div style={{ border: '1px solid var(--border)', borderRadius: 8, padding: 12, display: 'flex', flexDirection: 'column', gap: 8 }}>
            <strong style={{ fontSize: 13 }}>1. ChatGPT on the web (OpenAI Secure MCP Tunnel)</strong>
            <div style={{ fontSize: 12, opacity: 0.85 }}>
              Run this in Windows PowerShell with OpenAI&apos;s <code>tunnel-client</code>, then add your private tunnel under ChatGPT Plugins → Add custom MCP server.
            </div>
            <pre style={{ margin: 0, padding: 8, borderRadius: 6, background: '#14171c', color: '#dbe4ee', fontSize: 11, overflowX: 'auto' }}>
              {tunnelCommand}
            </pre>
            <div className="btn-row">
              <Button small icon={copied === 'tunnel' ? <Check size={13} /> : <Copy size={13} />} onClick={() => void copyText(tunnelCommand, 'tunnel')}>
                {copied === 'tunnel' ? 'Copied PowerShell Command' : 'Copy Tunnel Setup Command'}
              </Button>
              <a
                href="https://developers.openai.com/api/docs/guides/secure-mcp-tunnels"
                target="_blank"
                rel="noreferrer"
                className="btn btn-sm"
                style={{ textDecoration: 'none', display: 'inline-flex', alignItems: 'center', gap: 5 }}
              >
                <ExternalLink size={13} /> Secure Tunnel Guide
              </a>
            </div>
          </div>

          <div style={{ border: '1px solid var(--border)', borderRadius: 8, padding: 12, display: 'flex', flexDirection: 'column', gap: 8 }}>
            <strong style={{ fontSize: 13 }}>2. Local Codex in the ChatGPT Desktop App</strong>
            <div style={{ fontSize: 12, opacity: 0.85 }}>
              In <b>Settings → MCP servers → Add server (STDIO)</b>, set the command to the bundled helper path below and add two arguments: <code>--client</code> and <code>chatgpt</code>.
            </div>
            <code style={{ fontSize: 11, padding: '6px 8px', background: '#14171c', color: '#dbe4ee', borderRadius: 6, wordBreak: 'break-all' }}>
              {helperPath}
            </code>
            <div className="btn-row">
              <Button small icon={copied === 'path' ? <Check size={13} /> : <Copy size={13} />} onClick={() => void copyText(helperPath, 'path')}>
                {copied === 'path' ? 'Copied Path' : 'Copy Helper Path'}
              </Button>
              <Button small icon={copied === 'claude' ? <Check size={13} /> : <Copy size={13} />} onClick={() => void copyText(claudeCodeCommand, 'claude')}>
                {copied === 'claude' ? 'Copied Claude Code Cmd' : 'Copy Claude Code Setup'}
              </Button>
            </div>
          </div>

          <div style={{ border: '1px solid var(--border)', borderRadius: 8, padding: 12, display: 'flex', flexDirection: 'column', gap: 8 }}>
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
              <strong style={{ fontSize: 13 }}>3. Antigravity (Gemini 4 Neon)</strong>
              <Button small variant={gemini.enabled ? 'default' : 'primary'} onClick={() => setGeminiEnabled(!gemini.enabled)}>
                {gemini.enabled ? 'Disconnect Gemini' : 'Connect Gemini'}
              </Button>
            </div>
            <div style={{ fontSize: 12, opacity: 0.85 }}>
              Add this to <code>%USERPROFILE%\.gemini\config\mcp_config.json</code> and enable <b>Connect Gemini (Antigravity)</b> above:
            </div>
            <pre style={{ margin: 0, padding: 8, borderRadius: 6, background: '#14171c', color: '#dbe4ee', fontSize: 11, overflowX: 'auto' }}>
              {antigravityConfig}
            </pre>
            <AssistantStatusBlock which="gemini" st={gemini} />
            <div className="btn-row">
              <Button small icon={copied === 'gemini' ? <Check size={13} /> : <Copy size={13} />} onClick={() => void copyText(antigravityConfig, 'gemini')}>
                {copied === 'gemini' ? 'Copied Antigravity Config' : 'Copy Antigravity mcp_config.json'}
              </Button>
            </div>
          </div>
        </div>

        <div className="modal-foot">
          <Button variant="primary" onClick={onClose}>
            Done
          </Button>
        </div>
      </div>
    </div>
  );
}
