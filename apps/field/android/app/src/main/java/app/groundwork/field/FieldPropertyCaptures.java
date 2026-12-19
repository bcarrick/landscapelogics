package app.groundwork.field;

import android.annotation.SuppressLint;
import android.content.Context;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;

import com.google.android.gms.tasks.Tasks;
import com.google.firebase.storage.FirebaseStorage;
import com.google.firebase.storage.StorageMetadata;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.SecureRandom;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TimeZone;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Property Capture in the field: a crew member picks an address (or uses GPS) and the phone gathers the same capture
 * Studio does on the web (aerials, maps and parcel, Street View, Google 3D views, context.md and the AI prompt).
 * Then they add their own on-site photos, each with its GPS fix, compass heading and time, and the capture is saved to
 * the account in the same place as Studio's saved captures, so the property's Capture data panel in Studio shows it.
 *
 * <p>The engine is Studio's own code (runPropertyCapture), run in the bundled engine page (google3d.html, built from
 * apps/field/src/field/google3d/page.ts and apps/field/src/field/capture/run.ts) in a WebView. The page posts every
 * file as it is written, progress snapshots for the native progress screen, and a summary at the end. What goes where
 * in Storage and Firestore also comes from the page (fieldArchivePlan in packages/studio/src/gis/fieldCapture.ts), so
 * the layout matches Studio's. The iPhone app does the same in FieldPropertyCapture.swift. Files live in
 * filesDir/captures/{captureId}/.
 */
final class FieldPropertyCaptures {
    interface Listener {
        /** Something changed; draw again. */
        void changed();
    }

    static final Set<String> TEXT_FILES = new HashSet<>(java.util.Arrays.asList(
            "metadata.json", "context.md", "prompt.txt", "prompt-1-survey.txt", "prompt-2-build.txt"));

    private final Context context;
    private final Listener listener;
    private final File root;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private final ExecutorService uploads = Executors.newSingleThreadExecutor();

    final List<JSONObject> list = new ArrayList<>();
    String openId;
    String activeId;
    /** The latest progress snapshot (FieldCaptureProgress in fieldCapture.ts). */
    JSONObject progress;
    String notice = "";
    final Set<String> syncing = new HashSet<>();

    private WebView web;
    private boolean ready;
    private final List<Runnable> whenReady = new ArrayList<>();
    private long lastProgressSave;

    FieldPropertyCaptures(Context context, Listener listener) {
        this.context = context.getApplicationContext();
        this.listener = listener;
        root = new File(context.getFilesDir(), "captures");
        //noinspection ResultOfMethodCallIgnored
        root.mkdirs();
        load();
        // A capture that was running when the app closed can't be resumed.
        for (JSONObject c : list) {
            if ("running".equals(c.optString("status"))) {
                put(c, "status", "cancelled");
                put(c, "error", "Field closed before the capture finished.");
            }
        }
        save();
    }

    // ------------------------------------------------------------------ pure helpers (unit tested)

    /** cap-20261216-150405-k3j9x2, the same form as Studio's capture ids (newCaptureId in captureArchiveModel.ts). */
    static String newId(long now, SecureRandom random) {
        SimpleDateFormat fmt = new SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US);
        fmt.setTimeZone(TimeZone.getTimeZone("UTC"));
        String chars = "0123456789abcdefghijklmnopqrstuvwxyz";
        StringBuilder tail = new StringBuilder();
        for (int i = 0; i < 6; i++) tail.append(chars.charAt(random.nextInt(chars.length())));
        return "cap-" + fmt.format(new Date(now)) + "-" + tail;
    }

    /** onsite/onsite_03_h092.jpg (onsiteFileName in fieldCapture.ts). */
    static String onsiteFile(int index, Double heading) {
        String n = String.format(Locale.US, "%02d", Math.max(1, index));
        if (heading == null || heading.isNaN() || heading.isInfinite()) return "onsite/onsite_" + n + ".jpg";
        long deg = Math.round(((heading % 360) + 360) % 360) % 360;
        return "onsite/onsite_" + n + "_h" + String.format(Locale.US, "%03d", deg) + ".jpg";
    }

    /** The next on-site photo number: one more than the highest so far. */
    static int nextOnsiteIndex(JSONArray photos) {
        int max = 0;
        for (int i = 0; i < photos.length(); i++) {
            JSONObject p = photos.optJSONObject(i);
            if (p == null) continue;
            String name = new File(p.optString("file")).getName();
            if (!name.startsWith("onsite_") || name.length() < 9) continue;
            try { max = Math.max(max, Integer.parseInt(name.substring(7, 9))); } catch (NumberFormatException ignored) {}
        }
        return max + 1;
    }

    /** A path inside a capture folder from the page, or null when it could leave the folder. */
    static String safeRelative(String path) {
        if (path == null) return null;
        String[] parts = path.replace('\\', '/').split("/", -1);
        if (parts.length == 0) return null;
        StringBuilder out = new StringBuilder();
        for (String part : parts) {
            if (part.isEmpty() || part.equals(".") || part.equals("..")) return null;
            if (out.length() > 0) out.append('/');
            out.append(part);
        }
        return out.toString();
    }

    /** The one line a capture shows in lists. */
    static String statusLine(JSONObject c, boolean active, String when) {
        if (active) return when + " · Capturing…";
        List<String> parts = new ArrayList<>();
        parts.add(when);
        switch (c.optString("status")) {
            case "finished": parts.add(c.optInt("images") + " images"); break;
            case "cancelled": parts.add("Stopped"); break;
            default: parts.add("Didn’t finish"); break;
        }
        int photos = c.optJSONArray("onsite") == null ? 0 : c.optJSONArray("onsite").length();
        if (photos > 0) parts.add(photos + " on-site photo" + (photos == 1 ? "" : "s"));
        String cloud = c.optString("cloudStatus");
        if ("complete".equals(cloud)) parts.add("Saved to account");
        else if ("uploading".equals(cloud)) parts.add("Saving…");
        else if ("partial".equals(cloud) || "failed".equals(cloud)) parts.add("Not fully saved");
        else if ("finished".equals(c.optString("status"))) parts.add("On this phone");
        return String.join(" · ", parts);
    }

    /** A JSON value as Firestore wants it (maps and lists, numbers as Long or Double). */
    static Object firestoreValue(Object v) {
        if (v instanceof JSONObject o) {
            Map<String, Object> map = new HashMap<>();
            for (Iterator<String> keys = o.keys(); keys.hasNext(); ) {
                String k = keys.next();
                map.put(k, firestoreValue(o.opt(k)));
            }
            return map;
        }
        if (v instanceof JSONArray a) {
            List<Object> out = new ArrayList<>();
            for (int i = 0; i < a.length(); i++) out.add(firestoreValue(a.opt(i)));
            return out;
        }
        if (v instanceof Integer i) return (long) i;
        if (v == JSONObject.NULL) return null;
        return v;
    }

    // ------------------------------------------------------------------ index

    private File indexFile() { return new File(root, "index.json"); }
    File folder(String id) { return new File(root, id); }
    File file(String id, String path) { return new File(folder(id), path); }

    JSONObject find(String id) {
        if (id == null) return null;
        for (JSONObject c : list) if (id.equals(c.optString("id"))) return c;
        return null;
    }

    JSONObject open() { return find(openId); }

    private void load() {
        try {
            File f = indexFile();
            if (!f.exists()) return;
            JSONArray saved = new JSONArray(new String(Files.readAllBytes(f.toPath()), StandardCharsets.UTF_8));
            for (int i = 0; i < saved.length(); i++) {
                JSONObject c = saved.optJSONObject(i);
                if (c != null && c.optString("id").length() > 0) list.add(c);
            }
        } catch (IOException | JSONException ignored) {}
    }

    private void save() {
        JSONArray out = new JSONArray();
        for (JSONObject c : list) out.put(c);
        File tmp = new File(root, "index.json.tmp");
        try (FileOutputStream fos = new FileOutputStream(tmp)) {
            fos.write(out.toString().getBytes(StandardCharsets.UTF_8));
        } catch (IOException e) {
            return;
        }
        //noinspection ResultOfMethodCallIgnored
        tmp.renameTo(indexFile());
    }

    private static void put(JSONObject o, String key, Object value) {
        try { o.put(key, value == null ? JSONObject.NULL : value); } catch (JSONException ignored) {}
    }

    private void changed() {
        save();
        listener.changed();
    }

    // ------------------------------------------------------------------ the engine page

    /** The engine page's WebView. It has to be on screen while a capture runs, so WebView keeps drawing. */
    @SuppressLint({"SetJavaScriptEnabled", "JavascriptInterface"})
    WebView engine() {
        if (web == null) {
            web = new WebView(context);
            WebSettings s = web.getSettings();
            s.setJavaScriptEnabled(true);
            // The page is a local asset that fetches the map sources and Google's tiles (they allow any origin).
            s.setAllowFileAccess(true);
            s.setDomStorageEnabled(false);
            web.addJavascriptInterface(new Bridge(), "GWAndroid");
            ready = false;
            web.loadUrl("file:///android_asset/" + Field3DViews.PAGE);
        }
        return web;
    }

    private void whenReady(Runnable run) {
        engine();
        if (ready) run.run(); else whenReady.add(run);
    }

    /** Runs a script once the page is ready; `done` gets its string result (or null). */
    private void evaluate(String script, java.util.function.Consumer<String> done) {
        whenReady(() -> web.evaluateJavascript(script, raw -> {
            if (done == null) return;
            String value = null;
            try {
                // evaluateJavascript hands back the result as JSON: a string result arrives quoted.
                if (raw != null && !raw.equals("null")) value = new JSONArray("[" + raw + "]").optString(0, null);
            } catch (JSONException ignored) {}
            done.accept(value);
        }));
    }

    private final class Bridge {
        @JavascriptInterface
        public void post(String json) {
            ui.post(() -> receive(json));
        }
    }

    void destroy() {
        if (web != null) {
            web.removeJavascriptInterface("GWAndroid");
            web.destroy();
            web = null;
        }
        io.shutdown();
        uploads.shutdown();
    }

    // ------------------------------------------------------------------ running a capture

    /** Starts a capture. `googleKey` is the Google Maps key for this capture only (null skips the Google sources). */
    void start(String address, double lat, double lon, String source, String googleKey, String appVersion) {
        if (activeId != null) {
            notice = "A capture is already running. Stop it or wait for it to finish.";
            listener.changed();
            return;
        }
        if (!Field3DViews.pageBundled(context)) {
            notice = "This build of Field doesn’t include the capture engine. Build it with npm run build:native.";
            listener.changed();
            return;
        }
        String id = newId(System.currentTimeMillis(), new SecureRandom());
        //noinspection ResultOfMethodCallIgnored
        folder(id).mkdirs();
        JSONObject c = new JSONObject();
        put(c, "id", id);
        put(c, "address", address);
        put(c, "lat", lat);
        put(c, "lon", lon);
        put(c, "created", System.currentTimeMillis());
        put(c, "status", "running");
        put(c, "images", 0);
        put(c, "onsite", new JSONArray());
        put(c, "uploaded", new JSONObject());
        list.add(0, c);
        activeId = id;
        openId = id;
        progress = null;
        JSONObject req = new JSONObject();
        put(req, "captureId", id);
        put(req, "address", address);
        put(req, "lat", lat);
        put(req, "lon", lon);
        put(req, "source", source);
        put(req, "coverage", "standard");
        JSONObject generator = new JSONObject();
        put(generator, "app", "Landscape Logics Field for Android");
        put(generator, "version", appVersion);
        put(req, "generator", generator);
        if (googleKey != null && !googleKey.isEmpty()) put(req, "googleKey", googleKey);
        changed();
        whenReady(() -> web.evaluateJavascript("window.gwPropertyCapture.start(" + req + ")", null));
    }

    void cancel() {
        if (activeId == null || web == null) return;
        if (progress != null) put(progress, "message", "Stopping…");
        web.evaluateJavascript("window.gwPropertyCapture && window.gwPropertyCapture.cancel(" + JSONObject.quote(activeId) + ")", null);
        listener.changed();
    }

    boolean running() { return activeId != null; }

    private void receive(String json) {
        JSONObject m;
        try { m = new JSONObject(json); } catch (JSONException e) { return; }
        String type = m.optString("type");
        if ("ready".equals(type)) {
            ready = true;
            List<Runnable> waiting = new ArrayList<>(whenReady);
            whenReady.clear();
            for (Runnable r : waiting) r.run();
            return;
        }
        String id = m.optString("captureId");
        if (activeId == null || !activeId.equals(id)) return;
        JSONObject c = find(id);
        if (c == null) return;
        switch (type) {
            case "capture.file": {
                String path = safeRelative(m.optString("path", null));
                if (path == null) return;
                byte[] bytes;
                try {
                    bytes = m.has("base64") ? Base64.decode(m.optString("base64"), Base64.DEFAULT)
                            : m.optString("text").getBytes(StandardCharsets.UTF_8);
                } catch (IllegalArgumentException e) { return; }
                File out = file(id, path);
                io.execute(() -> write(out, bytes));
                break;
            }
            case "capture.progress": {
                JSONObject p = m.optJSONObject("progress");
                if (p == null) return;
                progress = p;
                put(c, "images", p.optInt("images"));
                long now = System.currentTimeMillis();
                if (now - lastProgressSave > 5000) {
                    lastProgressSave = now;
                    save();
                }
                listener.changed();
                break;
            }
            case "capture.done": {
                JSONObject p = m.optJSONObject("progress");
                if (p != null) progress = p;
                JSONObject s = m.optJSONObject("summary");
                if (p != null) put(c, "images", p.optInt("images"));
                if (s != null) {
                    put(c, "resolvedAddress", s.optString("resolvedAddress"));
                    put(c, "images", s.optInt("images", c.optInt("images")));
                    JSONObject h = s.optJSONObject("health");
                    if (h != null) put(c, "health", h);
                }
                String phase = p == null ? "failed" : p.optString("phase", "failed");
                String error = p == null ? null : p.optString("error", null);
                activeId = null;
                // Let the queued file writes land before anything reads the folder.
                io.execute(() -> ui.post(() -> {
                    put(c, "status", phase);
                    put(c, "error", "failed".equals(phase) ? (error == null ? "The capture stopped." : error) : null);
                    changed();
                    if ("finished".equals(phase)) saveToAccount(id);
                }));
                listener.changed();
                break;
            }
            default:
                break;
        }
    }

    private static void write(File out, byte[] bytes) {
        File dir = out.getParentFile();
        //noinspection ResultOfMethodCallIgnored
        if (dir != null) dir.mkdirs();
        File tmp = new File(out.getPath() + ".tmp");
        try (FileOutputStream fos = new FileOutputStream(tmp)) {
            fos.write(bytes);
        } catch (IOException e) {
            return;
        }
        //noinspection ResultOfMethodCallIgnored
        tmp.renameTo(out);
    }

    // ------------------------------------------------------------------ on-site photos

    /** The file a new on-site photo goes in, or null when the capture can't take photos. */
    File newOnsitePhotoFile(String id, Double heading) {
        JSONObject c = find(id);
        if (c == null || !"finished".equals(c.optString("status"))) return null;
        JSONArray photos = c.optJSONArray("onsite");
        String rel = onsiteFile(nextOnsiteIndex(photos == null ? new JSONArray() : photos), heading);
        File out = file(id, rel);
        //noinspection ResultOfMethodCallIgnored
        out.getParentFile().mkdirs();
        return out;
    }

    /** Records a photo taken at the property and writes the capture's text files again so it leads the images. */
    void addOnsitePhoto(String id, File photo, JSONObject fix, JSONObject pose, String note) {
        JSONObject c = find(id);
        if (c == null || !photo.exists()) return;
        Double heading = pose != null && pose.has("heading") && !pose.isNull("heading") ? pose.optDouble("heading") : null;
        // The camera saved to a name picked before the heading was known; give it the name with the heading.
        String rel = onsiteFile(nextOnsiteIndex(c.optJSONArray("onsite")), heading);
        File target = file(id, rel);
        if (!target.equals(photo) && !photo.renameTo(target)) target = photo;
        String path = folder(id).toURI().relativize(target.toURI()).getPath();
        JSONObject p = new JSONObject();
        put(p, "file", path);
        put(p, "created", System.currentTimeMillis());
        put(p, "fix", fix);
        put(p, "heading", heading);
        put(p, "lookDown", pose != null && !pose.isNull("lookDown") ? pose.optDouble("lookDown") : null);
        put(p, "reference", pose != null && !pose.isNull("reference") ? pose.optString("reference") : null);
        String trimmed = note == null ? "" : note.trim();
        put(p, "note", trimmed.isEmpty() ? null : trimmed);
        c.optJSONArray("onsite").put(p);
        changed();
        rewriteTextFiles(id, () -> saveToAccount(id));
    }

    void removeOnsitePhoto(String id, String path) {
        JSONObject c = find(id);
        if (c == null) return;
        JSONArray photos = c.optJSONArray("onsite");
        JSONArray keep = new JSONArray();
        boolean found = false;
        for (int i = 0; i < photos.length(); i++) {
            JSONObject p = photos.optJSONObject(i);
            if (p != null && path.equals(p.optString("file"))) found = true; else keep.put(p);
        }
        if (!found) return;
        //noinspection ResultOfMethodCallIgnored
        file(id, path).delete();
        put(c, "onsite", keep);
        changed();
        rewriteTextFiles(id, () -> saveToAccount(id));
    }

    private void rewriteTextFiles(String id, Runnable then) {
        JSONObject c = find(id);
        File meta = file(id, "metadata.json");
        if (c == null || !meta.exists()) { then.run(); return; }
        String metadata;
        try { metadata = new String(Files.readAllBytes(meta.toPath()), StandardCharsets.UTF_8); }
        catch (IOException e) { then.run(); return; }
        String photos = c.optJSONArray("onsite").toString();
        evaluate("window.gwPropertyCapture.onsite(" + JSONObject.quote(metadata) + ", " + JSONObject.quote(photos) + ")", result -> {
            try {
                JSONObject parsed = new JSONObject(result == null ? "{}" : result);
                if (parsed.has("error")) {
                    notice = parsed.optString("error");
                } else {
                    JSONObject files = parsed.optJSONObject("files");
                    if (files != null) {
                        for (Iterator<String> keys = files.keys(); keys.hasNext(); ) {
                            String k = keys.next();
                            String safe = safeRelative(k);
                            if (safe != null) write(file(id, safe), files.optString(k).getBytes(StandardCharsets.UTF_8));
                        }
                    }
                }
            } catch (JSONException e) {
                notice = "Couldn’t update the capture’s notes with the photo. It’s saved; try adding another.";
            }
            listener.changed();
            then.run();
        });
    }

    // ------------------------------------------------------------------ saving to the account

    private List<String[]> filesOnDisk(String id) {
        List<String[]> out = new ArrayList<>();
        File base = folder(id);
        List<File> stack = new ArrayList<>();
        stack.add(base);
        while (!stack.isEmpty()) {
            File dir = stack.remove(stack.size() - 1);
            File[] items = dir.listFiles();
            if (items == null) continue;
            for (File f : items) {
                if (f.isDirectory()) { stack.add(f); continue; }
                if (f.getName().endsWith(".tmp")) continue;
                String rel = base.toURI().relativize(f.toURI()).getPath();
                out.add(new String[]{rel, String.valueOf(f.length()), f.length() + "-" + f.lastModified()});
            }
        }
        return out;
    }

    /** Saves the capture to the signed-in account, uploading only files that are new or changed. */
    void saveToAccount(String id) {
        JSONObject c = find(id);
        String uid = FieldCrm.cloudUserId(context);
        if (c == null || uid == null || !"finished".equals(c.optString("status")) || syncing.contains(id)) return;
        String owner = c.optString("owner", "");
        if (!owner.isEmpty() && !owner.equals(uid)) {
            put(c, "cloudError", "This capture was saved to a different Landscape Logics account.");
            changed();
            return;
        }
        syncing.add(id);
        put(c, "owner", uid);
        put(c, "cloudStatus", "uploading");
        put(c, "cloudError", null);
        changed();

        List<String[]> files = filesOnDisk(id);
        String metadata = "";
        try {
            File meta = file(id, "metadata.json");
            if (meta.exists()) metadata = new String(Files.readAllBytes(meta.toPath()), StandardCharsets.UTF_8);
        } catch (IOException ignored) {}
        final String metadataText = metadata;
        Map<String, String> stamps = new HashMap<>();
        for (String[] f : files) stamps.put(f[0], f[2]);
        JSONObject already = c.optJSONObject("uploaded") == null ? new JSONObject() : c.optJSONObject("uploaded");

        plan(uid, c, files, 0, false, metadataText, first -> {
            JSONArray planned = first == null ? null : first.optJSONArray("files");
            JSONObject record = first == null ? null : first.optJSONObject("record");
            if (planned == null || record == null) { fail(id, "Couldn’t plan the upload."); return; }
            Set<String> done = new HashSet<>();
            for (int i = 0; i < planned.length(); i++) {
                String path = planned.optJSONObject(i).optString("path");
                if (stamps.get(path) != null && stamps.get(path).equals(already.optString(path, null))) done.add(path);
            }
            uploads.execute(() -> {
                try {
                    put(record, "uploadedCount", done.size());
                    saveRecord(uid, id, record);
                } catch (Exception e) {
                    ui.post(() -> fail(id, "Couldn’t save the capture to your account: " + e.getMessage()));
                    return;
                }
                for (int i = 0; i < planned.length(); i++) {
                    JSONObject item = planned.optJSONObject(i);
                    String path = item.optString("path");
                    if (done.contains(path) || !uid.equals(FieldCrm.cloudUserId(context))) continue;
                    StorageMetadata meta = new StorageMetadata.Builder()
                            .setContentType(item.optString("contentType"))
                            .setCustomMetadata("path", path.length() > 500 ? path.substring(0, 500) : path)
                            .build();
                    boolean ok = false;
                    for (int attempt = 0; attempt < 3 && !ok; attempt++) {
                        try {
                            Tasks.await(FirebaseStorage.getInstance().getReference().child(item.optString("storagePath"))
                                    .putFile(Uri.fromFile(file(id, path)), meta), 5, TimeUnit.MINUTES);
                            ok = true;
                        } catch (Exception e) {
                            if (attempt < 2) {
                                try { Thread.sleep(1000L << attempt); } catch (InterruptedException ie) { Thread.currentThread().interrupt(); return; }
                            }
                        }
                    }
                    if (ok) {
                        done.add(path);
                        String stamp = stamps.get(path);
                        ui.post(() -> {
                            JSONObject up = c.optJSONObject("uploaded");
                            if (up == null) { up = new JSONObject(); put(c, "uploaded", up); }
                            put(up, path, stamp);
                            save();
                        });
                    }
                }
                ui.post(() -> finishUpload(uid, c, files, done, planned.length(), metadataText, stamps));
            });
        });
    }

    private void finishUpload(String uid, JSONObject c, List<String[]> files, Set<String> done, int total,
                              String metadata, Map<String, String> stamps) {
        String id = c.optString("id");
        // Files that are gone from the phone (a removed photo) drop out of the list.
        JSONObject up = c.optJSONObject("uploaded");
        if (up != null) {
            JSONObject kept = new JSONObject();
            for (Iterator<String> keys = up.keys(); keys.hasNext(); ) {
                String k = keys.next();
                if (stamps.containsKey(k)) put(kept, k, up.optString(k));
            }
            put(c, "uploaded", kept);
        }
        plan(uid, c, files, done.size(), true, metadata, last -> {
            JSONObject record = last == null ? null : last.optJSONObject("record");
            JSONObject manifest = last == null ? null : last.optJSONObject("manifest");
            String manifestPath = last == null ? null : last.optString("manifestPath", null);
            if (record == null || manifest == null || manifestPath == null) { fail(id, "Couldn’t finish the upload."); return; }
            // The manifest lists only what's in Storage, as Studio's does.
            JSONArray listed = manifest.optJSONArray("files");
            JSONArray saved = new JSONArray();
            for (int i = 0; listed != null && i < listed.length(); i++) {
                JSONObject f = listed.optJSONObject(i);
                if (f != null && done.contains(f.optString("path"))) saved.put(f);
            }
            put(manifest, "files", saved);
            put(record, "uploadedCount", done.size());
            boolean all = done.size() >= total;
            uploads.execute(() -> {
                try {
                    StorageMetadata meta = new StorageMetadata.Builder().setContentType("application/json").build();
                    Tasks.await(FirebaseStorage.getInstance().getReference().child(manifestPath)
                            .putBytes(manifest.toString(2).getBytes(StandardCharsets.UTF_8), meta), 2, TimeUnit.MINUTES);
                    saveRecord(uid, id, record);
                    ui.post(() -> {
                        syncing.remove(id);
                        put(c, "cloudStatus", all ? "complete" : "partial");
                        put(c, "cloudError", all ? null : (total - done.size()) + " files didn’t upload. Try again when you have a better connection.");
                        changed();
                    });
                } catch (Exception e) {
                    ui.post(() -> fail(id, "Couldn’t finish saving the capture: " + e.getMessage()));
                }
            });
        });
    }

    private void fail(String id, String message) {
        syncing.remove(id);
        JSONObject c = find(id);
        if (c != null) {
            put(c, "cloudStatus", "failed");
            put(c, "cloudError", message);
        }
        changed();
    }

    @SuppressWarnings("unchecked")
    private void saveRecord(String uid, String id, JSONObject record) throws Exception {
        if (!uid.equals(FieldCrm.cloudUserId(context))) throw new IllegalStateException("You signed out.");
        Map<String, Object> data = (Map<String, Object>) firestoreValue(record);
        Tasks.await(FieldCrm.firestore().collection("users").document(uid).collection("captures").document(id).set(data),
                1, TimeUnit.MINUTES);
    }

    private interface PlanResult { void accept(JSONObject plan); }

    private void plan(String uid, JSONObject c, List<String[]> files, int uploaded, boolean complete, String metadata, PlanResult done) {
        JSONArray list = new JSONArray();
        for (String[] f : files) {
            JSONObject o = new JSONObject();
            put(o, "path", f[0]);
            put(o, "size", Long.parseLong(f[1]));
            list.put(o);
        }
        JSONObject req = new JSONObject();
        put(req, "uid", uid);
        put(req, "captureId", c.optString("id"));
        put(req, "address", c.optString("address"));
        put(req, "createdAt", c.optLong("created"));
        put(req, "files", list);
        put(req, "uploaded", uploaded);
        put(req, "complete", complete);
        evaluate("window.gwPropertyCapture.archive(" + JSONObject.quote(req.toString()) + ", " + JSONObject.quote(metadata) + ")", result -> {
            try {
                JSONObject parsed = new JSONObject(result == null ? "{}" : result);
                if (parsed.has("error")) {
                    notice = parsed.optString("error");
                    done.accept(null);
                } else {
                    done.accept(parsed);
                }
            } catch (JSONException e) {
                done.accept(null);
            }
        });
    }

    /** Saves every finished capture with files waiting (when the phone comes back online or signs in). */
    void saveWaiting() {
        if (FieldCrm.cloudUserId(context) == null) return;
        for (JSONObject c : new ArrayList<>(list)) {
            if ("finished".equals(c.optString("status")) && !"complete".equals(c.optString("cloudStatus"))) saveToAccount(c.optString("id"));
        }
    }

    void remove(String id) {
        if (id == null || id.equals(activeId)) return;
        deleteTree(folder(id));
        list.removeIf(c -> id.equals(c.optString("id")));
        if (id.equals(openId)) openId = null;
        changed();
    }

    private static void deleteTree(File f) {
        File[] items = f.listFiles();
        if (items != null) for (File i : items) deleteTree(i);
        //noinspection ResultOfMethodCallIgnored
        f.delete();
    }
}
