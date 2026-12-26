package app.groundwork.field;

import android.annotation.SuppressLint;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import android.webkit.WebSettings;
import android.webkit.WebView;
import org.json.*;
import java.io.IOException;
import java.util.*;
import static app.groundwork.field.FieldData.*;

/**
 * Google 3D views of the property for the visit package, landscape first: wide views of the lot and its
 * trees, then the yard from above, then the house. They're rendered from Google Photorealistic 3D Tiles by
 * the Google 3D views page (apps/field/google3d.html, the same three.js code as Studio's Property
 * Capture), which the app bundles as an asset and runs in a WebView. The Google Maps key comes from
 * Landscape Logics' mapsKey function for each capture (signed-in crew only) and is never saved; one billed request
 * a capture. The JPEGs go in the visit's 3d-orbit/ folder and
 * the visit's "views3d" list (one set per source: {source, captured, views, sources, notes}).
 */
final class Field3DViews {
    static final String GOOGLE_SOURCE = "Google Photorealistic 3D Tiles";
    static final String PAGE = "google3d.html";
    private static final List<String> RING_ORDER = Arrays.asList("landscape", "yard", "yard-low", "house");

    private Field3DViews() {}

    /** Whether this build bundles the page (the Gradle build copies it from dist-native when present). */
    static boolean pageBundled(Context context) {
        try {
            for (String name : context.getAssets().list("")) if (PAGE.equals(name)) return true;
        } catch (IOException ignored) {}
        return false;
    }

    /** Every view of every set, each with its set's source, landscape first. */
    static List<JSONObject> orderedViews(JSONArray sets) {
        List<JSONObject> out = new ArrayList<>();
        for (int i = 0; i < sets.length(); i++) {
            JSONObject set = sets.optJSONObject(i);
            if (set == null) continue;
            JSONArray views = items(set, "views");
            for (int k = 0; k < views.length(); k++) {
                JSONObject v = views.optJSONObject(k);
                if (v == null) continue;
                try {
                    JSONObject copy = new JSONObject(v.toString());
                    set(copy, "source", set.optString("source"));
                    out.add(copy);
                } catch (JSONException ignored) {}
            }
        }
        out.sort((a, b) -> {
            int ra = rank(a.optString("ring")), rb = rank(b.optString("ring"));
            return ra != rb ? Integer.compare(ra, rb) : a.optString("source").compareTo(b.optString("source"));
        });
        return out;
    }

    private static int rank(String ring) {
        int i = RING_ORDER.indexOf(ring);
        return i < 0 ? 9 : i;
    }

    /** What the page needs: the key, the package origin, and the house and lot outlines in meters from it. */
    static JSONObject request(String apiKey, JSONObject visit, JSONObject pack) {
        JSONArray origin = FieldExport.exportOrigin(visit, pack);
        JSONObject req = obj("apiKey", apiKey, "lat", lat(origin), "lon", lon(origin), "coverage", "quick");
        List<JSONObject> buildings = buildingsOnSite(visit, pack);
        if (!buildings.isEmpty()) set(req, "footprint", localRing(origin, buildings.get(0).optJSONArray("points")));
        JSONObject parcel = visit.optJSONObject("parcel");
        JSONArray rings = items(parcel, "rings");
        if (rings.length() > 0) set(req, "parcelOutline", localRing(origin, open(rings.optJSONArray(0))));
        return req;
    }

    private static JSONArray localRing(JSONArray origin, JSONArray pts) {
        JSONArray out = arr();
        for (int i = 0; pts != null && i < pts.length(); i++) {
            JSONArray xy = local(origin, pts.optJSONArray(i));
            out.put(arr(Math.round(lon(xy) * 10) / 10.0, Math.round(lat(xy) * 10) / 10.0));
        }
        return out;
    }

    interface Listener {
        void status(String message);
        /** One view: its description fields (without the JPEG) and the JPEG bytes. */
        void shot(JSONObject view, byte[] jpeg);
        /** The page's final message: {saved, error?, cancelled?, notes, sources}. */
        void done(JSONObject message);
    }

    /** Runs the page in a WebView. Keep the WebView on screen while it works: Android pauses hidden ones. */
    static final class GoogleCapture {
        final WebView web;
        private final Handler ui = new Handler(Looper.getMainLooper());
        private final String request;
        private final Listener listener;
        private boolean finished;

        @SuppressLint({"SetJavaScriptEnabled", "JavascriptInterface"})
        GoogleCapture(Context context, JSONObject request, Listener listener) {
            this.request = request.toString();
            this.listener = listener;
            web = new WebView(context);
            WebSettings s = web.getSettings();
            s.setJavaScriptEnabled(true);
            // The page is a local asset that fetches Google's tiles (CORS allows any origin).
            s.setAllowFileAccess(true);
            s.setDomStorageEnabled(false);
            web.addJavascriptInterface(new Bridge(), "GWAndroid");
            web.loadUrl("file:///android_asset/" + PAGE);
        }

        void cancel() {
            web.evaluateJavascript("window.gwGoogle3D && window.gwGoogle3D.cancel()", null);
        }

        void destroy() {
            finished = true;
            web.removeJavascriptInterface("GWAndroid");
            web.destroy();
        }

        private void receive(String json) {
            if (finished) return;
            JSONObject m;
            try { m = new JSONObject(json); } catch (JSONException e) { return; }
            switch (m.optString("type")) {
                case "ready":
                    web.evaluateJavascript("window.gwGoogle3D.start(" + request + ")", null);
                    break;
                case "status":
                    listener.status(m.optString("message"));
                    break;
                case "shot":
                    byte[] jpeg;
                    try { jpeg = Base64.decode(m.optString("jpegBase64"), Base64.DEFAULT); }
                    catch (IllegalArgumentException e) { return; }
                    m.remove("jpegBase64");
                    m.remove("type");
                    m.remove("index");
                    m.remove("total");
                    m.remove("source");
                    listener.shot(m, jpeg);
                    break;
                case "done":
                    finished = true;
                    listener.done(m);
                    break;
                default:
                    break;
            }
        }

        private final class Bridge {
            @JavascriptInterface
            public void post(String json) {
                ui.post(() -> receive(json));
            }
        }
    }

    /** Replaces the set from `source` with a new one and returns the files the old set had that it no longer uses. */
    static List<String> replaceSet(JSONObject visit, String source, JSONArray views, JSONArray sources, JSONArray notes) {
        JSONArray sets = items(visit, "views3d");
        JSONArray next = arr();
        Set<String> keep = new HashSet<>();
        for (int i = 0; i < views.length(); i++) keep.add(views.optJSONObject(i).optString("file"));
        List<String> stale = new ArrayList<>();
        for (int i = 0; i < sets.length(); i++) {
            JSONObject set = sets.optJSONObject(i);
            if (set == null) continue;
            if (source.equals(set.optString("source"))) {
                JSONArray old = items(set, "views");
                for (int k = 0; k < old.length(); k++) {
                    String f = old.optJSONObject(k).optString("file");
                    if (!keep.contains(f)) stale.add(f);
                }
            } else {
                next.put(set);
            }
        }
        next.put(obj("source", source, "captured", System.currentTimeMillis(), "views", views, "sources", sources, "notes", notes));
        set(visit, "views3d", next);
        return stale;
    }
}
