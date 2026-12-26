package app.groundwork.field;

import com.google.android.gms.tasks.Task;
import com.google.firebase.functions.FirebaseFunctions;
import com.google.firebase.functions.HttpsCallableOptions;
import com.google.firebase.functions.HttpsCallableReference;

import java.util.Collections;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/**
 * Landscape Logics' Cloud Functions (apps/web/functions in the monorepo), the only way Field reaches Gemini and the
 * Google Maps key. Each call carries the Firebase sign-in and a one-time App Check token; the functions check the
 * access list and apply per-user limits. Nothing that grants Google API access on its own is built in or saved.
 */
final class FieldFunctions {
    private static final String REGION = "us-central1";

    private FieldFunctions() {}

    /** Calls a function and gives back its result data. Failures keep their FirebaseFunctionsException. */
    static Task<Object> call(String name, Object data, long timeoutSeconds) {
        HttpsCallableOptions options = new HttpsCallableOptions.Builder()
                .setLimitedUseAppCheckTokens(true)
                .build();
        HttpsCallableReference function = FirebaseFunctions.getInstance(REGION).getHttpsCallable(name, options);
        function.setTimeout(timeoutSeconds, TimeUnit.SECONDS);
        return function.call(data).continueWith(task -> {
            if (!task.isSuccessful()) throw task.getException();
            return task.getResult().getData();
        });
    }

    /** The Google Maps key for one capture. Keep it in memory for that capture only; never save it. */
    static Task<String> mapsKey() {
        return call("mapsKey", Collections.emptyMap(), 20).continueWith(task -> {
            if (!task.isSuccessful()) throw task.getException();
            Object key = task.getResult() instanceof Map<?, ?> map ? map.get("key") : null;
            if (!(key instanceof String value) || value.isEmpty()) {
                throw new IllegalStateException("The server returned no Google Maps key.");
            }
            return value;
        });
    }
}
