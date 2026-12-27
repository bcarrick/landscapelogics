// Keeps a finished Property Capture as a saved project without opening the editor, so closing the
// capture window still leaves the design in Projects with the capture attached. Open Design then
// opens that same project instead of writing a second copy.
import type { Project } from '../model/types';
import { applyCaptureHandoff, type CaptureHandoff } from './captureHandoff';
import { listProjects, loadProject, openAndKeep, saveNewProject } from './persistence';
import { store } from './store';

export interface KeepCaptureOptions {
  handoff?: CaptureHandoff | null;
}

export interface KeptCapture {
  project: Project;
  /** True when this call inserted the project. */
  created: boolean;
}

/** The design a finished capture should save: the starter design, with a lead's hand-off applied. */
export function designForCapture(design: Project, handoff?: CaptureHandoff | null): Project {
  return handoff ? applyCaptureHandoff(design, handoff) : structuredClone(design);
}

/**
 * Project ids a finished capture should list under. The captured design always; a saved project that
 * was open when the capture started as well. The unsaved Home placeholder is left out.
 */
export function captureLinkIds(designId: string, openProjectId?: string | null): string[] {
  const ids = [designId];
  if (openProjectId && openProjectId !== designId) ids.push(openProjectId);
  return ids;
}

/** The editor's project id when that project is already in the library; otherwise null. */
export async function savedOpenProjectId(): Promise<string | null> {
  const s = store.get();
  if (s.screen !== 'editor') return null;
  const id = s.project.id;
  const list = await listProjects();
  return list.some((p) => p.id === id) ? id : null;
}

/**
 * Save the captured design into the project library without opening the editor. A second call with
 * the same design id reuses the saved project.
 */
export async function keepCapturedProject(design: Project, opts: KeepCaptureOptions = {}): Promise<KeptCapture> {
  const project = designForCapture(design, opts.handoff);
  const existing = await loadProject(project.id);
  if (existing) return { project: existing, created: false };
  try {
    await saveNewProject(project);
    return { project, created: true };
  } catch (e) {
    const again = await loadProject(project.id);
    if (again) return { project: again, created: false };
    throw e;
  }
}

/** Open the already-kept capture project. Creates it first if finish-time save did not complete. */
export async function openCapturedProject(design: Project, opts: KeepCaptureOptions = {}): Promise<Project> {
  const existing = await loadProject(design.id);
  const saved = existing ?? (await keepCapturedProject(design, opts)).project;
  await openAndKeep(saved);
  return saved;
}
