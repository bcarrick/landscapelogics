package app.groundwork.field;

import com.google.firebase.appcheck.AppCheckProviderFactory;
import com.google.firebase.appcheck.debug.DebugAppCheckProviderFactory;

/** Internal (Firebase App Distribution) builds: the debug provider, as Play Integrity fails outside Google Play. */
final class FieldAppCheck {
    static AppCheckProviderFactory factory() {
        return DebugAppCheckProviderFactory.getInstance();
    }
}
