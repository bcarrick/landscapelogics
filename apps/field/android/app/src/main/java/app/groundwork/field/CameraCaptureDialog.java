package app.groundwork.field;

import android.app.Dialog;
import android.content.Context;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.location.Location;
import android.os.Handler;
import android.os.Looper;
import android.view.*;
import android.widget.*;
import androidx.annotation.NonNull;
import androidx.camera.core.*;
import androidx.camera.lifecycle.ProcessCameraProvider;
import androidx.camera.view.PreviewView;
import androidx.core.content.ContextCompat;
import androidx.lifecycle.LifecycleOwner;
import com.google.common.util.concurrent.ListenableFuture;
import org.json.JSONObject;
import java.io.File;
import java.util.Locale;

final class CameraCaptureDialog extends Dialog {
    interface Listener {
        void onCaptured(File photoFile, JSONObject pose);
        void onAttachRequested();
    }

    private final LifecycleOwner lifecycleOwner;
    private final FieldMotion motion;
    private final Location latestLocation;
    private final File outputFile;
    private final Listener listener;
    private final Handler uiHandler = new Handler(Looper.getMainLooper());
    private PreviewView previewView;
    private TextView sensorText;
    private ImageCapture imageCapture;
    private ProcessCameraProvider cameraProvider;
    private boolean closed = false;

    private final Runnable sensorTicker = new Runnable() {
        @Override
        public void run() {
            if (closed) return;
            JSONObject pose = motion.pose(latestLocation);
            String gps = latestLocation != null
                    ? String.format(Locale.US, "GPS ±%d m", Math.round(latestLocation.getAccuracy()))
                    : "GPS unavailable";
            String hdg = pose.isNull("heading")
                    ? "Heading unavailable"
                    : String.format(Locale.US, "%d° %s", Math.round(pose.optDouble("heading")), pose.optString("reference", ""));
            String tilt = pose.isNull("lookDown")
                    ? ""
                    : String.format(Locale.US, " · %d° look-down", Math.round(pose.optDouble("lookDown")));
            sensorText.setText(gps + " · " + hdg + tilt);
            uiHandler.postDelayed(this, 250);
        }
    };

    CameraCaptureDialog(@NonNull Context context, LifecycleOwner owner, String title,
                        Location latestLocation, File outputFile, Listener listener) {
        super(context, android.R.style.Theme_Black_NoTitleBar_Fullscreen);
        this.lifecycleOwner = owner;
        this.motion = new FieldMotion(context);
        this.latestLocation = latestLocation;
        this.outputFile = outputFile;
        this.listener = listener;
        buildUi(context, title);
    }

    private void buildUi(Context ctx, String title) {
        float d = ctx.getResources().getDisplayMetrics().density;
        FieldTheme.Palette palette = FieldTheme.current();
        LinearLayout root = new LinearLayout(ctx);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setBackgroundColor(palette.background());
        root.setPadding((int) (16 * d), (int) (40 * d), (int) (16 * d), (int) (24 * d));

        LinearLayout header = new LinearLayout(ctx);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);

        TextView titleView = new TextView(ctx);
        titleView.setText(title);
        titleView.setTextColor(palette.ink());
        titleView.setTextSize(18);
        titleView.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        header.addView(titleView);

        Button closeBtn = pillButton(ctx, "Close", palette.secondary(), palette.secondaryInk());
        closeBtn.setOnClickListener(v -> dismiss());
        header.addView(closeBtn);
        root.addView(header);

        previewView = new PreviewView(ctx);
        LinearLayout.LayoutParams pvLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f);
        pvLp.topMargin = (int) (12 * d);
        pvLp.bottomMargin = (int) (12 * d);
        previewView.setLayoutParams(pvLp);
        root.addView(previewView);

        sensorText = new TextView(ctx);
        sensorText.setTextColor(palette.muted());
        sensorText.setTextSize(13);
        sensorText.setPadding((int) (10 * d), (int) (8 * d), (int) (10 * d), (int) (8 * d));
        GradientDrawable sensorBg = new GradientDrawable();
        sensorBg.setColor(palette.well());
        sensorBg.setCornerRadius(10 * d);
        sensorText.setBackground(sensorBg);
        root.addView(sensorText);

        LinearLayout actions = new LinearLayout(ctx);
        actions.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams actLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        actLp.topMargin = (int) (12 * d);
        actions.setLayoutParams(actLp);

        Button attachBtn = pillButton(ctx, "Attach image", palette.secondary(), palette.secondaryInk());
        attachBtn.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        attachBtn.setOnClickListener(v -> {
            dismiss();
            listener.onAttachRequested();
        });
        actions.addView(attachBtn);

        View spacer = new View(ctx);
        spacer.setLayoutParams(new LinearLayout.LayoutParams((int) (10 * d), 1));
        actions.addView(spacer);

        Button captureBtn = pillButton(ctx, "Take photo", palette.primary(), palette.primaryInk());
        captureBtn.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        captureBtn.setOnClickListener(v -> captureNow(captureBtn));
        actions.addView(captureBtn);

        root.addView(actions);
        setContentView(root);
    }

    private static Button pillButton(Context ctx, String label, int bg, int fg) {
        float d = ctx.getResources().getDisplayMetrics().density;
        Button b = new Button(ctx);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextColor(fg);
        GradientDrawable gd = new GradientDrawable();
        gd.setColor(bg);
        gd.setCornerRadius(10 * d);
        b.setBackground(gd);
        b.setPadding((int) (14 * d), (int) (10 * d), (int) (14 * d), (int) (10 * d));
        return b;
    }

    @Override
    protected void onStart() {
        super.onStart();
        closed = false;
        motion.start();
        uiHandler.post(sensorTicker);
        startCamera();
    }

    @Override
    protected void onStop() {
        closed = true;
        uiHandler.removeCallbacks(sensorTicker);
        motion.stop();
        if (cameraProvider != null) cameraProvider.unbindAll();
        super.onStop();
    }

    private void startCamera() {
        ListenableFuture<ProcessCameraProvider> future = ProcessCameraProvider.getInstance(getContext());
        future.addListener(() -> {
            try {
                cameraProvider = future.get();
                Preview preview = new Preview.Builder().build();
                preview.setSurfaceProvider(previewView.getSurfaceProvider());
                imageCapture = new ImageCapture.Builder()
                        .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                        .build();
                cameraProvider.unbindAll();
                cameraProvider.bindToLifecycle(lifecycleOwner, CameraSelector.DEFAULT_BACK_CAMERA, preview, imageCapture);
            } catch (Exception e) {
                sensorText.setText("Camera preview unavailable: " + e.getMessage());
            }
        }, ContextCompat.getMainExecutor(getContext()));
    }

    private void captureNow(Button btn) {
        if (imageCapture == null) {
            sensorText.setText("Camera is still starting…");
            return;
        }
        btn.setEnabled(false);
        JSONObject capturedPose = motion.pose(latestLocation);
        ImageCapture.OutputFileOptions opts = new ImageCapture.OutputFileOptions.Builder(outputFile).build();
        imageCapture.takePicture(opts, ContextCompat.getMainExecutor(getContext()),
                new ImageCapture.OnImageSavedCallback() {
                    @Override
                    public void onImageSaved(@NonNull ImageCapture.OutputFileResults results) {
                        dismiss();
                        listener.onCaptured(outputFile, capturedPose);
                    }

                    @Override
                    public void onError(@NonNull ImageCaptureException exception) {
                        btn.setEnabled(true);
                        sensorText.setText("Capture failed: " + exception.getMessage());
                    }
                });
    }
}
