// "Connect to Claude" toggle with live status.
import { useEffect, useState } from 'react';
import { Sparkles } from 'lucide-react';
import { useBridge, setBridgeEnabled } from './bridge';

const LABELS: Record<string, string> = {
  get_design: 'reading the design',
  search_catalog: 'searching the catalog',
  new_project: 'starting a project',
  set_site: 'setting up the lot',
  load_lot_from_address: 'loading the lot',
  add_object: 'adding an element',
  add_opening: 'adding a door or window',
  place_plants: 'placing plants',
  place_items: 'placing objects',
  update_object: 'editing',
  delete_objects: 'deleting',
  set_terrain: 'shaping terrain',
  set_environment: 'changing lighting',
  render_3d: 'rendering 3D',
  render_plan: 'checking the plan',
  get_quantities: 'reading quantities',
  save_project: 'saving',
  undo: 'undoing',
};

export function ClaudeButton(p: { dark?: boolean }) {
  const b = useBridge();
  const [, tick] = useState(0);
  useEffect(() => {
    const t = setInterval(() => tick((n) => n + 1), 1000);
    return () => clearInterval(t);
  }, []);
  const active = b.status === 'connected' && b.lastAt && Date.now() - b.lastAt < 5000;
  const color = b.status === 'connected' ? '#51cf66' : b.status === 'off' ? '#868e96' : '#fab005';
  const label = !b.enabled ? 'Connect to Claude' : b.status === 'connected' ? (active ? `Claude: ${LABELS[b.lastTool ?? ''] ?? b.lastTool}` : 'Claude connected') : 'Waiting for Claude…';
  const title = !b.enabled
    ? 'Let Claude Desktop or Claude Code design in this app (needs the landscapelogics-mcp connector running on this computer)'
    : b.status === 'connected'
      ? `Connected to the Claude connector on port ${b.port}. ${b.calls} actions so far. Click to disconnect.`
      : `Looking for the Claude connector on 127.0.0.1:${b.port}. Start Claude with the landscapelogics connector installed. Click to stop.`;
  return (
    <button
      className={'btn btn-sm ' + (p.dark ? 'btn-ghost' : '')}
      style={p.dark ? { color: '#e9efe9', borderColor: 'rgba(255,255,255,0.18)', background: active ? 'rgba(81,207,102,0.18)' : 'rgba(255,255,255,0.06)' } : undefined}
      title={title}
      onClick={() => setBridgeEnabled(!b.enabled)}
    >
      <Sparkles size={14} />
      <span style={{ width: 8, height: 8, borderRadius: 4, background: color, display: 'inline-block' }} />
      {label}
    </button>
  );
}
