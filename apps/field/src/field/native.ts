import { Capacitor, registerPlugin, type PluginListenerHandle } from '@capacitor/core';
import type { Orientation } from './model';

export const isNativeField = Capacitor.isNativePlatform();

interface FieldMotionPlugin {
  start(location?: { lat: number; lon: number; alt: number; time: number }): Promise<void>;
  stop(): Promise<void>;
  addListener(event: 'pose', callback: (pose: Orientation) => void): Promise<PluginListenerHandle>;
}
export const fieldMotion = registerPlugin<FieldMotionPlugin>('FieldMotion');

export async function openExternal(url: string) {
  if (isNativeField) {
    const { Browser } = await import('@capacitor/browser');
    await Browser.open({ url });
  } else location.assign(url);
}

interface ShareZipDependencies {
  writeFile(path: string, data: string, recursive: boolean): Promise<void>;
  appendFile(path: string, data: string): Promise<void>;
  getUri(path: string): Promise<string>;
  share(name: string, uri: string): Promise<void>;
  removeDirectory(path: string): Promise<void>;
  base64?(chunk: Blob): Promise<string>;
  bytesPerWrite?: number;
}

export async function shareZipWithDependencies(blob: Blob, name: string, dependencies: ShareZipDependencies) {
  const path = `field-${crypto.randomUUID()}/${name}`;
  const directory = path.split('/')[0];
  const bytesPerWrite = dependencies.bytesPerWrite ?? 384 * 1024;
  const base64 = (chunk: Blob) => new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(new Error('Unable to share this ZIP.'));
    reader.onload = () => resolve(String(reader.result).split(',')[1]);
    reader.readAsDataURL(chunk);
  });
  try {
    const encode = dependencies.base64 ?? base64;
    await dependencies.writeFile(path, await encode(blob.slice(0, bytesPerWrite)), true);
    for (let start = bytesPerWrite; start < blob.size; start += bytesPerWrite) {
      await dependencies.appendFile(path, await encode(blob.slice(start, start + bytesPerWrite)));
    }
    await dependencies.share(name, await dependencies.getUri(path));
  } finally {
    await dependencies.removeDirectory(directory).catch(() => {});
  }
}

export async function shareZip(blob: Blob, name: string) {
  const [{ Directory, Filesystem }, { Share }] = await Promise.all([import('@capacitor/filesystem'), import('@capacitor/share')]);
  const directory = Directory.Cache;
  await shareZipWithDependencies(blob, name, {
    writeFile: (path, data, recursive) => Filesystem.writeFile({ path, directory, data, recursive }).then(() => undefined),
    appendFile: (path, data) => Filesystem.appendFile({ path, directory, data }).then(() => undefined),
    getUri: (path) => Filesystem.getUri({ path, directory }).then(({ uri }) => uri),
    share: (title, uri) => Share.share({ title, files: [uri], dialogTitle: 'Export Landscape Logics visit' }).then(() => undefined),
    removeDirectory: (path) => Filesystem.rmdir({ directory, path, recursive: true }).then(() => undefined),
  });
}

export async function takeNativePhoto() {
  const { Camera, CameraResultType, CameraSource } = await import('@capacitor/camera');
  const capture = await Camera.getPhoto({
    resultType: CameraResultType.Uri, source: CameraSource.Camera, quality: 88,
    width: 1800, height: 1800, correctOrientation: true, saveToGallery: false,
  });
  if (!capture.webPath) throw new Error('The native camera returned no photo.');
  const response = await fetch(capture.webPath);
  if (!response.ok) throw new Error('The native camera photo could not be opened.');
  return response.blob();
}
