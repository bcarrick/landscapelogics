// @landscapelogics/platform for Field's engine page (google3d.html, which the iPhone and Android apps run in a
// web view). It is the web app's browser layer, except that while a Property Capture runs, the files the shared
// engine writes go to the app as they are written (capture/run.ts posts each one), so the phone keeps them on
// disk and nothing piles up in the web view's memory. A cancelled or failed capture keeps what it saved.
import { createUniqueFolderNative as webCreateUniqueFolder, writeCaptureFileNative as webWriteCaptureFile } from '../../../../web/platform';

export * from '../../../../web/platform';

export type CaptureFileSink = (path: string, data: { base64?: string; text?: string }) => void;

let sink: { folder: string | null; write: CaptureFileSink; name: string } | null = null;

/** Sends the next capture's files to `write` (null stops). `name` is the folder name the app gave the capture. */
export function routeCaptureFiles(write: CaptureFileSink | null, name = 'capture') {
  sink = write ? { folder: null, write, name } : null;
}

export async function createUniqueFolderNative(baseDir: string, name: string, suffix = ''): Promise<string> {
  if (!sink || sink.folder) return webCreateUniqueFolder(baseDir, name, suffix);
  sink.folder = sink.name;
  return sink.folder;
}

export async function writeCaptureFileNative(folder: string, relativePath: string, data: { base64?: string; text?: string }): Promise<string> {
  if (!sink || folder !== sink.folder) return webWriteCaptureFile(folder, relativePath, data);
  const path = relativePath.replace(/\\/g, '/').replace(/^\/+/, '');
  sink.write(path, data);
  return `${folder}/${path}`;
}
