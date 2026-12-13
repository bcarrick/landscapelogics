package app.groundwork.field;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public class FieldProjectGeometryTest {
    @Test
    public void planCoordinatesRotateClockwiseFromEastAndNorth() {
        double[] point = FieldProjectGeometry.planToLatLon(
                43, -77.5, 10, 20, 90, 20, 20);

        assertEquals(43 + 10 / 111_320.0, point[0], 1e-9);
        assertEquals(-77.5, point[1], 1e-8);
    }

    @Test
    public void planCoordinatesUseTheShiftedSiteOrigin() {
        double[] point = FieldProjectGeometry.planToLatLon(
                43.2, -77.6, 100, -50, 0, 125, -30);

        assertEquals(43.2 + 20 / 111_320.0, point[0], 1e-9);
        assertEquals(-77.6 + 25 / (111_320 * Math.cos(Math.toRadians(43.2))),
                point[1], 1e-8);
    }

    @Test
    public void projectCacheIdsCannotEscapeTheirAccountFolder() {
        assertTrue(FieldProjectGeometry.safeProjectId("prj_maple-1.0"));
        assertFalse(FieldProjectGeometry.safeProjectId("../other"));
        assertFalse(FieldProjectGeometry.safeProjectId(".."));
        assertFalse(FieldProjectGeometry.safeProjectId(""));
    }

}
