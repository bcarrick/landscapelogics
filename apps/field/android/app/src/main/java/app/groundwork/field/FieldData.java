package app.groundwork.field;

import android.content.Context;
import android.util.AtomicFile;
import org.json.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

final class FieldData {
    static final Object NULL = JSONObject.NULL;
    static final double METERS = 111319.4908, FEET = 1.0 / 0.3048;
    static final String[] KINDS = {"bed", "lawn", "hardscape", "edge", "tree", "spigot", "utility", "slope"};
    static final String[] NAMES = {"Planting bed", "Lawn", "Hardscape", "Measured edge", "Tree", "Spigot", "Utility", "Slope"};
    static final int[] KIND_COLORS = {
            0xFFC69154, 0xFF95CE73, 0xFFE2BF81, 0xFF7EDCEA,
            0xFF75CE92, 0xFF83CCFF, 0xFFFFC77D, 0xFFDDAAFF
    };
    static final String[] TAGS = {"Drainage issue", "Remove tree", "Client wants patio", "Sun/shade"};

    final File root;
    final AtomicFile index;
    final JSONArray visits;
    String selected;
    String appearance = "dark";
    // The anchor remains audit data only; it never authorizes a visit claim.
    String lastVerifiedCloudUserId = "";
    boolean legacyAppearanceMigrated;
    boolean legacyVisitsOwnerMigrated;
    long legacyVisitClaimMarker;
    String serverUrl = "";
    String teamKey = "";

    FieldData(Context context) throws IOException, JSONException {
        this(new File(context.getFilesDir(), "native-field"));
    }

    FieldData(File directory) throws IOException, JSONException {
        root = directory;
        if (!root.isDirectory() && !root.mkdirs()) throw new IOException("Could not open the visit folder.");
        index = new AtomicFile(new File(root, "visits.json"));
        JSONObject document;
        try {
            document = new JSONObject(new String(index.readFully(), StandardCharsets.UTF_8));
        } catch (FileNotFoundException missing) {
            document = obj();
        }
        visits = items(document, "visits");
        selected = document.optString("selected", "");
        appearance = FieldTheme.migrateLegacy(document.optString("appearance", "dark"));
        lastVerifiedCloudUserId = document.optString("lastVerifiedCloudUserId", "");
        legacyAppearanceMigrated = document.optBoolean("legacyAppearanceMigrated", false);
        legacyVisitsOwnerMigrated = document.optBoolean("legacyVisitsOwnerMigrated", false);
        legacyVisitClaimMarker = document.optLong("legacyVisitClaimMarker", 0);
        serverUrl = document.optString("serverUrl", "");
        teamKey = document.optString("teamKey", "");
        boolean normalizedCloudState = false;
        for (int index = 0; index < visits.length(); index++) {
            JSONObject visit = visits.optJSONObject(index);
            if (visit == null) continue;
            FieldVisitPackagePolicy.CloudSyncState before =
                    new FieldVisitPackagePolicy.CloudSyncState(
                            visit.optInt("cloudSyncedRevision"),
                            visit.optInt("cloudRemoteRevision"));
            FieldVisitPackagePolicy.CloudSyncState after =
                    FieldVisitPackagePolicy.normalizeLegacyAcknowledgement(
                            visit.optInt("revision", 1), before);
            if (after.equals(before)) continue;
            set(visit, "cloudSyncedRevision", after.syncedRevision());
            set(visit, "cloudRemoteRevision", after.remoteRevision());
            normalizedCloudState = true;
        }
        if (normalizedCloudState) save();
        // Older builds saved a Google Maps key here. The 3D views now get one from Landscape Logics per capture, so
        // the next save drops it from the file.
    }

    JSONObject selectedVisit() {
        return selected == null || selected.isEmpty() ? null : find(visits, selected);
    }

    JSONObject current(String currentUserId) {
        JSONObject visit = selectedVisit();
        return FieldVisitAccess.isVisible(visit, currentUserId) ? visit : null;
    }

    synchronized void save() throws IOException {
        save(visits, legacyVisitClaimMarker);
    }

    private void save(JSONArray documentVisits, long documentClaimMarker) throws IOException {
        FileOutputStream output = index.startWrite();
        try {
            JSONObject doc = obj(
                    "selected", selected == null ? "" : selected,
                    "appearance", appearance,
                    "lastVerifiedCloudUserId", lastVerifiedCloudUserId == null ? "" : lastVerifiedCloudUserId,
                    "legacyAppearanceMigrated", legacyAppearanceMigrated,
                    "legacyVisitsOwnerMigrated", legacyVisitsOwnerMigrated,
                    "legacyVisitClaimMarker", documentClaimMarker,
                    "serverUrl", serverUrl,
                    "teamKey", teamKey,
                    "visits", documentVisits
            );
            output.write(doc.toString().getBytes(StandardCharsets.UTF_8));
            index.finishWrite(output);
        } catch (IOException error) {
            index.failWrite(output);
            throw error;
        }
    }

    synchronized int claimLegacyVisits(String owner) throws IOException {
        if (owner == null || owner.isEmpty()) return 0;
        JSONArray claimedVisits;
        try {
            claimedVisits = new JSONArray(visits.toString());
        } catch (JSONException error) {
            throw new IOException("Could not prepare the legacy visits for claiming.", error);
        }
        FieldVisitAccess.LegacyClaim claim =
                FieldVisitAccess.claimLegacyVisits(claimedVisits, owner, legacyVisitClaimMarker);
        if (claim.visitCount() == 0) return 0;

        save(claimedVisits, claim.migrationMarker());
        FieldVisitAccess.claimLegacyVisits(visits, owner, legacyVisitClaimMarker);
        legacyVisitClaimMarker = claim.migrationMarker();
        return claim.visitCount();
    }

    int claimableLegacyVisitCount() {
        return FieldVisitAccess.claimableVisitCount(visits);
    }

    synchronized void edit(JSONObject visit) throws IOException {
        set(visit, "revision", FieldVisitPackagePolicy.nextRevisionAfterEdit(
                visit.optInt("revision", 1), visit.optInt("cloudRemoteRevision")));
        set(visit, "updated", System.currentTimeMillis());
        save();
    }

    synchronized void addVisit(JSONObject visit, String currentUserId) throws IOException {
        FieldVisitAccess.bindNewVisitOwner(visit, currentUserId);
        visits.put(visit);
        save();
    }

    synchronized void acknowledgeSync(String visitId, int syncedRevision) throws IOException {
        JSONObject visit = find(visits, visitId);
        if (visit != null && syncedRevision > visit.optInt("syncedRevision", 0)) {
            set(visit, "syncedRevision", syncedRevision);
            save();
        }
    }

    synchronized boolean queueCloudVisit(String id, String owner) throws IOException {
        JSONObject visit = find(visits, id);
        if (visit == null || visit.optBoolean("practice")
                || owner == null || owner.isEmpty()
                || !FieldVisitAccess.isVisible(visit, owner)) return false;
        String existing = visit.optString("cloudSyncOwner", "");
        String projectOwner = visit.optString("cloudProjectOwner", "");
        if (!existing.isEmpty() && !owner.equals(existing)) return false;
        if (!projectOwner.isEmpty() && !owner.equals(projectOwner)) return false;
        set(visit, "cloudSyncOwner", owner);
        save();
        return true;
    }

    synchronized boolean recordCloudUploadResult(
            String id, String owner, FieldVisitUploadResult result) throws IOException {
        JSONObject visit = find(visits, id);
        if (visit == null || !owner.equals(visit.optString("cloudSyncOwner"))) return false;
        FieldVisitPackagePolicy.CloudSyncState state =
                FieldVisitPackagePolicy.applyUploadResult(
                        new FieldVisitPackagePolicy.CloudSyncState(
                                visit.optInt("cloudSyncedRevision"),
                                visit.optInt("cloudRemoteRevision")),
                        result);
        set(visit, "cloudSyncedRevision", state.syncedRevision());
        set(visit, "cloudRemoteRevision", state.remoteRevision());
        save();
        return result instanceof FieldVisitUploadResult.StaleRemoteRevision;
    }

    synchronized List<String> cloudStalePackages(String id, String owner) {
        JSONObject visit = find(visits, id);
        List<String> packages = new ArrayList<>();
        if (visit == null || !owner.equals(visit.optString("cloudSyncOwner"))) return packages;
        JSONArray queued = visit.optJSONArray("cloudStalePackages");
        if (queued == null) return packages;
        for (int index = 0; index < queued.length(); index++) {
            JSONObject item = queued.optJSONObject(index);
            if (item != null
                    && owner.equals(item.optString("ownerId"))
                    && FieldVisitPackagePolicy.safePathId(item.optString("packageId"))) {
                packages.add(item.optString("packageId"));
            }
        }
        return FieldVisitPackagePolicy.boundedQueue(List.of(), packages);
    }

    synchronized boolean hasCloudStalePackages(String id, String owner) {
        return !cloudStalePackages(id, owner).isEmpty();
    }

    synchronized void queueCloudStalePackages(
            String id, String owner, List<String> packageIds) throws IOException {
        List<String> queued = FieldVisitPackagePolicy.boundedQueue(
                cloudStalePackages(id, owner), packageIds);
        replaceCloudStalePackages(id, owner, queued);
    }

    synchronized void replaceCloudStalePackages(
            String id, String owner, List<String> packageIds) throws IOException {
        JSONObject visit = find(visits, id);
        if (visit == null
                || !FieldVisitPackagePolicy.safeAccountId(owner)
                || !owner.equals(visit.optString("cloudSyncOwner"))
                || !FieldVisitAccess.isVisible(visit, owner)) return;

        List<String> current = FieldVisitPackagePolicy.boundedQueue(List.of(), packageIds);
        JSONArray queued = new JSONArray();
        JSONArray previous = visit.optJSONArray("cloudStalePackages");
        if (previous != null) {
            for (int index = 0; index < previous.length(); index++) {
                JSONObject item = previous.optJSONObject(index);
                String previousOwner = item == null ? "" : item.optString("ownerId");
                String previousPackage = item == null ? "" : item.optString("packageId");
                if (!owner.equals(previousOwner)
                        && FieldVisitPackagePolicy.safeAccountId(previousOwner)
                        && FieldVisitPackagePolicy.safePathId(previousPackage)) {
                    queued.put(item);
                }
            }
        }
        for (String packageId : current) {
            queued.put(obj("ownerId", owner, "packageId", packageId));
        }
        while (queued.length() > FieldVisitPackagePolicy.MAX_STALE_PACKAGES) {
            queued.remove(0);
        }
        if (queued.length() == 0) {
            visit.remove("cloudStalePackages");
        } else {
            set(visit, "cloudStalePackages", queued);
        }
        save();
    }

    File visitDir(String visitId) throws IOException {
        if (visitId == null || !visitId.matches("[a-f0-9-]{36}")) {
            throw new IOException("Invalid visit id.");
        }
        File dir = new File(root, visitId);
        if (!dir.isDirectory() && !dir.mkdirs()) throw new IOException("Could not open the visit folder.");
        return dir;
    }

    File media(String visit, String relative) throws IOException {
        if (visit == null || !visit.matches("[a-f0-9-]{36}") || !safeMediaRelative(relative)) {
            throw new IOException("Invalid visit file.");
        }
        File file = new File(new File(root, visit), relative);
        File parent = file.getParentFile();
        if (parent != null && !parent.isDirectory() && !parent.mkdirs()) {
            throw new IOException("Could not open the media folder.");
        }
        return file;
    }

    static boolean safeMediaRelative(String relative) {
        if (relative == null || relative.isEmpty() || relative.length() > 512
                || relative.startsWith("/") || relative.contains("\\") || relative.contains("//")) return false;
        String[] parts = relative.split("/", -1);
        if (parts.length < 2 || !Arrays.asList("photos", "memos", "maps", "3d-orbit").contains(parts[0])) {
            return false;
        }
        for (String part : parts) {
            if (part.isEmpty() || part.equals(".") || part.equals("..")
                    || !part.matches("[A-Za-z0-9_.-]+")) return false;
        }
        return true;
    }

    synchronized String reconcileVerifiedAccount(String currentUserId) throws IOException {
        String legacyTheme = null;
        boolean changed = FieldVisitAccess.prepareLegacyVisits(visits) > 0;
        if (!legacyVisitsOwnerMigrated) {
            legacyVisitsOwnerMigrated = true;
            changed = true;
        }
        if (currentUserId != null && !currentUserId.isEmpty() && !legacyAppearanceMigrated) {
            legacyTheme = appearance;
            legacyAppearanceMigrated = true;
            changed = true;
        }
        if (currentUserId != null && !currentUserId.isEmpty()
                && !Objects.equals(lastVerifiedCloudUserId, currentUserId)) {
            lastVerifiedCloudUserId = currentUserId;
            changed = true;
        }
        if (changed) save();
        return legacyTheme;
    }

    JSONObject loadPack(String visitId) {
        JSONObject pack;
        try {
            File f = new File(visitDir(visitId), "pack.json");
            if (!f.isFile()) return null;
            pack = new JSONObject(new String(readBytes(f), StandardCharsets.UTF_8));
        } catch (Exception ignored) {
            return null;
        }
        // Packs saved before 0.2.2 kept the requested box as their bounds while their NYS tiles stick out past it,
        // which the package writer rejects. Widen them to their tiles and keep the corrected bounds.
        if (FieldPackBounds.widen(pack)) {
            try {
                saveWidenedPack(visitId);
            } catch (Exception ignored) {
                // This load still uses the corrected bounds; a later load saves them.
            }
        }
        return pack;
    }

    /** Reads pack.json again under the lock, so a pack saved meanwhile isn't replaced by the older one. */
    private synchronized void saveWidenedPack(String visitId) throws IOException, JSONException {
        File f = new File(visitDir(visitId), "pack.json");
        if (!f.isFile()) return;
        JSONObject current = new JSONObject(new String(readBytes(f), StandardCharsets.UTF_8));
        if (FieldPackBounds.widen(current)) savePack(visitId, current);
    }

    synchronized void savePack(String visitId, JSONObject pack) throws IOException {
        File f = new File(visitDir(visitId), "pack.json");
        AtomicFile atomic = new AtomicFile(f);
        FileOutputStream out = atomic.startWrite();
        try {
            out.write(pack.toString().getBytes(StandardCharsets.UTF_8));
            atomic.finishWrite(out);
        } catch (IOException e) {
            atomic.failWrite(out);
            throw e;
        }
    }

    JSONObject openOrCreatePractice() throws IOException {
        for (int i = 0; i < visits.length(); i++) {
            JSONObject v = visits.optJSONObject(i);
            if (v != null && v.optBoolean("practice", false)) {
                selected = v.optString("id");
                save();
                return v;
            }
        }
        double cx = -77.64, cy = 43.13;
        JSONArray center = point(cx, cy);
        JSONArray ring = closedRing(arr(
                offsetPoint(cx, cy, -28, -26),
                offsetPoint(cx, cy, 25, -26),
                offsetPoint(cx, cy, 31, 30),
                offsetPoint(cx, cy, -25, 37)
        ));
        JSONArray outlineLatLon = arr();
        for (int i = 0; i < ring.length(); i++) {
            JSONArray pt = ring.optJSONArray(i);
            outlineLatLon.put(arr(lat(pt), lon(pt)));
        }
        JSONObject parcel = obj(
                "id", "training",
                "rings", arr(ring),
                "record", obj(
                        "address", "Practice property",
                        "outline", outlineLatLon,
                        "source", "Fictional training parcel",
                        "serviceURL", ""
                )
        );
        JSONObject visit = visit("Practice property", center, parcel);
        set(visit, "practice", true);
        JSONArray zones = items(visit, "zones");
        zones.put(obj("id", uuid(), "name", "Back lawn", "kind", "lawn", "method", "map",
                "points", arr(offsetPoint(cx, cy, -19, 6), offsetPoint(cx, cy, 18, 5), offsetPoint(cx, cy, 18, 26), offsetPoint(cx, cy, -17, 30))));
        zones.put(obj("id", uuid(), "name", "Entry bed", "kind", "bed", "method", "map",
                "points", arr(offsetPoint(cx, cy, -19, -9), offsetPoint(cx, cy, -8, -10), offsetPoint(cx, cy, -10, -18), offsetPoint(cx, cy, -19, -19))));
        zones.put(obj("id", uuid(), "name", "Existing tree", "kind", "tree", "method", "map",
                "points", arr(offsetPoint(cx, cy, 22, 24))));

        JSONArray bounds = bounds(visit);
        int size = 41;
        JSONArray values = arr();
        for (int i = 0; i < size * size; i++) {
            values.put(Double.valueOf(125.0 + (i / size) * 0.062 + (i % size) * 0.08));
        }
        JSONArray footprintLonLat = closedRing(arr(
                offsetPoint(cx, cy, -12, -7),
                offsetPoint(cx, cy, 11, -7),
                offsetPoint(cx, cy, 11, 3),
                offsetPoint(cx, cy, -12, 3)
        ));
        JSONArray footprintLatLon = arr();
        for (int i = 0; i < footprintLonLat.length(); i++) {
            JSONArray pt = footprintLonLat.optJSONArray(i);
            footprintLatLon.put(arr(lat(pt), lon(pt)));
        }
        JSONObject pack = obj(
                "bounds", bounds,
                "imagery", "Training plan",
                "tiles", arr(),
                "terrain", obj("bounds", bounds, "size", size, "values", values),
                "buildings", arr(obj("lat", cy, "lon", cx, "outline", footprintLatLon, "source", "Fictional training building")),
                "savedAt", System.currentTimeMillis()
        );
        visits.put(visit);
        selected = visit.optString("id");
        savePack(selected, pack);
        save();
        return visit;
    }

    private static JSONArray offsetPoint(double cx, double cy, double xMeters, double yMeters) {
        return point(cx + xMeters / 81300.0, cy + yMeters / 111320.0);
    }

    static String uuid() { return UUID.randomUUID().toString(); }

    static JSONObject visit(String title, JSONArray at, JSONObject parcel) {
        long now = System.currentTimeMillis();
        return obj("id", uuid(), "title", title, "target", at, "parcel", parcel,
                "revision", 1, "cloudRemoteRevision", 0, "created", now, "updated", now,
                "zones", arr(), "photos", arr(), "notes", arr(), "tasks", arr());
    }

    static JSONObject obj(Object... parts) {
        JSONObject object = new JSONObject();
        for (int i = 0; i < parts.length; i += 2) set(object, (String) parts[i], parts[i + 1]);
        return object;
    }

    static void set(JSONObject object, String key, Object value) {
        try { object.put(key, value == null ? NULL : value); }
        catch (JSONException e) { throw new IllegalArgumentException(e); }
    }

    static JSONArray arr(Object... entries) {
        JSONArray array = new JSONArray();
        for (Object entry : entries) array.put(entry == null ? NULL : entry);
        return array;
    }

    static JSONArray items(JSONObject object, String key) {
        JSONArray value = object == null ? null : object.optJSONArray(key);
        return value == null ? arr() : value;
    }

    static JSONObject find(JSONArray list, String id) {
        if (id == null || list == null) return null;
        for (int i = 0; i < list.length(); i++) {
            JSONObject item = list.optJSONObject(i);
            if (item != null && id.equals(item.optString("id"))) return item;
        }
        return null;
    }

    static String id(JSONObject data) { return data == null ? null : data.optString("id", null); }
    static JSONArray point(double lon, double lat) { return arr(lon, lat); }
    static double lon(JSONArray p) { return p.optDouble(0); }
    static double lat(JSONArray p) { return p.optDouble(1); }

    static boolean valid(JSONArray p) {
        if (p == null || p.length() != 2) return false;
        double x = lon(p), y = lat(p);
        return Double.isFinite(x) && Double.isFinite(y) && Math.abs(x) <= 180.0 && Math.abs(y) < 85.0;
    }

    static double lonScale(double lat) { return METERS * Math.cos(Math.toRadians(lat)); }

    static double distance(JSONArray a, JSONArray b) {
        if (a == null || b == null) return Double.MAX_VALUE;
        return Math.hypot((lon(a) - lon(b)) * lonScale((lat(a) + lat(b)) / 2.0), (lat(a) - lat(b)) * METERS);
    }

    static JSONArray local(JSONArray origin, JSONArray p) {
        return point((lon(p) - lon(origin)) * lonScale(lat(origin)), (lat(p) - lat(origin)) * METERS);
    }

    static JSONArray open(JSONArray p) {
        if (p == null || p.length() < 2) return p == null ? arr() : p;
        if (distance(p.optJSONArray(0), p.optJSONArray(p.length() - 1)) > 0.001) return p;
        JSONArray result = arr();
        for (int i = 0; i < p.length() - 1; i++) result.put(p.opt(i));
        return result;
    }

    static JSONArray closedRing(JSONArray p) {
        JSONArray opened = open(p);
        JSONArray result = arr();
        for (int i = 0; i < opened.length(); i++) result.put(opened.opt(i));
        if (opened.length() > 0) result.put(opened.opt(0));
        return result;
    }

    static double[] measure(JSONArray points, boolean closed) {
        JSONArray pts = open(points);
        if (pts.length() == 0) return new double[2];
        JSONArray origin = pts.optJSONArray(0);
        double length = 0, area = 0;
        for (int i = 0; i < pts.length(); i++) {
            JSONArray a = pts.optJSONArray(i);
            JSONArray b = pts.optJSONArray((i + 1) % pts.length());
            if (closed || i < pts.length() - 1) length += distance(a, b);
            if (closed) {
                JSONArray u = local(origin, a), v = local(origin, b);
                area += lon(u) * lat(v) - lon(v) * lat(u);
            }
        }
        return new double[]{length * FEET, Math.abs(area) * FEET * FEET / 2.0};
    }

    static boolean selfIntersects(JSONArray points) {
        JSONArray pts = open(points);
        int n = pts.length();
        if (n < 4) return false;
        JSONArray origin = pts.optJSONArray(0);
        double[] xs = new double[n], ys = new double[n];
        for (int i = 0; i < n; i++) {
            JSONArray xy = local(origin, pts.optJSONArray(i));
            xs[i] = lon(xy);
            ys[i] = lat(xy);
        }
        for (int i = 0; i < n; i++) {
            int i2 = (i + 1) % n;
            for (int j = i + 2; j < n; j++) {
                if (i == 0 && j == n - 1) continue;
                int j2 = (j + 1) % n;
                if (segmentsIntersect(xs[i], ys[i], xs[i2], ys[i2], xs[j], ys[j], xs[j2], ys[j2])) {
                    return true;
                }
            }
        }
        return false;
    }

    private static int turn(double ax, double ay, double bx, double by, double cx, double cy) {
        double cross = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
        return Math.abs(cross) < 1e-8 ? 0 : (cross > 0 ? 1 : -1);
    }

    private static boolean onSeg(double ax, double ay, double bx, double by, double cx, double cy) {
        return cx >= Math.min(ax, bx) && cx <= Math.max(ax, bx)
                && cy >= Math.min(ay, by) && cy <= Math.max(ay, by);
    }

    private static boolean segmentsIntersect(double ax, double ay, double bx, double by,
                                             double cx, double cy, double dx, double dy) {
        int abc = turn(ax, ay, bx, by, cx, cy);
        int abd = turn(ax, ay, bx, by, dx, dy);
        int cda = turn(cx, cy, dx, dy, ax, ay);
        int cdb = turn(cx, cy, dx, dy, bx, by);
        return (abc * abd < 0 && cda * cdb < 0)
                || (abc == 0 && onSeg(ax, ay, bx, by, cx, cy))
                || (abd == 0 && onSeg(ax, ay, bx, by, dx, dy))
                || (cda == 0 && onSeg(cx, cy, dx, dy, ax, ay))
                || (cdb == 0 && onSeg(cx, cy, dx, dy, bx, by));
    }

    static boolean contains(JSONArray ring, JSONArray p) {
        if (ring == null || p == null || ring.length() < 3) return false;
        boolean inside = false;
        double px = lon(p), py = lat(p);
        for (int i = 0, j = ring.length() - 1; i < ring.length(); j = i++) {
            JSONArray a = ring.optJSONArray(i), b = ring.optJSONArray(j);
            if (a == null || b == null) continue;
            double ax = lon(a), ay = lat(a), bx = lon(b), by = lat(b);
            if ((ay > py) != (by > py) && px < (bx - ax) * (py - ay) / (by - ay) + ax) {
                inside = !inside;
            }
        }
        return inside;
    }

    static boolean inParcel(JSONObject parcel, JSONArray p) {
        if (parcel == null || p == null) return false;
        JSONArray rings = items(parcel, "rings");
        boolean inside = false;
        for (int i = 0; i < rings.length(); i++) {
            if (contains(rings.optJSONArray(i), p)) inside = !inside;
        }
        return inside;
    }

    static JSONObject zoneAt(JSONObject visit, JSONArray p, double radius) {
        JSONArray zones = items(visit, "zones");
        JSONObject bestPoly = null;
        double bestArea = Double.MAX_VALUE;
        for (int i = 0; i < zones.length(); i++) {
            JSONObject zone = zones.optJSONObject(i);
            if (zone == null) continue;
            if (shape(zone.optString("kind")) == 2 && contains(items(zone, "points"), p)) {
                double area = measure(items(zone, "points"), true)[1];
                if (area < bestArea) {
                    bestArea = area;
                    bestPoly = zone;
                }
            }
        }
        if (bestPoly != null) return bestPoly;
        if (radius <= 0) return null;
        for (int i = zones.length() - 1; i >= 0; i--) {
            JSONObject zone = zones.optJSONObject(i);
            if (zone == null) continue;
            JSONArray points = items(zone, "points");
            int sh = shape(zone.optString("kind"));
            if (sh == 0 && points.length() > 0 && distance(points.optJSONArray(0), p) <= radius) return zone;
            if (sh == 1) {
                for (int j = 1; j < points.length(); j++) {
                    JSONArray a = local(p, points.optJSONArray(j - 1)), b = local(p, points.optJSONArray(j));
                    double x = lon(b) - lon(a), y = lat(b) - lat(a);
                    double t = Math.max(0, Math.min(1, -(lon(a) * x + lat(a) * y) / Math.max(1e-9, x * x + y * y)));
                    if (Math.hypot(lon(a) + t * x, lat(a) + t * y) <= radius) return zone;
                }
            }
        }
        return null;
    }

    static List<JSONObject> perimeterStops(JSONObject parcel) {
        List<JSONObject> result = new ArrayList<>();
        if (parcel == null) return result;
        JSONArray rawRings = items(parcel, "rings");
        List<JSONArray> rings = new ArrayList<>();
        for (int i = 0; i < rawRings.length(); i++) {
            JSONArray opened = open(rawRings.optJSONArray(i));
            if (opened.length() >= 3) rings.add(opened);
        }
        for (int idx = 0; idx < rings.size(); idx++) {
            JSONArray ring = rings.get(idx);
            int nesting = 0;
            for (int j = 0; j < rings.size(); j++) {
                if (j != idx && contains(rings.get(j), ring.optJSONArray(0))) nesting++;
            }
            if (nesting % 2 == 1) continue;
            String prefix = rings.size() > 1 ? "Part " + (idx + 1) + " · " : "";
            for (int i = 0; i < ring.length(); i++) {
                JSONArray pt = ring.optJSONArray(i);
                JSONArray next = ring.optJSONArray((i + 1) % ring.length());
                result.add(obj("id", idx + "-corner-" + i, "title", prefix + "Corner " + (i + 1), "point", pt));
                result.add(obj("id", idx + "-side-" + i, "title", prefix + "Side " + (i + 1),
                        "point", point((lon(pt) + lon(next)) / 2.0, (lat(pt) + lat(next)) / 2.0)));
            }
        }
        return result;
    }

    static Double terrainAt(JSONObject terrain, JSONArray p) {
        if (terrain == null || p == null) return null;
        JSONArray b = terrain.optJSONArray("bounds");
        JSONArray values = terrain.optJSONArray("values");
        int size = terrain.optInt("size", 0);
        if (b == null || b.length() != 4 || values == null || size <= 1 || values.length() != size * size) return null;
        double w = b.optDouble(0), s = b.optDouble(1), e = b.optDouble(2), n = b.optDouble(3);
        double px = lon(p), py = lat(p);
        if (px < w || px > e || py < s || py > n) return null;
        int last = size - 1;
        double x = (px - w) / (e - w) * last;
        double y = (py - s) / (n - s) * last;
        int i = (int) Math.floor(x), j = (int) Math.floor(y);
        double dx = x - i, dy = y - j;
        double v00 = values.optDouble(Math.min(last, j) * size + Math.min(last, i));
        double v10 = values.optDouble(Math.min(last, j) * size + Math.min(last, i + 1));
        double v01 = values.optDouble(Math.min(last, j + 1) * size + Math.min(last, i));
        double v11 = values.optDouble(Math.min(last, j + 1) * size + Math.min(last, i + 1));
        return (1 - dy) * ((1 - dx) * v00 + dx * v10) + dy * ((1 - dx) * v01 + dx * v11);
    }

    static List<JSONObject> buildingsOnSite(JSONObject visit, JSONObject pack) {
        List<JSONObject> out = new ArrayList<>();
        if (pack == null) return out;
        JSONArray buildings = items(pack, "buildings");
        JSONObject parcel = visit.optJSONObject("parcel");
        JSONArray target = items(visit, "target");
        for (int i = 0; i < buildings.length(); i++) {
            JSONObject rec = buildings.optJSONObject(i);
            if (rec == null) continue;
            JSONArray outline = items(rec, "outline");
            JSONArray ptsLonLat = arr();
            for (int j = 0; j < outline.length(); j++) {
                JSONArray ll = outline.optJSONArray(j);
                if (ll != null && ll.length() >= 2) ptsLonLat.put(point(ll.optDouble(1), ll.optDouble(0)));
            }
            JSONArray pts = open(ptsLonLat);
            if (pts.length() < 3) continue;
            JSONArray center = point(rec.optDouble("lon"), rec.optDouble("lat"));
            boolean match = false;
            if (parcel != null) {
                match = inParcel(parcel, center);
                for (int j = 0; !match && j < pts.length(); j++) {
                    if (inParcel(parcel, pts.optJSONArray(j))) match = true;
                }
            } else {
                match = distance(target, center) < 25.0;
            }
            if (match) {
                out.add(obj("record", rec, "points", pts));
            }
        }
        out.sort((a, b) -> {
            int ca = contains(a.optJSONArray("points"), target) ? 1 : 0;
            int cb = contains(b.optJSONArray("points"), target) ? 1 : 0;
            if (cb != ca) return Integer.compare(cb, ca);
            JSONObject ra = a.optJSONObject("record"), rb = b.optJSONObject("record");
            double da = distance(point(ra.optDouble("lon"), ra.optDouble("lat")), target);
            double db = distance(point(rb.optDouble("lon"), rb.optDouble("lat")), target);
            return Double.compare(da, db);
        });
        return out;
    }

    static int kindIndex(String kind) { return Math.max(0, Arrays.asList(KINDS).indexOf(kind)); }
    static int shape(String kind) { return Math.max(0, 2 - Math.max(0, kindIndex(kind) - 2)); }
    static String name(String kind) { return NAMES[kindIndex(kind)]; }
    static int kindColor(String kind) { return KIND_COLORS[kindIndex(kind)]; }

    static JSONArray bounds(JSONObject visit) {
        JSONArray target = items(visit, "target");
        double x = lon(target), y = lat(target), dx = 1.0 / lonScale(y), dy = 1.0 / METERS;
        double west = x - 32 * dx, south = y - 32 * dy, east = x + 32 * dx, north = y + 32 * dy;
        JSONArray rings = items(visit.optJSONObject("parcel"), "rings");
        for (int i = 0; i < rings.length(); i++) {
            JSONArray ring = rings.optJSONArray(i);
            if (ring == null) continue;
            for (int j = 0; j < ring.length(); j++) {
                JSONArray p = ring.optJSONArray(j);
                if (p == null) continue;
                west = Math.min(west, lon(p) - 12 * dx);
                south = Math.min(south, lat(p) - 12 * dy);
                east = Math.max(east, lon(p) + 12 * dx);
                north = Math.max(north, lat(p) + 12 * dy);
            }
        }
        return arr(west, south, east, north);
    }

    static String contextLine(String value) { return value == null ? "" : value.replaceAll("[\\r\\n]+", " ").trim(); }
    static String fmt(double number) { return String.format(Locale.US, "%,.1f", number); }

    static byte[] readBytes(File file) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream((int) Math.min(file.length(), 1024 * 1024));
        try (InputStream in = new FileInputStream(file)) {
            copy(in, out);
        }
        return out.toByteArray();
    }

    static void copy(InputStream input, OutputStream output) throws IOException {
        byte[] bytes = new byte[32768];
        int length;
        while ((length = input.read(bytes)) != -1) output.write(bytes, 0, length);
    }
}
