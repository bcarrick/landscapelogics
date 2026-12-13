package app.groundwork.field;

import android.content.Context;
import android.util.AtomicFile;

import com.google.firebase.firestore.DocumentReference;
import com.google.firebase.firestore.DocumentSnapshot;
import com.google.firebase.firestore.ListenerRegistration;
import com.google.firebase.firestore.MetadataChanges;

import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HashMap;
import java.util.Map;
import java.util.function.Consumer;

final class FieldStudioPreferences {
    record State(String ownerId, String studioTheme, long modified) {
        JSONObject json() throws Exception {
            return new JSONObject()
                    .put("schemaVersion", 1)
                    .put("ownerId", ownerId)
                    .put("studioTheme", studioTheme)
                    .put("modified", modified);
        }
    }

    private final Context context;
    private final Consumer<String> onTheme;
    private ListenerRegistration listener;
    private String ownerId = "";
    private long generation;
    private State state;

    FieldStudioPreferences(Context context, Consumer<String> onTheme) {
        this.context = context.getApplicationContext();
        this.onTheme = onTheme;
    }

    void start(String nextOwner, String legacyTheme) {
        stop();
        generation++;
        ownerId = nextOwner == null ? "" : nextOwner;
        state = null;
        if (ownerId.isEmpty()) {
            apply("dark");
            return;
        }
        State cached = read(ownerId);
        if (cached != null) {
            state = cached;
            apply(cached.studioTheme());
        } else if (legacyTheme != null) {
            state = new State(ownerId, FieldTheme.migrateLegacy(legacyTheme),
                    nextModified(System.currentTimeMillis(), 0));
            writeLocal(state);
            apply(state.studioTheme());
        } else {
            apply("dark");
        }
        long started = generation;
        String boundOwner = ownerId;
        DocumentReference reference = FieldCrm.firestore().collection("users")
                .document(boundOwner).collection("preferences").document("studio");
        listener = reference.addSnapshotListener(MetadataChanges.INCLUDE, (snapshot, error) -> {
            if (generation != started || !boundOwner.equals(ownerId)
                    || !boundOwner.equals(FieldCrm.cloudUserId(context))) return;
            if (error != null || snapshot == null) return;
            acceptSnapshot(boundOwner, snapshot);
        });
    }

    void choose(String value) {
        String theme = FieldTheme.canonical(value);
        String boundOwner = ownerId;
        long modified = nextModified(System.currentTimeMillis(), state == null ? 0 : state.modified());
        apply(theme);
        if (boundOwner.isEmpty()) return;
        State next = new State(boundOwner, theme, modified);
        state = next;
        writeLocal(next);
        writeCloud(next);
    }

    void stop() {
        generation++;
        if (listener != null) {
            listener.remove();
            listener = null;
        }
    }

    private void acceptSnapshot(String boundOwner, DocumentSnapshot snapshot) {
        State cloud = snapshot.exists() ? stateFromSnapshot(boundOwner, snapshot) : null;
        if (state == null) {
            if (cloud != null) {
                state = cloud;
                writeLocal(cloud);
                apply(cloud.studioTheme());
            }
            return;
        }
        if (cloud != null && cloud.modified() >= state.modified()) {
            if (cloud.studioTheme().equals(state.studioTheme())
                    && cloud.modified() == state.modified()) return;
            state = cloud;
            writeLocal(cloud);
            apply(cloud.studioTheme());
        } else if (cloud == null || state.modified() > cloud.modified()) {
            writeCloud(state);
        }
    }

    private void apply(String value) {
        String theme = FieldTheme.canonical(value);
        if (!theme.equals(FieldTheme.currentId())) {
            FieldTheme.setCurrent(theme);
            onTheme.accept(theme);
        }
    }

    private void writeCloud(State value) {
        if (value == null || !value.ownerId().equals(ownerId)
                || !value.ownerId().equals(FieldCrm.cloudUserId(context))) return;
        Map<String, Object> fields = new HashMap<>();
        fields.put("schemaVersion", 1);
        fields.put("studioTheme", value.studioTheme());
        fields.put("modified", value.modified());
        FieldCrm.firestore().collection("users").document(value.ownerId())
                .collection("preferences").document("studio").set(fields);
    }

    private State read(String owner) {
        try {
            File file = localFile(owner);
            if (!file.isFile()) return null;
            JSONObject value = new JSONObject(new String(FieldData.readBytes(file), StandardCharsets.UTF_8));
            if (!owner.equals(value.optString("ownerId"))) return null;
            if (value.optInt("schemaVersion") != 1) return null;
            return validState(owner, value.opt("studioTheme"), value.optLong("modified"));
        } catch (Exception ignored) {
            return null;
        }
    }

    private void writeLocal(State value) {
        AtomicFile file = new AtomicFile(localFile(value.ownerId()));
        File parent = file.getBaseFile().getParentFile();
        if (parent != null && !parent.isDirectory() && !parent.mkdirs()) return;
        FileOutputStream output = null;
        try {
            output = file.startWrite();
            output.write(value.json().toString().getBytes(StandardCharsets.UTF_8));
            file.finishWrite(output);
        } catch (Exception ignored) {
            if (output != null) file.failWrite(output);
        }
    }

    private File localFile(String owner) {
        return new File(context.getFilesDir(), "native-field/studio-preferences/"
                + sha256(owner) + ".json");
    }

    static State validState(String owner, Object value, long modified) {
        if (owner == null || owner.isEmpty() || modified < 0 || !(value instanceof String text)
                || !FieldTheme.canonical(text).equals(text)) return null;
        return new State(owner, text, modified);
    }

    static State stateFromSnapshot(String owner, DocumentSnapshot snapshot) {
        if (snapshot == null
                || !owner.equals(snapshot.getReference().getParent().getParent().getId())
                || !(snapshot.get("schemaVersion") instanceof Number schema)
                || schema.intValue() != 1) return null;
        Number modified = snapshot.get("modified") instanceof Number number ? number : null;
        return validState(owner, snapshot.get("studioTheme"), modified == null ? -1 : modified.longValue());
    }

    static long nextModified(long now, long previous) {
        return Math.max(Math.max(0, now), previous + 1);
    }

    private static String sha256(String value) {
        try {
            byte[] bytes = MessageDigest.getInstance("SHA-256")
                    .digest(value.getBytes(StandardCharsets.UTF_8));
            StringBuilder out = new StringBuilder(bytes.length * 2);
            for (byte b : bytes) out.append(String.format("%02x", b & 0xff));
            return out.toString();
        } catch (Exception error) {
            throw new IllegalStateException(error);
        }
    }
}
