package app.groundwork.field;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.view.View;

import org.json.JSONArray;
import org.json.JSONObject;

final class FieldProjectPlanView extends View {
    private JSONObject project;
    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint text = new Paint(Paint.ANTI_ALIAS_FLAG);
    private FieldTheme.Palette palette = FieldTheme.current();

    FieldProjectPlanView(Context context) {
        super(context);
        fill.setStyle(Paint.Style.FILL);
        stroke.setStyle(Paint.Style.STROKE);
        stroke.setStrokeWidth(2.5f * getResources().getDisplayMetrics().density);
        text.setTextSize(11f * getResources().getDisplayMetrics().density);
    }

    void setProject(JSONObject project, String themeId) {
        this.project = project;
        palette = FieldTheme.palette(themeId);
        invalidate();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        canvas.drawColor(palette.mapBackground());
        if (project == null) return;

        double[] box = bounds(project);
        if (!Double.isFinite(box[0])) return;
        double spanX = Math.max(12, box[2] - box[0]);
        double spanY = Math.max(12, box[3] - box[1]);
        double scale = Math.min((getWidth() * 0.88) / spanX, (getHeight() * 0.88) / spanY);
        double offsetX = (getWidth() - spanX * scale) / 2;
        double offsetY = (getHeight() - spanY * scale) / 2;

        drawSite(canvas, box, scale, offsetX, offsetY);
        JSONArray objects = project.optJSONArray("objects");
        if (objects == null) return;
        for (int index = 0; index < objects.length(); index++) {
            JSONObject object = objects.optJSONObject(index);
            if (object == null || object.optBoolean("hidden")) continue;
            String type = object.optString("type");
            JSONArray points = object.optJSONArray("points");
            if (points != null && points.length() > 0) {
                boolean closed = isClosed(object, type);
                Path path = path(points, box, scale, offsetX, offsetY, closed);
                if (closed) {
                    fill.setColor(fillColor(type, palette));
                    canvas.drawPath(path, fill);
                }
                stroke.setColor(strokeColor(type, palette));
                canvas.drawPath(path, stroke);
            } else if (object.has("x") && object.has("y")) {
                float x = screenX(object.optDouble("x"), box, scale, offsetX);
                float y = screenY(object.optDouble("y"), box, scale, offsetY);
                fill.setColor("plant".equals(type) ? 0xFF6D9E56 : palette.primary());
                canvas.drawCircle(x, y, "plant".equals(type) ? dp(4.5f) : dp(3f), fill);
            }
        }
        stroke.setColor(palette.accent());
        canvas.drawRect(dp(8), dp(8), getWidth() - dp(8), getHeight() - dp(8), stroke);
        text.setColor(palette.ink());
        canvas.drawText("Read-only plan preview", dp(16), getHeight() - dp(14), text);
    }

    private void drawSite(Canvas canvas, double[] box, double scale, double offsetX, double offsetY) {
        JSONObject site = project.optJSONObject("site");
        if (site == null) return;
        double x = site.optDouble("x", box[0]);
        double y = site.optDouble("y", box[1]);
        double width = site.optDouble("width", box[2] - box[0]);
        double depth = site.optDouble("depth", box[3] - box[1]);
        float left = screenX(x, box, scale, offsetX);
        float right = screenX(x + width, box, scale, offsetX);
        float bottom = screenY(y, box, scale, offsetY);
        float top = screenY(y + depth, box, scale, offsetY);
        fill.setColor((palette.paper() & 0x00FFFFFF) | 0x12000000);
        stroke.setColor(palette.line());
        canvas.drawRect(left, top, right, bottom, fill);
        canvas.drawRect(left, top, right, bottom, stroke);
    }

    private Path path(JSONArray points, double[] box, double scale, double offsetX, double offsetY, boolean closed) {
        Path path = new Path();
        for (int index = 0; index < points.length(); index++) {
            JSONObject point = points.optJSONObject(index);
            if (point == null) continue;
            float x = screenX(point.optDouble("x"), box, scale, offsetX);
            float y = screenY(point.optDouble("y"), box, scale, offsetY);
            if (index == 0) path.moveTo(x, y);
            else path.lineTo(x, y);
        }
        if (closed && points.length() > 2) path.close();
        return path;
    }

    private static boolean isClosed(JSONObject object, String type) {
        return "house".equals(type)
                || "hardscape".equals(type)
                || "deck".equals(type)
                || "planter".equals(type)
                || "custom".equals(type)
                || "pergola".equals(type)
                || ("propertyLine".equals(type) && object.optBoolean("closed", true))
                || ("terrainLine".equals(type) && object.optBoolean("closed"));
    }

    private static int fillColor(String type, FieldTheme.Palette palette) {
        return switch (type) {
            case "propertyLine" -> (palette.accent() & 0x00FFFFFF) | 0x26000000;
            case "house" -> 0xAA60736A;
            case "hardscape", "deck" -> 0xAACFAF77;
            case "planter" -> 0xAA6D9E56;
            default -> (palette.primary() & 0x00FFFFFF) | 0x66000000;
        };
    }

    private static int strokeColor(String type, FieldTheme.Palette palette) {
        return switch (type) {
            case "propertyLine" -> palette.accent();
            case "house" -> 0xFF263B32;
            case "plant" -> 0xFF4B8039;
            case "wall" -> 0xFF8A6844;
            default -> palette.primary();
        };
    }

    private static double[] bounds(JSONObject project) {
        double minX = Double.POSITIVE_INFINITY;
        double minY = Double.POSITIVE_INFINITY;
        double maxX = Double.NEGATIVE_INFINITY;
        double maxY = Double.NEGATIVE_INFINITY;
        JSONObject site = project.optJSONObject("site");
        if (site != null) {
            minX = Math.min(minX, site.optDouble("x", 0));
            minY = Math.min(minY, site.optDouble("y", 0));
            maxX = Math.max(maxX, site.optDouble("x", 0) + site.optDouble("width", 0));
            maxY = Math.max(maxY, site.optDouble("y", 0) + site.optDouble("depth", 0));
        }
        JSONArray objects = project.optJSONArray("objects");
        if (objects != null) {
            for (int index = 0; index < objects.length(); index++) {
                JSONObject object = objects.optJSONObject(index);
                if (object == null) continue;
                JSONArray points = object.optJSONArray("points");
                if (points != null) {
                    for (int pointIndex = 0; pointIndex < points.length(); pointIndex++) {
                        JSONObject point = points.optJSONObject(pointIndex);
                        if (point == null) continue;
                        double x = point.optDouble("x", Double.NaN);
                        double y = point.optDouble("y", Double.NaN);
                        if (!Double.isFinite(x) || !Double.isFinite(y)) continue;
                        minX = Math.min(minX, x);
                        minY = Math.min(minY, y);
                        maxX = Math.max(maxX, x);
                        maxY = Math.max(maxY, y);
                    }
                } else if (object.has("x") && object.has("y")) {
                    double x = object.optDouble("x", Double.NaN);
                    double y = object.optDouble("y", Double.NaN);
                    if (Double.isFinite(x) && Double.isFinite(y)) {
                        minX = Math.min(minX, x);
                        minY = Math.min(minY, y);
                        maxX = Math.max(maxX, x);
                        maxY = Math.max(maxY, y);
                    }
                }
            }
        }
        return new double[]{minX, minY, maxX, maxY};
    }

    private float screenX(double x, double[] box, double scale, double offsetX) {
        return (float) ((x - box[0]) * scale + offsetX);
    }

    private float screenY(double y, double[] box, double scale, double offsetY) {
        return (float) (getHeight() - ((y - box[1]) * scale + offsetY));
    }

    private float dp(float value) {
        return value * getResources().getDisplayMetrics().density;
    }
}
