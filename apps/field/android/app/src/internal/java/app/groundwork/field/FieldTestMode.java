package app.groundwork.field;

import android.content.Intent;
import com.google.firebase.auth.AuthCredential;

/** Internal builds, like release builds, can't be pointed at the Firebase emulators (same as src/release). */
final class FieldTestMode {
    private FieldTestMode() {}

    static void configure(Intent intent) {}

    static boolean active() {
        return false;
    }

    static AuthCredential credential() {
        throw new IllegalStateException("Test sign-in is only in debug builds.");
    }
}
