package app.groundwork.field;

import android.content.Intent;
import android.util.Log;
import com.google.firebase.FirebaseApp;
import com.google.firebase.auth.AuthCredential;
import com.google.firebase.auth.FirebaseAuth;
import com.google.firebase.auth.GoogleAuthProvider;
import com.google.firebase.functions.FirebaseFunctions;
import com.google.firebase.storage.FirebaseStorage;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Automated end-to-end tests only (.github/workflows/e2e.yml, e2e/README.md). A debug build launched with the
 * intent extra GWE2EEmulatorHost talks to the local Firebase emulators instead of landscape-logics and signs in with an
 * account that exists only in the Auth emulator. The release source set has a FieldTestMode that is always off.
 */
final class FieldTestMode {
    private static final String TAG = "FieldTestMode";
    private static String host;
    private static String email = "field-e2e@example.com";

    private FieldTestMode() {}

    /** Call before anything touches Firebase Auth, Firestore, Storage or Functions. Only the first launch counts. */
    static synchronized void configure(Intent intent) {
        if (host != null || intent == null) return;
        String requested = intent.getStringExtra("GWE2EEmulatorHost");
        if (requested == null || requested.trim().isEmpty()) {
            Log.i(TAG, "No emulator host in the launch intent; using the real Firebase project");
            return;
        }
        if (FirebaseApp.getApps(FieldApplication.instance()).isEmpty()) {
            Log.w(TAG, "Firebase isn't set up in this build, so the emulators can't be used");
            return;
        }
        String requestedEmail = intent.getStringExtra("GWE2EEmail");
        if (requestedEmail != null && !requestedEmail.trim().isEmpty()) email = requestedEmail.trim();
        host = requested.trim();
        try {
            FirebaseAuth.getInstance().useEmulator(host, 9099);
            FirebaseStorage.getInstance().useEmulator(host, 9199);
            FirebaseFunctions.getInstance("us-central1").useEmulator(host, 5001);
            FieldCrm.firestoreEmulator(host, 8080);
            Log.i(TAG, "Using the Firebase emulators at " + host + " as " + email);
        } catch (IllegalStateException error) {
            Log.e(TAG, "Firebase was used before the emulators could be connected", error);
            host = null;
        }
    }

    static synchronized boolean active() {
        return host != null;
    }

    /** The Auth emulator accepts an unsigned JSON token as a Google ID token; the real Auth service never does. */
    static AuthCredential credential() {
        JSONObject claims = new JSONObject();
        try {
            claims.put("sub", "e2e-" + email.toLowerCase(java.util.Locale.ROOT));
            claims.put("email", email);
            claims.put("email_verified", true);
            claims.put("name", "Field E2E");
        } catch (JSONException ignored) {
        }
        return GoogleAuthProvider.getCredential(claims.toString(), null);
    }
}
