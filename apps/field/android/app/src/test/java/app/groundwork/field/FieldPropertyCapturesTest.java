package app.groundwork.field;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.security.SecureRandom;
import java.util.List;
import java.util.Map;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

public class FieldPropertyCapturesTest {
    @Test
    public void captureIdsMatchStudiosForm() {
        // 2026-12-16 15:04:05 UTC
        String id = FieldPropertyCaptures.newId(1_797_433_445_000L, new SecureRandom());
        assertTrue(id, id.matches("^cap-20261216-150405-[0-9a-z]{6}$"));
    }

    @Test
    public void onsitePhotoNamesCarryTheNumberAndHeading() {
        assertEquals("onsite/onsite_01.jpg", FieldPropertyCaptures.onsiteFile(1, null));
        assertEquals("onsite/onsite_03_h092.jpg", FieldPropertyCaptures.onsiteFile(3, 91.6));
        assertEquals("onsite/onsite_12_h000.jpg", FieldPropertyCaptures.onsiteFile(12, 359.7));
        assertEquals("onsite/onsite_02_h270.jpg", FieldPropertyCaptures.onsiteFile(2, -90.0));
        assertEquals("onsite/onsite_01.jpg", FieldPropertyCaptures.onsiteFile(0, Double.NaN));
    }

    @Test
    public void nextPhotoNumberFollowsTheHighestSoFar() throws Exception {
        JSONArray photos = new JSONArray()
                .put(new JSONObject().put("file", "onsite/onsite_01_h010.jpg"))
                .put(new JSONObject().put("file", "onsite/onsite_04.jpg"));
        assertEquals(5, FieldPropertyCaptures.nextOnsiteIndex(photos));
        assertEquals(1, FieldPropertyCaptures.nextOnsiteIndex(new JSONArray()));
    }

    @Test
    public void pathsFromThePageStayInsideTheCaptureFolder() {
        assertEquals("aerial/naip.jpg", FieldPropertyCaptures.safeRelative("aerial/naip.jpg"));
        assertEquals("context.md", FieldPropertyCaptures.safeRelative("context.md"));
        assertNull(FieldPropertyCaptures.safeRelative("../escape.txt"));
        assertNull(FieldPropertyCaptures.safeRelative("/etc/passwd"));
        assertNull(FieldPropertyCaptures.safeRelative("a//b"));
        assertNull(FieldPropertyCaptures.safeRelative(""));
        assertNull(FieldPropertyCaptures.safeRelative(null));
    }

    @Test
    public void statusLineSaysWhatTheCaptureHasAndWhereItIs() throws Exception {
        JSONObject c = new JSONObject().put("status", "finished").put("images", 42)
                .put("onsite", new JSONArray().put(new JSONObject()));
        assertEquals("Dec 16 · 42 images · 1 on-site photo · On this phone", FieldPropertyCaptures.statusLine(c, false, "Dec 16"));
        c.put("cloudStatus", "complete");
        assertEquals("Dec 16 · 42 images · 1 on-site photo · Saved to account", FieldPropertyCaptures.statusLine(c, false, "Dec 16"));
        assertEquals("Dec 16 · Capturing…", FieldPropertyCaptures.statusLine(c, true, "Dec 16"));
        assertEquals("Dec 16 · Stopped", FieldPropertyCaptures.statusLine(new JSONObject().put("status", "cancelled"), false, "Dec 16"));
    }

    @Test
    @SuppressWarnings("unchecked")
    public void recordsBecomeFirestoreMapsWithWholeNumbersAsLongs() throws Exception {
        JSONObject record = new JSONObject("{\"schemaVersion\":1,\"fileCount\":3,\"totalBytes\":5000000000,"
                + "\"propertyIds\":[\"cap-1\"],\"coverFile\":\"\",\"createdAt\":1797433445000}");
        Map<String, Object> map = (Map<String, Object>) FieldPropertyCaptures.firestoreValue(record);
        assertEquals(1L, map.get("schemaVersion"));
        assertEquals(3L, map.get("fileCount"));
        assertEquals(5_000_000_000L, map.get("totalBytes"));
        assertEquals(1_797_433_445_000L, map.get("createdAt"));
        assertEquals(List.of("cap-1"), map.get("propertyIds"));
        assertEquals("", map.get("coverFile"));
    }
}
