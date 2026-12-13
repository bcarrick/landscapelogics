package app.groundwork.field;

final class FieldProjectGeometry {
    private static final double METERS_PER_DEGREE = 111_320.0;

    private FieldProjectGeometry() {}

    static double[] planToLatLon(
            double siteLat,
            double siteLon,
            double centerX,
            double centerY,
            double northDegrees,
            double x,
            double y) {
        double angle = Math.toRadians(northDegrees);
        double dx = x - centerX;
        double dy = y - centerY;
        double east = dx * Math.cos(angle) - dy * Math.sin(angle);
        double localNorth = dx * Math.sin(angle) + dy * Math.cos(angle);
        double latitude = siteLat + localNorth / METERS_PER_DEGREE;
        double longitude = siteLon
                + east / (METERS_PER_DEGREE * Math.cos(Math.toRadians(siteLat)));
        return new double[]{latitude, longitude};
    }

    static boolean safeProjectId(String id) {
        return id != null
                && id.matches("[A-Za-z0-9._-]{1,200}")
                && !".".equals(id)
                && !"..".equals(id);
    }

}
