// What each AI assistant needs to reach Landscape Logics: which apps of it can run the local connector, and the
// exact steps and copy-paste config for each. Pure, so the setup dialog and the tests show the same thing.
//
// Every step here comes from the assistant maker's own docs, read on Dec 18, 2026:
// - Claude Desktop: https://modelcontextprotocol.io/docs/develop/connect-local-servers
// - Claude Code: https://code.claude.com/docs/en/mcp
// - Codex (Codex CLI, IDE extension and the ChatGPT desktop app share ~/.codex/config.toml): https://developers.openai.com/codex/mcp
// - ChatGPT on the web reaches only remote servers; a local one goes through OpenAI's Secure MCP Tunnel:
//   https://help.openai.com/en/articles/12584461-connecting-custom-mcp-servers-in-chatgpt and
//   https://developers.openai.com/api/docs/guides/secure-mcp-tunnels
// - Antigravity: https://antigravity.google/docs/mcp/
// - Gemini CLI: https://geminicli.com/docs/tools/mcp-server/
// - Grok Build (xAI's terminal agent, beta): https://github.com/xai-org/grok-build/blob/main/crates/codegen/xai-grok-pager/docs/user-guide/07-mcp-servers.md
//   Grok Bot runs on xAI's cloud computer, so it can't reach a connector on this computer.
// - GitHub Copilot CLI: https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-mcp-servers
// - GitHub Copilot in VS Code (Copilot user file): https://code.visualstudio.com/docs/agents/reference/mcp-configuration
//
// UNVERIFIED (the docs give only "~"): the Windows location of each file under the home folder (%USERPROFILE% is
// likely). The steps say "your home folder" instead of a Windows path for that reason. Also unverified: whether
// `gemini mcp add` passes "--client" through to the server, so Gemini CLI gets the settings.json block instead.

export type AssistantId = 'claude' | 'chatgpt' | 'gemini' | 'grok' | 'copilot';

export const ASSISTANT_IDS: AssistantId[] = ['claude', 'chatgpt', 'gemini', 'grok', 'copilot'];

export const ASSISTANT_NAMES: Record<AssistantId, string> = {
  claude: 'Claude',
  chatgpt: 'ChatGPT',
  gemini: 'Gemini',
  grok: 'Grok',
  copilot: 'GitHub Copilot',
};

/** The apps of each assistant that can run the connector, in the order the status text names them. */
export const ASSISTANT_APPS_SHORT: Record<AssistantId, string> = {
  claude: 'Claude Desktop or Claude Code',
  chatgpt: 'Codex (CLI, IDE or the ChatGPT desktop app)',
  gemini: 'Antigravity or Gemini CLI',
  grok: 'Grok Build',
  copilot: 'GitHub Copilot (VS Code or Copilot CLI)',
};

/** How the assistant starts the connector on this computer. */
export interface ConnectorLaunch {
  /** 'node' for the web app's mcp/server.mjs, or the bundled helper's path on Windows. */
  command: string;
  /** Arguments before "--client …" (the server.mjs path for Node). */
  args: string[];
  /** The MCP server name the configs use. */
  serverName: string;
  /** Windows paths and PowerShell for the tunnel command. */
  windows: boolean;
}

export interface SetupStep {
  text: string;
  code?: string;
  copyLabel?: string;
}

export interface SetupApp {
  id: string;
  label: string;
  /** One line under the app's name: who it's for, or a catch. */
  note?: string;
  steps: SetupStep[];
  docs: { label: string; url: string };
}

/** The arguments that pick the assistant's channel. Claude is the connector's default channel. */
export function clientArgs(which: AssistantId): string[] {
  return which === 'claude' ? [] : ['--client', which];
}

function fullArgs(launch: ConnectorLaunch, which: AssistantId) {
  return [...launch.args, ...clientArgs(which)];
}

/** A shell word, quoted when it has spaces (double quotes work in macOS, Linux and Windows shells). */
export function shellWord(v: string) {
  return /[\s"']/.test(v) ? `"${v.replace(/"/g, '\\"')}"` : v;
}

function commandLine(launch: ConnectorLaunch, which: AssistantId) {
  return [launch.command, ...fullArgs(launch, which)].map(shellWord).join(' ');
}

/** `{ "mcpServers": { name: { command, args } } }`, the shape Claude Desktop, Antigravity, Gemini CLI and the Copilot user file share. */
export function mcpServersJson(launch: ConnectorLaunch, which: AssistantId) {
  return JSON.stringify({ mcpServers: { [launch.serverName]: { command: launch.command, args: fullArgs(launch, which) } } }, null, 2);
}

/** The `[mcp_servers.name]` TOML block Codex and Grok Build read. */
export function mcpServersToml(launch: ConnectorLaunch, which: AssistantId) {
  return [`[mcp_servers.${launch.serverName}]`, `command = ${JSON.stringify(launch.command)}`, `args = [${fullArgs(launch, which).map((a) => JSON.stringify(a)).join(', ')}]`].join('\n');
}

/** `<tool> mcp add <name> -- <command> <args…>`: Claude Code, Codex, Grok Build and Copilot CLI all take this form. */
export function addCommand(tool: 'claude' | 'codex' | 'grok' | 'copilot', launch: ConnectorLaunch, which: AssistantId) {
  return `${tool} mcp add ${launch.serverName} -- ${commandLine(launch, which)}`;
}

export function tunnelCommand(launch: ConnectorLaunch) {
  const mcp = commandLine(launch, 'chatgpt');
  if (launch.windows) {
    return [
      '$env:CONTROL_PLANE_API_KEY = Read-Host "Tunnel runtime key"',
      '$tunnelId = Read-Host "Tunnel ID"',
      `tunnel-client init --sample sample_mcp_stdio_local --profile landscapelogics --tunnel-id $tunnelId --mcp-command '${mcp.replace(/'/g, "''")}'`,
      'tunnel-client doctor --profile landscapelogics --explain',
      'tunnel-client run --profile landscapelogics',
    ].join('\n');
  }
  return [
    'read -rs -p "Tunnel runtime key: " CONTROL_PLANE_API_KEY && export CONTROL_PLANE_API_KEY && echo',
    'read -r -p "Tunnel ID: " TUNNEL_ID',
    `tunnel-client init --sample sample_mcp_stdio_local --profile landscapelogics --tunnel-id "$TUNNEL_ID" --mcp-command '${mcp.replace(/'/g, "'\\''")}'`,
    'tunnel-client doctor --profile landscapelogics --explain',
    'tunnel-client run --profile landscapelogics',
  ].join('\n');
}

export function setupApps(which: AssistantId, launch: ConnectorLaunch): SetupApp[] {
  switch (which) {
    case 'claude':
      return [
        {
          id: 'claude-desktop',
          label: 'Claude Desktop',
          steps: [
            { text: 'In Claude Desktop, open Settings from the Claude menu, choose Developer, then Edit Config.' },
            {
              text: 'Add this to the file. If it already lists servers under "mcpServers", add just the Landscape Logics entry. Save the file.',
              code: mcpServersJson(launch, which),
              copyLabel: 'Copy Config',
            },
            { text: 'Quit Claude Desktop completely and open it again.' },
          ],
          docs: { label: 'Claude Desktop guide', url: 'https://modelcontextprotocol.io/docs/develop/connect-local-servers' },
        },
        {
          id: 'claude-code',
          label: 'Claude Code',
          steps: [{ text: 'Run this once in a terminal, then start a new Claude Code session.', code: addCommand('claude', launch, which), copyLabel: 'Copy Command' }],
          docs: { label: 'Claude Code guide', url: 'https://code.claude.com/docs/en/mcp' },
        },
      ];
    case 'chatgpt':
      return [
        {
          id: 'codex',
          label: 'Codex',
          note: 'The ChatGPT desktop app, the Codex CLI and the Codex IDE extension share this setup.',
          steps: [
            { text: 'Run this once in a terminal.', code: addCommand('codex', launch, which), copyLabel: 'Copy Command' },
            { text: 'Or add this to config.toml in the .codex folder in your home folder.', code: mcpServersToml(launch, which), copyLabel: 'Copy Config' },
            { text: 'Start a new chat. Share This Project here lets it work on the open project.' },
          ],
          docs: { label: 'Codex guide', url: 'https://developers.openai.com/codex/mcp' },
        },
        {
          id: 'chatgpt-web',
          label: 'ChatGPT on the web',
          note: 'ChatGPT on the web reaches only servers on the internet, so this goes through OpenAI’s Secure MCP Tunnel. Custom servers need a plan that allows them.',
          steps: [
            { text: 'In OpenAI Platform’s tunnel settings, create a tunnel, note its ID and a runtime key, and download tunnel-client.' },
            {
              text: launch.windows ? 'Run this in PowerShell. It asks for the key and the tunnel ID, then keeps the tunnel open.' : 'Run this in Terminal. It asks for the key and the tunnel ID, then keeps the tunnel open.',
              code: tunnelCommand(launch),
              copyLabel: 'Copy Tunnel Command',
            },
            { text: 'In ChatGPT, open Plugins, press +, choose Add custom MCP server, pick Tunnel under Connection, choose your tunnel, and confirm.' },
          ],
          docs: { label: 'Secure MCP Tunnel guide', url: 'https://developers.openai.com/api/docs/guides/secure-mcp-tunnels' },
        },
      ];
    case 'gemini':
      return [
        {
          id: 'antigravity',
          label: 'Antigravity',
          steps: [
            { text: 'In Antigravity, open the … menu at the top of the agent panel, choose MCP Servers, then Manage MCP Servers, then View raw config.' },
            {
              text: 'Add this to mcp_config.json. If it already lists servers under "mcpServers", add just the Landscape Logics entry. Save the file.',
              code: mcpServersJson(launch, which),
              copyLabel: 'Copy Config',
            },
          ],
          docs: { label: 'Antigravity guide', url: 'https://antigravity.google/docs/mcp/' },
        },
        {
          id: 'gemini-cli',
          label: 'Gemini CLI',
          steps: [
            {
              text: 'Add this to settings.json in the .gemini folder in your home folder. If it already has "mcpServers", add just the Landscape Logics entry.',
              code: mcpServersJson(launch, which),
              copyLabel: 'Copy Config',
            },
            { text: 'Start Gemini CLI again. /mcp lists Landscape Logics when it is running.' },
          ],
          docs: { label: 'Gemini CLI guide', url: 'https://geminicli.com/docs/tools/mcp-server/' },
        },
      ];
    case 'grok':
      return [
        {
          id: 'grok-build',
          label: 'Grok Build',
          note: 'xAI’s terminal agent, in beta for SuperGrok and X Premium+ subscribers. Grok Bot runs on xAI’s computers, so it can’t reach Landscape Logics on yours.',
          steps: [
            { text: 'Run this once in a terminal, then start a new Grok Build session.', code: addCommand('grok', launch, which), copyLabel: 'Copy Command' },
            { text: 'Or add this to config.toml in the .grok folder in your home folder.', code: mcpServersToml(launch, which), copyLabel: 'Copy Config' },
          ],
          docs: { label: 'Grok Build MCP guide', url: 'https://github.com/xai-org/grok-build/blob/main/crates/codegen/xai-grok-pager/docs/user-guide/07-mcp-servers.md' },
        },
      ];
    case 'copilot':
      return [
        {
          id: 'copilot-vscode',
          label: 'VS Code',
          note: 'VS Code’s Copilot reads its user MCP file from here.',
          steps: [
            {
              text: 'Add this to mcp-config.json in the .copilot folder in your home folder. If it already has "mcpServers", add just the Landscape Logics entry.',
              code: mcpServersJson(launch, which),
              copyLabel: 'Copy Config',
            },
            { text: 'In VS Code, use Copilot Chat in Agent mode to work with Landscape Logics.' },
          ],
          docs: { label: 'VS Code MCP guide', url: 'https://code.visualstudio.com/docs/agents/reference/mcp-configuration' },
        },
        {
          id: 'copilot-cli',
          label: 'Copilot CLI',
          steps: [{ text: 'Run this once in a terminal, then start a new Copilot CLI session.', code: addCommand('copilot', launch, which), copyLabel: 'Copy Command' }],
          docs: { label: 'Copilot CLI guide', url: 'https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-mcp-servers' },
        },
      ];
  }
}
