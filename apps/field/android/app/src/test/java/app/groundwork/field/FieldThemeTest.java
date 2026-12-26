package app.groundwork.field;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class FieldThemeTest {
    @Test
    public void sixExactThemesAreAvailable() {
        assertEquals(6, FieldTheme.THEMES.size());
        assertEquals("Landscape Logics", FieldTheme.definition("dark").name());
        assertEquals("Forest & charcoal", FieldTheme.definition("dark").description());
        assertEquals("Daylight", FieldTheme.definition("light").name());
        assertEquals("White & cobalt", FieldTheme.definition("light").description());
        assertEquals("Navy & cyan", FieldTheme.definition("blueprint").description());
        assertEquals("Parchment & clay", FieldTheme.definition("terracotta").description());
        assertEquals("Plum & orchid", FieldTheme.definition("dusk").description());
        assertEquals("High contrast", FieldTheme.definition("signal").description());
    }

    @Test
    public void legacyAndInvalidValuesMigrateToValidThemes() {
        assertEquals("dark", FieldTheme.canonical("system"));
        assertEquals("light", FieldTheme.canonical("light"));
        assertEquals("dark", FieldTheme.canonical("unknown"));
    }

    @Test
    public void signalIsExplicitlyHighContrast() {
        FieldTheme.Palette signal = FieldTheme.palette("signal");
        assertTrue(signal.dark());
        assertEquals(0xFF000000, signal.hero());
        assertEquals(0xFFFFFFFF, signal.ink());
        assertEquals(0xFF101010, signal.primaryInk());
    }

    @Test
    public void mediaPathsStayInsideApprovedFolders() {
        assertTrue(FieldData.safeMediaRelative("maps/capture/google-satellite.png"));
        assertTrue(FieldData.safeMediaRelative("photos/photo-1.jpg"));
        assertFalse(FieldData.safeMediaRelative("../photo.jpg"));
        assertFalse(FieldData.safeMediaRelative("maps/../../photo.jpg"));
        assertFalse(FieldData.safeMediaRelative("/maps/photo.jpg"));
        assertFalse(FieldData.safeMediaRelative("maps\\photo.jpg"));
    }

    @Test
    public void packageFolderUsesTheSharedCaptureNameRules() {
        assertEquals("123 Main St, Rochester.landscapelogics",
                FieldExport.captureFolderName(" 123 Main St, Rochester ") + ".landscapelogics");
        assertEquals("bad-name.landscapelogics",
                FieldExport.captureFolderName("bad/name") + ".landscapelogics");
    }

    @Test
    public void localPreferenceTimestampsAlwaysMoveForward() {
        assertEquals(100, FieldStudioPreferences.nextModified(100, 0));
        assertEquals(101, FieldStudioPreferences.nextModified(100, 100));
        assertEquals(501, FieldStudioPreferences.nextModified(1, 500));
    }
}
