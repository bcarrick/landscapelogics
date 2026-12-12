// Keeps a crash in the design editor from blanking the whole app. Without WebGL2 (3D graphics turned off or not
// supported) the editor can't draw at all, so that case gets its own message before the editor even starts.
import { Component, type ReactNode } from 'react';
import { store } from '../app/store';
import { flushSave } from '../app/persistence';

let webgl2: boolean | undefined;
/** Whether this browser can make a WebGL2 context. Checked once. */
export function hasWebGL2(): boolean {
  if (webgl2 === undefined) {
    try {
      const canvas = document.createElement('canvas');
      const gl = canvas.getContext('webgl2');
      webgl2 = !!gl;
      (gl?.getExtension('WEBGL_lose_context') as { loseContext?: () => void } | null)?.loseContext?.();
    } catch {
      webgl2 = false;
    }
  }
  return webgl2;
}

function backHome() {
  void flushSave().catch(() => undefined);
  store.set({ screen: 'home', selection: [], sub: null, tool: 'select', create: null, placing: null, materialBrush: null, walk: null });
}

function EditorProblem({ title, body }: { title: string; body: ReactNode }) {
  return (
    <div className="editor-problem" role="alert" style={{ display: 'grid', placeItems: 'center', height: '100%', minHeight: '100vh', padding: 24 }}>
      <div style={{ maxWidth: 460, textAlign: 'center', display: 'flex', flexDirection: 'column', gap: 12 }}>
        <h2 style={{ margin: 0 }}>{title}</h2>
        <div style={{ color: 'var(--text-2)', lineHeight: 1.5 }}>{body}</div>
        <div>
          <button className="btn btn-primary" onClick={backHome}>
            Back to Home
          </button>
        </div>
      </div>
    </div>
  );
}

export function NoWebGL2() {
  return (
    <EditorProblem
      title="This browser can't show the design editor"
      body={
        <>
          The editor needs 3D graphics (WebGL2), and this browser has it turned off or doesn&apos;t support it. Try the newest Chrome,
          Edge, Safari or Firefox, and make sure hardware acceleration is on in the browser&apos;s settings. Your projects are safe.
        </>
      }
    />
  );
}

export class EditorBoundary extends Component<{ children: ReactNode }, { error: Error | null }> {
  state: { error: Error | null } = { error: null };
  static getDerivedStateFromError(error: Error) {
    return { error };
  }
  componentDidCatch(error: Error) {
    console.error('Design editor crashed', error);
  }
  render() {
    if (!this.state.error) return this.props.children;
    return (
      <EditorProblem
        title="The design editor ran into a problem"
        body={
          <>
            Your last saved changes are kept. Go back to Home and open the project again.
            <div style={{ fontSize: 12, opacity: 0.7, marginTop: 8 }}>{this.state.error.message}</div>
          </>
        }
      />
    );
  }
}
