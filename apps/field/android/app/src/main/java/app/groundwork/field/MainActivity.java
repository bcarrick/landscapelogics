package app.groundwork.field;

import android.Manifest;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.location.*;
import android.media.MediaPlayer;
import android.media.MediaRecorder;
import android.net.*;
import android.os.*;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.webkit.WebView;
import android.widget.*;
import androidx.activity.EdgeToEdge;
import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.annotation.NonNull;
import androidx.appcompat.app.AlertDialog;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.content.ContextCompat;
import androidx.core.content.FileProvider;
import androidx.core.graphics.Insets;
import androidx.core.splashscreen.SplashScreen;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowInsetsCompat;
import com.google.firebase.FirebaseApp;
import com.google.firebase.auth.FirebaseAuth;
import org.json.*;
import java.io.*;
import java.text.SimpleDateFormat;
import java.util.*;
import java.util.concurrent.*;
import static app.groundwork.field.FieldData.*;

public class MainActivity extends AppCompatActivity {
    private enum Page { VISITS, SETUP, WORKSPACE, SETTINGS, PRIVACY, INBOX, CAPTURE }
    private enum Tab { MAP, PHOTOS, NOTES, PACK }

    private FieldData data;
    private Page page = Page.VISITS;
    private Tab tab = Tab.MAP;
    private JSONObject activePack;
    private String selectedZoneId;

    // Draft feature state
    private boolean drafting = false;
    private boolean draftGps = false;
    private String draftKind = "bed";
    private String draftName = "";
    private JSONArray draftPoints = arr();
    private Double draftAccuracy;
    private long lastGpsTraceTime = 0;

    // Guided perimeter walk
    private boolean walkPerimeter = false;
    private boolean useEsriLayer = true;

    // Setup / search state
    private final List<JSONObject> candidates = new ArrayList<>();
    private final List<JSONObject> addressResults = new ArrayList<>();
    private final List<JSONObject> addressSuggestions = new ArrayList<>();
    private String searchQuery = "";
    private String addressStatus = "";
    private int addressLookupVersion;
    private Runnable pendingAddressSuggestion;
    private EditText addressInput;
    private LinearLayout suggestionRows;
    private LinearLayout addressRows;
    private boolean autoLookupDone = false;

    // Notes / recording state
    private String editingNoteId;
    private String noteDraftText = "";
    private MediaRecorder recorder;
    private File activeMemoFile;
    private String activeMemoId;
    private String activeMemoZoneId;
    private boolean recording = false;
    private MediaPlayer audioPlayer;
    private AlertDialog noteSummaryDialog;
    private CameraCaptureDialog cameraCaptureDialog;
    // Walk and talk (same rules as the web app's walk.ts): the talk is recorded in stretches that end at each photo,
    // so what was said goes with the photo taken right after it. Each stretch is a memo note with walkId and photoId.
    private static final long WALK_MIN_STRETCH_MS = 1_500;
    private String walkId;
    private int walkPhotos;
    private MediaRecorder walkRecorder;
    private String walkStretchId;
    private String walkStretchZoneId;
    private long walkStretchStarted;
    private String walkPendingId;
    private String walkPendingZoneId;
    private final ExecutorService walkSpeech = Executors.newSingleThreadExecutor();

    // Sync / status
    private boolean online = true;
    private boolean cloudSyncRunning;
    private boolean cloudSyncRequested;
    private FieldCrm.Picker cloudPicker;
    private String bannerText = "";
    private boolean bannerWarning = false;
    private String busyText = "";
    // Google 3D views capture in progress (Field3DViews), and the views it has taken so far.
    private Field3DViews.GoogleCapture google3D;
    private String google3DVisitId;
    private String views3DStatus = "";
    private boolean views3DCancelled;
    private boolean views3DKeyPending;
    private final List<Object[]> views3DTaken = new ArrayList<>();
    // Property Capture (FieldPropertyCaptures): the same capture Studio runs, plus on-site photos.
    private FieldPropertyCaptures captures;
    private boolean captureSetup;
    private boolean captureKeyPending;
    private String captureNote = "";
    private final List<JSONObject> inboxEntries = new ArrayList<>();
    private final List<FieldCrm.Project> studioProjects = new ArrayList<>();
    private boolean studioProjectsLoading;
    private String studioProjectsOwner = "";
    private String studioProjectStatus = "";
    private AlertDialog studioDesignDialog;
    private FirebaseAuth cloudAuth;
    private FirebaseAuth.AuthStateListener cloudAuthListener;
    private String cloudAccountId;
    private FieldStudioPreferences studioPreferences;

    // Location & network
    private LocationManager locationManager;
    private Location latestLocation;
    private String gpsError = "";
    private ConnectivityManager connectivityManager;
    private ConnectivityManager.NetworkCallback networkCallback;

    private final ExecutorService bg = Executors.newCachedThreadPool();
    private final Handler ui = new Handler(Looper.getMainLooper());

    private LinearLayout rootLayout;
    private ScrollView bodyScroll;
    private LinearLayout bodyContainer;
    private FieldMapView mapView;

    private final ActivityResultLauncher<String[]> permissionLauncher =
            registerForActivityResult(new ActivityResultContracts.RequestMultiplePermissions(), result -> {
                startLocationUpdates();
                render();
            });

    private final ActivityResultLauncher<String> imagePicker =
            registerForActivityResult(new ActivityResultContracts.GetContent(), uri -> {
                if (uri != null) attachPickedImage(uri);
            });

    private final LocationListener locationListener = new LocationListener() {
        @Override
        public void onLocationChanged(@NonNull Location location) {
            latestLocation = location;
            gpsError = "";
            handleLocationUpdate(location);
        }

        @Override
        public void onProviderDisabled(@NonNull String provider) {
            if (latestLocation == null) gpsError = "GPS signal unavailable";
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        // End-to-end tests only: debug builds launched with GWE2EEmulatorHost use the Firebase emulators.
        FieldTestMode.configure(getIntent());
        SplashScreen.installSplashScreen(this);
        super.onCreate(savedInstanceState);
        EdgeToEdge.enable(this);

        try {
            data = new FieldData(this);
        } catch (Exception e) {
            Toast.makeText(this, "Storage error: " + e.getMessage(), Toast.LENGTH_LONG).show();
            finish();
            return;
        }
        cloudAccountId = FieldCrm.cloudUserId(this);
        String legacyTheme = null;
        try {
            legacyTheme = data.reconcileVerifiedAccount(cloudAccountId);
        } catch (IOException ignored) {
        }
        captures = new FieldPropertyCaptures(this, () -> {
            if (page == Page.CAPTURE || page == Page.VISITS) render();
        });
        studioPreferences = new FieldStudioPreferences(this, this::onStudioThemeChanged);
        studioPreferences.start(cloudAccountId, legacyTheme);
        applyAppearance(FieldTheme.currentId());

        if (currentVisit() != null) {
            page = Page.WORKSPACE;
            activePack = data.loadPack(currentVisit().optString("id"));
        }

        buildShell();
        observeCloudAccount();
        setupConnectivity();
        requestInitialPermissions();
        render();
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (mapView != null) mapView.resumeLifecycle();
        startLocationUpdates();
        if (data != null) {
            if (reconcileCloudAccount()) render();
            triggerAutoSync();
            refreshStudioProjects();
        }
    }

    @Override
    protected void onPause() {
        super.onPause();
        if (mapView != null) mapView.pauseLifecycle();
        stopLocationUpdates();
        stopAudioPlayer();
    }

    @Override
    protected void onDestroy() {
        cancelAddressLookup();
        if (studioPreferences != null) studioPreferences.stop();
        if (cloudAuth != null && cloudAuthListener != null) {
            cloudAuth.removeAuthStateListener(cloudAuthListener);
        }
        if (cloudPicker != null) cloudPicker.dismiss();
        if (cameraCaptureDialog != null) cameraCaptureDialog.dismiss();
        if (studioDesignDialog != null) studioDesignDialog.dismiss();
        if (noteSummaryDialog != null) noteSummaryDialog.dismiss();
        if (google3D != null) google3D.destroy();
        if (captures != null) captures.destroy();
        if (mapView != null) mapView.shutdown();
        super.onDestroy();
        if (connectivityManager != null && networkCallback != null) {
            try { connectivityManager.unregisterNetworkCallback(networkCallback); } catch (Exception ignored) {}
        }
        if (recorder != null) {
            try { recorder.stop(); } catch (Exception ignored) {}
            try { recorder.release(); } catch (Exception ignored) {}
        }
        releaseWalkRecorder();
        walkSpeech.shutdownNow();
        stopAudioPlayer();
    }

    @Override
    public void onLowMemory() {
        super.onLowMemory();
        if (mapView != null) mapView.onLowMemory();
    }

    private void observeCloudAccount() {
        if (FirebaseApp.getApps(this).isEmpty()) return;
        cloudAuth = FirebaseAuth.getInstance();
        cloudAuthListener = ignored -> ui.post(() -> {
            boolean changed = reconcileCloudAccount();
            if (changed) render();
        });
        cloudAuth.addAuthStateListener(cloudAuthListener);
    }

    private boolean reconcileCloudAccount() {
        String nextAccountId = FieldCrm.cloudUserId(this);
        boolean changed = !Objects.equals(cloudAccountId, nextAccountId);
        cloudAccountId = nextAccountId;
        if (changed) {
            String legacyTheme = null;
            try {
                legacyTheme = data.reconcileVerifiedAccount(nextAccountId);
            } catch (IOException ignored) {
            }
            if (studioPreferences != null) studioPreferences.start(nextAccountId, legacyTheme);
            if (captures != null) captures.saveWaiting();
            studioProjects.clear();
            studioProjectsOwner = "";
            studioProjectStatus = "";
            studioProjectsLoading = false;
            inboxEntries.clear();
            if (studioDesignDialog != null) {
                studioDesignDialog.dismiss();
                studioDesignDialog = null;
            }
        }
        JSONObject hidden = data == null ? null : data.selectedVisit();
        if (hidden == null
                || FieldVisitAccess.isVisible(hidden, nextAccountId)) {
            return changed;
        }
        data.selected = "";
        activePack = null;
        selectedZoneId = null;
        editingNoteId = null;
        noteDraftText = "";
        drafting = false;
        draftPoints = arr();
        walkPerimeter = false;
        busyText = "";
        releaseWalkRecorder();
        walkId = null;
        walkPendingId = null;
        if (cameraCaptureDialog != null) {
            cameraCaptureDialog.dismiss();
            cameraCaptureDialog = null;
        }
        if (noteSummaryDialog != null) {
            noteSummaryDialog.dismiss();
            noteSummaryDialog = null;
        }
        if (page == Page.WORKSPACE) page = Page.VISITS;
        if (google3D != null && google3DVisitId != null
                && google3DVisitId.equals(hidden.optString("id"))) {
            google3D.cancel();
            google3D.destroy();
            google3D = null;
            google3DVisitId = null;
            views3DKeyPending = false;
            views3DTaken.clear();
            getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        }
        if (recorder != null) {
            try { recorder.stop(); } catch (Exception ignored) {}
            try { recorder.release(); } catch (Exception ignored) {}
            recorder = null;
            recording = false;
        }
        stopAudioPlayer();
        try { data.save(); } catch (Exception ignored) {}
        return true;
    }

    private boolean canUseVisit(JSONObject visit) {
        return FieldVisitAccess.isVisible(visit, FieldCrm.cloudUserId(this));
    }

    private JSONObject currentVisit() {
        if (data == null) return null;
        JSONObject visit = data.current(FieldCrm.cloudUserId(this));
        if (visit != null || data.selectedVisit() == null) return visit;
        reconcileCloudAccount();
        return null;
    }

    private void applyAppearance(String mode) {
        FieldTheme.setCurrent(mode);
        FieldTheme.applyActivity(this);
        if (rootLayout != null) rootLayout.setBackgroundColor(FieldTheme.color(R.color.gw_bg));
    }

    private void onStudioThemeChanged(String theme) {
        applyAppearance(theme);
        if (rootLayout != null) render();
    }

    private int color(int resId) {
        int value = FieldTheme.color(resId);
        return value == 0 ? ContextCompat.getColor(this, resId) : value;
    }
    private int dp(int value) { return Math.round(value * getResources().getDisplayMetrics().density); }

    private void buildShell() {
        rootLayout = new LinearLayout(this);
        rootLayout.setOrientation(LinearLayout.VERTICAL);
        rootLayout.setBackgroundColor(color(R.color.gw_bg));

        ViewCompat.setOnApplyWindowInsetsListener(rootLayout, (v, windowInsets) -> {
            Insets bars = windowInsets.getInsets(WindowInsetsCompat.Type.systemBars());
            v.setPadding(bars.left, bars.top, bars.right, bars.bottom);
            return windowInsets;
        });

        bodyScroll = new ScrollView(this);
        bodyScroll.setFillViewport(true);
        bodyContainer = new LinearLayout(this);
        bodyContainer.setOrientation(LinearLayout.VERTICAL);
        bodyScroll.addView(bodyContainer, new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        rootLayout.addView(bodyScroll, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        setContentView(rootLayout);
    }

    private void setupConnectivity() {
        connectivityManager = getSystemService(ConnectivityManager.class);
        if (connectivityManager == null) return;
        Network active = connectivityManager.getActiveNetwork();
        NetworkCapabilities caps = active == null ? null : connectivityManager.getNetworkCapabilities(active);
        online = caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET);
        networkCallback = new ConnectivityManager.NetworkCallback() {
            @Override public void onAvailable(@NonNull Network network) {
                ui.post(() -> { online = true; render(); triggerAutoSync(); refreshStudioProjects(); captures.saveWaiting(); });
            }
            @Override public void onLost(@NonNull Network network) {
                ui.post(() -> { online = false; render(); });
            }
        };
        try { connectivityManager.registerDefaultNetworkCallback(networkCallback); } catch (Exception ignored) {}
    }

    private void requestInitialPermissions() {
        List<String> needed = new ArrayList<>();
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.ACCESS_FINE_LOCATION);
        }
        if (!needed.isEmpty()) {
            permissionLauncher.launch(needed.toArray(new String[0]));
        } else {
            startLocationUpdates();
        }
    }

    private void startLocationUpdates() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED
                && ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            gpsError = "Location permission is off";
            return;
        }
        if (locationManager == null) locationManager = getSystemService(LocationManager.class);
        if (locationManager == null) return;
        try {
            if (locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                locationManager.requestLocationUpdates(LocationManager.GPS_PROVIDER, 2000L, 1.0f, locationListener);
                Location last = locationManager.getLastKnownLocation(LocationManager.GPS_PROVIDER);
                if (last != null) latestLocation = last;
            }
            if (locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                locationManager.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 4000L, 2.0f, locationListener);
                if (latestLocation == null) latestLocation = locationManager.getLastKnownLocation(LocationManager.NETWORK_PROVIDER);
            }
        } catch (SecurityException ignored) {}
    }

    private void stopLocationUpdates() {
        if (locationManager != null) {
            try { locationManager.removeUpdates(locationListener); } catch (Exception ignored) {}
        }
    }

    private JSONObject currentFixJson() {
        if (latestLocation == null) return null;
        JSONObject fix = obj(
                "point", point(latestLocation.getLongitude(), latestLocation.getLatitude()),
                "accuracy", (double) latestLocation.getAccuracy(),
                "time", latestLocation.getTime()
        );
        if (latestLocation.hasAltitude()) set(fix, "altitude", latestLocation.getAltitude());
        else set(fix, "altitude", NULL);
        return fix;
    }

    private void handleLocationUpdate(Location loc) {
        JSONObject visit = currentVisit();
        if (page == Page.WORKSPACE && visit != null && drafting && draftGps && !visit.optBoolean("practice")) {
            if (loc.getTime() > lastGpsTraceTime && loc.getAccuracy() <= 12f) {
                JSONArray pt = point(loc.getLongitude(), loc.getLatitude());
                if (distance(items(visit, "target"), pt) <= 500.0 && draftPoints.length() < 400) {
                    boolean add = draftPoints.length() == 0;
                    if (!add) {
                        JSONArray last = draftPoints.optJSONArray(draftPoints.length() - 1);
                        double minStep = Math.max(1.2, Math.min(4.0, loc.getAccuracy() * 0.4));
                        add = distance(last, pt) >= minStep;
                    }
                    if (add) {
                        lastGpsTraceTime = loc.getTime();
                        draftPoints.put(pt);
                        draftAccuracy = draftAccuracy == null ? (double) loc.getAccuracy() : Math.max(draftAccuracy, loc.getAccuracy());
                        render();
                        return;
                    }
                }
            }
        }
        if (page == Page.VISITS && !autoLookupDone && loc.getAccuracy() <= 30f) {
            JSONArray pt = point(loc.getLongitude(), loc.getLatitude());
            for (int i = 0; i < data.visits.length(); i++) {
                JSONObject v = data.visits.optJSONObject(i);
                if (v != null && canUseVisit(v) && !v.optBoolean("practice")
                        && inParcel(v.optJSONObject("parcel"), pt)) {
                    autoLookupDone = true;
                    openVisit(v);
                    return;
                }
            }
            if (online) {
                autoLookupDone = true;
                bg.execute(() -> {
                    try {
                        List<JSONObject> matches = FieldGis.parcelsAt(loc.getLongitude(), loc.getLatitude());
                        ui.post(() -> {
                            if (page == Page.VISITS && !matches.isEmpty()) {
                                candidates.clear();
                                for (JSONObject p : matches) {
                                    String addr = p.optJSONObject("record").optString("address", "Current parcel");
                                    candidates.add(obj("label", addr, "point", pt, "parcel", p, "gps", (double) loc.getAccuracy()));
                                }
                                render();
                            }
                        });
                    } catch (Exception ignored) {}
                });
            }
        }
        if (mapView != null && page == Page.WORKSPACE && tab == Tab.MAP) {
            updateMapView();
        }
    }

    private int pendingSyncCount() {
        String account = FieldCrm.cloudUserId(this);
        boolean hasTeamServer = !data.teamKey.isEmpty() && !data.serverUrl.isEmpty();
        int count = 0;
        for (int i = 0; i < data.visits.length(); i++) {
            JSONObject visit = data.visits.optJSONObject(i);
            if (visit == null || visit.optBoolean("practice") || !canUseVisit(visit)) continue;
            int revision = visit.optInt("revision", 1);
            String owner = visit.optString("cloudSyncOwner");
            if (owner.isEmpty()) {
                if (hasTeamServer && visit.optInt("syncedRevision") < revision) count++;
            } else if (owner.equals(account)
                    && (FieldVisitPackagePolicy.needsCloudUpload(
                            revision,
                            visit.optInt("cloudSyncedRevision"),
                            visit.optInt("cloudRemoteRevision"))
                    || data.hasCloudStalePackages(visit.optString("id"), owner))) {
                count++;
            }
        }
        return count;
    }

    private String syncStatusLabel(JSONObject visit) {
        if (visit.optBoolean("practice")) return "Training only";
        if (!visit.optString("cloudSyncOwner").isEmpty()) {
            int localRevision = visit.optInt("revision", 1);
            int syncedRevision = visit.optInt("cloudSyncedRevision");
            int remoteRevision = visit.optInt("cloudRemoteRevision");
            if (FieldVisitPackagePolicy.hasCloudRevisionConflict(
                    localRevision, remoteRevision)) {
                return "Updated elsewhere; local changes need sync";
            }
            return FieldVisitPackagePolicy.needsCloudUpload(
                    localRevision, syncedRevision, remoteRevision)
                    ? "Queued for cloud sync" : "Synced to Studio";
        }
        if (data.teamKey.isEmpty() || data.serverUrl.isEmpty()) return "Saved on device";
        if (visit.optInt("syncedRevision", 0) >= visit.optInt("revision", 1)) return "Synced";
        return online ? "Queued for sync" : "Offline · queued";
    }

    // ---- Rendering ----

    private void render() {
        JSONObject selectedVisit = currentVisit();
        if (page == Page.WORKSPACE && selectedVisit == null) page = Page.VISITS;
        int addressCursor = page == Page.SETUP && addressInput != null && addressInput.hasFocus()
                ? addressInput.getSelectionEnd() : -1;
        bodyContainer.removeAllViews();
        bodyContainer.addView(buildHeader());

        LinearLayout content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setPadding(dp(14), dp(10), dp(14), dp(28));
        bodyContainer.addView(content);

        if (!bannerText.isEmpty()) {
            content.addView(buildBanner(bannerText, bannerWarning));
        }
        if (!busyText.isEmpty()) {
            TextView b = label(busyText, 13, color(R.color.gw_muted), false);
            b.setPadding(dp(4), dp(4), dp(4), dp(8));
            content.addView(b);
        }

        switch (page) {
            case VISITS: renderVisits(content); break;
            case SETUP:
                renderSetup(content);
                if (addressCursor >= 0) {
                    addressInput.requestFocus();
                    addressInput.setSelection(Math.min(addressCursor, addressInput.length()));
                }
                break;
            case WORKSPACE: renderWorkspace(content); break;
            case SETTINGS: renderSettings(content); break;
            case PRIVACY: renderPrivacy(content); break;
            case INBOX: renderInbox(content); break;
            case CAPTURE: renderCapture(content); break;
        }
    }

    private View buildHeader() {
        LinearLayout bar = new LinearLayout(this);
        bar.setOrientation(LinearLayout.HORIZONTAL);
        bar.setGravity(Gravity.CENTER_VERTICAL);
        bar.setBackgroundColor(color(R.color.gw_paper));
        bar.setPadding(dp(14), dp(10), dp(14), dp(10));

        TextView brand = label("Landscape Logics Field", 17, color(R.color.gw_ink), true);
        brand.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        brand.setOnClickListener(v -> go(Page.VISITS));
        bar.addView(brand);

        int pending = pendingSyncCount();
        String syncTitle = (online ? "Inbox" : "Offline") + (pending > 0 ? " (" + pending + ")" : "");
        Button inboxBtn = styledButton(syncTitle, color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        inboxBtn.setOnClickListener(v -> {
            go(Page.INBOX);
            refreshInbox();
        });
        bar.addView(inboxBtn);

        View sp = new View(this);
        sp.setLayoutParams(new LinearLayout.LayoutParams(dp(8), 1));
        bar.addView(sp);

        Button settingsBtn = styledButton("Settings", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        settingsBtn.setOnClickListener(v -> go(Page.SETTINGS));
        bar.addView(settingsBtn);
        return bar;
    }

    private View buildBanner(String message, boolean warning) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setBackground(rounded(warning ? color(R.color.gw_warning_bg) : color(R.color.gw_banner_bg), 12));
        row.setPadding(dp(12), dp(10), dp(10), dp(10));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(10);
        row.setLayoutParams(lp);

        TextView tv = label(message, 13, warning ? color(R.color.gw_warning_ink) : color(R.color.gw_banner_ink), false);
        tv.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        row.addView(tv);

        Button dismiss = styledButton("Dismiss", Color.TRANSPARENT, warning ? color(R.color.gw_warning_ink) : color(R.color.gw_banner_ink));
        dismiss.setOnClickListener(v -> { bannerText = ""; bannerWarning = false; render(); });
        row.addView(dismiss);
        return row;
    }

    private void renderVisits(LinearLayout root) {
        // Hero card
        LinearLayout hero = new LinearLayout(this);
        hero.setOrientation(LinearLayout.VERTICAL);
        hero.setBackground(rounded(color(R.color.gw_hero), 16));
        hero.setPadding(dp(18), dp(18), dp(18), dp(18));
        LinearLayout.LayoutParams hlp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        hlp.bottomMargin = dp(14);
        hero.setLayoutParams(hlp);

        hero.addView(label("LANDSCAPE LOGICS STUDIO", 11, color(R.color.gw_accent_dot), true));
        TextView h1 = label("Field visits", 26, color(R.color.gw_hero_ink), true);
        h1.setPadding(0, dp(4), 0, dp(4));
        hero.addView(h1);
        TextView sub = label("Walk the property, map the work, and bring your site notes into the design.", 14, color(R.color.gw_hero_muted), false);
        sub.setPadding(0, 0, 0, dp(14));
        hero.addView(sub);

        Button newBtn = styledButton("+ New visit", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        newBtn.setOnClickListener(v -> {
            cancelAddressLookup();
            searchQuery = "";
            captureSetup = false;
            go(Page.SETUP);
        });
        hero.addView(newBtn);
        Button captureBtn = styledButton("Capture a property", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        addTopMargin(captureBtn, 8);
        captureBtn.setOnClickListener(v -> {
            cancelAddressLookup();
            searchQuery = "";
            captureSetup = true;
            go(Page.SETUP);
        });
        hero.addView(captureBtn);
        root.addView(hero);
        renderCaptureList(root);

        if (!candidates.isEmpty()) {
            LinearLayout card = cardView();
            card.addView(label("At your location", 16, color(R.color.gw_ink), true));
            card.addView(label("Confirm the parcel for this visit.", 13, color(R.color.gw_muted), false));
            for (JSONObject c : candidates) card.addView(candidateRow(c));
            root.addView(card);
        }

        // My visits header
        LinearLayout head = row();
        TextView mv = label("My visits", 18, color(R.color.gw_ink), true);
        mv.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        head.addView(mv);
        head.addView(pill(online ? "Connected" : "Working offline"));
        head.setPadding(dp(2), dp(6), dp(2), dp(8));
        root.addView(head);

        boolean hasPractice = false;
        SimpleDateFormat df = new SimpleDateFormat("MMM d, h:mm a", Locale.US);
        for (int i = data.visits.length() - 1; i >= 0; i--) {
            JSONObject v = data.visits.optJSONObject(i);
            if (v == null || !canUseVisit(v)) continue;
            if (v.optBoolean("practice")) hasPractice = true;
            LinearLayout item = cardView();
            item.setOnClickListener(view -> openVisit(v));
            item.addView(label(v.optString("title", "Visit"), 16, color(R.color.gw_ink), true));
            String meta = (v.optBoolean("practice") ? "Practice visit" : df.format(new Date(v.optLong("updated"))))
                    + " · " + syncStatusLabel(v);
            item.addView(label(meta, 12, color(R.color.gw_muted), false));
            String counts = items(v, "zones").length() + " zones · " + items(v, "photos").length()
                    + " photos · " + items(v, "notes").length() + " notes";
            item.addView(label(counts, 12, color(R.color.gw_muted), false));
            root.addView(item);
        }

        renderLocalLegacyVisits(root);
        renderStudioDesigns(root);

        if (!hasPractice) {
            LinearLayout pCard = cardView();
            pCard.addView(label("Open a practice visit", 16, color(R.color.gw_ink), true));
            pCard.addView(label("Try the map, zones, photos, and offline field tools on a sample Monroe County site.", 13, color(R.color.gw_muted), false));
            Button openPractice = styledButton("Start practice visit", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            openPractice.setOnClickListener(v -> {
                try {
                    openVisit(data.openOrCreatePractice());
                } catch (Exception e) {
                    setBanner(e.getMessage(), true);
                }
            });
            addTopMargin(openPractice, 10);
            pCard.addView(openPractice);
            root.addView(pCard);
        }
    }

    private void renderLocalLegacyVisits(LinearLayout root) {
        String account = FieldCrm.cloudUserId(this);
        if (account != null) return;
        List<JSONObject> legacy = new ArrayList<>();
        for (int index = data.visits.length() - 1; index >= 0; index--) {
            JSONObject visit = data.visits.optJSONObject(index);
            if (FieldVisitAccess.isLocalLegacy(visit, null)) legacy.add(visit);
        }
        if (legacy.isEmpty()) return;

        LinearLayout card = cardView();
        card.addView(label("Local legacy visits", 18, color(R.color.gw_ink), true));
        card.addView(label("These visits were saved before account ownership existed. They are not in My visits, are never synced, and can only be exported while signed out.",
                13, color(R.color.gw_muted), false));
        SimpleDateFormat df = new SimpleDateFormat("MMM d, h:mm a", Locale.US);
        for (JSONObject visit : legacy) {
            LinearLayout item = innerBox();
            item.addView(label(visit.optString("title", "Visit"), 15, color(R.color.gw_ink), true));
            item.addView(label(df.format(new Date(visit.optLong("updated"))) + " · Local legacy",
                    12, color(R.color.gw_muted), false));
            Button export = styledButton("Export visit ZIP", color(R.color.gw_secondary_bg),
                    color(R.color.gw_secondary_ink));
            addTopMargin(export, 8);
            export.setOnClickListener(view -> exportLocalLegacyZip(visit));
            item.addView(export);
            card.addView(item);
        }
        root.addView(card);
    }

    private void renderStudioDesigns(LinearLayout root) {
        LinearLayout card = cardView();
        LinearLayout head = row();
        TextView title = label("Studio designs", 18, color(R.color.gw_ink), true);
        title.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        head.addView(title);
        card.addView(head);
        String owner = FieldCrm.cloudUserId(this);
        if (owner == null) {
            card.addView(label("Sign in with the same Google account as Studio to view your synced designs here.",
                    13, color(R.color.gw_muted), false));
            Button signIn = styledButton("Sign in with Google", color(R.color.gw_secondary_bg),
                    color(R.color.gw_secondary_ink));
            addTopMargin(signIn, 8);
            signIn.setOnClickListener(view -> signInForCloud());
            card.addView(signIn);
        } else {
            card.addView(label("Synced designs are read-only in Field. Cached copies remain available offline.",
                    13, color(R.color.gw_muted), false));
            Button refresh = styledButton(studioProjectsLoading ? "Refreshing…" : "Refresh designs",
                    color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            refresh.setEnabled(!studioProjectsLoading);
            addTopMargin(refresh, 6);
            refresh.setOnClickListener(view -> refreshStudioProjects());
            card.addView(refresh);
            if (studioProjectsLoading) {
                ProgressBar progress = new ProgressBar(this);
                progress.setIndeterminate(true);
                card.addView(progress);
            }
            if (!studioProjectStatus.isEmpty()) {
                card.addView(label(studioProjectStatus, 12, color(R.color.gw_muted), false));
            }
            boolean hasOwnerProjects = owner.equals(studioProjectsOwner);
            if (hasOwnerProjects && studioProjects.isEmpty() && !studioProjectsLoading) {
                card.addView(label("No Studio projects are synced to this account yet.",
                        13, color(R.color.gw_muted), false));
            } else if (hasOwnerProjects) {
                for (FieldCrm.Project project : studioProjects) {
                    LinearLayout row = innerBox();
                    row.addView(label(project.name(), 15, color(R.color.gw_ink), true));
                    List<String> details = new ArrayList<>();
                    if (!project.address().isEmpty()) details.add(project.address());
                    details.add(project.objectCount() + " objects");
                    if (!project.option().isEmpty()) details.add(project.option());
                    row.addView(label(String.join(" · ", details), 12, color(R.color.gw_muted), false));
                    row.setOnClickListener(view -> openStudioProject(project));
                    row.setContentDescription("Open read-only Studio design " + project.name());
                    card.addView(row);
                }
            }
        }
        root.addView(card);
    }

    private void renderSetup(LinearLayout root) {
        Button back = styledButton("← My visits", Color.TRANSPARENT, color(R.color.gw_ink));
        back.setOnClickListener(v -> go(Page.VISITS));
        root.addView(back);

        root.addView(label(captureSetup ? "Capture a property" : "New visit", 22, color(R.color.gw_ink), true));
        root.addView(label(captureSetup
                ? "Pick the property by GPS, street address, or coordinates. Field gathers the same aerials, maps, Street View and 3D views as Studio, then you can add photos on site."
                : "Find the property by GPS, street address, or coordinates.", 13, color(R.color.gw_muted), false));

        LinearLayout card = cardView();
        addTopMargin(card, 10);

        Button gpsBtn = styledButton("Use my location (Monroe County parcel)", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        gpsBtn.setOnClickListener(v -> lookupByGps());
        card.addView(gpsBtn);

        addressInput = input("Street address or latitude, longitude", searchQuery,
                InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_POSTAL_ADDRESS);
        addressInput.setSingleLine(true);
        addressInput.setImeOptions(EditorInfo.IME_ACTION_SEARCH);
        addressInput.setOnEditorActionListener((v, action, event) -> {
            if (action != EditorInfo.IME_ACTION_SEARCH) return false;
            lookupByAddress(searchQuery.trim(), null);
            return true;
        });
        addressInput.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
            @Override public void onTextChanged(CharSequence s, int start, int before, int count) {
                searchQuery = s.toString();
                suggestAddresses(searchQuery.trim());
            }
            @Override public void afterTextChanged(Editable s) {}
        });
        addTopMargin(addressInput, 12);
        card.addView(addressInput);

        suggestionRows = new LinearLayout(this);
        suggestionRows.setOrientation(LinearLayout.VERTICAL);
        card.addView(suggestionRows);

        Button searchBtn = styledButton("Search address or coordinates", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        addTopMargin(searchBtn, 8);
        searchBtn.setOnClickListener(v -> lookupByAddress(searchQuery.trim(), null));
        card.addView(searchBtn);

        addressRows = new LinearLayout(this);
        addressRows.setOrientation(LinearLayout.VERTICAL);
        card.addView(addressRows);
        renderAddressMatches();
        root.addView(card);
    }

    private void renderAddressMatches() {
        suggestionRows.removeAllViews();
        for (JSONObject suggestion : addressSuggestions) {
            String label = suggestion.optString("label");
            suggestionRows.addView(addressRow(label, () -> lookupByAddress(label, suggestion.optString("magicKey"))));
        }

        addressRows.removeAllViews();
        if (!addressStatus.isEmpty()) {
            TextView status = label(addressStatus, 13, color(R.color.gw_muted), false);
            status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
            addTopMargin(status, 8);
            addressRows.addView(status);
        }
        for (JSONObject result : addressResults) {
            String label = result.optString("label");
            JSONArray pt = result.optJSONArray("point");
            addressRows.addView(addressRow(label, () -> lookupParcel(lon(pt), lat(pt), label, null)));
        }
        for (JSONObject candidate : candidates) addressRows.addView(candidateRow(candidate));
    }

    private View addressRow(String text, Runnable choose) {
        Button result = styledButton(text, color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        addTopMargin(result, 6);
        result.setOnClickListener(v -> choose.run());
        return result;
    }

    private View candidateRow(JSONObject candidate) {
        LinearLayout box = innerBox();
        box.addView(label(candidate.optString("label"), 15, color(R.color.gw_ink), true));
        JSONObject parcel = candidate.optJSONObject("parcel");
        String detail = parcel != null
                ? "Monroe County parcel " + parcel.optJSONObject("record").optString("parcelID", parcel.optString("id"))
                : "Parcel unavailable";
        if (!candidate.isNull("gps")) detail += " · GPS ±" + Math.round(candidate.optDouble("gps")) + " m";
        box.addView(label(detail, 12, color(R.color.gw_muted), false));
        boolean capture = captureSetup && page == Page.SETUP;
        Button start = styledButton(capture ? "Start capture" : parcel != null ? "Start visit" : "Continue",
                color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        addTopMargin(start, 8);
        start.setOnClickListener(v -> {
            if (capture) startPropertyCapture(candidate); else startVisitFromCandidate(candidate);
        });
        box.addView(start);
        return box;
    }

    private void renderWorkspace(LinearLayout root) {
        JSONObject visit = currentVisit();
        if (visit == null) { go(Page.VISITS); return; }

        // Top nav + title + sync/gps pills
        LinearLayout topRow = row();
        Button back = styledButton("← My visits", Color.TRANSPARENT, color(R.color.gw_ink));
        back.setEnabled(!recording && walkId == null);
        back.setOnClickListener(v -> go(Page.VISITS));
        topRow.addView(back);
        View spacer = new View(this);
        spacer.setLayoutParams(new LinearLayout.LayoutParams(0, 1, 1f));
        topRow.addView(spacer);
        topRow.addView(pill(syncStatusLabel(visit)));
        root.addView(topRow);

        root.addView(label(visit.optString("title", "Field visit"), 22, color(R.color.gw_ink), true));
        JSONObject parcel = visit.optJSONObject("parcel");
        String subtitle = visit.optBoolean("practice")
                ? "Practice visit · Fictional site"
                : (parcel != null ? "Monroe County parcel " + parcel.optJSONObject("record").optString("parcelID", parcel.optString("id")) : "Parcel unavailable");
        String gpsText = visit.optBoolean("practice")
                ? "Practice GPS off"
                : (latestLocation != null ? "GPS ±" + Math.round(latestLocation.getAccuracy()) + " m" : (gpsError.isEmpty() ? "Locating…" : gpsError));
        root.addView(label(subtitle + " · " + gpsText, 12, color(R.color.gw_muted), false));

        // Tab bar
        LinearLayout tabBar = row();
        tabBar.setBackground(rounded(color(R.color.gw_well), 12));
        tabBar.setPadding(dp(4), dp(4), dp(4), dp(4));
        addTopMargin(tabBar, 10);
        String[] labels = {
                "Site map",
                "Photos (" + items(visit, "photos").length() + ")",
                "Notes (" + items(visit, "notes").length() + ")",
                "Job pack"
        };
        Tab[] tabValues = Tab.values();
        for (int i = 0; i < tabValues.length; i++) {
            Tab t = tabValues[i];
            boolean active = tab == t;
            Button tb = styledButton(labels[i], active ? color(R.color.gw_paper) : Color.TRANSPARENT,
                    active ? color(R.color.gw_ink) : color(R.color.gw_muted));
            tb.setTextSize(12);
            tb.setPadding(dp(4), dp(8), dp(4), dp(8));
            tb.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            tb.setOnClickListener(v -> { tab = t; render(); });
            tabBar.addView(tb);
        }
        root.addView(tabBar);
        if (walkId != null) renderWalkBar(root, visit);

        switch (tab) {
            case MAP: renderMapTab(root, visit); break;
            case PHOTOS: renderPhotosTab(root, visit); break;
            case NOTES: renderNotesTab(root, visit); break;
            case PACK: renderPackTab(root, visit); break;
        }
    }

    private void renderMapTab(LinearLayout root, JSONObject visit) {
        LinearLayout mapCard = cardView();
        addTopMargin(mapCard, 10);

        // Layer & view controls
        LinearLayout controls = row();
        if (!visit.optBoolean("practice")) {
            Button layerBtn = styledButton(useEsriLayer ? "Layer: Google satellite" : "Layer: downloaded pack",
                    color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            layerBtn.setTextSize(12);
            layerBtn.setOnClickListener(v -> { useEsriLayer = !useEsriLayer; render(); });
            controls.addView(layerBtn);
        }
        View sp = new View(this);
        sp.setLayoutParams(new LinearLayout.LayoutParams(0, 1, 1f));
        controls.addView(sp);
        Button fitBtn = styledButton("Fit lot", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        fitBtn.setTextSize(12);
        fitBtn.setOnClickListener(v -> { if (mapView != null) mapView.fitToVisit(); });
        controls.addView(fitBtn);
        if (latestLocation != null && !visit.optBoolean("practice")) {
            View sp2 = new View(this);
            sp2.setLayoutParams(new LinearLayout.LayoutParams(dp(6), 1));
            controls.addView(sp2);
            Button meBtn = styledButton("My GPS", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            meBtn.setTextSize(12);
            meBtn.setOnClickListener(v -> { if (mapView != null) mapView.centerOnFix(); });
            controls.addView(meBtn);
        }
        mapCard.addView(controls);

        if (mapView == null) {
            mapView = new FieldMapView(this);
        }
        if (mapView.getParent() instanceof ViewGroup) {
            ((ViewGroup) mapView.getParent()).removeView(mapView);
        }
        mapView.setTapListener(this::onMapTap);
        // Names the map for screen readers and for the end-to-end tests (e2e/maestro), which tap inside it.
        mapView.setContentDescription("Site map canvas");
        LinearLayout.LayoutParams mlp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(320));
        mlp.topMargin = dp(8);
        mapView.setLayoutParams(mlp);
        mapCard.addView(mapView);
        updateMapView();

        // Guided perimeter walk strip
        List<JSONObject> stops = perimeterStops(visit.optJSONObject("parcel"));
        JSONObject nextStop = nextPerimeterStop(visit, stops);
        if (walkPerimeter) {
            LinearLayout walkBox = innerBox();
            walkBox.addView(label(nextStop != null
                    ? nextStop.optString("title") + " · " + (completedCheckpoints(visit).size() + 1) + " of " + stops.size()
                    : "Perimeter complete (" + completedCheckpoints(visit).size() + " checkpoints)",
                    14, color(R.color.gw_ink), true));
            if (nextStop != null && latestLocation != null) {
                double ft = distance(point(latestLocation.getLongitude(), latestLocation.getLatitude()), nextStop.optJSONArray("point")) * FEET;
                walkBox.addView(label(Math.round(ft) + " ft to checkpoint", 12, color(R.color.gw_muted), false));
            }
            LinearLayout wRow = row();
            addTopMargin(wRow, 6);
            if (nextStop != null) {
                Button cap = styledButton("Capture checkpoint", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
                cap.setOnClickListener(v -> openCameraForCurrentVisit(nextStop));
                wRow.addView(cap);
            }
            Button done = styledButton(nextStop != null ? "Pause" : "Done", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            done.setOnClickListener(v -> { walkPerimeter = false; render(); });
            addLeftMargin(done, 8);
            wRow.addView(done);
            walkBox.addView(wRow);
            mapCard.addView(walkBox);
        }
        root.addView(mapCard);

        // Draft editor OR Zones & Pins panel
        if (drafting) {
            renderDraftCard(root);
        } else {
            LinearLayout zCard = cardView();
            zCard.addView(label("Zones & pins", 16, color(R.color.gw_ink), true));

            LinearLayout tools1 = row();
            addTopMargin(tools1, 8);
            Button drawBtn = styledButton("Draw zone", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            drawBtn.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            drawBtn.setOnClickListener(v -> startDraft("bed", false));
            tools1.addView(drawBtn);
            addRightMargin(drawBtn, 6);

            Button traceBtn = styledButton("Trace GPS", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            traceBtn.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            traceBtn.setOnClickListener(v -> startDraft("edge", true));
            tools1.addView(traceBtn);
            zCard.addView(tools1);

            LinearLayout tools2 = row();
            addTopMargin(tools2, 6);
            Button pinBtn = styledButton("Drop pin", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            pinBtn.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            pinBtn.setOnClickListener(v -> startDraft("utility", false));
            tools2.addView(pinBtn);
            if (!stops.isEmpty() && !walkPerimeter) {
                addRightMargin(pinBtn, 6);
                Button walkBtn = styledButton("Walk perimeter", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
                walkBtn.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
                walkBtn.setOnClickListener(v -> { walkPerimeter = true; render(); });
                tools2.addView(walkBtn);
            }
            zCard.addView(tools2);

            JSONArray zones = items(visit, "zones");
            for (int i = 0; i < zones.length(); i++) {
                JSONObject z = zones.optJSONObject(i);
                String zid = z.optString("id");
                String kind = z.optString("kind", "bed");
                int sh = shape(kind);
                double[] m = measure(items(z, "points"), sh == 2);
                LinearLayout zRow = innerBox();
                if (zid.equals(selectedZoneId)) {
                    zRow.setBackground(rounded(color(R.color.gw_raised), 10));
                }
                zRow.setOnClickListener(v -> {
                    selectedZoneId = zid.equals(selectedZoneId) ? null : zid;
                    render();
                });
                String dim = sh == 2 ? Math.round(m[1]) + " sq ft" : (sh == 1 ? Math.round(m[0]) + " ft" : "Pin");
                zRow.addView(label(z.optString("name", name(kind)) + " · " + name(kind) + " (" + dim + ")",
                        14, color(R.color.gw_ink), zid.equals(selectedZoneId)));
                zCard.addView(zRow);
            }
            root.addView(zCard);

            // Selected zone inspector (tape measurements + remove + jump to notes)
            JSONObject sel = find(zones, selectedZoneId);
            if (sel != null) {
                renderSelectedZoneCard(root, visit, sel);
            }
        }
    }

    private void renderDraftCard(LinearLayout root) {
        LinearLayout card = cardView();
        card.addView(label(draftGps ? "GPS trace" : "New map feature", 16, color(R.color.gw_ink), true));
        card.addView(label(draftGps ? "Walk the edge with the screen open." : "Tap the map to add points.", 12, color(R.color.gw_muted), false));

        // Kind selector
        Spinner kindSpinner = new Spinner(this);
        List<String> availableKinds = new ArrayList<>();
        List<String> availableNames = new ArrayList<>();
        for (int i = 0; i < KINDS.length; i++) {
            if (!draftGps || shape(KINDS[i]) != 0) {
                availableKinds.add(KINDS[i]);
                availableNames.add(NAMES[i]);
            }
        }
        kindSpinner.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_spinner_dropdown_item, availableNames));
        kindSpinner.setSelection(Math.max(0, availableKinds.indexOf(draftKind)));
        kindSpinner.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(AdapterView<?> parent, View view, int pos, long id) {
                String chosen = availableKinds.get(pos);
                if (!chosen.equals(draftKind)) {
                    draftKind = chosen;
                    draftPoints = arr();
                    render();
                }
            }
            @Override public void onNothingSelected(AdapterView<?> parent) {}
        });
        addTopMargin(kindSpinner, 8);
        card.addView(kindSpinner);

        EditText nameInput = input(name(draftKind), draftName, InputType.TYPE_CLASS_TEXT);
        addTopMargin(nameInput, 8);
        card.addView(nameInput);

        int sh = shape(draftKind);
        double[] m = measure(draftPoints, sh == 2 && draftPoints.length() > 2);
        String stats = draftPoints.length() + " points"
                + (sh != 0 ? " · " + Math.round(m[0]) + " ft" : "")
                + (sh == 2 ? " · " + Math.round(m[1]) + " sq ft" : "");
        TextView statsView = label(stats, 14, color(R.color.gw_ink), true);
        addTopMargin(statsView, 8);
        card.addView(statsView);

        if (sh == 0) {
            Button gpsPin = styledButton("Place at my GPS", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            addTopMargin(gpsPin, 8);
            gpsPin.setOnClickListener(v -> {
                if (latestLocation == null) { setBanner("GPS fix unavailable. Tap the map to place the pin.", true); return; }
                JSONArray pt = point(latestLocation.getLongitude(), latestLocation.getLatitude());
                JSONObject visit = currentVisit();
                if (visit == null) return;
                if (distance(items(visit, "target"), pt) > 500) {
                    setBanner("Your GPS position is outside this job. Tap the map to place the pin.", true);
                    return;
                }
                draftPoints = arr(pt);
                draftAccuracy = (double) latestLocation.getAccuracy();
                setBanner("Pin placed with GPS (±" + Math.round(latestLocation.getAccuracy()) + " m).", false);
            });
            card.addView(gpsPin);
        }

        LinearLayout acts = row();
        addTopMargin(acts, 10);
        Button cancel = styledButton("Cancel", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        cancel.setOnClickListener(v -> { drafting = false; draftPoints = arr(); render(); });
        acts.addView(cancel);

        Button undo = styledButton("Undo", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        undo.setEnabled(draftPoints.length() > 0);
        addLeftMargin(undo, 6);
        undo.setOnClickListener(v -> {
            if (draftPoints.length() > 0) {
                JSONArray next = arr();
                for (int i = 0; i < draftPoints.length() - 1; i++) next.put(draftPoints.opt(i));
                draftPoints = next;
                render();
            }
        });
        acts.addView(undo);

        Button save = styledButton("Save feature", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        save.setEnabled(draftPoints.length() > 0);
        addLeftMargin(save, 6);
        save.setOnClickListener(v -> {
            draftName = nameInput.getText().toString().trim();
            finishDraftZone();
        });
        acts.addView(save);
        card.addView(acts);
        root.addView(card);
    }

    private void renderSelectedZoneCard(LinearLayout root, JSONObject visit, JSONObject sel) {
        LinearLayout card = cardView();
        card.addView(label("SELECTED ZONE", 11, color(R.color.gw_muted), true));
        card.addView(label(sel.optString("name"), 17, color(R.color.gw_ink), true));
        String kind = sel.optString("kind", "bed");
        int sh = shape(kind);
        if (sh != 0) {
            double[] m = measure(items(sel, "points"), sh == 2);
            String mapDim = Math.round(m[0]) + " map ft" + (sh == 2 ? " · " + Math.round(m[1]) + " map sq ft" : "");
            card.addView(label(mapDim, 13, color(R.color.gw_muted), false));

            EditText tapeFt = input("Tape length (ft)", sel.isNull("tapeFeet") ? "" : String.valueOf(sel.optDouble("tapeFeet")),
                    InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_FLAG_DECIMAL);
            addTopMargin(tapeFt, 8);
            card.addView(tapeFt);

            EditText tapeSq = null;
            if (sh == 2) {
                tapeSq = input("Tape area (sq ft)", sel.isNull("tapeSqFt") ? "" : String.valueOf(sel.optDouble("tapeSqFt")),
                        InputType.TYPE_CLASS_NUMBER | InputType.TYPE_NUMBER_FLAG_DECIMAL);
                addTopMargin(tapeSq, 6);
                card.addView(tapeSq);
            }
            EditText finalTapeSq = tapeSq;
            Button saveTape = styledButton("Save tape measurements", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            addTopMargin(saveTape, 8);
            saveTape.setOnClickListener(v -> {
                try {
                    String fStr = tapeFt.getText().toString().trim();
                    String sStr = finalTapeSq == null ? "" : finalTapeSq.getText().toString().trim();
                    Double fVal = fStr.isEmpty() ? null : Double.parseDouble(fStr);
                    Double sVal = sStr.isEmpty() ? null : Double.parseDouble(sStr);
                    if ((fVal != null && fVal <= 0) || (sVal != null && sVal <= 0)) {
                        setBanner("Enter positive tape measurements.", true);
                        return;
                    }
                    set(sel, "tapeFeet", fVal);
                    set(sel, "tapeSqFt", sVal);
                    editVisit(visit);
                    setBanner("Tape measurements saved.", false);
                } catch (Exception e) {
                    setBanner("Enter valid numbers for tape measurements.", true);
                }
            });
            card.addView(saveTape);
        }

        LinearLayout acts = row();
        addTopMargin(acts, 8);
        Button notesBtn = styledButton("Zone notes", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        notesBtn.setOnClickListener(v -> { tab = Tab.NOTES; render(); });
        acts.addView(notesBtn);

        Button removeBtn = styledButton("Remove zone", color(R.color.gw_danger_bg), color(R.color.gw_danger_ink));
        addLeftMargin(removeBtn, 8);
        removeBtn.setOnClickListener(v -> removeSelectedZone(visit, sel.optString("id")));
        acts.addView(removeBtn);
        card.addView(acts);
        root.addView(card);
    }

    private void renderPhotosTab(LinearLayout root, JSONObject visit) {
        LinearLayout card = cardView();
        addTopMargin(card, 10);
        LinearLayout head = row();
        TextView h = label("Field photos", 17, color(R.color.gw_ink), true);
        h.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        head.addView(h);
        Button addBtn = styledButton("+ Add photo", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        addBtn.setOnClickListener(v -> openCameraForCurrentVisit(null));
        head.addView(addBtn);
        card.addView(head);

        List<JSONObject> stops = perimeterStops(visit.optJSONObject("parcel"));
        if (!stops.isEmpty()) {
            LinearLayout strip = innerBox();
            strip.addView(label(completedCheckpoints(visit).size() + " of " + stops.size() + " perimeter checkpoints photographed",
                    13, color(R.color.gw_ink), false));
            Button walkBtn = styledButton("Walk perimeter", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            addTopMargin(walkBtn, 6);
            walkBtn.setOnClickListener(v -> { walkPerimeter = true; tab = Tab.MAP; render(); });
            strip.addView(walkBtn);
            card.addView(strip);
        }

        JSONArray photos = items(visit, "photos");
        if (photos.length() == 0) {
            card.addView(label("No photos captured yet.", 13, color(R.color.gw_muted), false));
        } else {
            for (int i = photos.length() - 1; i >= 0; i--) {
                JSONObject ph = photos.optJSONObject(i);
                LinearLayout item = innerBox();
                String rel = ph.optString("file", "");
                try {
                    File imgFile = data.media(visit.optString("id"), rel);
                    if (imgFile.isFile()) {
                        Bitmap bmp = BitmapFactory.decodeFile(imgFile.getAbsolutePath());
                        if (bmp != null) {
                            ImageView iv = new ImageView(this);
                            iv.setImageBitmap(bmp);
                            iv.setScaleType(ImageView.ScaleType.CENTER_CROP);
                            iv.setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(180)));
                            item.addView(iv);
                        }
                    }
                } catch (Exception ignored) {}
                JSONObject z = find(items(visit, "zones"), ph.optString("zoneId", ""));
                item.addView(label(z != null ? z.optString("name") : "Whole property", 14, color(R.color.gw_ink), true));
                JSONObject fix = ph.optJSONObject("fix");
                String line1 = (fix != null ? "GPS ±" + Math.round(fix.optDouble("accuracy")) + " m" : "GPS unavailable")
                        + (ph.isNull("heading") ? "" : " · " + Math.round(ph.optDouble("heading")) + "° " + ph.optString("reference", ""))
                        + (ph.isNull("lookDown") ? "" : " · " + Math.round(ph.optDouble("lookDown")) + "° tilt");
                item.addView(label(line1, 12, color(R.color.gw_muted), false));
                String match = "gps".equals(ph.optString("parcelMatch")) ? "GPS matched parcel"
                        : "visit".equals(ph.optString("parcelMatch")) ? "Tagged to visit parcel" : "Parcel unavailable";
                String cp = ph.optString("checkpointId", "");
                if (!cp.isEmpty()) match += " · Perimeter " + cp;
                item.addView(label(match, 12, color(R.color.gw_muted), false));
                String said = walkWords(visit, ph.optString("id"));
                if (said != null) {
                    TextView words = label(said.isEmpty() ? "Walk and talk recording · transcript pending" : "“" + said + "”", 13, color(R.color.gw_ink), false);
                    words.setTypeface(words.getTypeface(), android.graphics.Typeface.ITALIC);
                    item.addView(words);
                }
                card.addView(item);
            }
        }
        root.addView(card);
    }

    private void renderNotesTab(LinearLayout root, JSONObject visit) {
        if (walkId == null) {
            LinearLayout walkCard = cardView();
            addTopMargin(walkCard, 10);
            walkCard.addView(label("Walk and talk", 17, color(R.color.gw_ink), true));
            walkCard.addView(label("Walk the yard and talk about what you see: trees, drainage, what the client wants. Take a photo whenever you point something out, and what you said goes with that photo.",
                    13, color(R.color.gw_muted), false));
            Button start = styledButton("Start walk and talk", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
            addTopMargin(start, 8);
            start.setEnabled(!recording);
            start.setOnClickListener(v -> startWalk(visit));
            walkCard.addView(start);
            root.addView(walkCard);
        }
        LinearLayout card = cardView();
        addTopMargin(card, 10);
        card.addView(label("Visit notes & offline voice memos", 17, color(R.color.gw_ink), true));

        // Scope picker
        JSONArray zones = items(visit, "zones");
        List<String> scopeIds = new ArrayList<>();
        List<String> scopeNames = new ArrayList<>();
        scopeIds.add("");
        scopeNames.add("Whole property");
        for (int i = 0; i < zones.length(); i++) {
            JSONObject z = zones.optJSONObject(i);
            scopeIds.add(z.optString("id"));
            scopeNames.add(z.optString("name"));
        }
        Spinner scopeSpinner = new Spinner(this);
        scopeSpinner.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_spinner_dropdown_item, scopeNames));
        scopeSpinner.setSelection(Math.max(0, scopeIds.indexOf(selectedZoneId == null ? "" : selectedZoneId)));
        scopeSpinner.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(AdapterView<?> parent, View view, int pos, long id) {
                String chosen = scopeIds.get(pos);
                String normalized = chosen.isEmpty() ? null : chosen;
                if (!Objects.equals(normalized, selectedZoneId)) {
                    selectedZoneId = normalized;
                    render();
                }
            }
            @Override public void onNothingSelected(AdapterView<?> parent) {}
        });
        addTopMargin(scopeSpinner, 6);
        card.addView(scopeSpinner);

        EditText noteInput = input("What should the proposal account for?", noteDraftText,
                InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
        noteInput.setMinLines(3);
        addTopMargin(noteInput, 8);
        card.addView(noteInput);

        LinearLayout acts = row();
        addTopMargin(acts, 8);
        Button recBtn = styledButton(recording ? "Stop recording" : "Record memo",
                recording ? color(R.color.gw_danger_bg) : color(R.color.gw_secondary_bg),
                recording ? color(R.color.gw_danger_ink) : color(R.color.gw_secondary_ink));
        recBtn.setOnClickListener(v -> toggleMemoRecording(visit));
        recBtn.setEnabled(walkId == null);
        acts.addView(recBtn);

        Button saveBtn = styledButton(editingNoteId != null ? "Update note" : "Save note",
                color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        addLeftMargin(saveBtn, 8);
        saveBtn.setOnClickListener(v -> {
            String text = noteInput.getText().toString().trim();
            if (text.isEmpty()) return;
            saveTextNote(visit, text);
        });
        acts.addView(saveBtn);
        card.addView(acts);

        JSONArray notes = items(visit, "notes");
        if (FieldNoteSummary.isAvailable(this)) {
            String summaryInput = FieldNoteSummary.scopedText(notes, items(visit, "photos"), selectedZoneId);
            if (!summaryInput.isEmpty() || FieldCrm.isAvailable(this)) {
                Button summarize = styledButton("Summarize notes with AI",
                        color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
                addTopMargin(summarize, 8);
                summarize.setOnClickListener(v -> noteSummaryDialog = FieldNoteSummary.show(this, bg, summaryInput, visit.optString("id")));
                card.addView(summarize);
            }
        }
        SimpleDateFormat df = new SimpleDateFormat("MMM d, h:mm a", Locale.US);
        for (int i = notes.length() - 1; i >= 0; i--) {
            JSONObject n = notes.optJSONObject(i);
            String nZone = n.isNull("zoneId") ? null : n.optString("zoneId", null);
            if (!Objects.equals(nZone, selectedZoneId)) continue;
            LinearLayout box = innerBox();
            String file = n.optString("file", "");
            boolean walkNote = !n.isNull("walkId") && !n.optString("walkId", "").isEmpty();
            String notePhoto = n.isNull("photoId") ? "" : n.optString("photoId", "");
            String kind = walkNote ? (notePhoto.isEmpty() ? "Walk and talk" : "Walk and talk · with photo") : file.isEmpty() ? "Observation" : "Voice memo";
            box.addView(label(kind + " · " + df.format(new Date(n.optLong("created"))), 12, color(R.color.gw_muted), true));
            JSONObject linked = notePhoto.isEmpty() ? null : find(items(visit, "photos"), notePhoto);
            if (linked != null) {
                try {
                    File imgFile = data.media(visit.optString("id"), linked.optString("file", ""));
                    BitmapFactory.Options opts = new BitmapFactory.Options();
                    opts.inSampleSize = 4;
                    Bitmap bmp = imgFile.isFile() ? BitmapFactory.decodeFile(imgFile.getAbsolutePath(), opts) : null;
                    if (bmp != null) {
                        ImageView iv = new ImageView(this);
                        iv.setImageBitmap(bmp);
                        iv.setScaleType(ImageView.ScaleType.CENTER_CROP);
                        iv.setContentDescription("Photo taken after this");
                        iv.setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(120)));
                        box.addView(iv);
                    }
                } catch (Exception ignored) {}
            }
            if (!n.optString("text", "").isEmpty()) {
                box.addView(label(n.optString("text"), 14, color(R.color.gw_ink), false));
            }
            LinearLayout nRow = row();
            addTopMargin(nRow, 6);
            Button editBtn = styledButton(n.optString("text", "").isEmpty() ? "Add transcript" : "Edit text",
                    color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            editBtn.setOnClickListener(v -> {
                editingNoteId = n.optString("id");
                noteDraftText = n.optString("text", "");
                render();
            });
            nRow.addView(editBtn);

            if (!file.isEmpty()) {
                Button playBtn = styledButton("Play", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
                addLeftMargin(playBtn, 6);
                playBtn.setOnClickListener(v -> playMemo(visit.optString("id"), file));
                nRow.addView(playBtn);

                if (n.optString("text", "").isEmpty()) {
                    Button trBtn = styledButton("Transcribe offline", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
                    addLeftMargin(trBtn, 6);
                    trBtn.setOnClickListener(v -> transcribeNote(visit, n.optString("id"), file));
                    nRow.addView(trBtn);
                }
            }
            box.addView(nRow);
            card.addView(box);
        }
        root.addView(card);

        // Proposal checklist card
        LinearLayout checkCard = cardView();
        checkCard.addView(label("Proposal checklist", 16, color(R.color.gw_ink), true));
        for (String tag : TAGS) {
            boolean active = hasTask(visit, selectedZoneId, tag);
            Button tagBtn = styledButton((active ? "✓ " : "+ ") + tag,
                    active ? color(R.color.gw_primary_bg) : color(R.color.gw_secondary_bg),
                    active ? color(R.color.gw_primary_ink) : color(R.color.gw_secondary_ink));
            addTopMargin(tagBtn, 6);
            tagBtn.setOnClickListener(v -> toggleTask(visit, selectedZoneId, tag));
            checkCard.addView(tagBtn);
        }
        JSONArray tasks = items(visit, "tasks");
        for (int i = 0; i < tasks.length(); i++) {
            JSONObject t = tasks.optJSONObject(i);
            CheckBox cb = new CheckBox(this);
            JSONObject tz = find(zones, t.optString("zoneId", ""));
            cb.setText(t.optString("tag") + " · " + (tz != null ? tz.optString("name") : "Whole property"));
            cb.setTextColor(color(R.color.gw_ink));
            cb.setChecked(t.optBoolean("done"));
            cb.setOnCheckedChangeListener((buttonView, isChecked) -> {
                set(t, "done", isChecked);
                try { editVisit(visit); } catch (Exception ignored) {}
            });
            checkCard.addView(cb);
        }
        root.addView(checkCard);
    }

    private void renderPackTab(LinearLayout root, JSONObject visit) {
        LinearLayout card = cardView();
        addTopMargin(card, 10);
        card.addView(label("Offline job pack", 17, color(R.color.gw_ink), true));
        boolean ready = activePack != null && activePack.optLong("savedAt", 0) > 0;
        card.addView(label(ready ? "Map resources are saved on this device." : "Download map resources before going to the site.",
                13, color(R.color.gw_muted), false));

        card.addView(packRow("Monroe County parcel", visit.optJSONObject("parcel") != null
                ? (visit.optBoolean("practice") ? "Practice parcel" : "Ready") : "Missing"));
        int tileCount = activePack == null ? 0 : items(activePack, "tiles").length();
        card.addView(packRow("NYS 2023 aerial tiles", tileCount > 0 ? tileCount + " downloaded" : "Waiting"));
        JSONObject terrain = activePack == null ? null : activePack.optJSONObject("terrain");
        card.addView(packRow("USGS 3DEP elevation patch", terrain != null
                ? terrain.optInt("size") + " × " + terrain.optInt("size") + " samples" : "Waiting"));
        JSONArray bldgs = activePack == null ? null : activePack.optJSONArray("buildings");
        card.addView(packRow("Building footprints", bldgs == null ? "Waiting" : bldgs.length() + " outlines"));
        card.addView(packRow("Offline English transcription", "Bundled on device"));

        Button dlBtn = styledButton(ready ? "Job pack downloaded" : "Download job pack",
                color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        dlBtn.setEnabled(online && !visit.optBoolean("practice") && busyText.isEmpty() && !ready);
        addTopMargin(dlBtn, 10);
        dlBtn.setOnClickListener(v -> downloadCurrentPack(visit));
        card.addView(dlBtn);
        root.addView(card);

        renderViews3DCard(root, visit);

        LinearLayout handoff = cardView();
        handoff.addView(label("Handoff", 17, color(R.color.gw_ink), true));
        if (FieldCrm.isAvailable(this) && !visit.optBoolean("practice")) {
            String owner = FieldCrm.cloudUserId(this);
            String project = visit.optString("projectName", "");
            if (!project.isEmpty()) handoff.addView(label(project, 13, color(R.color.gw_muted), false));
            if (owner != null) {
                Button link = styledButton("Link CRM project", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
                link.setOnClickListener(v -> cloudPicker = new FieldCrm.Picker(this, bg, selected -> {
                    String claimed = visit.optString("cloudSyncOwner", "");
                    if ((!claimed.isEmpty() && !claimed.equals(selected.ownerId()))
                            || !FieldVisitAccess.isVisible(visit, selected.ownerId())) return;
                    set(visit, "cloudProjectOwner", selected.ownerId());
                    set(visit, "projectId", selected.projectId());
                    set(visit, "projectName", selected.projectName());
                    try { editVisit(visit); }
                    catch (IOException error) { setBanner(error.getMessage(), true); return; }
                    render();
                }));
                handoff.addView(link);
            }
            Button sync = styledButton(owner == null ? "Sign in to Landscape Logics" : "Sync visit to Studio",
                    color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
            sync.setOnClickListener(v -> queueCloudVisit(visit));
            handoff.addView(sync);
            if (!visit.optString("cloudSyncOwner").isEmpty()) {
                handoff.addView(label(syncStatusLabel(visit), 13, color(R.color.gw_muted), false));
            }
        }

        handoff.addView(label("Export the Landscape Logics visit ZIP (metadata, context, zones, all photos, voice memos, maps, 3D views, terrain, and the .landscapelogics design; up to 200 MB) or finish to sync.",
                13, color(R.color.gw_muted), false));
        LinearLayout hRow = row();
        addTopMargin(hRow, 10);
        Button expBtn = styledButton("Export visit ZIP", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        expBtn.setOnClickListener(v -> exportAndShareZip(visit));
        hRow.addView(expBtn);

        boolean finishToCloud = !visit.optBoolean("practice") && FieldCrm.cloudUserId(this) != null;
        Button finishBtn = styledButton(finishToCloud ? "Finish & sync" : "Finish visit",
                color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        addLeftMargin(finishBtn, 8);
        finishBtn.setEnabled(walkId == null);
        finishBtn.setOnClickListener(v -> {
            go(Page.VISITS);
            if (finishToCloud) queueCloudVisit(visit);
            else {
                triggerAutoSync();
                setBanner("Visit saved to My visits.", false);
            }
        });
        hRow.addView(finishBtn);
        handoff.addView(hRow);
        root.addView(handoff);
    }

    private void renderSettings(LinearLayout root) {
        Button back = styledButton("← Back", Color.TRANSPARENT, color(R.color.gw_ink));
        back.setOnClickListener(v -> go(currentVisit() != null ? Page.WORKSPACE : Page.VISITS));
        root.addView(back);
        root.addView(label("Field settings", 22, color(R.color.gw_ink), true));

        // Appearance cards
        LinearLayout appCard = cardView();
        addTopMargin(appCard, 10);
        appCard.addView(label("Studio theme", 17, color(R.color.gw_ink), true));
        appCard.addView(label(cloudAccountId == null
                ? "Sign in to keep this theme with your Landscape Logics account. Until then, changes stay on this screen."
                : "Saved for this Landscape Logics account and synced with Studio.",
                12, color(R.color.gw_muted), false));
        for (FieldTheme.Definition definition : FieldTheme.THEMES) {
            FieldTheme.Palette preview = FieldTheme.palette(definition.id());
            boolean active = definition.id().equals(FieldTheme.currentId());
            LinearLayout choice = new LinearLayout(this);
            choice.setOrientation(LinearLayout.HORIZONTAL);
            choice.setGravity(Gravity.CENTER_VERTICAL);
            choice.setBackground(roundedWithStroke(preview.paper(),
                    active ? preview.primary() : preview.line(), 12));
            choice.setPadding(dp(12), dp(10), dp(12), dp(10));
            choice.setContentDescription(definition.name() + ", " + definition.description()
                    + (active ? ", selected" : ""));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.topMargin = dp(8);
            choice.setLayoutParams(lp);

            LinearLayout swatches = new LinearLayout(this);
            swatches.setOrientation(LinearLayout.HORIZONTAL);
            int[] swatchColors = {preview.background(), preview.primary(), preview.secondary(), preview.accent()};
            for (int swatchColor : swatchColors) {
                View swatch = new View(this);
                swatch.setBackground(rounded(swatchColor, 4));
                LinearLayout.LayoutParams swatchLp = new LinearLayout.LayoutParams(dp(22), dp(32));
                swatchLp.rightMargin = dp(4);
                swatch.setLayoutParams(swatchLp);
                swatches.addView(swatch);
            }
            choice.addView(swatches);

            LinearLayout words = new LinearLayout(this);
            words.setOrientation(LinearLayout.VERTICAL);
            words.setPadding(dp(10), 0, 0, 0);
            words.addView(label(definition.name(), 14, preview.ink(), true));
            words.addView(label(definition.description(), 12, preview.muted(), false));
            if (active) words.addView(label("Selected", 11, preview.accent(), true));
            words.setLayoutParams(new LinearLayout.LayoutParams(
                    0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            choice.addView(words);
            choice.setOnClickListener(v -> {
                if (studioPreferences != null) studioPreferences.choose(definition.id());
                else onStudioThemeChanged(definition.id());
            });
            appCard.addView(choice);
        }
        root.addView(appCard);

        String signedInOwner = FieldCrm.cloudUserId(this);
        if (signedInOwner != null) {
            String email = FieldCrm.cloudUserEmail(this);
            if (email.isEmpty()) email = "your Landscape Logics account";
            int claimable = data.claimableLegacyVisitCount();
            LinearLayout legacy = cardView();
            legacy.addView(label("Legacy visits", 16, color(R.color.gw_ink), true));
            legacy.addView(label(claimable + " claimable legacy "
                    + (claimable == 1 ? "visit is" : "visits are")
                    + " saved on this device. Claiming is explicit and queues them for this account’s cloud sync.",
                    12, color(R.color.gw_muted), false));
            Button claim = styledButton("Claim " + claimable + " legacy visits for " + email,
                    color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
            claim.setEnabled(claimable > 0);
            claim.setOnClickListener(view -> claimLegacyVisits(signedInOwner));
            legacy.addView(claim);
            root.addView(legacy);
        }

        if (FieldCrm.isAvailable(this)) {
            LinearLayout cloud = cardView();
            cloud.addView(label("Landscape Logics cloud sync", 16, color(R.color.gw_ink), true));
            cloud.addView(label("Open a visit’s Job pack to sync it to Studio with your Landscape Logics account.",
                    12, color(R.color.gw_muted), false));
            boolean signedIn = FieldCrm.cloudUserId(this) != null;
            Button action = styledButton(signedIn ? "Retry queued cloud visits" : "Sign in with Google",
                    color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
            action.setEnabled(online);
            action.setOnClickListener(v -> {
                if (signedIn) triggerCloudSync();
                else signInForCloud();
            });
            cloud.addView(action);
            root.addView(cloud);
        }

        if (!data.teamKey.isEmpty() || !data.serverUrl.isEmpty()) {
            // Team sync card
            LinearLayout syncCard = cardView();
            syncCard.addView(label("Self-hosted visit inbox", 16, color(R.color.gw_ink), true));
            syncCard.addView(label("Use the same HTTPS server URL and team key on the phone and computer.", 12, color(R.color.gw_muted), false));
            EditText urlInput = input("https://studio.example.com", data.serverUrl, InputType.TYPE_TEXT_VARIATION_URI);
            addTopMargin(urlInput, 8);
            syncCard.addView(urlInput);
            EditText keyInput = input("Team key (24+ chars)", data.teamKey, InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
            addTopMargin(keyInput, 6);
            syncCard.addView(keyInput);

            LinearLayout sActs = row();
            addTopMargin(sActs, 10);
            Button syncNow = styledButton("Sync now", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            syncNow.setEnabled(online && !data.teamKey.isEmpty() && !data.serverUrl.isEmpty());
            syncNow.setOnClickListener(v -> triggerAutoSync());
            sActs.addView(syncNow);

            Button saveCfg = styledButton("Connect / Save", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
            addLeftMargin(saveCfg, 8);
            saveCfg.setOnClickListener(v -> saveTeamSettings(urlInput.getText().toString(), keyInput.getText().toString()));
            sActs.addView(saveCfg);
            syncCard.addView(sActs);
            syncCard.addView(label(pendingSyncCount() + " pending visits · " + (online ? "Online" : "Offline"), 12, color(R.color.gw_muted), false));
            root.addView(syncCard);
        }

        LinearLayout privCard = cardView();
        Button privBtn = styledButton("Privacy and data", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        privBtn.setOnClickListener(v -> go(Page.PRIVACY));
        privCard.addView(privBtn);
        root.addView(privCard);
    }

    private void renderPrivacy(LinearLayout root) {
        Button back = styledButton("← Field settings", Color.TRANSPARENT, color(R.color.gw_ink));
        back.setOnClickListener(v -> go(Page.SETTINGS));
        root.addView(back);
        root.addView(label("Privacy and data", 22, color(R.color.gw_ink), true));

        LinearLayout card = cardView();
        addTopMargin(card, 10);
        card.addView(label("Field records", 15, color(R.color.gw_ink), true));
        card.addView(label("Landscape Logics uses foreground location to find parcels, map zones and tag photos. Voice memos stay on the device during offline transcription. Visits and downloaded job packs are saved locally.", 13, color(R.color.gw_muted), false));
        addTopMargin(card.getChildAt(card.getChildCount() - 1), 4);
        TextView h2 = label("Map and sync services", 15, color(R.color.gw_ink), true);
        addTopMargin(h2, 10);
        card.addView(h2);
        card.addView(label("Public GIS providers receive only the coordinates or address needed for parcels, imagery, buildings, and terrain. Google Maps satellite imagery is used only for the property shown. Studio project summaries and full design files are cached in this app's private, account-specific storage for offline viewing. When you choose Sync visit to Studio, the visit ZIP is uploaded to the Landscape Logics account you signed in with.", 13, color(R.color.gw_muted), false));
        if (FieldNoteSummary.isAvailable(this)) {
            TextView summaryPrivacy = label("AI note summaries", 15, color(R.color.gw_ink), true);
            addTopMargin(summaryPrivacy, 10);
            card.addView(summaryPrivacy);
            card.addView(label("If you confirm a summary, Google Gemini receives the saved notes in scope and any CRM wish list and open change requests you chose to include. If you save the reviewed summary, it is stored in the selected Landscape Logics project.",
                    13, color(R.color.gw_muted), false));
        }
        root.addView(card);
    }

    private void renderInbox(LinearLayout root) {
        Button back = styledButton("← Back", Color.TRANSPARENT, color(R.color.gw_ink));
        back.setOnClickListener(v -> go(currentVisit() != null ? Page.WORKSPACE : Page.VISITS));
        root.addView(back);
        root.addView(label("Sync inbox", 22, color(R.color.gw_ink), true));

        LinearLayout card = cardView();
        addTopMargin(card, 10);
        String owner = FieldCrm.cloudUserId(this);
        if (owner == null && (data.teamKey.isEmpty() || data.serverUrl.isEmpty())) {
            card.addView(label("Sign in to Landscape Logics in Field settings to see your synced visits.", 13, color(R.color.gw_muted), false));
            Button cfg = styledButton("Open Field settings", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
            addTopMargin(cfg, 8);
            cfg.setOnClickListener(v -> go(Page.SETTINGS));
            card.addView(cfg);
        } else {
            Button refresh = styledButton("Refresh inbox", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            refresh.setEnabled(online);
            refresh.setOnClickListener(v -> refreshInbox());
            card.addView(refresh);
            if (!online) card.addView(label("Offline. Queued visits will sync when connected.", 13, color(R.color.gw_muted), false));
            SimpleDateFormat df = new SimpleDateFormat("MMM d, h:mm a", Locale.US);
            for (JSONObject entry : inboxEntries) {
                if (entry.has("ownerId") && !Objects.equals(owner, entry.optString("ownerId"))) continue;
                if (!entry.has("ownerId") && owner != null) continue;
                LinearLayout rowBox = innerBox();
                rowBox.addView(label(entry.optString("title", df.format(new Date(entry.optLong("updated")))) + " · Rev " + entry.optInt("revision")
                        + " · " + Math.max(1, entry.optLong("bytes") / 1024) + " KB", 13, color(R.color.gw_ink), true));
                rowBox.setOnClickListener(v -> downloadAndShareInboxEntry(entry));
                card.addView(rowBox);
            }
        }
        root.addView(card);
    }

    // ---- Actions ----

    private void refreshStudioProjects() {
        if (data == null) return;
        String owner = FieldCrm.cloudUserId(this);
        if (owner == null) {
            studioProjects.clear();
            studioProjectsOwner = "";
            studioProjectStatus = "";
            return;
        }
        if (studioProjectsLoading) return;
        studioProjectsLoading = true;
        studioProjectStatus = "";
        if (page == Page.VISITS) render();
        bg.execute(() -> {
            try {
                List<FieldCrm.Project> loaded = FieldCrm.projects(this);
                ui.post(() -> {
                    studioProjectsLoading = false;
                    if (!owner.equals(FieldCrm.cloudUserId(this))) return;
                    studioProjectsOwner = owner;
                    studioProjects.clear();
                    studioProjects.addAll(loaded);
                    studioProjectStatus = online ? "" : "Offline · showing projects cached on this device.";
                    render();
                });
            } catch (Exception error) {
                ui.post(() -> {
                    studioProjectsLoading = false;
                    if (!owner.equals(FieldCrm.cloudUserId(this))) return;
                    studioProjectsOwner = owner;
                    studioProjectStatus = error.getMessage() == null
                            ? "Couldn’t load Studio designs." : error.getMessage();
                    render();
                });
            }
        });
    }

    private void openStudioProject(FieldCrm.Project project) {
        String owner = FieldCrm.cloudUserId(this);
        if (owner == null || !owner.equals(project.ownerId())) {
            setBanner("Sign in with the account that owns this Studio design.", true);
            return;
        }
        busyText = "Opening Studio design…";
        render();
        bg.execute(() -> {
            try {
                FieldCrm.ProjectDesign design = FieldCrm.loadProject(this, project);
                ui.post(() -> {
                    busyText = "";
                    if (!owner.equals(FieldCrm.cloudUserId(this)) || page != Page.VISITS) {
                        render();
                        return;
                    }
                    if (studioDesignDialog != null) studioDesignDialog.dismiss();
                    studioDesignDialog = FieldDesignViewer.show(this, project, design);
                    render();
                });
            } catch (Exception error) {
                ui.post(() -> {
                    busyText = "";
                    setBanner(error.getMessage() == null ? "Couldn’t open the Studio design." : error.getMessage(), true);
                });
            }
        });
    }

    private void go(Page next) {
        if (page == Page.CAPTURE && next != Page.CAPTURE && captures.running()) {
            // WebView only draws an on-screen page, so the capture needs this screen until it finishes.
            setBanner("Keep this screen open until the capture finishes, or stop it.", true);
            return;
        }
        if (page == Page.SETUP && next != Page.SETUP) leaveAddressSetup();
        page = next;
        if (next == Page.VISITS) {
            data.selected = "";
            try { data.save(); } catch (Exception ignored) {}
        }
        bannerText = "";
        render();
    }

    private void openVisit(JSONObject visit) {
        if (!canUseVisit(visit)) {
            if (visit != null && visit.optString("id").equals(data.selected)) {
                data.selected = "";
                activePack = null;
                try { data.save(); } catch (Exception ignored) {}
            }
            setBanner("This visit belongs to another Landscape Logics account.", true);
            return;
        }
        if (page == Page.SETUP) leaveAddressSetup();
        data.selected = visit.optString("id");
        try { data.save(); } catch (Exception ignored) {}
        activePack = data.loadPack(data.selected);
        selectedZoneId = null;
        drafting = false;
        walkPerimeter = false;
        page = Page.WORKSPACE;
        tab = Tab.MAP;
        render();
    }

    private void setBanner(String msg, boolean warning) {
        bannerText = msg == null ? "" : msg;
        bannerWarning = warning;
        render();
    }

    private void updateMapView() {
        JSONObject visit = currentVisit();
        if (mapView == null || visit == null) return;
        List<JSONObject> stops = perimeterStops(visit.optJSONObject("parcel"));
        JSONObject nextStop = walkPerimeter ? nextPerimeterStop(visit, stops) : null;
        mapView.setState(data, visit, activePack,
                visit.optBoolean("practice") ? null : currentFixJson(),
                selectedZoneId,
                drafting ? draftPoints : null,
                drafting && shape(draftKind) == 2,
                nextStop == null ? null : nextStop.optJSONArray("point"),
                online && !visit.optBoolean("practice"),
                useEsriLayer,
                FieldTheme.currentId());
    }

    private void onMapTap(double lon, double lat) {
        JSONObject visit = currentVisit();
        if (visit == null) return;
        JSONArray pt = point(lon, lat);
        if (drafting) {
            if (draftGps) return;
            if (shape(draftKind) == 0) {
                draftPoints = arr(pt);
            } else {
                if (draftPoints.length() > 0 && distance(draftPoints.optJSONArray(draftPoints.length() - 1), pt) < 0.15) return;
                if (draftPoints.length() < 400) draftPoints.put(pt);
            }
            render();
            return;
        }
        JSONObject hit = zoneAt(visit, pt, 2.2);
        selectedZoneId = hit == null ? null : hit.optString("id");
        render();
    }

    private void startDraft(String kind, boolean gps) {
        drafting = true;
        draftGps = gps;
        draftKind = kind;
        draftName = "";
        draftPoints = arr();
        draftAccuracy = null;
        render();
    }

    private void finishDraftZone() {
        JSONObject visit = currentVisit();
        if (visit == null) return;
        int sh = shape(draftKind);
        JSONArray pts = open(draftPoints);
        if (sh == 2 && (pts.length() < 3 || selfIntersects(pts) || measure(pts, true)[1] < 0.5)) {
            setBanner("Draw a closed area with at least three corners and no crossing sides.", true);
            return;
        }
        if (sh == 1 && pts.length() < 2) {
            setBanner("Add at least two points to the edge.", true);
            return;
        }
        if (pts.length() == 0) {
            setBanner("Tap the map to place this pin.", true);
            return;
        }
        JSONObject zone = obj(
                "id", uuid(),
                "kind", draftKind,
                "name", draftName.isEmpty() ? name(draftKind) : draftName,
                "points", pts,
                "method", draftGps ? "gps" : "map"
        );
        if (draftAccuracy != null) set(zone, "traceAccuracyM", draftAccuracy);
        items(visit, "zones").put(zone);
        try {
            editVisit(visit);
            selectedZoneId = zone.optString("id");
            drafting = false;
            draftPoints = arr();
            setBanner(zone.optString("name") + " saved on this device.", false);
        } catch (Exception e) {
            setBanner(e.getMessage(), true);
        }
    }

    private void removeSelectedZone(JSONObject visit, String zoneId) {
        JSONArray oldZones = items(visit, "zones");
        JSONArray newZones = arr();
        for (int i = 0; i < oldZones.length(); i++) {
            JSONObject z = oldZones.optJSONObject(i);
            if (!zoneId.equals(z.optString("id"))) newZones.put(z);
        }
        set(visit, "zones", newZones);
        for (int i = 0; i < items(visit, "notes").length(); i++) {
            JSONObject n = items(visit, "notes").optJSONObject(i);
            if (zoneId.equals(n.optString("zoneId"))) set(n, "zoneId", NULL);
        }
        for (int i = 0; i < items(visit, "photos").length(); i++) {
            JSONObject p = items(visit, "photos").optJSONObject(i);
            if (zoneId.equals(p.optString("zoneId"))) set(p, "zoneId", NULL);
        }
        selectedZoneId = null;
        try {
            editVisit(visit);
            setBanner("Zone removed. Its photos and notes are under Whole property.", false);
        } catch (Exception e) {
            setBanner(e.getMessage(), true);
        }
    }

    private void lookupByGps() {
        if (latestLocation == null) {
            dismissAddressKeyboard();
            cancelAddressLookup();
            requestInitialPermissions();
            addressStatus = "Waiting for GPS signal. Try again or enter an address.";
            renderAddressMatches();
            return;
        }
        lookupParcel(latestLocation.getLongitude(), latestLocation.getLatitude(), "Current location", (double) latestLocation.getAccuracy());
    }

    private void cancelAddressLookup() {
        addressLookupVersion++;
        if (pendingAddressSuggestion != null) {
            ui.removeCallbacks(pendingAddressSuggestion);
            pendingAddressSuggestion = null;
        }
        addressStatus = "";
        candidates.clear();
        addressResults.clear();
        addressSuggestions.clear();
    }

    private void leaveAddressSetup() {
        cancelAddressLookup();
        addressInput = null;
        suggestionRows = null;
        addressRows = null;
    }

    private boolean isCurrentAddressLookup(int version) {
        return page == Page.SETUP && version == addressLookupVersion && !isDestroyed();
    }

    private void dismissAddressKeyboard() {
        InputMethodManager keyboard = getSystemService(InputMethodManager.class);
        if (keyboard != null) keyboard.hideSoftInputFromWindow(addressInput.getWindowToken(), 0);
        addressInput.clearFocus();
    }

    private void suggestAddresses(String query) {
        cancelAddressLookup();
        renderAddressMatches();
        if (!online || !FieldGis.canSuggestAddresses(query)) return;
        int version = addressLookupVersion;
        pendingAddressSuggestion = () -> {
            pendingAddressSuggestion = null;
            bg.execute(() -> {
                try {
                    List<JSONObject> suggestions = FieldGis.addressSuggestions(query);
                    ui.post(() -> {
                        if (!isCurrentAddressLookup(version)) return;
                        addressSuggestions.addAll(suggestions);
                        renderAddressMatches();
                    });
                } catch (Exception ignored) {
                    // A completed search can show connection errors without interrupting typing.
                }
            });
        };
        ui.postDelayed(pendingAddressSuggestion, 350);
    }

    private void lookupByAddress(String query, String magicKey) {
        dismissAddressKeyboard();
        cancelAddressLookup();
        try {
            JSONArray coordinates = magicKey == null ? FieldGis.coordinates(query) : null;
            if (coordinates != null) {
                lookupParcel(lon(coordinates), lat(coordinates), query, null);
                return;
            }
        } catch (IOException e) {
            addressStatus = e.getMessage();
            renderAddressMatches();
            return;
        }

        if (query.length() < 4 || !online) {
            addressStatus = query.length() < 4 ? "Enter a street address or coordinates."
                    : "Address search needs an internet connection. You can still use GPS or coordinates.";
            renderAddressMatches();
            return;
        }

        addressStatus = "Searching addresses…";
        renderAddressMatches();
        int version = addressLookupVersion;
        bg.execute(() -> {
            try {
                List<JSONObject> matches = FieldGis.addressSearch(query, magicKey);
                List<JSONObject> suggestions = matches.isEmpty() && magicKey == null
                        ? FieldGis.addressSuggestions(query) : Collections.emptyList();
                ui.post(() -> {
                    if (!isCurrentAddressLookup(version)) return;
                    if (magicKey != null && !matches.isEmpty()) {
                        JSONObject match = matches.get(0);
                        JSONArray pt = match.optJSONArray("point");
                        lookupParcel(lon(pt), lat(pt), match.optString("label"), null);
                        return;
                    }
                    addressResults.addAll(matches);
                    addressSuggestions.addAll(suggestions);
                    addressStatus = matches.isEmpty() && suggestions.isEmpty()
                            ? "No matching New York address. Check the street number and add a city or ZIP code."
                            : "";
                    renderAddressMatches();
                });
            } catch (Exception e) {
                ui.post(() -> {
                    if (!isCurrentAddressLookup(version)) return;
                    addressStatus = "Address search is unavailable. Check your connection and try again.";
                    renderAddressMatches();
                });
            }
        });
    }

    private void lookupParcel(double lon, double lat, String labelText, Double accuracy) {
        dismissAddressKeyboard();
        cancelAddressLookup();
        addressStatus = "Loading Monroe County parcels…";
        renderAddressMatches();
        int version = addressLookupVersion;
        boolean shouldLookUp = online;
        bg.execute(() -> {
            try {
                List<JSONObject> matches = shouldLookUp ? FieldGis.parcelsAt(lon, lat) : Collections.emptyList();
                ui.post(() -> {
                    if (!isCurrentAddressLookup(version)) return;
                    addressStatus = "";
                    if (matches.isEmpty()) {
                        candidates.add(obj("label", labelText, "point", point(lon, lat), "gps", accuracy));
                    } else {
                        for (JSONObject p : matches) {
                            String addr = p.optJSONObject("record").optString("address", labelText);
                            candidates.add(obj("label", addr, "point", point(lon, lat), "parcel", p, "gps", accuracy));
                        }
                    }
                    renderAddressMatches();
                });
            } catch (Exception e) {
                ui.post(() -> {
                    if (!isCurrentAddressLookup(version)) return;
                    candidates.add(obj("label", labelText, "point", point(lon, lat), "gps", accuracy));
                    addressStatus = "Parcel lookup is unavailable. You can continue with the selected location.";
                    renderAddressMatches();
                });
            }
        });
    }

    // ------------------------------------------------------------------ Property Capture

    private String appVersion() {
        try {
            return getPackageManager().getPackageInfo(getPackageName(), 0).versionName;
        } catch (Exception e) {
            return "";
        }
    }

    private String captureTitle(JSONObject c) {
        String resolved = c.optString("resolvedAddress");
        return resolved.isEmpty() || resolved.equals("null") ? c.optString("address", "Property") : resolved;
    }

    /** The home page's list of captures. */
    private void renderCaptureList(LinearLayout root) {
        if (captures.list.isEmpty()) return;
        LinearLayout card = cardView();
        card.addView(label("Property captures", 16, color(R.color.gw_ink), true));
        SimpleDateFormat df = new SimpleDateFormat("MMM d, h:mm a", Locale.US);
        int shown = 0;
        for (JSONObject c : captures.list) {
            if (shown++ >= 6) break;
            LinearLayout box = innerBox();
            box.addView(label(captureTitle(c), 15, color(R.color.gw_ink), true));
            String id = c.optString("id");
            box.addView(label(FieldPropertyCaptures.statusLine(c, id.equals(captures.activeId),
                    df.format(new Date(c.optLong("created")))), 12, color(R.color.gw_muted), false));
            box.setOnClickListener(v -> {
                captures.openId = id;
                captures.notice = "";
                captureNote = "";
                go(Page.CAPTURE);
            });
            box.setContentDescription("Open property capture " + captureTitle(c));
            card.addView(box);
        }
        root.addView(card);
    }

    private void startPropertyCapture(JSONObject candidate) {
        if (captures.running()) {
            captures.openId = captures.activeId;
            go(Page.CAPTURE);
            return;
        }
        if (captureKeyPending) return;
        if (!online) {
            setBanner("A property capture needs a connection.", true);
            return;
        }
        JSONArray pt = candidate.optJSONArray("point");
        String address = candidate.optString("label");
        String source = candidate.isNull("gps") ? "Field address search" : "Phone GPS";
        if (FieldCrm.cloudUserId(this) == null) {
            // Without a sign-in there's no Google key, so the capture skips Google's 3D views and Street View.
            launchCapture(address, lat(pt), lon(pt), source, null);
            return;
        }
        // The Google Maps key comes from Landscape Logics for this one capture, after it checks the sign-in.
        captureKeyPending = true;
        busyText = "Getting Google access…";
        render();
        FieldFunctions.mapsKey().addOnCompleteListener(this, task -> {
            captureKeyPending = false;
            busyText = "";
            if (isFinishing()) return;
            if (!task.isSuccessful()) {
                setBanner(FieldNoteSummary.errorMessage(task.getException(), "Property capture",
                        "Couldn’t get Google access, so this capture skips Google’s 3D views and Street View."), true);
            }
            launchCapture(address, lat(pt), lon(pt), source, task.isSuccessful() ? task.getResult() : null);
        });
    }

    private void launchCapture(String address, double lat, double lon, String source, String key) {
        leaveAddressSetup();
        captureSetup = false;
        captureNote = "";
        captures.notice = "";
        captures.start(address, lat, lon, source, key, appVersion());
        page = Page.CAPTURE;
        bannerText = "";
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        render();
    }

    private void renderCapture(LinearLayout root) {
        JSONObject c = captures.open();
        boolean active = c != null && c.optString("id").equals(captures.activeId);
        if (!captures.running()) getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

        LinearLayout top = row();
        Button back = styledButton("← My visits", Color.TRANSPARENT, color(R.color.gw_ink));
        back.setEnabled(!active);
        back.setOnClickListener(v -> go(Page.VISITS));
        back.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        top.addView(back);
        if (c != null) top.addView(pill(active ? "Capturing" : captureBadge(c)));
        root.addView(top);

        if (c == null) {
            root.addView(label("This capture is no longer on this phone.", 14, color(R.color.gw_muted), false));
            return;
        }
        TextView title = label(captureTitle(c), 22, color(R.color.gw_ink), true);
        title.setPadding(0, dp(4), 0, dp(4));
        root.addView(title);
        if (!captures.notice.isEmpty()) root.addView(label(captures.notice, 13, color(R.color.gw_warning_ink), false));
        if (active) renderCaptureProgress(root);
        else {
            renderCaptureSummary(root, c);
            renderCapturePhotos(root, c);
        }
    }

    private String captureBadge(JSONObject c) {
        switch (c.optString("status")) {
            case "finished": return "complete".equals(c.optString("cloudStatus")) ? "Saved to account" : "Captured";
            case "cancelled": return "Stopped";
            default: return "Didn’t finish";
        }
    }

    /** The live view and the same stages as Studio's capture dialog. */
    private void renderCaptureProgress(LinearLayout root) {
        WebView web = captures.engine();
        ViewParent parent = web.getParent();
        if (parent instanceof ViewGroup) ((ViewGroup) parent).removeView(web);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(220));
        lp.topMargin = dp(8);
        root.addView(web, lp);

        JSONObject p = captures.progress == null ? new JSONObject() : captures.progress;
        LinearLayout card = cardView();
        addTopMargin(card, 10);
        LinearLayout head = row();
        TextView pct = label(Math.round(p.optDouble("percent", 0)) + "%", 20, color(R.color.gw_ink), true);
        pct.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        head.addView(pct);
        head.addView(label(p.optInt("images") + " images · " + elapsed(p.optDouble("elapsedMs", 0)), 12, color(R.color.gw_muted), false));
        card.addView(head);
        ProgressBar bar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        bar.setMax(100);
        bar.setProgress((int) Math.max(0, Math.min(100, Math.round(p.optDouble("percent", 0)))));
        addTopMargin(bar, 6);
        card.addView(bar);
        TextView message = label(p.optString("message", "Starting…"), 13, color(R.color.gw_ink), false);
        message.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        addTopMargin(message, 6);
        card.addView(message);
        String background = p.optString("background", "");
        if (!background.isEmpty() && !background.equals("null")) card.addView(label(background, 12, color(R.color.gw_muted), false));
        JSONArray stages = p.optJSONArray("stages");
        for (int i = 0; stages != null && i < stages.length(); i++) {
            JSONObject stage = stages.optJSONObject(i);
            if (stage == null) continue;
            String state = stage.optString("state");
            String mark = "done".equals(state) ? "✓" : "active".equals(state) ? "●" : "skipped".equals(state) ? "–" : "○";
            boolean dim = "pending".equals(state) || "skipped".equals(state);
            TextView line = label(mark + "  " + stage.optString("label"), 14, dim ? color(R.color.gw_muted) : color(R.color.gw_ink), true);
            addTopMargin(line, 8);
            card.addView(line);
            String detail = stage.optString("detail", "");
            if (!detail.isEmpty() && !detail.equals("null")) {
                TextView d = label(detail, 12, color(R.color.gw_muted), false);
                d.setPadding(dp(22), 0, 0, 0);
                card.addView(d);
            }
        }
        Button stop = styledButton("Stop capture", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        addTopMargin(stop, 12);
        stop.setOnClickListener(v -> captures.cancel());
        card.addView(stop);
        card.addView(label("Keep Field open on this screen until the capture finishes.", 12, color(R.color.gw_muted), false));
        root.addView(card);
    }

    private static String elapsed(double ms) {
        long s = Math.round(ms / 1000);
        return s >= 60 ? (s / 60) + " min " + (s % 60) + " s" : s + " s";
    }

    private void renderCaptureSummary(LinearLayout root, JSONObject c) {
        String id = c.optString("id");
        LinearLayout card = cardView();
        addTopMargin(card, 8);
        SimpleDateFormat df = new SimpleDateFormat("MMM d, h:mm a", Locale.US);
        card.addView(label(FieldPropertyCaptures.statusLine(c, false, df.format(new Date(c.optLong("created")))), 12, color(R.color.gw_muted), false));
        String error = c.optString("error", "");
        if (!error.isEmpty() && !error.equals("null")) card.addView(label(error, 13, color(R.color.gw_warning_ink), false));
        JSONObject health = c.optJSONObject("health");
        if (health != null) {
            TextView h = label(health.optString("title"), 14, color(R.color.gw_ink), true);
            addTopMargin(h, 6);
            card.addView(h);
            JSONArray lines = health.optJSONArray("lines");
            for (int i = 0; lines != null && i < Math.min(4, lines.length()); i++) {
                card.addView(label(lines.optString(i), 12, color(R.color.gw_muted), false));
            }
        }
        if ("finished".equals(c.optString("status"))) {
            TextView cloud;
            if (captures.syncing.contains(id)) {
                cloud = label("Saving to your account…", 13, color(R.color.gw_muted), false);
            } else if (FieldCrm.cloudUserId(this) == null) {
                cloud = label("Sign in under Settings to save this capture to your account, where Studio shows it on the property.", 13, color(R.color.gw_muted), false);
            } else if ("complete".equals(c.optString("cloudStatus"))) {
                cloud = label("Saved to your account. Studio shows it under Capture data on any project at this address.", 13, color(R.color.gw_muted), false);
            } else {
                String cloudError = c.optString("cloudError", "");
                cloud = label(cloudError.isEmpty() || cloudError.equals("null") ? "Not saved to your account yet." : cloudError, 13, color(R.color.gw_warning_ink), false);
                Button save = styledButton("Save to my account", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
                addTopMargin(save, 8);
                save.setEnabled(online);
                save.setOnClickListener(v -> captures.saveToAccount(id));
                addTopMargin(cloud, 8);
                card.addView(cloud);
                card.addView(save);
                cloud = null;
            }
            if (cloud != null) {
                addTopMargin(cloud, 8);
                card.addView(cloud);
            }
        }
        LinearLayout actions = row();
        addTopMargin(actions, 8);
        File context = captures.file(id, "context.md");
        if (context.exists()) {
            Button share = styledButton("Share context.md", Color.TRANSPARENT, color(R.color.gw_secondary_ink));
            share.setOnClickListener(v -> shareCaptureFile(context));
            actions.addView(share);
        }
        View spacer = new View(this);
        spacer.setLayoutParams(new LinearLayout.LayoutParams(0, 1, 1f));
        actions.addView(spacer);
        Button remove = styledButton("Remove from phone", Color.TRANSPARENT, color(R.color.gw_warning_ink));
        remove.setOnClickListener(v -> new AlertDialog.Builder(this)
                .setTitle("Remove this capture from the phone?")
                .setMessage("complete".equals(c.optString("cloudStatus"))
                        ? "The copy in your account stays; delete it from Studio’s Capture data."
                        : "It hasn’t been saved to your account, so it will be gone.")
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Remove", (d, w) -> {
                    captures.remove(id);
                    go(Page.VISITS);
                })
                .show());
        actions.addView(remove);
        card.addView(actions);
        root.addView(card);
    }

    private void shareCaptureFile(File file) {
        try {
            Uri uri = FileProvider.getUriForFile(this, getPackageName() + ".fileprovider", file);
            Intent send = new Intent(Intent.ACTION_SEND);
            send.setType("text/markdown");
            send.putExtra(Intent.EXTRA_STREAM, uri);
            send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            startActivity(Intent.createChooser(send, "Share context.md"));
        } catch (Exception e) {
            setBanner("Couldn’t share the file: " + e.getMessage(), true);
        }
    }

    private void renderCapturePhotos(LinearLayout root, JSONObject c) {
        String id = c.optString("id");
        LinearLayout card = cardView();
        addTopMargin(card, 10);
        card.addView(label("On-site photos", 16, color(R.color.gw_ink), true));
        if ("finished".equals(c.optString("status"))) {
            card.addView(label("Photos of the yard as it is today. Each keeps its GPS location, compass heading and time, and the AI is told to trust them over the map sources.", 12, color(R.color.gw_muted), false));
            EditText note = input("Note for the next photo (optional)", captureNote, InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
            note.setSingleLine(true);
            note.addTextChangedListener(new TextWatcher() {
                @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
                @Override public void onTextChanged(CharSequence s, int start, int before, int count) { captureNote = s.toString(); }
                @Override public void afterTextChanged(Editable s) {}
            });
            addTopMargin(note, 8);
            card.addView(note);
            Button take = styledButton("Take on-site photo", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
            addTopMargin(take, 8);
            take.setOnClickListener(v -> openCaptureCamera(c));
            card.addView(take);
        } else {
            card.addView(label("On-site photos can be added once a capture finishes.", 12, color(R.color.gw_muted), false));
        }
        JSONArray photos = c.optJSONArray("onsite");
        SimpleDateFormat tf = new SimpleDateFormat("h:mm a", Locale.US);
        for (int i = photos == null ? -1 : photos.length() - 1; i >= 0; i--) {
            JSONObject photo = photos.optJSONObject(i);
            if (photo == null) continue;
            String path = photo.optString("file");
            LinearLayout line = row();
            addTopMargin(line, 8);
            ImageView thumb = new ImageView(this);
            thumb.setScaleType(ImageView.ScaleType.CENTER_CROP);
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inSampleSize = 8;
            Bitmap bmp = BitmapFactory.decodeFile(captures.file(id, path).getAbsolutePath(), opts);
            if (bmp != null) thumb.setImageBitmap(bmp);
            thumb.setBackground(rounded(color(R.color.gw_secondary_bg), 6));
            thumb.setLayoutParams(new LinearLayout.LayoutParams(dp(64), dp(48)));
            line.addView(thumb);
            LinearLayout text = new LinearLayout(this);
            text.setOrientation(LinearLayout.VERTICAL);
            text.setPadding(dp(10), 0, dp(6), 0);
            text.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
            String heading = photo.isNull("heading") ? "" : " facing " + compassPoint(photo.optDouble("heading"));
            text.addView(label("Photo" + heading, 13, color(R.color.gw_ink), true));
            List<String> detail = new ArrayList<>();
            detail.add(tf.format(new Date(photo.optLong("created"))));
            JSONObject fix = photo.optJSONObject("fix");
            detail.add(fix == null ? "No GPS fix" : "GPS ±" + Math.round(fix.optDouble("accuracy")) + " m");
            String n = photo.optString("note", "");
            if (!n.isEmpty() && !n.equals("null")) detail.add(n);
            text.addView(label(String.join(" · ", detail), 12, color(R.color.gw_muted), false));
            line.addView(text);
            Button remove = styledButton("Remove", Color.TRANSPARENT, color(R.color.gw_muted));
            remove.setContentDescription("Remove photo");
            remove.setOnClickListener(v -> captures.removeOnsitePhoto(id, path));
            line.addView(remove);
            card.addView(line);
        }
        root.addView(card);
    }

    private static String compassPoint(double heading) {
        String[] names = {"N", "NE", "E", "SE", "S", "SW", "W", "NW"};
        int i = (int) Math.round((((heading % 360) + 360) % 360) / 45.0) % 8;
        return names[i];
    }

    private void openCaptureCamera(JSONObject c) {
        String id = c.optString("id");
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            permissionLauncher.launch(new String[]{Manifest.permission.CAMERA});
            setBanner("Grant camera permission to take on-site photos.", true);
            return;
        }
        File outFile = captures.newOnsitePhotoFile(id, null);
        if (outFile == null) return;
        try {
            String note = captureNote;
            CameraCaptureDialog dialog = new CameraCaptureDialog(this, this, captureTitle(c), latestLocation, outFile,
                    new CameraCaptureDialog.Listener() {
                        @Override
                        public void onCaptured(File photoFile, JSONObject pose) {
                            captureNote = "";
                            captures.addOnsitePhoto(id, photoFile, currentFixJson(), pose, note);
                        }
                        @Override
                        public void onAttachRequested() {
                            setBanner("On-site photos are taken with the camera so each one has its location and heading.", false);
                        }
                    });
            cameraCaptureDialog = dialog;
            dialog.setOnDismissListener(ignored -> {
                if (cameraCaptureDialog == dialog) cameraCaptureDialog = null;
            });
            dialog.show();
        } catch (Exception e) {
            setBanner(e.getMessage(), true);
        }
    }

    private void startVisitFromCandidate(JSONObject candidate) {
        try {
            JSONObject visit = visit(candidate.optString("label"), candidate.optJSONArray("point"), candidate.optJSONObject("parcel"));
            String owner = FieldCrm.cloudUserId(this);
            data.addVisit(visit, owner);
            openVisit(visit);
            if (owner != null) triggerCloudSync();
        } catch (Exception e) {
            setBanner(e.getMessage(), true);
        }
    }

    private void openCameraForCurrentVisit(JSONObject checkpointStop) {
        JSONObject visit = currentVisit();
        if (visit == null) return;
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            permissionLauncher.launch(new String[]{Manifest.permission.CAMERA});
            setBanner("Grant camera permission to capture field photos.", true);
            if (walkId != null) walkCameraClosed(visit);
            return;
        }
        try {
            String photoId = uuid();
            String rel = "photos/" + photoId + ".jpg";
            File outFile = data.media(visit.optString("id"), rel);
            String title = checkpointStop != null ? checkpointStop.optString("title") : visit.optString("title");
            CameraCaptureDialog dialog = new CameraCaptureDialog(this, this, title, latestLocation, outFile,
                    new CameraCaptureDialog.Listener() {
                        @Override
                        public void onCaptured(File photoFile, JSONObject pose) {
                            recordSavedPhoto(visit, photoId, rel, currentFixJson(), pose,
                                    checkpointStop == null ? null : checkpointStop.optString("id"));
                            if (walkId != null) walkSavedPhoto(visit, photoId);
                        }
                        @Override
                        public void onAttachRequested() {
                            imagePicker.launch("image/*");
                        }
                    });
            cameraCaptureDialog = dialog;
            dialog.setOnDismissListener(ignored -> {
                if (cameraCaptureDialog == dialog) cameraCaptureDialog = null;
                if (walkId != null) walkCameraClosed(visit);
            });
            dialog.show();
        } catch (Exception e) {
            setBanner(e.getMessage(), true);
            if (walkId != null) walkCameraClosed(visit);
        }
    }

    // ---- Walk and talk

    private void renderWalkBar(LinearLayout root, JSONObject visit) {
        LinearLayout bar = cardView();
        addTopMargin(bar, 10);
        bar.addView(label("● Walk and talk", 17, color(R.color.gw_danger_ink), true));
        bar.addView(label("Listening. Talk about what you see, then take the photo: what you said goes with it."
                + (walkPhotos > 0 ? " " + walkPhotos + " photo" + (walkPhotos == 1 ? "" : "s") + " so far." : ""), 13, color(R.color.gw_muted), false));
        LinearLayout acts = row();
        addTopMargin(acts, 8);
        Button photo = styledButton("Take photo", color(R.color.gw_primary_bg), color(R.color.gw_primary_ink));
        photo.setEnabled(cameraCaptureDialog == null);
        photo.setOnClickListener(v -> {
            walkPendingId = null;
            String[] stopped = stopWalkStretch(visit);
            if (stopped != null) { walkPendingId = stopped[0]; walkPendingZoneId = stopped[1]; }
            openCameraForCurrentVisit(null);
        });
        acts.addView(photo);
        Button end = styledButton("End walk", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
        addLeftMargin(end, 8);
        end.setOnClickListener(v -> endWalk(visit));
        acts.addView(end);
        bar.addView(acts);
        root.addView(bar);
    }

    private void startWalk(JSONObject visit) {
        if (!canUseVisit(visit) || walkId != null || recording) return;
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            permissionLauncher.launch(new String[]{Manifest.permission.RECORD_AUDIO});
            setBanner("Grant microphone permission to walk and talk.", true);
            return;
        }
        walkId = uuid();
        walkPhotos = 0;
        walkPendingId = null;
        if (startWalkStretch(visit)) setBanner("Walk and talk started. Talk about what you see, then take the photo.", false);
        render();
    }

    private boolean startWalkStretch(JSONObject visit) {
        if (walkId == null || walkRecorder != null) return walkRecorder != null;
        String id = uuid();
        try {
            File out = data.media(visit.optString("id"), "memos/" + id + ".m4a");
            MediaRecorder r = Build.VERSION.SDK_INT >= 31 ? new MediaRecorder(this) : new MediaRecorder();
            r.setAudioSource(MediaRecorder.AudioSource.MIC);
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4);
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC);
            r.setAudioSamplingRate(16000);
            r.setAudioChannels(1);
            r.setOutputFile(out.getAbsolutePath());
            r.prepare();
            r.start();
            walkRecorder = r;
            walkStretchId = id;
            walkStretchZoneId = selectedZoneId;
            walkStretchStarted = System.currentTimeMillis();
            return true;
        } catch (Exception e) {
            releaseWalkRecorder();
            walkId = null;
            setBanner("Microphone error: " + e.getMessage(), true);
            return false;
        }
    }

    /** Stops the stretch being recorded; returns {noteId, zoneId}, or null when it was too short to keep. */
    private String[] stopWalkStretch(JSONObject visit) {
        if (walkRecorder == null) return null;
        boolean longEnough = System.currentTimeMillis() - walkStretchStarted >= WALK_MIN_STRETCH_MS;
        boolean stopped = true;
        try { walkRecorder.stop(); } catch (Exception e) { stopped = false; }
        try { walkRecorder.release(); } catch (Exception ignored) {}
        walkRecorder = null;
        String id = walkStretchId;
        walkStretchId = null;
        if (!longEnough || !stopped) {
            try { data.media(visit.optString("id"), "memos/" + id + ".m4a").delete(); } catch (Exception ignored) {}
            return null;
        }
        return new String[]{id, walkStretchZoneId};
    }

    private void releaseWalkRecorder() {
        if (walkRecorder == null) return;
        try { walkRecorder.stop(); } catch (Exception ignored) {}
        try { walkRecorder.release(); } catch (Exception ignored) {}
        walkRecorder = null;
        walkStretchId = null;
    }

    private void saveWalkNote(JSONObject visit, String walk, String noteId, String zoneId, String photoId) {
        if (!canUseVisit(visit)) return;
        String rel = "memos/" + noteId + ".m4a";
        items(visit, "notes").put(obj(
                "id", noteId,
                "zoneId", zoneId,
                "created", System.currentTimeMillis(),
                "text", "",
                "file", rel,
                "transcription", "recorded",
                "walkId", walk,
                "photoId", photoId
        ));
        try { editVisit(visit); } catch (Exception e) { setBanner("Could not save walk note: " + e.getMessage(), true); return; }
        String visitId = visit.optString("id");
        walkSpeech.execute(() -> {
            String text;
            try { text = FieldSpeech.transcribeFile(this, data.media(visitId, rel)); } catch (Exception e) { return; }
            if (text == null || text.isEmpty()) return;
            ui.post(() -> {
                if (!canUseVisit(visit)) return;
                JSONObject n = find(items(visit, "notes"), noteId);
                if (n != null && n.optString("text", "").isEmpty()) {
                    set(n, "text", text);
                    set(n, "transcription", "transcribed");
                    try { editVisit(visit); } catch (Exception ignored) {}
                    render();
                }
            });
        });
    }

    private void walkSavedPhoto(JSONObject visit, String photoId) {
        walkPhotos++;
        if (walkPendingId == null) return;
        JSONObject photo = find(items(visit, "photos"), photoId);
        String zone = photo != null && !photo.isNull("zoneId") ? photo.optString("zoneId", walkPendingZoneId) : walkPendingZoneId;
        String id = walkPendingId;
        walkPendingId = null;
        saveWalkNote(visit, walkId, id, zone, photoId);
    }

    private void walkCameraClosed(JSONObject visit) {
        if (walkId == null) return;
        if (walkPendingId != null) {
            String id = walkPendingId;
            walkPendingId = null;
            saveWalkNote(visit, walkId, id, walkPendingZoneId, null);
        }
        startWalkStretch(visit);
        render();
    }

    private void endWalk(JSONObject visit) {
        if (walkId == null) return;
        String walk = walkId;
        if (walkPendingId != null) { saveWalkNote(visit, walk, walkPendingId, walkPendingZoneId, null); walkPendingId = null; }
        String[] last = stopWalkStretch(visit);
        if (last != null) saveWalkNote(visit, walk, last[0], last[1], null);
        walkId = null;
        setBanner("Walk saved to Notes. Transcripts finish on the phone.", false);
        render();
    }

    /** What was said for a photo during walks (null when nothing; "" when not transcribed yet). */
    private String walkWords(JSONObject visit, String photoId) {
        JSONArray notes = items(visit, "notes");
        List<JSONObject> said = new ArrayList<>();
        for (int i = 0; i < notes.length(); i++) {
            JSONObject n = notes.optJSONObject(i);
            if (n == null || n.isNull("walkId") || n.optString("walkId", "").isEmpty()) continue;
            if (!photoId.equals(n.optString("photoId", ""))) continue;
            said.add(n);
        }
        if (said.isEmpty()) return null;
        said.sort((a, b) -> Long.compare(a.optLong("created"), b.optLong("created")));
        StringBuilder text = new StringBuilder();
        for (JSONObject n : said) {
            String t = n.optString("text", "").trim();
            if (t.isEmpty()) continue;
            if (text.length() > 0) text.append(' ');
            text.append(t);
        }
        return text.toString();
    }

    private void attachPickedImage(Uri uri) {
        JSONObject visit = currentVisit();
        if (visit == null) return;
        try (InputStream in = getContentResolver().openInputStream(uri)) {
            if (in == null) return;
            String photoId = uuid();
            String rel = "photos/" + photoId + ".jpg";
            File out = data.media(visit.optString("id"), rel);
            try (FileOutputStream fos = new FileOutputStream(out)) {
                copy(in, fos);
            }
            recordSavedPhoto(visit, photoId, rel, null, obj("heading", NULL, "lookDown", NULL, "reference", NULL), null);
        } catch (Exception e) {
            setBanner("Could not attach image: " + e.getMessage(), true);
        }
    }

    private void recordSavedPhoto(JSONObject visit, String photoId, String rel,
                                  JSONObject fix, JSONObject pose, String checkpointId) {
        if (!canUseVisit(visit)) return;
        boolean gpsReliable = fix != null && fix.optDouble("accuracy", 999) <= 25.0;
        JSONObject parcel = visit.optJSONObject("parcel");
        boolean gpsInParcel = gpsReliable && parcel != null && inParcel(parcel, fix.optJSONArray("point"));
        JSONObject hitZone = gpsReliable ? zoneAt(visit, fix.optJSONArray("point"), 0) : null;
        String zoneId = hitZone != null ? hitZone.optString("id") : selectedZoneId;

        JSONObject photo = obj(
                "id", photoId,
                "file", rel,
                "created", System.currentTimeMillis(),
                "fix", fix,
                "zoneId", zoneId,
                "parcelId", parcel == null ? NULL : parcel.optString("id"),
                "parcelMatch", gpsInParcel ? "gps" : (parcel != null ? "visit" : NULL),
                "checkpointId", checkpointId,
                "heading", pose == null ? NULL : pose.opt("heading"),
                "lookDown", pose == null ? NULL : pose.opt("lookDown"),
                "reference", pose == null ? NULL : pose.opt("reference")
        );
        items(visit, "photos").put(photo);
        try {
            editVisit(visit);
            setBanner("Photo saved to visit.", false);
        } catch (Exception e) {
            setBanner(e.getMessage(), true);
        }
    }

    private void saveTextNote(JSONObject visit, String text) {
        if (!canUseVisit(visit)) return;
        JSONArray notes = items(visit, "notes");
        if (editingNoteId != null) {
            JSONObject existing = find(notes, editingNoteId);
            if (existing != null) set(existing, "text", text);
        } else {
            notes.put(obj("id", uuid(), "zoneId", selectedZoneId, "created", System.currentTimeMillis(), "text", text));
        }
        editingNoteId = null;
        noteDraftText = "";
        try {
            editVisit(visit);
            setBanner("Note saved.", false);
        } catch (Exception e) {
            setBanner(e.getMessage(), true);
        }
    }

    private void toggleMemoRecording(JSONObject visit) {
        if (!canUseVisit(visit) || walkId != null) return;
        if (recording) {
            stopMemoRecording(visit);
            return;
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            permissionLauncher.launch(new String[]{Manifest.permission.RECORD_AUDIO});
            setBanner("Grant microphone permission to record voice memos.", true);
            return;
        }
        try {
            activeMemoId = uuid();
            activeMemoZoneId = selectedZoneId;
            activeMemoFile = data.media(visit.optString("id"), "memos/" + activeMemoId + ".m4a");
            recorder = Build.VERSION.SDK_INT >= 31 ? new MediaRecorder(this) : new MediaRecorder();
            recorder.setAudioSource(MediaRecorder.AudioSource.MIC);
            recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4);
            recorder.setAudioEncoder(MediaRecorder.AudioEncoder.AAC);
            recorder.setAudioSamplingRate(16000);
            recorder.setAudioChannels(1);
            recorder.setOutputFile(activeMemoFile.getAbsolutePath());
            recorder.prepare();
            recorder.start();
            recording = true;
            render();
        } catch (Exception e) {
            recording = false;
            setBanner("Microphone error: " + e.getMessage(), true);
        }
    }

    private void stopMemoRecording(JSONObject visit) {
        recording = false;
        try {
            if (recorder != null) {
                recorder.stop();
                recorder.release();
                recorder = null;
            }
            if (!canUseVisit(visit)) return;
            String rel = "memos/" + activeMemoId + ".m4a";
            JSONObject note = obj(
                    "id", activeMemoId,
                    "zoneId", activeMemoZoneId,
                    "created", System.currentTimeMillis(),
                    "text", "",
                    "file", rel,
                    "transcription", "recorded"
            );
            items(visit, "notes").put(note);
            editVisit(visit);
            render();
            transcribeNote(visit, activeMemoId, rel);
        } catch (Exception e) {
            setBanner("Could not save voice memo: " + e.getMessage(), true);
        }
    }

    private void transcribeNote(JSONObject visit, String noteId, String rel) {
        busyText = "Transcribing offline with bundled English model…";
        render();
        bg.execute(() -> {
            try {
                File f = data.media(visit.optString("id"), rel);
                String text = FieldSpeech.transcribeFile(this, f);
                ui.post(() -> {
                    busyText = "";
                    if (!canUseVisit(visit)) return;
                    if (text.isEmpty()) {
                        setBanner("No speech detected. The recording is saved and you can edit the transcript.", false);
                        return;
                    }
                    JSONObject n = find(items(visit, "notes"), noteId);
                    if (n != null && n.optString("text", "").isEmpty()) {
                        set(n, "text", text);
                        set(n, "transcription", "transcribed");
                        try { editVisit(visit); } catch (Exception ignored) {}
                    }
                    setBanner("English transcript saved.", false);
                });
            } catch (Exception e) {
                ui.post(() -> { busyText = ""; setBanner("Transcription failed: " + e.getMessage(), true); });
            }
        });
    }

    private void playMemo(String visitId, String rel) {
        JSONObject visit = currentVisit();
        if (visit == null || !visitId.equals(visit.optString("id"))) return;
        stopAudioPlayer();
        try {
            File f = data.media(visitId, rel);
            audioPlayer = new MediaPlayer();
            audioPlayer.setDataSource(f.getAbsolutePath());
            audioPlayer.prepare();
            audioPlayer.start();
        } catch (Exception e) {
            setBanner("Could not play memo: " + e.getMessage(), true);
        }
    }

    private void stopAudioPlayer() {
        if (audioPlayer != null) {
            try { audioPlayer.stop(); } catch (Exception ignored) {}
            try { audioPlayer.release(); } catch (Exception ignored) {}
            audioPlayer = null;
        }
    }

    private boolean hasTask(JSONObject visit, String zoneId, String tag) {
        JSONArray tasks = items(visit, "tasks");
        for (int i = 0; i < tasks.length(); i++) {
            JSONObject t = tasks.optJSONObject(i);
            String tz = t.isNull("zoneId") ? null : t.optString("zoneId", null);
            if (Objects.equals(tz, zoneId) && tag.equals(t.optString("tag"))) return true;
        }
        return false;
    }

    private void toggleTask(JSONObject visit, String zoneId, String tag) {
        if (!canUseVisit(visit)) return;
        JSONArray tasks = items(visit, "tasks");
        JSONArray next = arr();
        boolean removed = false;
        for (int i = 0; i < tasks.length(); i++) {
            JSONObject t = tasks.optJSONObject(i);
            String tz = t.isNull("zoneId") ? null : t.optString("zoneId", null);
            if (Objects.equals(tz, zoneId) && tag.equals(t.optString("tag"))) {
                removed = true;
            } else {
                next.put(t);
            }
        }
        if (!removed) next.put(obj("zoneId", zoneId, "tag", tag, "done", false));
        set(visit, "tasks", next);
        try {
            editVisit(visit);
            render();
        } catch (Exception e) {
            setBanner(e.getMessage(), true);
        }
    }

    private void downloadCurrentPack(JSONObject visit) {
        if (!canUseVisit(visit)) return;
        busyText = "Preparing offline job pack…";
        render();
        bg.execute(() -> {
            try {
                if (visit.optJSONObject("parcel") == null) {
                    if (!canUseVisit(visit)) return;
                    JSONArray target = items(visit, "target");
                    List<JSONObject> matches = FieldGis.parcelsAt(lon(target), lat(target));
                    if (matches.size() == 1) {
                        set(visit, "parcel", matches.get(0));
                        String addr = matches.get(0).optJSONObject("record").optString("address", "");
                        if (!addr.isEmpty()) set(visit, "title", addr);
                        editVisit(visit);
                    }
                }
                JSONObject saved = FieldGis.downloadPack(data, visit, activePack, msg -> ui.post(() -> {
                    busyText = msg;
                    render();
                }));
                if (!canUseVisit(visit)) return;
                data.savePack(visit.optString("id"), saved);
                editVisit(visit);
                ui.post(() -> {
                    busyText = "";
                    if (!canUseVisit(visit)) return;
                    activePack = saved;
                    setBanner(saved.optLong("savedAt", 0) > 0
                            ? "The job pack is ready for offline use."
                            : "Part of the pack was saved. Retry when connected for missing layers.", false);
                });
            } catch (Exception e) {
                ui.post(() -> { busyText = ""; setBanner("Job pack failed: " + e.getMessage(), true); });
            }
        });
    }

    // MARK: 3D views (Field3DViews)

    private void renderViews3DCard(LinearLayout root, JSONObject visit) {
        LinearLayout card = cardView();
        card.addView(label("3D views", 17, color(R.color.gw_ink), true));
        card.addView(label("Before you leave, take Google’s 3D views of the property for the design: the lot and its trees first, then the yard from above, then the house. They go into the visit ZIP.",
                13, color(R.color.gw_muted), false));
        JSONObject googleSet = null;
        JSONArray sets = items(visit, "views3d");
        for (int i = 0; i < sets.length(); i++) {
            JSONObject set = sets.optJSONObject(i);
            if (set != null && Field3DViews.GOOGLE_SOURCE.equals(set.optString("source"))) googleSet = set;
        }
        card.addView(packRow("Google 3D (photorealistic)", googleSet == null ? "Not taken" : items(googleSet, "views").length() + " views"));

        if (google3D != null && visit.optString("id").equals(google3DVisitId)) {
            ViewParent parent = google3D.web.getParent();
            if (parent instanceof ViewGroup) ((ViewGroup) parent).removeView(google3D.web);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(280));
            lp.topMargin = dp(8);
            card.addView(google3D.web, lp);
            card.addView(label(views3DStatus, 13, color(R.color.gw_ink), false));
            Button stop = styledButton("Stop", color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            addTopMargin(stop, 8);
            stop.setOnClickListener(v -> {
                views3DCancelled = true;
                views3DStatus = "Stopping…";
                google3D.cancel();
                render();
            });
            card.addView(stop);
        } else {
            boolean signedIn = FieldCrm.cloudUserId(this) != null;
            Button take = styledButton(signedIn ? "Take Google 3D views" : "Google 3D: sign in with Google in Field settings",
                    color(R.color.gw_secondary_bg), color(R.color.gw_secondary_ink));
            addTopMargin(take, 10);
            take.setEnabled(!signedIn || (online && busyText.isEmpty() && google3D == null && !views3DKeyPending
                    && !visit.optBoolean("practice")));
            take.setOnClickListener(v -> {
                if (!signedIn) go(Page.SETTINGS);
                else takeGoogle3DViews(visit);
            });
            card.addView(take);
            if (views3DKeyPending) card.addView(label(views3DStatus, 12, color(R.color.gw_muted), false));
            else if (!online) card.addView(label("3D views need a connection.", 12, color(R.color.gw_muted), false));
            else if (visit.optBoolean("practice")) card.addView(label("Practice visits use a fictional property, so there are no 3D views.", 12, color(R.color.gw_muted), false));
        }
        root.addView(card);
    }

    private void takeGoogle3DViews(JSONObject visit) {
        if (!canUseVisit(visit)) return;
        if (google3D != null) return;
        if (!Field3DViews.pageBundled(this)) {
            setBanner("This build of Field doesn’t include the Google 3D views page. Build it with npm run build:native.", true);
            return;
        }
        if (views3DKeyPending) return;
        // Landscape Logics hands out the Google Maps key for this one capture after checking the sign-in; it is kept in
        // memory only.
        views3DKeyPending = true;
        views3DStatus = "Getting Google access…";
        render();
        FieldFunctions.mapsKey().addOnCompleteListener(this, task -> {
            views3DKeyPending = false;
            views3DStatus = "";
            if (!canUseVisit(visit)) return;
            if (!task.isSuccessful()) {
                setBanner(FieldNoteSummary.errorMessage(task.getException(), "Google 3D views",
                        "Couldn’t get Google access. Check your connection and try again."), true);
                render();
                return;
            }
            startGoogle3DViews(visit, task.getResult());
        });
    }

    private void startGoogle3DViews(JSONObject visit, String mapsKey) {
        if (!canUseVisit(visit) || google3D != null || isFinishing()) return;
        views3DTaken.clear();
        views3DCancelled = false;
        views3DStatus = "Starting…";
        google3DVisitId = visit.optString("id");
        // A capture takes a few minutes; keep the screen on so the phone doesn't pause it.
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        google3D = new Field3DViews.GoogleCapture(this, Field3DViews.request(mapsKey, visit, activePack), new Field3DViews.Listener() {
            @Override public void status(String message) {
                views3DStatus = message;
                render();
            }
            @Override public void shot(JSONObject view, byte[] jpeg) {
                views3DTaken.add(new Object[]{view, jpeg});
            }
            @Override public void done(JSONObject message) {
                finishGoogle3DViews(visit, message);
            }
        });
        render();
    }

    private void finishGoogle3DViews(JSONObject visit, JSONObject message) {
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        Field3DViews.GoogleCapture capture = google3D;
        google3D = null;
        google3DVisitId = null;
        views3DStatus = "";
        if (capture != null) {
            ViewParent parent = capture.web.getParent();
            if (parent instanceof ViewGroup) ((ViewGroup) parent).removeView(capture.web);
            capture.destroy();
        }
        List<Object[]> taken = new ArrayList<>(views3DTaken);
        views3DTaken.clear();
        if (!canUseVisit(visit)) return;
        if (views3DCancelled || message.optBoolean("cancelled")) {
            setBanner("3D views stopped; nothing was changed.", false);
            render();
            return;
        }
        String error = message.optString("error", "");
        if (taken.isEmpty()) {
            setBanner(error.isEmpty() ? "No 3D views were taken." : error, true);
            render();
            return;
        }
        String visitId = visit.optString("id");
        bg.execute(() -> {
            try {
                JSONArray views = arr();
                for (Object[] t : taken) {
                    JSONObject view = (JSONObject) t[0];
                    File f = data.media(visitId, view.optString("file"));
                    try (FileOutputStream out = new FileOutputStream(f)) { out.write((byte[]) t[1]); }
                    views.put(view);
                }
                JSONArray notes = items(message, "notes");
                if (!error.isEmpty()) notes.put(error);
                List<String> stale = Field3DViews.replaceSet(visit, Field3DViews.GOOGLE_SOURCE, views, items(message, "sources"), notes);
                for (String rel : stale) {
                    try { data.media(visitId, rel).delete(); } catch (IOException ignored) {}
                }
                editVisit(visit);
                ui.post(() -> {
                    setBanner(taken.size() + " Google 3D views saved to the visit.", false);
                    render();
                });
            } catch (Exception e) {
                ui.post(() -> setBanner("Could not save the 3D views: " + e.getMessage(), true));
            }
        });
    }

    private void exportAndShareZip(JSONObject visit) {
        exportAndShareZip(visit, activePack, false);
    }

    private void exportLocalLegacyZip(JSONObject visit) {
        exportAndShareZip(visit, data.loadPack(visit.optString("id")), true);
    }

    private void exportAndShareZip(JSONObject visit, JSONObject pack, boolean localLegacyOnly) {
        String account = FieldCrm.cloudUserId(this);
        boolean available = localLegacyOnly
                ? FieldVisitAccess.isLocalLegacy(visit, account)
                : canUseVisit(visit);
        if (!available) {
            setBanner("This visit belongs to another Landscape Logics account.", true);
            return;
        }
        busyText = "Building Landscape Logics visit ZIP…";
        render();
        bg.execute(() -> {
            try {
                File exportsDir = new File(getCacheDir(), "exports");
                File zipFile = new File(exportsDir, FieldExport.captureFolderName(visit.optString("title")) + ".landscapelogics.zip");
                FieldExport.exportVisitZip(this, data, visit, pack, zipFile);
                ui.post(() -> {
                    String latestAccount = FieldCrm.cloudUserId(this);
                    boolean stillAvailable = localLegacyOnly
                            ? FieldVisitAccess.isLocalLegacy(visit, latestAccount)
                            : canUseVisit(visit);
                    if (!stillAvailable) {
                        zipFile.delete();
                        busyText = "";
                        setBanner("This visit is no longer available for this account.", true);
                        return;
                    }
                    busyText = "";
                    render();
                    Uri uri = FileProvider.getUriForFile(this, getPackageName() + ".fileprovider", zipFile);
                    Intent share = new Intent(Intent.ACTION_SEND);
                    share.setType("application/zip");
                    share.putExtra(Intent.EXTRA_STREAM, uri);
                    share.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    startActivity(Intent.createChooser(share, "Share Landscape Logics visit ZIP"));
                });
            } catch (Exception e) {
                ui.post(() -> { busyText = ""; setBanner("Export failed: " + e.getMessage(), true); });
            }
        });
    }

    private void editVisit(JSONObject visit) throws IOException {
        data.edit(visit);
        if (Looper.myLooper() == Looper.getMainLooper()) {
            triggerCloudSync();
        } else {
            ui.post(this::triggerCloudSync);
        }
    }

    private void claimLegacyVisits(String expectedOwner) {
        String owner = FieldCrm.cloudUserId(this);
        if (owner == null || !owner.equals(expectedOwner)) {
            setBanner("The Landscape Logics account changed. Review the claim before continuing.", true);
            return;
        }
        try {
            int claimed = data.claimLegacyVisits(owner);
            if (claimed == 0) {
                setBanner("There are no legacy visits left to claim.", false);
                return;
            }
            setBanner("Claimed " + claimed + " legacy " + (claimed == 1 ? "visit" : "visits")
                    + " for this Landscape Logics account.", false);
            triggerCloudSync();
        } catch (IOException error) {
            setBanner("Could not claim legacy visits: " + error.getMessage(), true);
        }
    }

    private void saveTeamSettings(String rawUrl, String rawKey) {
        String key = rawKey.trim();
        if (!key.isEmpty() && key.length() < 24) {
            setBanner("Enter the team key (at least 24 characters).", true);
            return;
        }
        busyText = "Connecting to Landscape Logics…";
        render();
        bg.execute(() -> {
            try {
                String server = key.isEmpty() ? "" : FieldExport.validateServer(rawUrl);
                if (!key.isEmpty()) {
                    if (!online) throw new IOException("Connect to the internet before pairing.");
                    FieldExport.readInbox(server, key);
                }
                data.serverUrl = server;
                data.teamKey = key;
                data.save();
                ui.post(() -> {
                    busyText = "";
                    setBanner(key.isEmpty() ? "Sync disconnected." : "Landscape Logics connected. Visits will sync automatically.", false);
                    if (!key.isEmpty()) triggerAutoSync();
                });
            } catch (Exception e) {
                ui.post(() -> { busyText = ""; setBanner(e.getMessage(), true); });
            }
        });
    }

    private void triggerAutoSync() {
        triggerCloudSync();
        if (!online || data.teamKey.isEmpty() || data.serverUrl.isEmpty()) return;
        bg.execute(() -> {
            File tmpDir = new File(getCacheDir(), "sync-tmp");
            for (int i = 0; i < data.visits.length(); i++) {
                JSONObject v = data.visits.optJSONObject(i);
                if (v == null || v.optBoolean("practice") || !canUseVisit(v)) continue;
                int rev = v.optInt("revision", 1);
                if (v.optInt("syncedRevision", 0) >= rev) continue;
                String id = v.optString("id");
                File tmp = new File(tmpDir, id + "-" + rev + ".zip");
                try {
                    FieldExport.exportVisitZip(this, data, v, data.loadPack(id), tmp);
                    if (!canUseVisit(v)) continue;
                    int ack = FieldExport.uploadVisitZip(data.serverUrl, data.teamKey, id, rev, tmp);
                    if (ack >= rev) data.acknowledgeSync(id, ack);
                } catch (Exception ignored) {
                } finally {
                    tmp.delete();
                }
            }
            ui.post(this::render);
        });
    }

    private void signInForCloud() {
        cloudPicker = new FieldCrm.Picker(this, bg, ignored -> {}, () -> {
            triggerCloudSync();
            refreshStudioProjects();
            render();
        });
    }

    private void queueCloudVisit(JSONObject visit) {
        String owner = FieldCrm.cloudUserId(this);
        if (owner == null) {
            signInForCloud();
            return;
        }
        if (!canUseVisit(visit)) {
            setBanner("This visit belongs to another Landscape Logics account.", true);
            return;
        }
        try {
            if (!data.queueCloudVisit(visit.optString("id"), owner)) {
                setBanner("This visit is unavailable for sync on this account.", true);
                return;
            }
            setBanner("Visit queued for cloud sync.", false);
            triggerCloudSync();
        } catch (IOException error) {
            setBanner(error.getMessage(), true);
        }
    }

    private void triggerCloudSync() {
        if (!online || data == null || isDestroyed()) return;
        String owner = FieldCrm.cloudUserId(this);
        if (owner == null) return;
        if (cloudSyncRunning) {
            cloudSyncRequested = true;
            return;
        }
        List<JSONObject> queued = new ArrayList<>();
        for (int i = 0; i < data.visits.length(); i++) {
            JSONObject visit = data.visits.optJSONObject(i);
            if (visit == null || visit.optBoolean("practice")
                    || !FieldVisitAccess.isVisible(visit, owner)
                    || !owner.equals(visit.optString("cloudSyncOwner"))
                    || (!FieldVisitPackagePolicy.needsCloudUpload(
                            visit.optInt("revision", 1),
                            visit.optInt("cloudSyncedRevision"),
                            visit.optInt("cloudRemoteRevision"))
                    && !data.hasCloudStalePackages(visit.optString("id"), owner))) continue;
            try { queued.add(new JSONObject(visit.toString())); }
            catch (JSONException error) { setBanner("Could not read a queued visit.", true); }
        }
        if (queued.isEmpty()) return;
        cloudSyncRunning = true;
        bg.execute(() -> {
            String failure = null;
            boolean hasConflict = false;
            boolean didSync = false;
            for (JSONObject visit : queued) {
                if (!owner.equals(FieldCrm.cloudUserId(this))) break;
                String id = visit.optString("id");
                try {
                    FieldCrm.retryStalePackages(this, data, id, owner);
                } catch (Exception error) {
                    if (failure == null) failure = error.getMessage();
                }
                int localRevision = visit.optInt("revision", 1);
                int syncedRevision = visit.optInt("cloudSyncedRevision");
                int remoteRevision = visit.optInt("cloudRemoteRevision");
                if (FieldVisitPackagePolicy.hasCloudRevisionConflict(
                        localRevision, remoteRevision)) {
                    hasConflict = true;
                }
                if (!FieldVisitPackagePolicy.canUploadCloudRevision(
                        localRevision, syncedRevision, remoteRevision)) continue;
                File zip = new File(new File(getCacheDir(), "cloud-sync"), "visit-" + uuid() + ".zip");
                try {
                    FieldExport.exportVisitZip(this, data, visit, data.loadPack(id), zip);
                    FieldVisitUploadResult result =
                            FieldCrm.uploadVisit(this, data, visit, zip, owner);
                    if (data.recordCloudUploadResult(id, owner, result)) {
                        hasConflict = true;
                    } else {
                        didSync = true;
                    }
                } catch (Exception error) {
                    failure = error.getMessage();
                    if (failure == null) failure = "Could not upload the visit.";
                } finally {
                    zip.delete();
                }
            }
            String problem = failure;
            boolean conflict = hasConflict;
            boolean synced = didSync;
            ui.post(() -> {
                cloudSyncRunning = false;
                if (isDestroyed()) return;
                if (problem != null) {
                    setBanner("Cloud sync: " + problem, true);
                } else if (conflict) {
                    setBanner("Updated elsewhere; local changes need sync.", true);
                } else if (synced) {
                    setBanner("Visit synced to Studio.", false);
                }
                if (cloudSyncRequested) {
                    cloudSyncRequested = false;
                    triggerCloudSync();
                }
            });
        });
    }

    private void refreshInbox() {
        boolean useCloud = FieldCrm.cloudUserId(this) != null;
        if (!online || (!useCloud && (data.teamKey.isEmpty() || data.serverUrl.isEmpty()))) return;
        busyText = "Loading sync inbox…";
        render();
        bg.execute(() -> {
            try {
                JSONArray arr = useCloud ? FieldCrm.cloudInbox(this) : FieldExport.readInbox(data.serverUrl, data.teamKey);
                List<JSONObject> list = new ArrayList<>();
                for (int i = 0; i < arr.length(); i++) list.add(arr.optJSONObject(i));
                ui.post(() -> {
                    busyText = "";
                    inboxEntries.clear();
                    inboxEntries.addAll(list);
                    render();
                });
            } catch (Exception e) {
                ui.post(() -> { busyText = ""; setBanner(e.getMessage(), true); });
            }
        });
    }

    private void downloadAndShareInboxEntry(JSONObject entry) {
        busyText = "Downloading visit package…";
        render();
        bg.execute(() -> {
            try {
                String id = entry.optString("id");
                int rev = entry.optInt("revision");
                File zip = new File(new File(getCacheDir(), "exports"), "visit-" + id + "-r" + rev + ".landscapelogics.zip");
                if (entry.has("ownerId")) FieldCrm.downloadCloudVisit(this, entry, zip);
                else FieldExport.downloadInboxZip(data.serverUrl, data.teamKey, id, rev, zip);
                ui.post(() -> {
                    busyText = "";
                    render();
                    Uri uri = FileProvider.getUriForFile(this, getPackageName() + ".fileprovider", zip);
                    Intent share = new Intent(Intent.ACTION_SEND);
                    share.setType("application/zip");
                    share.putExtra(Intent.EXTRA_STREAM, uri);
                    share.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    startActivity(Intent.createChooser(share, "Share synced visit ZIP"));
                });
            } catch (Exception e) {
                ui.post(() -> { busyText = ""; setBanner(e.getMessage(), true); });
            }
        });
    }

    private Set<String> completedCheckpoints(JSONObject visit) {
        Set<String> set = new HashSet<>();
        JSONArray photos = items(visit, "photos");
        for (int i = 0; i < photos.length(); i++) {
            String cp = photos.optJSONObject(i).optString("checkpointId", "");
            if (!cp.isEmpty()) set.add(cp);
        }
        return set;
    }

    private JSONObject nextPerimeterStop(JSONObject visit, List<JSONObject> stops) {
        Set<String> done = completedCheckpoints(visit);
        for (JSONObject s : stops) {
            if (!done.contains(s.optString("id"))) return s;
        }
        return null;
    }

    // ---- UI Helpers ----

    private LinearLayout cardView() {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(roundedWithStroke(color(R.color.gw_paper), color(R.color.gw_line), 14));
        card.setPadding(dp(14), dp(14), dp(14), dp(14));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(12);
        card.setLayoutParams(lp);
        return card;
    }

    private LinearLayout innerBox() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setBackground(roundedWithStroke(color(R.color.gw_well), color(R.color.gw_line), 10));
        box.setPadding(dp(12), dp(10), dp(12), dp(10));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(8);
        box.setLayoutParams(lp);
        return box;
    }

    private LinearLayout row() {
        LinearLayout r = new LinearLayout(this);
        r.setOrientation(LinearLayout.HORIZONTAL);
        r.setGravity(Gravity.CENTER_VERTICAL);
        return r;
    }

    private View packRow(String title, String value) {
        LinearLayout r = row();
        r.setPadding(0, dp(6), 0, dp(6));
        TextView t = label(title, 13, color(R.color.gw_muted), false);
        t.setLayoutParams(new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        r.addView(t);
        r.addView(label(value, 13, color(R.color.gw_ink), true));
        return r;
    }

    private TextView label(String text, float sizeSp, int colorInt, boolean bold) {
        TextView tv = new TextView(this);
        tv.setText(text);
        tv.setTextSize(sizeSp);
        tv.setTextColor(colorInt);
        if (bold) tv.setTypeface(Typeface.DEFAULT_BOLD);
        return tv;
    }

    private TextView pill(String text) {
        TextView tv = label(text, 12, color(R.color.gw_pill_ink), true);
        tv.setBackground(rounded(color(R.color.gw_pill_bg), 20));
        tv.setPadding(dp(10), dp(4), dp(10), dp(4));
        return tv;
    }

    private Button styledButton(String text, int bg, int fg) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(fg);
        b.setTextSize(13);
        b.setMinHeight(dp(40));
        b.setMinimumHeight(dp(40));
        b.setPadding(dp(12), dp(8), dp(12), dp(8));
        b.setBackground(bg == Color.TRANSPARENT ? null : rounded(bg, 10));
        return b;
    }

    private EditText input(String hint, String value, int inputType) {
        EditText et = new EditText(this);
        et.setHint(hint);
        et.setText(value);
        et.setInputType(inputType);
        et.setTextColor(color(R.color.gw_ink));
        et.setHintTextColor(color(R.color.gw_muted));
        et.setBackground(roundedWithStroke(color(R.color.gw_well), color(R.color.gw_line), 10));
        et.setPadding(dp(12), dp(10), dp(12), dp(10));
        return et;
    }

    private GradientDrawable rounded(int bg, int radiusDp) {
        GradientDrawable gd = new GradientDrawable();
        gd.setColor(bg);
        gd.setCornerRadius(dp(radiusDp));
        return gd;
    }

    private GradientDrawable roundedWithStroke(int bg, int stroke, int radiusDp) {
        GradientDrawable gd = rounded(bg, radiusDp);
        gd.setStroke(dp(1), stroke);
        return gd;
    }

    private void addTopMargin(View v, int marginDp) {
        LinearLayout.LayoutParams lp = v.getLayoutParams() instanceof LinearLayout.LayoutParams
                ? (LinearLayout.LayoutParams) v.getLayoutParams()
                : new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = dp(marginDp);
        v.setLayoutParams(lp);
    }

    private void addLeftMargin(View v, int marginDp) {
        LinearLayout.LayoutParams lp = v.getLayoutParams() instanceof LinearLayout.LayoutParams
                ? (LinearLayout.LayoutParams) v.getLayoutParams()
                : new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.leftMargin = dp(marginDp);
        v.setLayoutParams(lp);
    }

    private void addRightMargin(View v, int marginDp) {
        LinearLayout.LayoutParams lp = v.getLayoutParams() instanceof LinearLayout.LayoutParams
                ? (LinearLayout.LayoutParams) v.getLayoutParams()
                : new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.rightMargin = dp(marginDp);
        v.setLayoutParams(lp);
    }
}
