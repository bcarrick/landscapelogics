package app.groundwork.field;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

public class FieldPackBoundsTest {
    private static final double METER = 1 / 111_320.0;
    // A pack box around a Rochester property, as FieldData.bounds makes it.
    private static final double W = -77.6412, S = 43.1294, E = -77.6388, N = 43.1312;

    private static JSONArray box(double w, double s, double e, double n) throws Exception {
        return new JSONArray().put(w).put(s).put(e).put(n);
    }

    /** 2 × 2 tiles of the box, each stretched north and south as the NYS service returns them (12–20 m). */
    private static JSONArray nysTiles() throws Exception {
        double[] overhang = {12, 15, 18, 20};
        JSONArray tiles = new JSONArray();
        for (int i = 0; i < 4; i++) {
            int col = i % 2, row = i / 2;
            double stretch = overhang[i] * METER;
            tiles.put(new JSONObject()
                    .put("id", "nys-" + i)
                    .put("file", "maps/nys-" + i + ".png")
                    .put("bounds", box(W + col / 2.0 * (E - W), S + row / 2.0 * (N - S) - stretch,
                            W + (col + 1) / 2.0 * (E - W), S + (row + 1) / 2.0 * (N - S) + stretch)));
        }
        return tiles;
    }

    @Test
    public void packBoundsWidenToTilesThatStickOutNorthAndSouth() throws Exception {
        JSONArray tiles = nysTiles();
        JSONArray b = box(W, S, E, N);
        assertFalse(FieldPackBounds.contains(b, tiles.getJSONObject(0).getJSONArray("bounds")));

        JSONArray widened = FieldPackBounds.withTiles(b, tiles);
        for (int i = 0; i < tiles.length(); i++) {
            assertTrue(FieldPackBounds.contains(widened, tiles.getJSONObject(i).getJSONArray("bounds")));
        }
        assertTrue(FieldPackBounds.contains(widened, b));
        assertEquals(W, widened.getDouble(0), 0);
        assertEquals(E, widened.getDouble(2), 0);
        assertEquals(15, (S - widened.getDouble(1)) / METER, 1e-6);
        assertEquals(20, (widened.getDouble(3) - N) / METER, 1e-6);
        assertSame(widened, FieldPackBounds.withTiles(widened, tiles));
    }

    @Test
    public void savedPacksAreWidenedOnce() throws Exception {
        JSONObject pack = new JSONObject().put("bounds", box(W, S, E, N)).put("tiles", nysTiles());
        assertTrue(FieldPackBounds.widen(pack));
        String once = pack.toString();
        assertFalse(FieldPackBounds.widen(pack));
        assertEquals(once, pack.toString());
        JSONArray tiles = pack.getJSONArray("tiles");
        for (int i = 0; i < tiles.length(); i++) {
            assertTrue(FieldPackBounds.contains(pack.getJSONArray("bounds"), tiles.getJSONObject(i).getJSONArray("bounds")));
        }
    }

    @Test
    public void tilesWithBrokenBoundsNeverWidenThePack() throws Exception {
        JSONArray tiles = new JSONArray()
                .put(new JSONObject().put("id", "nan").put("bounds", new JSONArray().put(W - 1).put("x").put(E).put(N)))
                .put(new JSONObject().put("id", "inverted").put("bounds", box(E + 1, S, W - 1, N)))
                .put(new JSONObject().put("id", "empty").put("bounds", box(W - 1, S, W - 1, N)))
                .put(new JSONObject().put("id", "short").put("bounds", new JSONArray().put(W - 1).put(S)));
        JSONObject pack = new JSONObject().put("bounds", box(W, S, E, N)).put("tiles", tiles);
        assertFalse(FieldPackBounds.widen(pack));
        assertFalse(FieldPackBounds.valid(new JSONArray().put(JSONObject.NULL).put(S).put(E).put(N)));
        assertFalse(FieldPackBounds.valid(box(E, S, W, N)));
        assertFalse(FieldPackBounds.valid(box(W, S, E, S)));
        assertFalse(FieldPackBounds.valid(null));
        assertTrue(FieldPackBounds.valid(box(W, S, E, N)));
    }

    @Test
    public void downloadsKeepSavedTilesOnlyWhileTheyCoverTheVisit() throws Exception {
        JSONArray tiles = nysTiles();
        FieldPackBounds.Reuse same = FieldPackBounds.reusable(tiles, box(W, S, E, N));
        assertTrue(same.covers);
        assertEquals(4, same.tiles.length());

        double north = 300 * METER;
        FieldPackBounds.Reuse moved = FieldPackBounds.reusable(tiles, box(W, S + north, E, N + north));
        assertFalse(moved.covers);
        assertEquals(0, moved.tiles.length());

        FieldPackBounds.Reuse wider = FieldPackBounds.reusable(tiles, box(W, S, E + (E - W), N));
        assertFalse(wider.covers);
        assertEquals(4, wider.tiles.length());

        FieldPackBounds.Reuse shifted = FieldPackBounds.reusable(tiles, box(W, S + (N - S) * 0.75, E, N + 60 * METER));
        assertFalse(shifted.covers);
        assertEquals(2, shifted.tiles.length());
        assertEquals("nys-2", shifted.tiles.getJSONObject(0).getString("id"));

        FieldPackBounds.Reuse none = FieldPackBounds.reusable(null, box(W, S, E, N));
        assertFalse(none.covers);
        assertEquals(0, none.tiles.length());
    }
}
