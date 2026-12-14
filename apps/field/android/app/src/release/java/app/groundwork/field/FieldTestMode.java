package app.groundwork.field;

import android.content.Intent;
import com.google.firebase.auth.AuthCredential;

/** Release builds can't be pointed at the Firebase emulators; see src/debug/.../FieldTestMode.java. */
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
