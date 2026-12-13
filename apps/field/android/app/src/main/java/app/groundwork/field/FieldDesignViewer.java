package app.groundwork.field;

import android.app.Activity;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import androidx.appcompat.app.AlertDialog;

import org.json.JSONArray;
import org.json.JSONObject;

final class FieldDesignViewer {
    private FieldDesignViewer() {}

    static AlertDialog show(Activity activity, FieldCrm.Project summary, FieldCrm.ProjectDesign design) {
        float density = activity.getResources().getDisplayMetrics().density;
        LinearLayout content = new LinearLayout(activity);
        content.setOrientation(LinearLayout.VERTICAL);
        int padding = Math.round(16 * density);
        content.setPadding(padding, padding, padding, padding);

        TextView address = new TextView(activity);
        String projectAddress = design.project().optJSONObject("info") == null
                ? summary.address()
                : design.project().optJSONObject("info").optString("address", summary.address());
        address.setText(projectAddress.isEmpty() ? "No property address" : projectAddress);
        address.setTextSize(15);
        content.addView(address);

        TextView details = new TextView(activity);
        JSONArray objects = design.project().optJSONArray("objects");
        int count = objects == null ? summary.objectCount() : objects.length();
        details.setText(count + " objects · Read-only Studio design"
                + (design.cached() ? " · Cached on this device" : ""));
        details.setPadding(0, Math.round(4 * density), 0, Math.round(10 * density));
        content.addView(details);

        FieldMapView map = new FieldMapView(activity);
        map.setLayoutParams(new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, Math.round(340 * density)));
        map.setProjectState(design.project(), design.online(), FieldTheme.currentId());
        content.addView(map);

        TextView notice = new TextView(activity);
        notice.setText("Studio remains the editor. Field shows the synced design and cannot overwrite project JSON.");
        notice.setPadding(0, Math.round(10 * density), 0, 0);
        content.addView(notice);

        ScrollView scroll = new ScrollView(activity);
        scroll.addView(content);
        AlertDialog dialog = new AlertDialog.Builder(activity)
                .setTitle(summary.name())
                .setView(scroll)
                .setPositiveButton("Close", null)
                .create();
        dialog.setOnDismissListener(ignored -> map.shutdown());
        dialog.show();
        FieldTheme.styleDialog(dialog);
        return dialog;
    }
}
