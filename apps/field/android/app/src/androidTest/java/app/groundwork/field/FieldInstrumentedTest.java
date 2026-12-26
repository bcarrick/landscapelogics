package app.groundwork.field;

import android.content.Context;
import androidx.test.platform.app.InstrumentationRegistry;
import org.json.*;
import org.junit.Test;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.zip.*;
import static app.groundwork.field.FieldData.*;
import static org.junit.Assert.*;

public class FieldInstrumentedTest {
    @Test
    public void verifyNativeDataExportAndOfflineSpeechModel() throws Exception {
        Context ctx = InstrumentationRegistry.getInstrumentation().getTargetContext();
        File testRoot = new File(ctx.getCacheDir(), "field-instrumented-test");
        FieldData data = new FieldData(testRoot);

        // 1. Practice visit + custom zone with tape measurements + photo + note + checklist task
        JSONObject visit = data.openOrCreatePractice();
        String visitId = visit.optString("id");
        JSONObject pack = data.loadPack(visitId);
        assertNotNull("Practice pack should exist", pack);

        JSONArray center = items(visit, "target");
        double cx = lon(center), cy = lat(center);
        JSONObject patioZone = obj(
                "id", uuid(),
                "name", "Back patio",
                "kind", "hardscape",
                "method", "map",
                "points", arr(
                        point(cx - 5 / 81300.0, cy - 5 / 111320.0),
                        point(cx + 5 / 81300.0, cy - 5 / 111320.0),
                        point(cx + 5 / 81300.0, cy + 4 / 111320.0),
                        point(cx - 5 / 81300.0, cy + 4 / 111320.0)
                ),
                "tapeFeet", 98.5,
                "tapeSqFt", 610.0
        );
        items(visit, "zones").put(patioZone);

        // Add a valid 1x1 JPEG photo tagged with GPS, heading, tilt, parcel, and zone
        String photoId = uuid();
        String photoRel = "photos/" + photoId + ".jpg";
        File photoFile = data.media(visitId, photoRel);
        try (FileOutputStream fos = new FileOutputStream(photoFile)) {
            fos.write(new byte[]{(byte) 0xFF, (byte) 0xD8, (byte) 0xFF, (byte) 0xE0, 0, 16, 'J', 'F', 'I', 'F', 0, 1, 1, 0, 0, 1, 0, 1, 0, 0, (byte) 0xFF, (byte) 0xD9});
        }
        items(visit, "photos").put(obj(
                "id", photoId,
                "file", photoRel,
                "created", System.currentTimeMillis(),
                "fix", obj("point", point(cx, cy), "accuracy", 4.2, "altitude", 125.5, "time", System.currentTimeMillis()),
                "zoneId", patioZone.optString("id"),
                "parcelId", "training",
                "parcelMatch", "gps",
                "checkpointId", "0-corner-0",
                "heading", 142.5,
                "lookDown", 12.0,
                "reference", "true"
        ));

        // Add zone note and checklist task
        items(visit, "notes").put(obj(
                "id", uuid(),
                "zoneId", patioZone.optString("id"),
                "created", System.currentTimeMillis(),
                "text", "Client wants flagstone patio with drainage swale on east edge."
        ));
        items(visit, "tasks").put(obj(
                "zoneId", patioZone.optString("id"),
                "tag", "Client wants patio",
                "done", false
        ));
        data.edit(visit);

        // 2. Export ZIP and verify contract
        File outZip = new File(ctx.getExternalFilesDir(null), "android-verified.landscapelogics.zip");
        FieldExport.exportVisitZip(ctx, data, visit, pack, outZip);
        assertTrue("ZIP should exist and be non-empty", outZip.isFile() && outZip.length() > 1000);

        boolean hasMeta = false, hasContext = false, hasZones = false, hasElev = false, hasDesign = false, hasPhoto = false;
        try (ZipInputStream zis = new ZipInputStream(new FileInputStream(outZip))) {
            ZipEntry e;
            while ((e = zis.getNextEntry()) != null) {
                String n = e.getName();
                if (n.endsWith("/metadata.json")) hasMeta = true;
                if (n.endsWith("/context.md")) hasContext = true;
                if (n.endsWith("/zones.geojson")) hasZones = true;
                if (n.endsWith("/elevation.json")) hasElev = true;
                if (n.endsWith(".landscapelogics")) hasDesign = true;
                if (n.endsWith("/" + photoRel)) hasPhoto = true;
            }
        }
        assertTrue("metadata.json", hasMeta);
        assertTrue("context.md", hasContext);
        assertTrue("zones.geojson", hasZones);
        assertTrue("elevation.json", hasElev);
        assertTrue(".landscapelogics", hasDesign);
        assertTrue("photo", hasPhoto);

        // 3. Verify bundled offline Vosk English speech model loads on device
        assertNotNull("Bundled Vosk English model should load offline", FieldSpeech.ensureModel(ctx));
    }
}
