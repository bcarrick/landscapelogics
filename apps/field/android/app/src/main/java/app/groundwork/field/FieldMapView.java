package app.groundwork.field;

import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.os.Bundle;
import android.view.*;
import android.widget.FrameLayout;
import android.widget.TextView;

import com.google.android.gms.maps.CameraUpdateFactory;
import com.google.android.gms.maps.GoogleMap;
import com.google.android.gms.maps.MapView;
import com.google.android.gms.maps.model.CircleOptions;
import com.google.android.gms.maps.model.Dash;
import com.google.android.gms.maps.model.Dot;
import com.google.android.gms.maps.model.Gap;
import com.google.android.gms.maps.model.LatLng;
import com.google.android.gms.maps.model.LatLngBounds;
import com.google.android.gms.maps.model.MarkerOptions;
import com.google.android.gms.maps.model.PatternItem;
import com.google.android.gms.maps.model.PolygonOptions;
import com.google.android.gms.maps.model.PolylineOptions;

import org.json.*;
import java.io.File;
import java.util.*;
import java.util.concurrent.*;
import static app.groundwork.field.FieldData.*;

final class LegacyFieldMapView extends View {
    interface TapListener { void onMapTap(double lon, double lat); }

    private FieldData data;
    private JSONObject visit;
    private JSONObject pack;
    private JSONObject fix;
    private String selectedZoneId;
    private JSONArray draftPoints;
    private boolean draftPolygon;
    private JSONArray checkpointPoint;
    private boolean online;
    private boolean useEsri;
    private FieldTheme.Palette palette = FieldTheme.current();
    private TapListener tapListener;

    // Camera viewport in geographic coordinates (center lon/lat + pixels per meter)
    private double centerLon = -77.64, centerLat = 43.13;
    private double pxPerMeter = 5.0;
    private boolean cameraInitialized = false;

    // Cached tile bitmaps
    private final Map<String, Bitmap> nysBitmaps = new ConcurrentHashMap<>();
    private final Map<String, Bitmap> esriBitmaps = new ConcurrentHashMap<>();
    private final Set<String> loadingEsri = Collections.newSetFromMap(new ConcurrentHashMap<>());
    private final ExecutorService tileExecutor = Executors.newFixedThreadPool(4);
    private volatile boolean destroyed;

    // Gestures
    private final ScaleGestureDetector scaleDetector;
    private float downX, downY, lastX, lastY;
    private boolean dragging = false;
    private final float touchSlop;

    // Paints
    private final Paint gridPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint parcelFill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint parcelStroke = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint buildingFill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint buildingStroke = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint zoneFill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint zoneStroke = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint draftStroke = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint labelPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint gpsAccuracyPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint gpsDotPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint checkpointPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint hudBgPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint hudTextPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint aerialPaint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);

    LegacyFieldMapView(Context context) {
        super(context);
        touchSlop = ViewConfiguration.get(context).getScaledTouchSlop();
        float d = getResources().getDisplayMetrics().density;

        gridPaint.setStrokeWidth(d);
        parcelFill.setStyle(Paint.Style.FILL);
        parcelStroke.setStyle(Paint.Style.STROKE);
        parcelStroke.setStrokeWidth(2.4f * d);
        parcelStroke.setPathEffect(new DashPathEffect(new float[]{10 * d, 5 * d}, 0));

        buildingFill.setStyle(Paint.Style.FILL);
        buildingStroke.setStyle(Paint.Style.STROKE);
        buildingStroke.setStrokeWidth(1.5f * d);

        zoneFill.setStyle(Paint.Style.FILL);
        zoneStroke.setStyle(Paint.Style.STROKE);
        zoneStroke.setStrokeWidth(2.4f * d);

        draftStroke.setStyle(Paint.Style.STROKE);
        draftStroke.setStrokeWidth(3.0f * d);
        draftStroke.setColor(0xFFD6EDAA);

        labelPaint.setTextSize(12f * d);
        labelPaint.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
        labelPaint.setTextAlign(Paint.Align.CENTER);

        gpsAccuracyPaint.setStyle(Paint.Style.FILL);
        gpsAccuracyPaint.setColor(0x334EA8FF);
        gpsDotPaint.setStyle(Paint.Style.FILL);
        gpsDotPaint.setColor(0xFF4EA8FF);

        checkpointPaint.setStyle(Paint.Style.FILL);
        checkpointPaint.setColor(0xFFF5B642);

        hudBgPaint.setStyle(Paint.Style.FILL);
        hudTextPaint.setTextSize(11f * d);
        hudTextPaint.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));

        scaleDetector = new ScaleGestureDetector(context, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override
            public boolean onScale(ScaleGestureDetector detector) {
                pxPerMeter = Math.max(0.5, Math.min(60.0, pxPerMeter * detector.getScaleFactor()));
                invalidate();
                return true;
            }
        });
    }

    void setTapListener(TapListener listener) { this.tapListener = listener; }

    void setState(FieldData data, JSONObject visit, JSONObject pack, JSONObject fix,
                  String selectedZoneId, JSONArray draftPoints, boolean draftPolygon,
                  JSONArray checkpointPoint, boolean online, boolean useEsri, String themeId) {
        boolean visitChanged = this.visit == null || visit == null
                || !visit.optString("id").equals(this.visit.optString("id"));
        this.data = data;
        this.visit = visit;
        this.pack = pack;
        this.fix = fix;
        this.selectedZoneId = selectedZoneId;
        this.draftPoints = draftPoints;
        this.draftPolygon = draftPolygon;
        this.checkpointPoint = checkpointPoint;
        this.online = online;
        this.useEsri = useEsri;
        this.palette = FieldTheme.palette(themeId);
        draftStroke.setColor(palette.accent());

        if (palette.dark()) {
            ColorMatrix cm = new ColorMatrix();
            cm.setSaturation(0.85f);
            float b = 0.80f;
            cm.postConcat(new ColorMatrix(new float[]{b, 0, 0, 0, 0, 0, b, 0, 0, 0, 0, 0, b, 0, 0, 0, 0, 0, 1, 0}));
            aerialPaint.setColorFilter(new ColorMatrixColorFilter(cm));
        } else {
            aerialPaint.setColorFilter(null);
        }

        if (visitChanged) {
            cameraInitialized = false;
            nysBitmaps.clear();
        }
        loadNysBitmaps();
        if (useEsri && online && visit != null && !visit.optBoolean("practice", false)) {
            prefetchEsriTiles();
        }
        invalidate();
    }

    void fitToVisit() {
        cameraInitialized = false;
        invalidate();
    }

    void centerOnFix() {
        if (fix != null && valid(fix.optJSONArray("point"))) {
            JSONArray pt = fix.optJSONArray("point");
            centerLon = lon(pt);
            centerLat = lat(pt);
            invalidate();
        }
    }

    private void initCameraIfNeeded() {
        if (cameraInitialized || visit == null || getWidth() <= 0 || getHeight() <= 0) return;
        JSONArray b = bounds(visit);
        double w = b.optDouble(0), s = b.optDouble(1), e = b.optDouble(2), n = b.optDouble(3);
        centerLon = (w + e) / 2.0;
        centerLat = (s + n) / 2.0;
        JSONArray span = local(point(w, s), point(e, n));
        double metersW = Math.max(15.0, lon(span));
        double metersH = Math.max(15.0, lat(span));
        pxPerMeter = Math.min(getWidth() / metersW, getHeight() / metersH) * 0.92;
        cameraInitialized = true;
    }

    private void loadNysBitmaps() {
        if (destroyed || data == null || visit == null || pack == null) return;
        String visitId = visit.optString("id");
        JSONArray tiles = items(pack, "tiles");
        for (int i = 0; i < tiles.length(); i++) {
            JSONObject t = tiles.optJSONObject(i);
            if (t == null) continue;
            String id = t.optString("id");
            String rel = t.optString("file", "");
            if (rel.isEmpty() || nysBitmaps.containsKey(id)) continue;
            tileExecutor.execute(() -> {
                try {
                    File f = data.media(visitId, rel);
                    if (f.isFile()) {
                        Bitmap bmp = BitmapFactory.decodeFile(f.getAbsolutePath());
                        if (bmp != null && !destroyed) {
                            nysBitmaps.put(id, bmp);
                            postInvalidate();
                        }
                    }
                } catch (Exception ignored) {}
            });
        }
    }

    private void prefetchEsriTiles() {
        if (destroyed || visit == null) return;
        JSONArray b = bounds(visit);
        List<FieldGis.EsriTile> tiles = FieldGis.esriTiles(b.optDouble(0), b.optDouble(1), b.optDouble(2), b.optDouble(3));
        for (FieldGis.EsriTile t : tiles) {
            if (esriBitmaps.containsKey(t.id) || !loadingEsri.add(t.id)) continue;
            tileExecutor.execute(() -> {
                try {
                    byte[] bytes = FieldGis.httpBytes(t.url, 12_000);
                    Bitmap bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
                    if (bmp != null && !destroyed) {
                        esriBitmaps.put(t.id, bmp);
                        postInvalidate();
                    }
                } catch (Exception ignored) {
                } finally {
                    loadingEsri.remove(t.id);
                }
            });
        }
    }

    private float toScreenX(double lon) {
        double dx = (lon - centerLon) * lonScale(centerLat);
        return (float) (getWidth() / 2.0 + dx * pxPerMeter);
    }

    private float toScreenY(double lat) {
        double dy = (lat - centerLat) * METERS;
        return (float) (getHeight() / 2.0 - dy * pxPerMeter);
    }

    private double[] screenToGeo(float sx, float sy) {
        double dx = (sx - getWidth() / 2.0) / pxPerMeter;
        double dy = (getHeight() / 2.0 - sy) / pxPerMeter;
        return new double[]{centerLon + dx / lonScale(centerLat), centerLat + dy / METERS};
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        initCameraIfNeeded();
        float d = getResources().getDisplayMetrics().density;

        // Background
        canvas.drawColor(palette.mapBackground());

        // Subtle coordinate grid
        gridPaint.setColor(palette.mapGrid());
        float step = (float) Math.max(24 * d, 10.0 * pxPerMeter);
        for (float x = (getWidth() / 2f) % step; x < getWidth(); x += step) {
            canvas.drawLine(x, 0, x, getHeight(), gridPaint);
        }
        for (float y = (getHeight() / 2f) % step; y < getHeight(); y += step) {
            canvas.drawLine(0, y, getWidth(), y, gridPaint);
        }

        if (visit == null) return;

        // Aerial imagery tiles
        if (useEsri && online && !visit.optBoolean("practice", false)) {
            JSONArray b = bounds(visit);
            for (FieldGis.EsriTile t : FieldGis.esriTiles(b.optDouble(0), b.optDouble(1), b.optDouble(2), b.optDouble(3))) {
                Bitmap bmp = esriBitmaps.get(t.id);
                if (bmp != null) {
                    RectF dst = new RectF(toScreenX(t.west), toScreenY(t.north), toScreenX(t.east), toScreenY(t.south));
                    canvas.drawBitmap(bmp, null, dst, aerialPaint);
                }
            }
        } else if (pack != null) {
            JSONArray tiles = items(pack, "tiles");
            for (int i = 0; i < tiles.length(); i++) {
                JSONObject t = tiles.optJSONObject(i);
                if (t == null) continue;
                Bitmap bmp = nysBitmaps.get(t.optString("id"));
                JSONArray tb = t.optJSONArray("bounds");
                if (bmp != null && tb != null && tb.length() == 4) {
                    RectF dst = new RectF(
                            toScreenX(tb.optDouble(0)), toScreenY(tb.optDouble(3)),
                            toScreenX(tb.optDouble(2)), toScreenY(tb.optDouble(1)));
                    canvas.drawBitmap(bmp, null, dst, aerialPaint);
                }
            }
        }

        // Parcel rings
        JSONObject parcel = visit.optJSONObject("parcel");
        if (parcel != null) {
            parcelFill.setColor((palette.accent() & 0x00FFFFFF) | 0x22000000);
            parcelStroke.setColor(palette.accent());
            JSONArray rings = items(parcel, "rings");
            for (int i = 0; i < rings.length(); i++) {
                Path path = ringToPath(rings.optJSONArray(i), true);
                if (path != null) {
                    canvas.drawPath(path, parcelFill);
                    canvas.drawPath(path, parcelStroke);
                }
            }
        }

        // Building outlines
        if (pack != null) {
            buildingFill.setColor((palette.secondary() & 0x00FFFFFF) | 0x66000000);
            buildingStroke.setColor(palette.muted());
            JSONArray buildings = items(pack, "buildings");
            for (int i = 0; i < buildings.length(); i++) {
                JSONObject b = buildings.optJSONObject(i);
                JSONArray ol = b == null ? null : b.optJSONArray("outline");
                if (ol == null || ol.length() < 3) continue;
                Path path = new Path();
                for (int k = 0; k < ol.length(); k++) {
                    JSONArray ll = ol.optJSONArray(k);
                    float sx = toScreenX(ll.optDouble(1)), sy = toScreenY(ll.optDouble(0));
                    if (k == 0) path.moveTo(sx, sy); else path.lineTo(sx, sy);
                }
                path.close();
                canvas.drawPath(path, buildingFill);
                canvas.drawPath(path, buildingStroke);
            }
        }

        // Saved zones & pins
        JSONArray zones = items(visit, "zones");
        for (int i = 0; i < zones.length(); i++) {
            JSONObject z = zones.optJSONObject(i);
            if (z == null) continue;
            String kind = z.optString("kind", "bed");
            int sh = shape(kind);
            int color = kindColor(kind);
            boolean isSel = z.optString("id").equals(selectedZoneId);
            JSONArray pts = items(z, "points");
            if (pts.length() == 0) continue;

            if (sh == 2) {
                Path path = ringToPath(pts, true);
                if (path != null) {
                    zoneFill.setColor((color & 0x00FFFFFF) | (isSel ? 0x77000000 : 0x44000000));
                    zoneStroke.setColor(isSel ? palette.accent() : color);
                    zoneStroke.setStrokeWidth((isSel ? 3.2f : 2.2f) * d);
                    canvas.drawPath(path, zoneFill);
                    canvas.drawPath(path, zoneStroke);
                    float[] c = centroidScreen(pts);
                    drawLabel(canvas, z.optString("name", ""), c[0], c[1], d);
                }
            } else if (sh == 1) {
                Path path = ringToPath(pts, false);
                if (path != null) {
                    zoneStroke.setColor(isSel ? palette.accent() : color);
                    zoneStroke.setStrokeWidth((isSel ? 4.0f : 2.8f) * d);
                    canvas.drawPath(path, zoneStroke);
                    float[] c = centroidScreen(pts);
                    drawLabel(canvas, z.optString("name", ""), c[0], c[1] - 8 * d, d);
                }
            } else {
                JSONArray p0 = pts.optJSONArray(0);
                float sx = toScreenX(lon(p0)), sy = toScreenY(lat(p0));
                zoneFill.setColor(color);
                canvas.drawCircle(sx, sy, (isSel ? 9f : 7f) * d, zoneFill);
                zoneStroke.setColor(isSel ? palette.accent() : palette.ink());
                zoneStroke.setStrokeWidth(2f * d);
                canvas.drawCircle(sx, sy, (isSel ? 9f : 7f) * d, zoneStroke);
                drawLabel(canvas, z.optString("name", ""), sx, sy - 12 * d, d);
            }
        }

        // Active draft
        if (draftPoints != null && draftPoints.length() > 0) {
            Path dp = ringToPath(draftPoints, draftPolygon && draftPoints.length() >= 3);
            if (dp != null) {
                if (draftPolygon && draftPoints.length() >= 3) {
                    zoneFill.setColor((palette.accent() & 0x00FFFFFF) | 0x44000000);
                    canvas.drawPath(dp, zoneFill);
                }
                canvas.drawPath(dp, draftStroke);
            }
            for (int i = 0; i < draftPoints.length(); i++) {
                JSONArray p = draftPoints.optJSONArray(i);
                float sx = toScreenX(lon(p)), sy = toScreenY(lat(p));
                gpsDotPaint.setColor(palette.accent());
                canvas.drawCircle(sx, sy, 5.5f * d, gpsDotPaint);
            }
            gpsDotPaint.setColor(0xFF4EA8FF);
        }

        // Active perimeter checkpoint
        if (checkpointPoint != null && valid(checkpointPoint)) {
            float sx = toScreenX(lon(checkpointPoint)), sy = toScreenY(lat(checkpointPoint));
            checkpointPaint.setColor(0x44F5B642);
            canvas.drawCircle(sx, sy, 16 * d, checkpointPaint);
            checkpointPaint.setColor(0xFFF5B642);
            canvas.drawCircle(sx, sy, 8 * d, checkpointPaint);
        }

        // GPS blue dot
        if (fix != null && valid(fix.optJSONArray("point"))) {
            JSONArray pt = fix.optJSONArray("point");
            float sx = toScreenX(lon(pt)), sy = toScreenY(lat(pt));
            float accPx = (float) Math.max(8 * d, fix.optDouble("accuracy", 5) * pxPerMeter);
            canvas.drawCircle(sx, sy, accPx, gpsAccuracyPaint);
            gpsDotPaint.setColor(0xFFFFFFFF);
            canvas.drawCircle(sx, sy, 7.5f * d, gpsDotPaint);
            gpsDotPaint.setColor(0xFF3898FF);
            canvas.drawCircle(sx, sy, 5.5f * d, gpsDotPaint);
        }

        // HUD: North indicator & Scale bar & Imagery credit
        hudBgPaint.setColor((palette.paper() & 0x00FFFFFF) | 0xCC000000);
        hudTextPaint.setColor(palette.ink());

        // North badge
        RectF northRect = new RectF(getWidth() - 38 * d, 10 * d, getWidth() - 10 * d, 38 * d);
        canvas.drawRoundRect(northRect, 8 * d, 8 * d, hudBgPaint);
        hudTextPaint.setTextAlign(Paint.Align.CENTER);
        canvas.drawText("N", northRect.centerX(), northRect.centerY() + 4 * d, hudTextPaint);

        // Scale bar
        double rawFt = (72.0 * d / pxPerMeter) * FEET;
        double scaleFt = niceScaleFeet(rawFt);
        float barPx = (float) ((scaleFt / FEET) * pxPerMeter);
        RectF scaleRect = new RectF(10 * d, getHeight() - 34 * d, 22 * d + barPx, getHeight() - 10 * d);
        canvas.drawRoundRect(scaleRect, 6 * d, 6 * d, hudBgPaint);
        hudTextPaint.setTextAlign(Paint.Align.LEFT);
        canvas.drawText((int) scaleFt + " ft", 16 * d, getHeight() - 18 * d, hudTextPaint);

        // Imagery credit pill
        String credit = visit.optBoolean("practice", false)
                ? "Practice plan"
                : (useEsri && online ? "Esri World Imagery" : (pack != null && items(pack, "tiles").length() > 0 ? "NYS 2023 ortho (offline)" : "Vector parcel view"));
        float cw = hudTextPaint.measureText(credit) + 16 * d;
        RectF creditRect = new RectF(getWidth() - cw - 10 * d, getHeight() - 34 * d, getWidth() - 10 * d, getHeight() - 10 * d);
        canvas.drawRoundRect(creditRect, 6 * d, 6 * d, hudBgPaint);
        canvas.drawText(credit, creditRect.left + 8 * d, getHeight() - 18 * d, hudTextPaint);
    }

    private void drawLabel(Canvas canvas, String text, float x, float y, float d) {
        if (text == null || text.isEmpty()) return;
        float w = labelPaint.measureText(text) + 12 * d;
        hudBgPaint.setColor((palette.paper() & 0x00FFFFFF) | 0xDD000000);
        canvas.drawRoundRect(new RectF(x - w / 2, y - 13 * d, x + w / 2, y + 4 * d), 5 * d, 5 * d, hudBgPaint);
        labelPaint.setColor(palette.ink());
        canvas.drawText(text, x, y, labelPaint);
    }

    private Path ringToPath(JSONArray pts, boolean close) {
        if (pts == null || pts.length() == 0) return null;
        Path path = new Path();
        for (int i = 0; i < pts.length(); i++) {
            JSONArray p = pts.optJSONArray(i);
            if (p == null) continue;
            float sx = toScreenX(lon(p)), sy = toScreenY(lat(p));
            if (i == 0) path.moveTo(sx, sy); else path.lineTo(sx, sy);
        }
        if (close && pts.length() >= 3) path.close();
        return path;
    }

    private float[] centroidScreen(JSONArray pts) {
        float sx = 0, sy = 0;
        int n = pts.length();
        for (int i = 0; i < n; i++) {
            JSONArray p = pts.optJSONArray(i);
            sx += toScreenX(lon(p));
            sy += toScreenY(lat(p));
        }
        return new float[]{sx / Math.max(1, n), sy / Math.max(1, n)};
    }

    private static double niceScaleFeet(double ft) {
        double[] steps = {5, 10, 20, 25, 50, 100, 200, 500, 1000};
        for (double s : steps) if (ft <= s * 1.4) return s;
        return 1000;
    }

    void shutdown() {
        destroyed = true;
        tileExecutor.shutdownNow();
        loadingEsri.clear();
        nysBitmaps.clear();
        esriBitmaps.clear();
    }

    @Override
    public boolean onTouchEvent(MotionEvent event) {
        scaleDetector.onTouchEvent(event);
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                getParent().requestDisallowInterceptTouchEvent(true);
                downX = lastX = event.getX();
                downY = lastY = event.getY();
                dragging = false;
                return true;
            case MotionEvent.ACTION_MOVE:
                if (!scaleDetector.isInProgress() && event.getPointerCount() == 1) {
                    float dx = event.getX() - lastX;
                    float dy = event.getY() - lastY;
                    if (Math.hypot(event.getX() - downX, event.getY() - downY) > touchSlop) dragging = true;
                    if (dragging) {
                        centerLon -= dx / (pxPerMeter * lonScale(centerLat));
                        centerLat += dy / (pxPerMeter * METERS);
                        invalidate();
                    }
                    lastX = event.getX();
                    lastY = event.getY();
                }
                return true;
            case MotionEvent.ACTION_UP:
                getParent().requestDisallowInterceptTouchEvent(false);
                if (!dragging && !scaleDetector.isInProgress() && tapListener != null) {
                    double[] geo = screenToGeo(event.getX(), event.getY());
                    tapListener.onMapTap(geo[0], geo[1]);
                }
                return true;
            case MotionEvent.ACTION_CANCEL:
                getParent().requestDisallowInterceptTouchEvent(false);
                return true;
            default:
                return super.onTouchEvent(event);
        }
    }
}

final class FieldMapView extends FrameLayout {
    interface TapListener { void onMapTap(double lon, double lat); }

    private final LegacyFieldMapView legacy;
    private final FieldProjectPlanView projectPlan;
    private final TextView message;
    private final MapView googleView;
    private final boolean mapsConfigured;
    private GoogleMap googleMap;
    private boolean attached;
    private boolean started;
    private boolean resumed;
    private boolean destroyed;
    private boolean showGoogle;
    private boolean fitGoogleOnNextRender;
    private TapListener tapListener;
    private JSONObject visit;
    private JSONObject pack;
    private JSONObject project;
    private JSONObject fix;
    private String selectedZoneId;
    private JSONArray draftPoints;
    private boolean draftPolygon;
    private JSONArray checkpointPoint;
    private boolean online;
    private boolean useGoogleLayer;
    private FieldTheme.Palette palette = FieldTheme.current();

    FieldMapView(Context context) {
        super(context);
        mapsConfigured = hasMapsKey(context);

        legacy = new LegacyFieldMapView(context);
        addView(legacy, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        projectPlan = new FieldProjectPlanView(context);
        projectPlan.setVisibility(GONE);
        addView(projectPlan, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        MapView map = null;
        if (mapsConfigured) {
            map = new MapView(context);
            map.onCreate((Bundle) null);
            map.setVisibility(GONE);
            addView(map, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
            map.getMapAsync(value -> {
                if (destroyed) return;
                googleMap = value;
                googleMap.setMapType(GoogleMap.MAP_TYPE_SATELLITE);
                googleMap.getUiSettings().setCompassEnabled(true);
                googleMap.getUiSettings().setZoomControlsEnabled(true);
                googleMap.getUiSettings().setMapToolbarEnabled(false);
                googleMap.setOnMapClickListener(latLng -> {
                    if (tapListener != null && project == null) {
                        tapListener.onMapTap(latLng.longitude, latLng.latitude);
                    }
                });
                renderGoogle();
            });
        }
        googleView = map;

        message = new TextView(context);
        message.setBackgroundColor((palette.paper() & 0x00FFFFFF) | 0xDD000000);
        message.setTextColor(palette.ink());
        message.setTextSize(12);
        float density = getResources().getDisplayMetrics().density;
        message.setPadding(Math.round(10 * density), Math.round(7 * density),
                Math.round(10 * density), Math.round(7 * density));
        LayoutParams lp = new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT);
        lp.gravity = Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL;
        lp.bottomMargin = Math.round(8 * density);
        message.setLayoutParams(lp);
        message.setVisibility(GONE);
        addView(message);
    }

    void setTapListener(TapListener listener) {
        tapListener = listener;
        legacy.setTapListener((lon, lat) -> {
            if (listener != null) listener.onMapTap(lon, lat);
        });
    }

    void setState(FieldData data, JSONObject visit, JSONObject pack, JSONObject fix,
                  String selectedZoneId, JSONArray draftPoints, boolean draftPolygon,
                  JSONArray checkpointPoint, boolean online, boolean useGoogleLayer, String themeId) {
        boolean visitChanged = project != null || this.visit == null || visit == null
                || !visit.optString("id").equals(this.visit.optString("id"));
        boolean wasShowingGoogle = showGoogle;
        project = null;
        this.visit = visit;
        this.pack = pack;
        this.fix = fix;
        this.selectedZoneId = selectedZoneId;
        this.draftPoints = draftPoints;
        this.draftPolygon = draftPolygon;
        this.checkpointPoint = checkpointPoint;
        this.online = online;
        this.useGoogleLayer = useGoogleLayer;
        this.palette = FieldTheme.palette(themeId);
        message.setBackgroundColor((palette.paper() & 0x00FFFFFF) | 0xDD000000);
        message.setTextColor(palette.ink());
        showGoogle = mapsConfigured && online && useGoogleLayer;
        fitGoogleOnNextRender |= visitChanged || (showGoogle && !wasShowingGoogle);
        legacy.setState(data, visit, pack, fix, selectedZoneId, draftPoints, draftPolygon,
                checkpointPoint, online, useGoogleLayer && !mapsConfigured, themeId);
        projectPlan.setVisibility(GONE);
        updateVisibility();
        renderGoogle();
    }

    void setProjectState(JSONObject project, boolean online, String themeId) {
        this.project = project;
        this.visit = null;
        this.pack = null;
        this.fix = null;
        this.online = online;
        this.useGoogleLayer = true;
        this.palette = FieldTheme.palette(themeId);
        message.setBackgroundColor((palette.paper() & 0x00FFFFFF) | 0xDD000000);
        message.setTextColor(palette.ink());
        projectPlan.setProject(project, themeId);
        showGoogle = mapsConfigured && online && projectHasLocation(project);
        fitGoogleOnNextRender = true;
        projectPlan.setVisibility(showGoogle ? GONE : VISIBLE);
        legacy.setVisibility(GONE);
        updateVisibility();
        renderGoogle();
    }

    void fitToVisit() {
        fitGoogleOnNextRender = true;
        if (showGoogle && googleMap != null) {
            moveToContentBounds();
        } else if (project == null) {
            legacy.fitToVisit();
        }
    }

    void centerOnFix() {
        if (showGoogle && googleMap != null && fix != null) {
            JSONArray point = fix.optJSONArray("point");
            if (point != null && valid(point)) {
                googleMap.animateCamera(CameraUpdateFactory.newLatLngZoom(
                        new LatLng(lat(point), lon(point)), 19f));
            }
        } else {
            legacy.centerOnFix();
        }
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        attached = true;
        startLifecycle();
    }

    void resumeLifecycle() {
        startLifecycle();
    }

    private void startLifecycle() {
        if (!attached || destroyed || googleView == null) return;
        if (!started) {
            googleView.onStart();
            started = true;
        }
        if (!resumed) {
            googleView.onResume();
            resumed = true;
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        pauseLifecycle();
        attached = false;
        super.onDetachedFromWindow();
    }

    void pauseLifecycle() {
        if (googleView == null || destroyed) return;
        if (resumed) googleView.onPause();
        if (started) googleView.onStop();
        resumed = false;
        started = false;
    }

    void shutdown() {
        if (destroyed) return;
        pauseLifecycle();
        legacy.shutdown();
        if (googleView != null) googleView.onDestroy();
        destroyed = true;
    }

    void onLowMemory() {
        if (googleView != null && !destroyed) googleView.onLowMemory();
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent event) {
        if (showGoogle && getParent() != null) {
            boolean disallow = event.getActionMasked() != MotionEvent.ACTION_UP
                    && event.getActionMasked() != MotionEvent.ACTION_CANCEL;
            getParent().requestDisallowInterceptTouchEvent(disallow);
        }
        return super.dispatchTouchEvent(event);
    }

    private void updateVisibility() {
        legacy.setVisibility(project == null && !showGoogle ? VISIBLE : GONE);
        if (googleView != null) googleView.setVisibility(showGoogle ? VISIBLE : GONE);
        projectPlan.setVisibility(project != null && !showGoogle ? VISIBLE : GONE);

        String text = "";
        if (!mapsConfigured && (project != null || (online && useGoogleLayer))) {
            text = "Google satellite unavailable: set a package-restricted GW_ANDROID_MAPS_API_KEY when building this app.";
        } else if (project != null && !projectHasLocation(project)) {
            text = "This design has no property location. Showing its local plan.";
        } else if (!showGoogle && visit != null && !online) {
            text = "Offline: using the downloaded job pack.";
        }
        message.setText(text);
        message.setVisibility(text.isEmpty() ? GONE : VISIBLE);
    }

    private void renderGoogle() {
        if (!showGoogle || googleMap == null) return;
        googleMap.clear();
        List<LatLng> points = project == null ? renderVisit(googleMap) : renderProject(googleMap);
        if (!points.isEmpty()) {
            if (fitGoogleOnNextRender) {
                moveToBounds(points);
                fitGoogleOnNextRender = false;
            }
        }
    }

    private List<LatLng> renderVisit(GoogleMap map) {
        List<LatLng> all = new ArrayList<>();
        if (visit == null) return all;

        JSONObject parcel = visit.optJSONObject("parcel");
        if (parcel != null) {
            JSONArray rings = items(parcel, "rings");
            for (int index = 0; index < rings.length(); index++) {
                List<LatLng> ring = visitPoints(rings.optJSONArray(index));
                addPolygon(map, ring, withAlpha(palette.accent(), 0x32), palette.accent(), true);
                all.addAll(ring);
            }
        }

        if (pack != null) {
            JSONArray buildings = items(pack, "buildings");
            for (int index = 0; index < buildings.length(); index++) {
                JSONObject building = buildings.optJSONObject(index);
                if (building == null) continue;
                JSONArray outline = building.optJSONArray("outline");
                List<LatLng> points = new ArrayList<>();
                if (outline != null) {
                    for (int pointIndex = 0; pointIndex < outline.length(); pointIndex++) {
                        JSONArray point = outline.optJSONArray(pointIndex);
                        if (point != null && point.length() >= 2) {
                            LatLng value = new LatLng(point.optDouble(0), point.optDouble(1));
                            points.add(value);
                        }
                    }
                }
                addPolygon(map, points, withAlpha(palette.secondary(), 0x88), palette.muted(), false);
                all.addAll(points);
            }
        }

        JSONArray zones = items(visit, "zones");
        for (int index = 0; index < zones.length(); index++) {
            JSONObject zone = zones.optJSONObject(index);
            if (zone == null) continue;
            String id = zone.optString("id");
            List<LatLng> points = visitPoints(items(zone, "points"));
            if (points.isEmpty()) continue;
            int color = kindColor(zone.optString("kind", "bed"));
            boolean selected = id.equals(selectedZoneId);
            int outline = selected ? palette.accent() : color;
            int shape = shape(zone.optString("kind", "bed"));
            if (shape == 2) addPolygon(map, points, (color & 0x00FFFFFF) | 0x66000000, outline, false);
            else if (shape == 1) map.addPolyline(new PolylineOptions().addAll(points).width(selected ? 7 : 5).color(outline));
            else map.addMarker(new MarkerOptions().position(points.get(0)).title(zone.optString("name")));
            all.addAll(points);
        }

        if (draftPoints != null && draftPoints.length() > 0) {
            List<LatLng> draft = visitPoints(draftPoints);
            if (draftPolygon && draft.size() > 2) {
                addPolygon(map, draft, withAlpha(palette.accent(), 0x44), palette.accent(), false);
            } else if (!draft.isEmpty()) {
                map.addPolyline(new PolylineOptions().addAll(draft).width(6).color(palette.accent()));
            }
            for (LatLng point : draft) {
                map.addCircle(new CircleOptions().center(point).radius(1.4).strokeColor(palette.accent())
                        .fillColor(palette.accent()).strokeWidth(2));
            }
            all.addAll(draft);
        }

        if (checkpointPoint != null && valid(checkpointPoint)) {
            LatLng checkpoint = new LatLng(lat(checkpointPoint), lon(checkpointPoint));
            map.addCircle(new CircleOptions().center(checkpoint).radius(3.5)
                    .strokeColor(0xFFF5B642).strokeWidth(3).fillColor(0x55F5B642));
            all.add(checkpoint);
        }
        if (fix != null && valid(fix.optJSONArray("point"))) {
            JSONArray point = fix.optJSONArray("point");
            LatLng gps = new LatLng(lat(point), lon(point));
            map.addCircle(new CircleOptions().center(gps).radius(Math.max(4, fix.optDouble("accuracy", 5)))
                    .strokeColor(0xFF4EA8FF).strokeWidth(2).fillColor(0x334EA8FF));
            map.addCircle(new CircleOptions().center(gps).radius(1.5)
                    .strokeColor(Color.WHITE).strokeWidth(2).fillColor(0xFF3898FF));
        }
        return all;
    }

    private List<LatLng> renderProject(GoogleMap map) {
        List<LatLng> all = new ArrayList<>();
        JSONObject site = project == null ? null : project.optJSONObject("site");
        if (site == null || !projectHasLocation(project)) return all;
        JSONArray objects = project.optJSONArray("objects");
        if (objects != null) {
            for (int index = 0; index < objects.length(); index++) {
                JSONObject object = objects.optJSONObject(index);
                if (object == null || object.optBoolean("hidden")) continue;
                JSONArray path = object.optJSONArray("points");
                if (path != null && path.length() > 0) {
                    List<LatLng> points = projectPoints(site, path);
                    String type = object.optString("type");
                    boolean closed = isProjectClosed(object);
                    if (closed && points.size() > 2) {
                        int fill = "propertyLine".equals(type)
                                ? withAlpha(palette.accent(), 0x24) : withAlpha(projectColor(type, palette), 0x55);
                        addPolygon(map, points, fill,
                                "propertyLine".equals(type) ? palette.accent() : projectColor(type, palette),
                                "propertyLine".equals(type));
                    } else if (!points.isEmpty()) {
                        map.addPolyline(new PolylineOptions().addAll(points).width(5).color(projectColor(type, palette)));
                    }
                    all.addAll(points);
                } else if (object.has("x") && object.has("y")) {
                    LatLng value = projectPoint(site, object.optDouble("x"), object.optDouble("y"));
                    if (value != null) {
                        map.addCircle(new CircleOptions().center(value).radius("plant".equals(object.optString("type")) ? 2.5 : 1.5)
                                .strokeColor(palette.ink()).strokeWidth(2)
                                .fillColor(projectColor(object.optString("type"), palette)));
                        all.add(value);
                    }
                }
            }
        }

        if (all.isEmpty()) {
            double x = site.optDouble("x", 0), y = site.optDouble("y", 0);
            double width = site.optDouble("width", 0), depth = site.optDouble("depth", 0);
            List<LatLng> rectangle = new ArrayList<>();
            rectangle.add(projectPoint(site, x, y));
            rectangle.add(projectPoint(site, x + width, y));
            rectangle.add(projectPoint(site, x + width, y + depth));
            rectangle.add(projectPoint(site, x, y + depth));
            addPolygon(map, rectangle, withAlpha(palette.accent(), 0x24), palette.accent(), true);
            all.addAll(rectangle);
        }
        return all;
    }

    private void addPolygon(GoogleMap map, List<LatLng> points, int fillColor, int strokeColor, boolean dashed) {
        if (points.size() < 3) return;
        PolygonOptions options = new PolygonOptions().addAll(points)
                .fillColor(fillColor).strokeColor(strokeColor).strokeWidth(dashed ? 4 : 3);
        if (dashed) {
            List<PatternItem> pattern = Arrays.asList(new Dash(18), new Gap(9));
            options.strokePattern(pattern);
        }
        map.addPolygon(options);
    }

    private static boolean isProjectClosed(JSONObject object) {
        String type = object.optString("type");
        return "house".equals(type)
                || "hardscape".equals(type)
                || "deck".equals(type)
                || "planter".equals(type)
                || "custom".equals(type)
                || "pergola".equals(type)
                || ("propertyLine".equals(type) && object.optBoolean("closed", true))
                || ("terrainLine".equals(type) && object.optBoolean("closed"));
    }

    private static int withAlpha(int color, int alpha) {
        return (color & 0x00FFFFFF) | (alpha << 24);
    }

    private static int projectColor(String type, FieldTheme.Palette palette) {
        return switch (type) {
            case "propertyLine" -> palette.accent();
            case "plant" -> 0xFF75B55E;
            case "house" -> 0xFF758A80;
            case "wall" -> 0xFFAF855B;
            default -> palette.primary();
        };
    }

    private static List<LatLng> projectPoints(JSONObject site, JSONArray points) {
        List<LatLng> result = new ArrayList<>();
        for (int index = 0; index < points.length(); index++) {
            JSONObject point = points.optJSONObject(index);
            if (point == null) continue;
            LatLng value = projectPoint(site, point.optDouble("x", Double.NaN), point.optDouble("y", Double.NaN));
            if (value != null) result.add(value);
        }
        return result;
    }

    private static LatLng projectPoint(JSONObject site, double x, double y) {
        if (!Double.isFinite(x) || !Double.isFinite(y) || site == null) return null;
        double lat = site.optDouble("lat", Double.NaN);
        double lon = site.optDouble("lon", Double.NaN);
        if (!Double.isFinite(lat) || !Double.isFinite(lon)) return null;
        double centerX = site.optDouble("x", 0) + site.optDouble("width", 0) / 2;
        double centerY = site.optDouble("y", 0) + site.optDouble("depth", 0) / 2;
        double[] geo = FieldProjectGeometry.planToLatLon(
                lat, lon, centerX, centerY, site.optDouble("north", 0), x, y);
        return new LatLng(geo[0], geo[1]);
    }

    private static boolean projectHasLocation(JSONObject project) {
        JSONObject site = project == null ? null : project.optJSONObject("site");
        return site != null
                && Double.isFinite(site.optDouble("lat", Double.NaN))
                && Double.isFinite(site.optDouble("lon", Double.NaN));
    }

    private static List<LatLng> visitPoints(JSONArray points) {
        List<LatLng> result = new ArrayList<>();
        if (points == null) return result;
        for (int index = 0; index < points.length(); index++) {
            JSONArray point = points.optJSONArray(index);
            if (point == null || !valid(point)) continue;
            result.add(new LatLng(lat(point), lon(point)));
        }
        return result;
    }

    private void moveToContentBounds() {
        List<LatLng> points = project == null ? renderContentPoints() : renderProjectPoints();
        if (!points.isEmpty()) moveToBounds(points);
    }

    private List<LatLng> renderContentPoints() {
        List<LatLng> result = new ArrayList<>();
        if (visit == null) return result;
        JSONObject parcel = visit.optJSONObject("parcel");
        if (parcel != null) {
            JSONArray rings = items(parcel, "rings");
            for (int index = 0; index < rings.length(); index++) {
                result.addAll(visitPoints(rings.optJSONArray(index)));
            }
        }
        JSONArray zones = items(visit, "zones");
        for (int index = 0; index < zones.length(); index++) {
            JSONObject zone = zones.optJSONObject(index);
            if (zone != null) result.addAll(visitPoints(items(zone, "points")));
        }
        if (result.isEmpty()) {
            JSONArray target = visit.optJSONArray("target");
            if (valid(target)) result.add(new LatLng(lat(target), lon(target)));
        }
        return result;
    }

    private List<LatLng> renderProjectPoints() {
        List<LatLng> result = new ArrayList<>();
        JSONObject site = project == null ? null : project.optJSONObject("site");
        JSONArray objects = project == null ? null : project.optJSONArray("objects");
        if (site == null || objects == null) return result;
        for (int index = 0; index < objects.length(); index++) {
            JSONObject object = objects.optJSONObject(index);
            if (object == null) continue;
            JSONArray points = object.optJSONArray("points");
            if (points != null) result.addAll(projectPoints(site, points));
            else if (object.has("x") && object.has("y")) {
                LatLng point = projectPoint(site, object.optDouble("x"), object.optDouble("y"));
                if (point != null) result.add(point);
            }
        }
        return result;
    }

    private void moveToBounds(List<LatLng> points) {
        if (googleMap == null || points.isEmpty()) return;
        LatLngBounds.Builder bounds = LatLngBounds.builder();
        for (LatLng point : points) {
            if (point != null) bounds.include(point);
        }
        try {
            googleMap.moveCamera(CameraUpdateFactory.newLatLngBounds(bounds.build(), 44));
        } catch (IllegalStateException ignored) {
            if (points.size() == 1) {
                googleMap.moveCamera(CameraUpdateFactory.newLatLngZoom(points.get(0), 19));
            }
        }
    }

    private static boolean hasMapsKey(Context context) {
        try {
            ApplicationInfo info = context.getPackageManager().getApplicationInfo(
                    context.getPackageName(), PackageManager.GET_META_DATA);
            Bundle metadata = info.metaData;
            return metadata != null
                    && !metadata.getString("com.google.android.geo.API_KEY", "").trim().isEmpty();
        } catch (Exception ignored) {
            return false;
        }
    }
}
