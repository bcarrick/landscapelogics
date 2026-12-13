import assert from 'node:assert/strict';
import { readFile, writeFile } from 'node:fs/promises';

const cdp = process.env.GW_ANDROID_CDP ?? 'http://127.0.0.1:9233';
const targets = await fetch(cdp + '/json/list').then((response) => response.json());
const page = targets.find((target) => target.url?.startsWith('https://localhost') && target.webSocketDebuggerUrl);
if (!page) throw new Error('Launch the Landscape Logics Field debug APK and forward its WebView debugging socket.');
const socket = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((resolve, reject) => {
  socket.addEventListener('open', resolve, { once: true });
  socket.addEventListener('error', reject, { once: true });
});

let nextId = 0;
const calls = new Map();
socket.addEventListener('message', (event) => {
  const value = JSON.parse(event.data);
  const pending = calls.get(value.id);
  if (!pending) return;
  calls.delete(value.id);
  if (value.error) pending.reject(new Error(value.error.message));
  else pending.resolve(value.result);
});

function send(method, params = {}) {
  const id = ++nextId;
  return new Promise((resolve, reject) => {
    calls.set(id, { resolve, reject });
    socket.send(JSON.stringify({ id, method, params }));
  });
}
async function evaluate(expression) {
  const result = await send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true, userGesture: true });
  if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description ?? result.exceptionDetails.text);
  return result.result.value;
}
async function until(expression, timeout = 20_000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    const value = await evaluate(expression);
    if (value) return value;
    await new Promise((resolve) => setTimeout(resolve, 200));
  }
  throw new Error('Timed out waiting for ' + expression);
}
const heading = (title) => `document.querySelector('h1')?.textContent === ${JSON.stringify(title)}`;
async function click(title) {
  const expr = `Array.from(document.querySelectorAll('button')).find((b) => !b.disabled &&
    (b.textContent.trim().startsWith(${JSON.stringify(title)}) || b.getAttribute('aria-label') === ${JSON.stringify(title)}))`;
  await until(`Boolean(${expr})`);
  await evaluate(`${expr}?.click(); true`);
}

try {
  assert.equal(await evaluate('window.Capacitor?.getPlatform()'), 'android');
  if (await evaluate(heading('Field visits'))) await click('Open a practice visit');
  await until(heading('Practice property'));
  const base = await evaluate(`({
    offline: !navigator.onLine,
    appearance: document.documentElement.dataset.studioTheme,
    active: Boolean(localStorage.getItem('groundwork-field-active')),
  })`);
  assert.equal(base.active, true);
  assert.equal(base.appearance, 'dark');
  assert.equal(base.offline, true);
  if (process.env.GW_ANDROID_SCREENSHOT) {
    const shot = await send('Page.captureScreenshot', { format: 'png' });
    await writeFile(process.env.GW_ANDROID_SCREENSHOT, Buffer.from(shot.data, 'base64'));
  }
  console.log('Android native package cold-launched offline and opened the dark practice map.');

  if (process.env.GW_SPEECH_FIXTURE) {
    const wav = (await readFile(process.env.GW_SPEECH_FIXTURE)).toString('base64');
    await evaluate(`new Promise((resolve, reject) => {
      const data = Uint8Array.from(atob(${JSON.stringify(wav)}), (s) => s.charCodeAt(0));
      const open = indexedDB.open('groundwork-field');
      open.onerror = () => reject(open.error);
      open.onsuccess = () => {
        const tx = open.result.transaction('visits', 'readwrite');
        const items = tx.objectStore('visits');
        const key = localStorage.getItem('groundwork-field-active');
        const read = items.get(key);
        read.onsuccess = () => {
          const visit = read.result;
          visit.notes.push({ id: crypto.randomUUID(), zoneId: null, created: Date.now(), text: '', audio: { bytes: data.buffer, mime: 'audio/wav' } });
          items.put(visit, key);
        };
        tx.oncomplete = () => resolve(true);
        tx.onerror = () => reject(tx.error);
      };
    })`);
    await send('Page.reload');
    await until(heading('Practice property'));
    await click('Notes');
    await click('Transcribe on device');
    await until(`document.querySelector('.field-banner')?.textContent.includes('English transcript saved.')`, 150_000);
    const transcript = await evaluate("document.querySelector('.field-notes article p')?.textContent");
    assert.match(transcript, /patio|drainage/);
    console.log(`Android native package transcribed using its bundled speech model: ${transcript}`);
  }
} catch (error) {
  console.error(await evaluate("document.querySelector('.field-banner')?.textContent ?? document.querySelector('h1')?.textContent"));
  throw error;
} finally {
  socket.close();
}
