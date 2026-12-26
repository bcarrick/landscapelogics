package app.groundwork.field;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.text.InputType;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

import androidx.appcompat.app.AlertDialog;
import androidx.core.content.ContextCompat;

import com.google.firebase.FirebaseApp;
import com.google.firebase.auth.FirebaseAuth;
import com.google.firebase.functions.FirebaseFunctionsException;

import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.Executor;
import java.util.function.Consumer;

final class FieldNoteSummary {
    // Gemini runs in Landscape Logics' summarizeNotes Cloud Function (apps/web/functions), which checks the Google sign-in,
    // the access list and App Check and holds the prompt. No Gemini key or second Firebase project is in the app.
    private static final int MAX_INPUT_SIZE = 24_000;
    private static final String CONSENT =
            "Send the saved note text and transcripts in this scope to Google Gemini to create a draft summary.";
    private static final String SIGN_IN =
            "Sign in with Google under Field settings > Landscape Logics cloud sync to use AI summaries. Your notes stay saved.";

    static boolean isAvailable(Context context) {
        return !FirebaseApp.getApps(context).isEmpty();
    }

    /**
     * The notes sent for a summary: every walk and talk stretch of the visit first, in the order it was said and each
     * with its photo number (as in the visit's context.md), then the other notes in this scope.
     */
    static String scopedText(JSONArray notes, JSONArray photos, String zoneId) {
        java.util.List<JSONObject> walk = new java.util.ArrayList<>();
        for (int i = 0; i < notes.length(); i++) {
            JSONObject note = notes.optJSONObject(i);
            if (note == null || note.isNull("walkId") || note.optString("walkId", "").isEmpty()) continue;
            if (note.optString("text", "").trim().isEmpty()) continue;
            walk.add(note);
        }
        walk.sort((a, b) -> Long.compare(a.optLong("created"), b.optLong("created")));
        StringBuilder text = new StringBuilder();
        if (!walk.isEmpty()) {
            text.append("Walk and talk (said while walking the yard, in order):");
            for (JSONObject note : walk) {
                String photoId = note.isNull("photoId") ? "" : note.optString("photoId", "");
                int index = -1;
                for (int p = 0; photos != null && p < photos.length(); p++) {
                    JSONObject photo = photos.optJSONObject(p);
                    if (photo != null && photoId.equals(photo.optString("id"))) { index = p; break; }
                }
                text.append("\n- ").append(index >= 0 ? "Photo " + (index + 1) + ": " : "").append(note.optString("text").trim());
            }
        }
        JSONArray others = new JSONArray();
        for (int i = 0; i < notes.length(); i++) {
            JSONObject note = notes.optJSONObject(i);
            if (note != null && (note.isNull("walkId") || note.optString("walkId", "").isEmpty())) others.put(note);
        }
        String rest = scopedText(others, zoneId);
        if (!rest.isEmpty()) {
            if (text.length() > 0) text.append("\n\n");
            text.append(rest);
        }
        return text.toString();
    }

    static String scopedText(JSONArray notes, String zoneId) {
        StringBuilder text = new StringBuilder();
        for (int i = notes.length() - 1; i >= 0; i--) {
            JSONObject note = notes.optJSONObject(i);
            if (note == null || note.isNull("text")) continue;
            String noteZone = note.isNull("zoneId") ? null : note.optString("zoneId", null);
            if (!Objects.equals(zoneId, noteZone)) continue;
            String value = note.optString("text").trim();
            if (value.isEmpty()) continue;
            if (text.length() > 0) text.append("\n\n");
            text.append(value);
        }
        return text.toString();
    }

    static AlertDialog show(Activity activity, Executor background, String notes, String visitId) {
        return new SummaryDialog(activity, background, notes, visitId).dialog;
    }

    private static final class SummaryDialog {
        private final Activity activity;
        private final Executor background;
        private final String notes;
        private final String visitId;
        private final String summaryId = UUID.randomUUID().toString();
        private final AlertDialog dialog;
        private FieldCrm.Picker picker;
        private AlertDialog reviewDialog;
        private FieldCrm.ProjectContext crm;
        private String reviewedAttempt;

        SummaryDialog(Activity activity, Executor background, String notes, String visitId) {
            this.activity = activity;
            this.background = background;
            this.notes = notes;
            this.visitId = visitId;
            AlertDialog.Builder builder = new AlertDialog.Builder(activity)
                    .setTitle("AI note summary")
                    .setMessage(CONSENT)
                    .setNegativeButton("Close", null)
                    .setPositiveButton("Send to Gemini", null);
            if (FieldCrm.isAvailable(activity)) builder.setNeutralButton("Add CRM context", null);
            dialog = builder.show();
            FieldTheme.styleDialog(dialog);
            dialog.setOnDismissListener(ignored -> {
                if (picker != null) picker.dismiss();
                if (reviewDialog != null) reviewDialog.dismiss();
            });
            review();
        }

        private void review() {
            Button send = dialog.getButton(AlertDialog.BUTTON_POSITIVE);
            Button context = dialog.getButton(AlertDialog.BUTTON_NEUTRAL);
            String fieldNotes = notes.isEmpty() ? "" : "Field notes\n" + notes;
            String prompt = fieldNotes;
            String message = notes.isEmpty() ? "Add CRM context to start the summary." : CONSENT;
            if (crm != null) {
                if (crm.text().isEmpty()) {
                    message = crm.projectName() + "\n\nThis project has no client wish list or open change requests."
                            + (notes.isEmpty() ? "" : "\n\n" + CONSENT);
                } else {
                    prompt = "CRM context\n" + crm.text() + (notes.isEmpty() ? "" : "\n\n" + fieldNotes);
                    message = crm.projectName() + "\n\n" + crm.text()
                            + "\n\nSend this CRM text and any saved notes and transcripts in this scope to Google Gemini.";
                }
            }
            if (FieldCrm.isAvailable(activity)) {
                context.setText(crm == null ? "Add CRM context" : "Remove CRM");
                context.setOnClickListener(view -> {
                    if (crm != null) {
                        crm = null;
                        review();
                    } else {
                        picker = new FieldCrm.Picker(activity, background, selected -> {
                            crm = selected;
                            review();
                        });
                    }
                });
            }
            boolean tooLarge = prompt.getBytes(StandardCharsets.UTF_8).length > MAX_INPUT_SIZE;
            if (tooLarge) {
                message = "This context is too long to summarize together. Choose a smaller note scope or remove the CRM context.\n\n" + message;
            }
            boolean signedIn = FirebaseAuth.getInstance().getCurrentUser() != null;
            if (!signedIn) message = SIGN_IN + "\n\n" + message;
            dialog.setMessage(message);
            send.setEnabled(signedIn && !prompt.isEmpty() && !tooLarge);
            send.setText("Send to Gemini");
            String selectedPrompt = prompt;
            send.setOnClickListener(view -> {
                context.setEnabled(false);
                generate(activity, dialog, send, selectedPrompt,
                        () -> context.setEnabled(true), messageForRetry(),
                        result -> showResult(result, send, context));
            });
        }

        private void showResult(String text, Button copy, Button context) {
            dialog.setMessage("AI draft. Review against the original notes.\n\n" + text);
            copy.setText("Copy summary");
            copy.setEnabled(true);
            copy.setOnClickListener(view -> copy(text));
            if (crm != null) {
                context.setText("Review and save");
                context.setEnabled(true);
                context.setOnClickListener(view -> editSummary(text, context, copy));
            }
        }

        private void copy(String text) {
            ClipboardManager clipboard = activity.getSystemService(ClipboardManager.class);
            clipboard.setPrimaryClip(ClipData.newPlainText("AI note summary", text));
        }

        private void editSummary(String text, Button reviewAction, Button copyAction) {
            LinearLayout content = new LinearLayout(activity);
            content.setOrientation(LinearLayout.VERTICAL);
            int padding = Math.round(20 * activity.getResources().getDisplayMetrics().density);
            content.setPadding(padding, 0, padding, 0);
            EditText editor = new EditText(activity);
            editor.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE);
            editor.setMinLines(4);
            editor.setMaxLines(10);
            editor.setText(reviewedAttempt == null ? text : reviewedAttempt);
            editor.setEnabled(reviewedAttempt == null);
            editor.setHint("Reviewed summary");
            content.addView(editor);
            TextView status = new TextView(activity);
            content.addView(status);
            reviewDialog = new AlertDialog.Builder(activity)
                    .setTitle("Review summary for " + crm.projectName())
                    .setView(content)
                    .setNegativeButton("Close", null)
                    .setPositiveButton("Save reviewed summary", null).show();
            FieldTheme.styleDialog(reviewDialog);
            AlertDialog editorDialog = reviewDialog;
            Button save = editorDialog.getButton(AlertDialog.BUTTON_POSITIVE);
            Button close = editorDialog.getButton(AlertDialog.BUTTON_NEGATIVE);
            if (reviewedAttempt != null) save.setText("Retry save");
            save.setOnClickListener(view -> {
                String reviewed = editor.getText().toString().trim();
                if (reviewed.isEmpty() || reviewed.getBytes(StandardCharsets.UTF_8).length > MAX_INPUT_SIZE) {
                    status.setText("Enter a summary under 24,000 bytes.");
                    return;
                }
                reviewedAttempt = reviewed;
                editor.setEnabled(false);
                save.setEnabled(false);
                close.setEnabled(false);
                editorDialog.setCancelable(false);
                status.setText("Saving to Landscape Logics…");
                FieldCrm.saveSummary(reviewed, summaryId, visitId, crm)
                        .addOnCompleteListener(ContextCompat.getMainExecutor(activity), result -> {
                            if (!editorDialog.isShowing()) return;
                            if (result.isSuccessful()) {
                                editorDialog.dismiss();
                                dialog.setMessage("Saved to the Landscape Logics project.\n\n" + reviewed);
                                reviewAction.setEnabled(false);
                                copyAction.setOnClickListener(button -> copy(reviewed));
                            } else {
                                status.setText("Couldn’t save to Landscape Logics. Check your connection and project access, then retry.");
                                save.setText("Retry save");
                                save.setEnabled(true);
                                close.setEnabled(true);
                                editorDialog.setCancelable(true);
                            }
                        });
            });
        }

        private String messageForRetry() {
            return crm == null ? CONSENT : "Try sending the selected CRM context and field notes to Google Gemini again.";
        }
    }

    private static void generate(
            Context context, AlertDialog dialog, Button action, String notes, Runnable retry, String consent,
            Consumer<String> success) {
        action.setEnabled(false);
        dialog.setMessage("Generating summary…");
        FieldFunctions.call("summarizeNotes", Map.of("text", notes), 120)
                .addOnCompleteListener(ContextCompat.getMainExecutor(context), task -> {
                    if (!dialog.isShowing()) return;
                    if (!task.isSuccessful()) {
                        showRetry(dialog, action, errorMessage(task.getException(), "AI summaries",
                                "Couldn’t generate a summary. Check your connection and try again."), consent);
                        retry.run();
                        return;
                    }
                    Object summary = task.getResult() instanceof Map<?, ?> map ? map.get("summary") : null;
                    String text = summary instanceof String value ? value.trim() : "";
                    if (text.isEmpty()) {
                        showRetry(dialog, action, "Gemini returned no summary for this context.", consent);
                        retry.run();
                        return;
                    }
                    success.accept(text);
                });
    }

    static final String API_KEY_MISSING_MESSAGE =
            "Set up your Google Maps key first: open Landscape Logics on the web or Windows, Settings → Google Maps key.";

    /** True when a function refused because the signed-in person has no Google Maps key (details.code api-key-missing). */
    static boolean isApiKeyMissing(FirebaseFunctionsException e) {
        return hasDetailsCode(e, "api-key-missing");
    }

    /** True when the function's HttpsError details carry this machine-readable code. */
    static boolean hasDetailsCode(FirebaseFunctionsException e, String code) {
        Object details = e.getDetails();
        return details instanceof java.util.Map<?, ?> map && code.equals(map.get("code"));
    }

    /** What went wrong with a Landscape Logics function call, in words a crew member can act on. */
    static String errorMessage(Exception error, String feature, String fallback) {
        if (error instanceof FirebaseFunctionsException e) {
            switch (e.getCode()) {
                case UNAUTHENTICATED:
                    return FirebaseAuth.getInstance().getCurrentUser() == null
                            ? "Your Google session ended. Sign in again to use " + feature + "."
                            : "This copy of Landscape Logics Field couldn’t be verified. Install it from the tester link or update it.";
                case FAILED_PRECONDITION:
                    // No Google Maps key of the person's own yet (details.code from the functions' userKeys.ts).
                    if (isApiKeyMissing(e)) return API_KEY_MISSING_MESSAGE;
                    return e.getMessage() == null ? "Landscape Logics refused this request." : e.getMessage();
                case PERMISSION_DENIED:
                case INVALID_ARGUMENT:
                case RESOURCE_EXHAUSTED:
                    return e.getMessage() == null ? "Landscape Logics refused this request." : e.getMessage();
                case NOT_FOUND:
                    return feature.substring(0, 1).toUpperCase() + feature.substring(1) + " aren’t set up on the server yet.";
                case UNAVAILABLE:
                    // The server couldn't check the App Check token right now (fail-closed replay check).
                    if (hasDetailsCode(e, "APP_CHECK_TRACKING_UNAVAILABLE")) {
                        return "Landscape Logics couldn’t verify this request right now. Please try again in a moment.";
                    }
                    break;
                case DEADLINE_EXCEEDED:
                    return "Gemini took too long. Try again, or summarize a smaller note scope.";
                default:
                    break;
            }
        }
        return fallback;
    }

    private static void showRetry(AlertDialog dialog, Button action, String message, String consent) {
        dialog.setMessage(message + "\n\n" + consent);
        action.setText("Try again");
        action.setEnabled(true);
    }
}
