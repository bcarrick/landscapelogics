// Whether this browser can draw Studio's 3D view. Kept apart from the editor so the homeowner page can check it
// without loading the editor's storage code.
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
