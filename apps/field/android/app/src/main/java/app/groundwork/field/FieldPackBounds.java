package app.groundwork.field;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Job pack bounds, as apps/field src/field/model.ts (packBoundsWithTiles, withTileBounds, reusableTiles) has them.
 * The NYS imagery service returns each tile's extent stretched north and south (square in degrees, not on the
 * ground), so tiles stick out past the box the pack asked for. A pack's bounds are the union of that box and every
 * tile, so the shared package writer and Studio's checker find every tile inside them.
 * Bounds are [west, south, east, north].
 */
final class FieldPackBounds {
    /** How far (degrees, about 0.1 m) saved tiles may fall short of the visit's bounds and still cover them. */
    static final double COVER_TOLERANCE = 1e-6;

    private FieldPackBounds() {}

    /** Finite, inside the globe, west &lt; east and south &lt; north. */
    static boolean valid(JSONArray b) {
        if (b == null || b.length() != 4) return false;
        double[] v = new double[4];
        for (int i = 0; i < 4; i++) {
            Object o = b.opt(i);
            if (!(o instanceof Number)) return false;
            v[i] = ((Number) o).doubleValue();
            if (!Double.isFinite(v[i])) return false;
        }
        return v[0] >= -180 && v[2] <= 180 && v[1] >= -90 && v[3] <= 90 && v[0] < v[2] && v[1] < v[3];
    }

    static boolean contains(JSONArray outer, JSONArray inner) {
        return contains(outer, inner, 0);
    }

    static boolean contains(JSONArray outer, JSONArray inner, double tolerance) {
        return inner.optDouble(0) >= outer.optDouble(0) - tolerance && inner.optDouble(1) >= outer.optDouble(1) - tolerance
                && inner.optDouble(2) <= outer.optDouble(2) + tolerance && inner.optDouble(3) <= outer.optDouble(3) + tolerance;
    }

    /** True when the two boxes share more than an edge. */
    static boolean overlaps(JSONArray a, JSONArray b) {
        return a.optDouble(0) < b.optDouble(2) && b.optDouble(0) < a.optDouble(2)
                && a.optDouble(1) < b.optDouble(3) && b.optDouble(1) < a.optDouble(3);
    }

    static JSONArray union(JSONArray a, JSONArray b) {
        try {
            return new JSONArray()
                    .put(Math.min(a.optDouble(0), b.optDouble(0)))
                    .put(Math.min(a.optDouble(1), b.optDouble(1)))
                    .put(Math.max(a.optDouble(2), b.optDouble(2)))
                    .put(Math.max(a.optDouble(3), b.optDouble(3)));
        } catch (JSONException e) {
            throw new IllegalArgumentException("Bounds must be finite numbers.", e);
        }
    }

    /** The bounds widened to every tile with valid bounds; the same array when nothing changes. */
    static JSONArray withTiles(JSONArray bounds, JSONArray tiles) {
        JSONArray out = bounds;
        if (tiles == null) return out;
        for (int i = 0; i < tiles.length(); i++) {
            JSONObject tile = tiles.optJSONObject(i);
            JSONArray tb = tile == null ? null : tile.optJSONArray("bounds");
            if (valid(tb) && !contains(out, tb)) out = union(out, tb);
        }
        return out;
    }

    /** Widens a saved pack's bounds to its tiles in place. Returns whether they changed; a second call changes nothing. */
    static boolean widen(JSONObject pack) {
        if (pack == null) return false;
        JSONArray bounds = pack.optJSONArray("bounds");
        if (!valid(bounds)) return false;
        JSONArray widened = withTiles(bounds, pack.optJSONArray("tiles"));
        if (widened == bounds) return false;
        try {
            pack.put("bounds", widened);
        } catch (JSONException e) {
            return false;
        }
        return true;
    }

    /** Saved tiles a new download can keep, and whether all of them overlap and together cover the visit's bounds. */
    static final class Reuse {
        final JSONArray tiles;
        final boolean covers;
        Reuse(JSONArray tiles, boolean covers) { this.tiles = tiles; this.covers = covers; }
    }

    /** Keeps the saved tiles that still overlap the visit's bounds (the parcel may have changed since). */
    static Reuse reusable(JSONArray tiles, JSONArray bounds) {
        JSONArray kept = new JSONArray();
        JSONArray covered = null;
        int total = tiles == null ? 0 : tiles.length();
        for (int i = 0; i < total; i++) {
            JSONObject tile = tiles.optJSONObject(i);
            JSONArray tb = tile == null ? null : tile.optJSONArray("bounds");
            if (!valid(tb) || !overlaps(tb, bounds)) continue;
            kept.put(tile);
            covered = covered == null ? tb : union(covered, tb);
        }
        boolean covers = kept.length() > 0 && kept.length() == total && contains(covered, bounds, COVER_TOLERANCE);
        return new Reuse(kept, covers);
    }
}
