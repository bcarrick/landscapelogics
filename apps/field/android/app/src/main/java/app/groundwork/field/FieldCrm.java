package app.groundwork.field;

import android.app.Activity;
import android.content.Context;
import android.net.Uri;
import android.os.CancellationSignal;
import android.util.AtomicFile;
import android.util.Log;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;

import androidx.annotation.NonNull;
import androidx.appcompat.app.AlertDialog;
import androidx.core.content.ContextCompat;
import androidx.credentials.ClearCredentialStateRequest;
import androidx.credentials.CredentialManager;
import androidx.credentials.CredentialManagerCallback;
import androidx.credentials.CustomCredential;
import androidx.credentials.GetCredentialRequest;
import androidx.credentials.GetCredentialResponse;
import androidx.credentials.exceptions.ClearCredentialException;
import androidx.credentials.exceptions.GetCredentialCancellationException;
import androidx.credentials.exceptions.GetCredentialException;
import androidx.credentials.exceptions.NoCredentialException;

import com.google.android.gms.tasks.Task;
import com.google.android.gms.tasks.Tasks;
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption;
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential;
import com.google.firebase.FirebaseApp;
import com.google.firebase.FirebaseNetworkException;
import com.google.firebase.auth.AuthCredential;
import com.google.firebase.auth.FirebaseAuth;
import com.google.firebase.auth.FirebaseAuthInvalidCredentialsException;
import com.google.firebase.auth.FirebaseAuthInvalidUserException;
import com.google.firebase.auth.FirebaseUser;
import com.google.firebase.auth.GoogleAuthProvider;
import com.google.firebase.firestore.DocumentReference;
import com.google.firebase.firestore.DocumentSnapshot;
import com.google.firebase.firestore.FieldValue;
import com.google.firebase.firestore.FirebaseFirestore;
import com.google.firebase.firestore.FirebaseFirestoreException;
import com.google.firebase.firestore.FirebaseFirestoreSettings;
import com.google.firebase.firestore.MemoryCacheSettings;
import com.google.firebase.firestore.PersistentCacheSettings;
import com.google.firebase.firestore.Source;
import com.google.firebase.storage.FirebaseStorage;
import com.google.firebase.storage.StorageException;
import com.google.firebase.storage.StorageMetadata;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.UUID;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionException;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Executor;
import java.util.function.Consumer;

final class FieldCrm {
    private static final String TAG = "LandscapeLogicsSignIn";

    record Project(
            String id,
            String name,
            String address,
            String option,
            int objectCount,
            long modified,
            long version,
            int chunks,
            String ownerId) {
        JSONObject json() throws Exception {
            return new JSONObject()
                    .put("id", id)
                    .put("name", name)
                    .put("address", address)
                    .put("optionLabel", option)
                    .put("objects", objectCount)
                    .put("modified", modified)
                    .put("version", version)
                    .put("chunks", chunks)
                    .put("ownerId", ownerId);
        }

        static Project fromJson(JSONObject value, String expectedOwner) {
            if (value == null) return null;
            String owner = text(value.opt("ownerId"));
            if (!expectedOwner.equals(owner) || !FieldProjectGeometry.safeProjectId(value.optString("id"))) {
                return null;
            }
            return new Project(
                    value.optString("id"),
                    text(value.opt("name")).isEmpty() ? "Untitled project" : text(value.opt("name")),
                    text(value.opt("address")),
                    text(value.opt("optionLabel")),
                    Math.max(0, value.optInt("objects")),
                    Math.max(0, value.optLong("modified")),
                    Math.max(0, value.optLong("version")),
                    Math.max(0, value.optInt("chunks")),
                    owner);
        }
    }

    record ProjectDesign(Project summary, JSONObject project, boolean cached, boolean online) {}
    record ProjectContext(String projectId, String ownerId, String projectName, String text) {}

    private static final class CrmException extends Exception {
        CrmException(String message) { super(message); }
    }
    private record PointerOutcome(boolean succeeded, int revision, String priorPackageId) {}

    private static final class Database {
        static final FirebaseFirestore INSTANCE = open();

        private static FirebaseFirestore open() {
            FirebaseFirestore database = FirebaseFirestore.getInstance();
            if (emulatorHost != null) {
                database.useEmulator(emulatorHost, emulatorPort);
                database.setFirestoreSettings(new FirebaseFirestoreSettings.Builder(database.getFirestoreSettings())
                        .setLocalCacheSettings(MemoryCacheSettings.newBuilder().build()).build());
                return database;
            }
            database.setFirestoreSettings(new FirebaseFirestoreSettings.Builder(database.getFirestoreSettings())
                    .setLocalCacheSettings(PersistentCacheSettings.newBuilder().build()).build());
            return database;
        }
    }

    private static String emulatorHost;
    private static int emulatorPort;

    /** End-to-end tests only (FieldTestMode, debug builds): set before Firestore is first used. */
    static void firestoreEmulator(String host, int port) {
        emulatorHost = host;
        emulatorPort = port;
    }

    private static int googleClientIdResource(Context context) {
        return context.getResources().getIdentifier("default_web_client_id", "string", context.getPackageName());
    }

    static boolean isAvailable(Context context) {
        return FieldNoteSummary.isAvailable(context)
                && (FieldTestMode.active() || googleClientIdResource(context) != 0);
    }

    private static DocumentReference userDocument() throws CrmException {
        FirebaseUser user = FirebaseAuth.getInstance().getCurrentUser();
        if (user == null || !user.isEmailVerified()) {
            throw new CrmException("Sign in with the Google account you use for Landscape Logics.");
        }
        return Database.INSTANCE.collection("users").document(user.getUid());
    }

    static FirebaseFirestore firestore() {
        return Database.INSTANCE;
    }

    private static String text(Object value) {
        return value instanceof String string ? string.trim() : "";
    }

    private static Project projectFromRecord(DocumentSnapshot doc, String owner) {
        if (!doc.exists() || Boolean.TRUE.equals(doc.getBoolean("deleted"))
                || !(doc.get("meta") instanceof Map<?, ?> meta)) {
            return null;
        }
        String id = doc.getId();
        if (!FieldProjectGeometry.safeProjectId(id)) return null;
        String name = text(meta.get("name"));
        return new Project(
                id,
                name.isEmpty() ? "Untitled project" : name,
                text(meta.get("address")),
                text(meta.get("optionLabel")),
                number(meta.get("objects")),
                numberLong(meta.get("modified")),
                numberLong(doc.get("version")),
                number(doc.get("chunks")),
                owner);
    }

    static List<Project> projects(Context context) throws Exception {
        DocumentReference user = userDocument();
        String owner = user.getId();
        try {
            List<Project> projects = new ArrayList<>();
            for (DocumentSnapshot doc : Tasks.await(user.collection("projects").get(Source.SERVER))) {
                Project project = projectFromRecord(doc, owner);
                if (project != null) projects.add(project);
            }
            projects.sort(Comparator.comparing(Project::name, String.CASE_INSENSITIVE_ORDER));
            assertCloudOwner(context, owner);
            cacheProjects(context, owner, projects);
            return projects;
        } catch (Exception error) {
            if (!isNetworkReadFailure(error)) throw error;
            List<Project> cached = cachedProjects(context, owner);
            assertCloudOwner(context, owner);
            if (!cached.isEmpty()) return cached;
            throw error;
        }
    }

    static ProjectDesign loadProject(Context context, Project requested) throws Exception {
        DocumentReference user = userDocument();
        String owner = user.getId();
        if (!owner.equals(requested.ownerId()) || !FieldProjectGeometry.safeProjectId(requested.id())) {
            throw new CrmException("Your Landscape Logics account changed. Refresh the project list.");
        }
        DocumentReference reference = user.collection("projects").document(requested.id());
        try {
            DocumentSnapshot record = Tasks.await(reference.get(Source.SERVER));
            Project summary = projectFromRecord(record, owner);
            if (summary == null || summary.chunks() < 1 || summary.version() < 1) {
                throw new CrmException("The project changed or was removed. Refresh and try again.");
            }
            if (summary.chunks() > 64) {
                throw new CrmException("This project is too large to load on the phone.");
            }
            StringBuilder json = new StringBuilder();
            for (int index = 0; index < summary.chunks(); index++) {
                DocumentSnapshot chunk = Tasks.await(reference.collection("chunks")
                        .document(summary.version() + "_" + index).get(Source.SERVER));
                String part = chunk.getString("d");
                if (part == null) throw new CrmException("The project changed. Refresh and try again.");
                json.append(part);
            }
            JSONObject project = new JSONObject(json.toString());
            if (!summary.id().equals(project.optString("id", summary.id()))) {
                throw new CrmException("The project changed. Refresh and try again.");
            }
            assertCloudOwner(context, owner);
            cacheProject(context, owner, summary, project);
            return new ProjectDesign(summary, project, false, true);
        } catch (Exception error) {
            if (!isNetworkReadFailure(error)) throw error;
            ProjectDesign cached = cachedProject(context, owner, requested.id());
            assertCloudOwner(context, owner);
            if (cached != null) return cached;
            throw error;
        }
    }

    private static int number(Object value) {
        return value instanceof Number number ? Math.max(0, number.intValue()) : 0;
    }

    private static long numberLong(Object value) {
        return value instanceof Number number ? Math.max(0, number.longValue()) : 0;
    }

    private static void assertCloudOwner(Context context, String owner) throws CrmException {
        if (!owner.equals(cloudUserId(context))) {
            throw new CrmException("Your Landscape Logics account changed. Reopen the project browser.");
        }
    }

    private static List<Project> cachedProjects(Context context, String owner) throws Exception {
        List<Project> projects = new ArrayList<>();
        File file = new File(projectCacheFolder(context, owner), "index.json");
        if (!file.isFile()) return projects;
        JSONObject index = new JSONObject(readText(file));
        if (!owner.equals(index.optString("ownerId"))) return projects;
        JSONArray values = index.optJSONArray("projects");
        if (values == null) return projects;
        for (int i = 0; i < values.length(); i++) {
            JSONObject value = values.optJSONObject(i);
            if (value == null) continue;
            Project project = Project.fromJson(value, owner);
            if (project != null) projects.add(project);
        }
        projects.sort(Comparator.comparing(Project::name, String.CASE_INSENSITIVE_ORDER));
        return projects;
    }

    private static ProjectDesign cachedProject(Context context, String owner, String id) throws Exception {
        if (!FieldProjectGeometry.safeProjectId(id)) return null;
        File file = projectCacheFile(context, owner, id);
        if (!file.isFile()) return null;
        JSONObject cached = new JSONObject(readText(file));
        if (!owner.equals(cached.optString("ownerId"))) return null;
        Project summary = Project.fromJson(cached.optJSONObject("summary"), owner);
        JSONObject project = cached.optJSONObject("project");
        if (summary == null || project == null || !id.equals(summary.id())) return null;
        return new ProjectDesign(summary, project, true, false);
    }

    private static void cacheProjects(Context context, String owner, List<Project> projects) throws Exception {
        JSONArray values = new JSONArray();
        for (Project project : projects) values.put(project.json());
        writeAtomically(new File(projectCacheFolder(context, owner), "index.json"),
                new JSONObject().put("ownerId", owner).put("projects", values).toString());
    }

    private static void cacheProject(Context context, String owner, Project summary, JSONObject project) throws Exception {
        JSONObject cached = new JSONObject()
                .put("ownerId", owner)
                .put("summary", summary.json())
                .put("project", project);
        writeAtomically(projectCacheFile(context, owner, summary.id()), cached.toString());
    }

    private static File projectCacheFolder(Context context, String owner) throws IOException {
        File root = new File(context.getFilesDir(), "native-field/studio-projects/" + sha256(owner));
        if (!root.isDirectory() && !root.mkdirs()) throw new IOException("Could not open the Studio cache.");
        return root;
    }

    private static File projectCacheFile(Context context, String owner, String id) throws IOException {
        return new File(projectCacheFolder(context, owner), sha256(id) + ".json");
    }

    private static String readText(File file) throws IOException {
        return new String(FieldData.readBytes(file), StandardCharsets.UTF_8);
    }

    private static void writeAtomically(File file, String value) throws IOException {
        AtomicFile atomic = new AtomicFile(file);
        FileOutputStream output = atomic.startWrite();
        try {
            output.write(value.getBytes(StandardCharsets.UTF_8));
            atomic.finishWrite(output);
        } catch (IOException error) {
            atomic.failWrite(output);
            throw error;
        }
    }

    private static String sha256(String value) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256")
                    .digest(value.getBytes(StandardCharsets.UTF_8));
            StringBuilder out = new StringBuilder(digest.length * 2);
            for (byte b : digest) out.append(String.format("%02x", b & 0xff));
            return out.toString();
        } catch (Exception error) {
            throw new IllegalStateException("SHA-256 is unavailable", error);
        }
    }

    private static boolean isNetworkReadFailure(Throwable error) {
        while (error != null) {
            if (error instanceof FirebaseNetworkException) return true;
            if (error instanceof FirebaseFirestoreException firestore) {
                return firestore.getCode() == FirebaseFirestoreException.Code.UNAVAILABLE
                        || firestore.getCode() == FirebaseFirestoreException.Code.DEADLINE_EXCEEDED;
            }
            error = error.getCause();
        }
        return false;
    }

    private static ProjectContext loadContext(Context context, Project project) throws Exception {
        ProjectDesign design = loadProject(context, project);
        DocumentReference user = userDocument();
        JSONObject projectJson = design.project();
        JSONObject crm = projectJson.optJSONObject("crm");
        List<String> blocks = new ArrayList<>();
        String clientId = crm == null ? "" : text(crm.opt("clientId"));
        if (!clientId.isEmpty() && !clientId.contains("/")) {
            DocumentSnapshot client = Tasks.await(user.collection("clients").document(clientId).get(Source.SERVER));
            String notes = text(client.get("rec.notes"));
            if (!notes.isEmpty() && !Boolean.TRUE.equals(client.getBoolean("deleted"))) {
                blocks.add("Client notes and wish list\n" + notes);
            }
        }
        JSONArray revisions = crm == null ? null : crm.optJSONArray("revisions");
        if (revisions != null) {
            List<String> requests = new ArrayList<>();
            for (int index = 0; index < revisions.length(); index++) {
                JSONObject revision = revisions.optJSONObject(index);
                if (revision == null || revision.optBoolean("done")) continue;
                String request = text(revision.opt("text"));
                if (!request.isEmpty()) requests.add("• " + request);
            }
            if (!requests.isEmpty()) blocks.add("Open change requests\n" + String.join("\n", requests));
        }
        if (!design.summary().ownerId().equals(user.getId())
                || !user.getId().equals(userDocument().getId())) {
            throw new CrmException("Your Landscape Logics account changed. Reopen the CRM to try again.");
        }
        return new ProjectContext(project.id(), user.getId(), project.name(), String.join("\n\n", blocks));
    }

    static Task<Void> saveSummary(
            String text, String id, String visitId, ProjectContext context) {
        FirebaseUser user = FirebaseAuth.getInstance().getCurrentUser();
        if (user == null || !user.isEmailVerified() || !user.getUid().equals(context.ownerId())) {
            return Tasks.forException(new CrmException("Sign in with the account that owns this project."));
        }
        DocumentReference project = Database.INSTANCE.collection("users").document(user.getUid())
                .collection("projects").document(context.projectId());
        DocumentReference summary = project.collection("fieldSummaries").document(id);
        return Database.INSTANCE.runTransaction(transaction -> {
            DocumentSnapshot record = transaction.get(project);
            if (!record.exists() || Boolean.TRUE.equals(record.getBoolean("deleted"))) {
                throw new FirebaseFirestoreException(
                        "The project was removed.", FirebaseFirestoreException.Code.NOT_FOUND);
            }
            DocumentSnapshot previous = transaction.get(summary);
            if (!previous.exists()) {
                Map<String, Object> fields = new HashMap<>();
                fields.put("schemaVersion", 1);
                fields.put("text", text);
                fields.put("visitId", visitId);
                fields.put("reviewedAt", FieldValue.serverTimestamp());
                transaction.set(summary, fields);
            } else if (!text.equals(previous.getString("text")) || !visitId.equals(previous.getString("visitId"))) {
                throw new FirebaseFirestoreException(
                        "A different summary already uses this ID.", FirebaseFirestoreException.Code.ALREADY_EXISTS);
            }
            return null;
        });
    }

    static String cloudUserId(Context context) {
        if (FirebaseApp.getApps(context).isEmpty()) return null;
        FirebaseUser user = FirebaseAuth.getInstance().getCurrentUser();
        return user != null && user.isEmailVerified() ? user.getUid() : null;
    }

    static String cloudUserEmail(Context context) {
        if (FirebaseApp.getApps(context).isEmpty()) return "";
        FirebaseUser user = FirebaseAuth.getInstance().getCurrentUser();
        if (user == null || !user.isEmailVerified()) return "";
        String email = user.getEmail();
        return email == null ? "" : email;
    }

    static JSONArray cloudInbox(Context context) throws Exception {
        DocumentReference user = userDocument();
        var query = user.collection("fieldVisits")
                .orderBy("updatedAt", com.google.firebase.firestore.Query.Direction.DESCENDING).limit(50);
        JSONArray entries = new JSONArray();
        for (DocumentSnapshot row : Tasks.await(query.get(Source.SERVER))) {
            var updated = row.getTimestamp("updatedAt");
            entries.put(FieldData.obj("id", row.getId(), "title", row.getString("title"),
                    "updated", updated == null ? 0 : updated.toDate().getTime(),
                    "bytes", row.getLong("bytes"), "revision", row.getLong("revision"),
                    "ownerId", user.getId(), "packageId", row.getString("packageId")));
        }
        if (!user.getId().equals(cloudUserId(context))) throw new CrmException("Your Landscape Logics account changed.");
        return entries;
    }

    static void downloadCloudVisit(Context context, JSONObject entry, File destination) throws Exception {
        String owner = entry.getString("ownerId");
        if (!owner.equals(cloudUserId(context))) throw new CrmException("Your Landscape Logics account changed.");
        String path = FieldVisitPackagePolicy.storagePath(
                owner, entry.getString("id"), entry.getString("packageId"));
        if (path == null) throw new CrmException("The visit has an invalid cloud storage path.");
        File folder = destination.getParentFile();
        if (folder != null && !folder.isDirectory() && !folder.mkdirs()) throw new CrmException("Could not open the export folder.");
        Tasks.await(FirebaseStorage.getInstance().getReference().child(path).getFile(destination));
        if (!owner.equals(cloudUserId(context))) {
            destination.delete();
            throw new CrmException("Your Landscape Logics account changed.");
        }
    }

    static void retryStalePackages(
            Context context, FieldData data, String visitId, String owner) throws Exception {
        if (!FieldVisitPackagePolicy.safeAccountId(owner)
                || !FieldVisitPackagePolicy.safePathId(visitId)) return;
        List<String> packages = data.cloudStalePackages(visitId, owner);
        if (packages.isEmpty()) return;
        DocumentReference user = userDocument();
        if (!owner.equals(user.getId())) {
            throw new CrmException("Your Landscape Logics account changed.");
        }
        DocumentSnapshot current = Tasks.await(
                user.collection("fieldVisits").document(visitId).get(Source.SERVER));
        String currentPackageId = current.getString("packageId");
        List<String> remaining = new ArrayList<>();
        for (String packageId : FieldVisitPackagePolicy.packagesToDelete(
                packages, currentPackageId)) {
            String path = FieldVisitPackagePolicy.storagePath(owner, visitId, packageId);
            if (path == null) continue;
            try {
                Tasks.await(FirebaseStorage.getInstance().getReference().child(path).delete());
            } catch (Exception error) {
                if (!storageObjectIsMissing(error)) remaining.add(packageId);
            }
            assertCloudOwner(context, owner);
        }
        assertCloudOwner(context, owner);
        data.replaceCloudStalePackages(visitId, owner, remaining);
    }

    private static boolean storageObjectIsMissing(Throwable error) {
        for (Throwable cause = error; cause != null; cause = cause.getCause()) {
            if (cause instanceof StorageException storage
                    && storage.getErrorCode() == StorageException.ERROR_OBJECT_NOT_FOUND) {
                return true;
            }
        }
        return false;
    }

    private static void queueAndRetryStalePackages(
            Context context, FieldData data, String visitId, String owner, List<String> packageIds) throws IOException {
        data.queueCloudStalePackages(visitId, owner, packageIds);
        try {
            retryStalePackages(context, data, visitId, owner);
        } catch (Exception ignored) {
            // The durable per-visit queue is retried by the next sync.
        }
    }

    static FieldVisitUploadResult uploadVisit(
            Context context, FieldData data, JSONObject visit, File zip, String owner) throws Exception {
        DocumentReference user = userDocument();
        if (!owner.equals(user.getId())) throw new CrmException("Your Landscape Logics account changed.");
        if (!FieldVisitAccess.isVisible(visit, owner)) {
            throw new CrmException("This visit is not available for the current Landscape Logics account.");
        }
        String id = visit.getString("id");
        int revision = visit.getInt("revision");
        if (!FieldVisitPackagePolicy.safeAccountId(owner)
                || !FieldVisitPackagePolicy.safePathId(id)) {
            throw new CrmException("The visit has an invalid cloud storage path.");
        }
        DocumentReference index = user.collection("fieldVisits").document(id);
        DocumentSnapshot initial = Tasks.await(index.get(Source.SERVER));
        Long remote = initial.getLong("revision");
        FieldVisitUploadResult initialResult = FieldVisitPackagePolicy.uploadResult(
                revision, remote == null ? null : remote.intValue());
        if (initialResult instanceof FieldVisitUploadResult.StaleRemoteRevision) {
            return initialResult;
        }
        String initialPackageId = initial.getString("packageId");

        long bytes = zip.isFile() ? zip.length() : 0;
        if (bytes <= 4 || bytes > FieldExport.ARCHIVE_LIMIT) {
            throw new CrmException("The visit ZIP exceeds the 200 MB cloud upload limit.");
        }
        String packageId = UUID.randomUUID() + ".zip";
        String path = FieldVisitPackagePolicy.storagePath(owner, id, packageId);
        var metadata = new StorageMetadata.Builder().setContentType("application/zip").build();
        var packageReference = FirebaseStorage.getInstance().getReference().child(path);
        try {
            Tasks.await(packageReference.putFile(Uri.fromFile(zip), metadata));
        } catch (Exception error) {
            queueAndRetryStalePackages(context, data, id, owner, List.of(packageId));
            throw error;
        }
        if (!owner.equals(cloudUserId(context))) {
            queueAndRetryStalePackages(context, data, id, owner, List.of(packageId));
            throw new CrmException("Your Landscape Logics account changed.");
        }
        String title = visit.optString("title", "Field visit");
        if (title.trim().isEmpty()) title = "Field visit";
        Map<String, Object> fields = new HashMap<>();
        fields.put("schemaVersion", 1);
        fields.put("revision", revision);
        fields.put("title", title.substring(0, title.offsetByCodePoints(0, Math.min(title.codePointCount(0, title.length()), 240))));
        fields.put("projectId", visit.isNull("projectId") ? "" : visit.optString("projectId"));
        fields.put("updatedAt", FieldValue.serverTimestamp());
        fields.put("bytes", bytes);
        fields.put("packageId", packageId);
        PointerOutcome outcome;
        try {
            outcome = Tasks.await(Database.INSTANCE.runTransaction(transaction -> {
                DocumentSnapshot record = transaction.get(index);
                Long current = record.getLong("revision");
                if (FieldVisitPackagePolicy.uploadResult(
                        revision, current == null ? null : current.intValue())
                        instanceof FieldVisitUploadResult.StaleRemoteRevision) {
                    return new PointerOutcome(
                            false, current.intValue(), record.getString("packageId"));
                }
                transaction.set(index, fields);
                return new PointerOutcome(true, revision, record.getString("packageId"));
            }));
        } catch (Exception error) {
            queueAndRetryStalePackages(
                    context, data, id, owner,
                    initialPackageId == null
                            ? List.of(packageId)
                            : List.of(initialPackageId, packageId));
            throw error;
        }
        List<String> cleanup = FieldVisitPackagePolicy.cleanupCandidates(
                outcome.succeeded(), outcome.priorPackageId(), packageId);
        queueAndRetryStalePackages(context, data, id, owner, cleanup);
        return outcome.succeeded()
                ? new FieldVisitUploadResult.AcceptedLocalRevision(revision)
                : new FieldVisitUploadResult.StaleRemoteRevision(outcome.revision());
    }

    static final class Picker {
        private final Activity activity;
        private final Executor background;
        private final Executor main;
        private final Consumer<ProjectContext> onSelect;
        private final Runnable afterSignIn;
        private final CredentialManager credentials;
        private final CancellationSignal signInCancellation = new CancellationSignal();
        private final AlertDialog dialog;
        private final LinearLayout content;
        private List<Project> projects;
        private String status = "";
        private boolean loading;

        Picker(Activity activity, Executor background, Consumer<ProjectContext> onSelect) {
            this(activity, background, onSelect, null);
        }

        Picker(Activity activity, Executor background, Consumer<ProjectContext> onSelect, Runnable afterSignIn) {
            this.afterSignIn = afterSignIn;
            this.activity = activity;
            this.background = background;
            this.onSelect = onSelect;
            main = ContextCompat.getMainExecutor(activity);
            credentials = CredentialManager.create(activity);
            ScrollView scroll = new ScrollView(activity);
            content = new LinearLayout(activity);
            content.setOrientation(LinearLayout.VERTICAL);
            int padding = Math.round(20 * activity.getResources().getDisplayMetrics().density);
            content.setPadding(padding, 0, padding, 0);
            scroll.addView(content);
            dialog = new AlertDialog.Builder(activity).setTitle("Landscape Logics CRM")
                    .setView(scroll).setNegativeButton("Close", null).show();
            FieldTheme.styleDialog(dialog);
            dialog.setOnDismissListener(ignored -> signInCancellation.cancel());
            if (FirebaseAuth.getInstance().getCurrentUser() != null) loadProjects();
            else render();
        }

        void dismiss() { dialog.dismiss(); }

        private void button(String title, Runnable action) {
            Button button = new Button(activity);
            button.setAllCaps(false);
            button.setText(title);
            button.setEnabled(!loading);
            button.setOnClickListener(view -> action.run());
            content.addView(button);
        }

        private void label(String text) {
            TextView label = new TextView(activity);
            label.setText(text);
            content.addView(label);
        }

        private void render() {
            content.removeAllViews();
            FirebaseUser user = FirebaseAuth.getInstance().getCurrentUser();
            if (user == null) button("Sign in with Google", this::signIn);
            else {
                label(user.getEmail());
                button("Sign out", () -> signOut(""));
                if (projects == null) button("Load projects", this::loadProjects);
                else if (projects.isEmpty()) label("No synced projects found.");
                else {
                    for (Project project : projects) {
                        List<String> details = new ArrayList<>();
                        if (!project.address().isEmpty()) details.add(project.address());
                        if (!project.option().isEmpty()) details.add(project.option());
                        String title = project.name() + (details.isEmpty() ? "" : "\n" + String.join(" · ", details));
                        button(title, () -> load(() -> loadContext(activity, project), context -> {
                            onSelect.accept(context);
                            dismiss();
                        }));
                    }
                }
            }
            if (loading) content.addView(new ProgressBar(activity));
            if (!status.isEmpty()) label(status);
            FieldTheme.styleDialog(dialog);
        }

        private void loadProjects() {
            load(() -> FieldCrm.projects(activity), result -> projects = result);
        }

        private interface Read<T> { T read() throws Exception; }

        private <T> void load(Read<T> read, Consumer<T> success) {
            loading = true;
            status = "";
            render();
            CompletableFuture.supplyAsync(() -> {
                try {
                    FirebaseUser user = FirebaseAuth.getInstance().getCurrentUser();
                    // Firestore server reads can report an expired Auth session as UNAVAILABLE.
                    if (user != null) Tasks.await(user.getIdToken(false));
                    return read.read();
                } catch (Exception error) {
                    throw new CompletionException(error);
                }
            }, background).whenCompleteAsync((value, error) -> {
                if (!dialog.isShowing()) return;
                loading = false;
                if (error == null) success.accept(value);
                else showReadError(error);
                if (dialog.isShowing()) render();
            }, main);
        }

        private void showReadError(Throwable error) {
            while ((error instanceof CompletionException || error instanceof ExecutionException)
                    && error.getCause() != null) {
                error = error.getCause();
            }
            String message = error.getMessage();
            if (error instanceof FirebaseAuthInvalidUserException
                    || (message != null && message.contains("INVALID_REFRESH_TOKEN"))
                    || (error instanceof FirebaseFirestoreException firestore
                    && firestore.getCode() == FirebaseFirestoreException.Code.UNAUTHENTICATED)) {
                signOut("Your Google session expired. Sign in with Google again to load your projects.");
                return;
            }
            if (error instanceof CrmException) {
                status = error.getMessage();
                return;
            }
            if (error instanceof FirebaseNetworkException) {
                status = "Couldn’t reach Landscape Logics. Check your connection and tap Load projects to try again.";
                return;
            }
            if (error instanceof FirebaseFirestoreException firestore) {
                status = switch (firestore.getCode()) {
                    case PERMISSION_DENIED -> "This Google account can’t access the CRM. Use the account you use in Studio or ask your Landscape Logics admin to check access.";
                    case UNAVAILABLE, DEADLINE_EXCEEDED -> "Couldn’t reach Landscape Logics. Check your connection and tap Load projects to try again.";
                    default -> "Couldn’t load the CRM. Tap Load projects to try again.";
                };
                return;
            }
            status = "Couldn’t load the CRM. Tap Load projects to try again.";
        }

        private void signIn() {
            loading = true;
            status = "";
            render();
            if (FieldTestMode.active()) {
                finishSignIn(FieldTestMode.credential());
                return;
            }
            String clientId = activity.getString(googleClientIdResource(activity));
            var option = new GetSignInWithGoogleOption.Builder(clientId).build();
            var request = new GetCredentialRequest.Builder().addCredentialOption(option).build();
            credentials.getCredentialAsync(activity, request, signInCancellation, main, new CredentialManagerCallback<>() {
                @Override public void onResult(GetCredentialResponse result) {
                    if (!dialog.isShowing()) return;
                    if (!(result.getCredential() instanceof CustomCredential credential)
                            || !GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL.equals(credential.getType())) {
                        signInFailed(new IllegalStateException("Unexpected credential type"));
                        return;
                    }
                    try {
                        String token = GoogleIdTokenCredential.createFrom(credential.getData()).getIdToken();
                        finishSignIn(GoogleAuthProvider.getCredential(token, null));
                    } catch (RuntimeException error) {
                        signInFailed(error);
                    }
                }
                @Override public void onError(@NonNull GetCredentialException error) { signInFailed(error); }
            });
        }

        private void finishSignIn(AuthCredential credential) {
            FirebaseAuth.getInstance().signInWithCredential(credential)
                    .addOnCompleteListener(main, task -> {
                        if (!dialog.isShowing()) return;
                        if (task.isSuccessful()) {
                            if (afterSignIn == null) loadProjects();
                            else {
                                dismiss();
                                afterSignIn.run();
                            }
                        }
                        else signInFailed(task.getException());
                    });
        }

        private void signInFailed(Exception error) {
            Log.w(TAG, "Google sign-in failed", error);
            if (!dialog.isShowing()) return;
            loading = false;
            status = signInFailureMessage(error);
            render();
        }

        private void signOut(String message) {
            FirebaseAuth.getInstance().signOut();
            projects = null;
            status = message;
            credentials.clearCredentialStateAsync(new ClearCredentialStateRequest(), null, main,
                    new CredentialManagerCallback<Void, ClearCredentialException>() {
                        @Override public void onResult(Void result) {}
                        @Override public void onError(@NonNull ClearCredentialException error) {}
                    });
            render();
        }
    }

    /** The account itself is rarely the problem, so say what actually failed. */
    static String signInFailureMessage(Exception error) {
        if (error instanceof GetCredentialCancellationException) return "";
        String message = error == null || error.getMessage() == null ? "" : error.getMessage();
        // Google rejects the app before checking the account when this build's signing certificate
        // (SHA-1) or the web client ID isn't registered for app.groundwork.field in Firebase.
        if (message.contains("28444") || message.contains("Developer console is not set up correctly")
                || message.contains("DEVELOPER_ERROR") || message.contains("audience")) {
            return "Google sign-in isn’t set up for this build of the app. Install the signed Landscape Logics build, "
                    + "or add this build’s SHA-1 certificate fingerprint to the Android app in Firebase.";
        }
        if (error instanceof NoCredentialException) {
            return "No Google account is available. Add your Landscape Logics Google account to this phone and try again.";
        }
        if (error instanceof FirebaseNetworkException) {
            return "Couldn’t reach Landscape Logics. Check your connection and try again.";
        }
        if (error instanceof FirebaseAuthInvalidCredentialsException) {
            return "Landscape Logics didn’t accept this Google sign-in. Try again, or check the Firebase setup for this build.";
        }
        return "Couldn’t sign in with Google. Try again.";
    }
}
