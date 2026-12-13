package app.groundwork.field;

import android.app.Application;
import com.google.firebase.FirebaseApp;
import com.google.firebase.appcheck.FirebaseAppCheck;

public final class FieldApplication extends Application {
    private static FieldApplication instance;

    static FieldApplication instance() {
        return instance;
    }

    @Override
    public void onCreate() {
        super.onCreate();
        instance = this;
        if (FieldNoteSummary.isAvailable(this)) {
            FirebaseAppCheck.getInstance(FirebaseApp.getInstance())
                    .installAppCheckProviderFactory(FieldAppCheck.factory());
        }
    }
}
