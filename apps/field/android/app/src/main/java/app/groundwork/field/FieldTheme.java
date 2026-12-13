package app.groundwork.field;

import android.app.Activity;
import android.content.Context;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.os.Build;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.TextView;

import androidx.appcompat.app.AlertDialog;
import androidx.appcompat.app.AppCompatDelegate;

import java.util.List;

final class FieldTheme {
    record Definition(String id, String name, String description) {}

    record Palette(
            boolean dark, int background, int paper, int well, int raised, int line,
            int ink, int muted, int hero, int heroInk, int heroMuted, int primary,
            int primaryInk, int secondary, int secondaryInk, int pill, int pillInk,
            int banner, int bannerInk, int warning, int warningInk, int danger,
            int dangerInk, int accent, int mapBackground, int mapGrid) {}

    static final List<Definition> THEMES = List.of(
            new Definition("dark", "Landscape Logics", "Forest & charcoal"),
            new Definition("light", "Daylight", "White & cobalt"),
            new Definition("blueprint", "Blueprint", "Navy & cyan"),
            new Definition("terracotta", "Terracotta", "Parchment & clay"),
            new Definition("dusk", "Dusk", "Plum & orchid"),
            new Definition("signal", "Signal", "High contrast")
    );

    private static volatile String currentId = "dark";

    private FieldTheme() {}

    static String canonical(String value) {
        if ("system".equals(value)) return "dark";
        for (Definition definition : THEMES) if (definition.id().equals(value)) return definition.id();
        return "dark";
    }

    static Definition definition(String value) {
        String id = canonical(value);
        for (Definition definition : THEMES) if (definition.id().equals(id)) return definition;
        return THEMES.get(0);
    }

    static synchronized void setCurrent(String value) {
        currentId = canonical(value);
    }

    static String currentId() { return currentId; }

    static Palette current() { return palette(currentId); }

    static Palette palette(String value) {
        return switch (canonical(value)) {
            case "light" -> new Palette(
                    false, 0xFFEDF1F7, 0xFFFFFFFF, 0xFFF3F6FA, 0xFFDEE6F1, 0xFFBCC9D8,
                    0xFF11223D, 0xFF354866, 0xFF173B75, 0xFFFFFFFF, 0xFFD5E3F8,
                    0xFF174FC1, 0xFFFFFFFF, 0xFFE1E9F6, 0xFF153D78, 0xFFE7EEF9, 0xFF163D77,
                    0xFFE5EFFC, 0xFF183B69, 0xFFFFF2D4, 0xFF70400A, 0xFF982B35, 0xFFFFFFFF,
                    0xFF174FC1, 0xFFE8EEF5, 0x1A11223D);
            case "blueprint" -> new Palette(
                    true, 0xFF081529, 0xFF10223A, 0xFF182F4A, 0xFF233F5B, 0xFF41617C,
                    0xFFF1F8FF, 0xFFC5DCEE, 0xFF0B2038, 0xFFF1F8FF, 0xFFA4C2D9,
                    0xFF72DBFA, 0xFF09253E, 0xFF233F5B, 0xFFF1F8FF, 0xFF18354E, 0xFFB9ECFC,
                    0xFF18354E, 0xFFDDF7FF, 0xFF473A15, 0xFFFFE7A1, 0xFF963B46, 0xFFFFFFFF,
                    0xFF72DBFA, 0xFF081529, 0x228DE5FF);
            case "terracotta" -> new Palette(
                    false, 0xFFF4EADC, 0xFFFFFBF3, 0xFFF5EADE, 0xFFEAD8C7, 0xFFCCB4A0,
                    0xFF35251F, 0xFF584237, 0xFF71321F, 0xFFFFFAF2, 0xFFEBD5C6,
                    0xFF973F27, 0xFFFFFAF2, 0xFFF0DFD2, 0xFF6D2C1B, 0xFFF0DED1, 0xFF6D2C1B,
                    0xFFF7E5D8, 0xFF6A2B1A, 0xFFFFEBC7, 0xFF6C3D0A, 0xFF9A3431, 0xFFFFFFFF,
                    0xFF973F27, 0xFFF0E4D6, 0x1A584237);
            case "dusk" -> new Palette(
                    true, 0xFF1A1225, 0xFF291D37, 0xFF342542, 0xFF493554, 0xFF765A80,
                    0xFFFFF4FF, 0xFFE2CDE8, 0xFF2A1734, 0xFFFFF4FF, 0xFFD6BADB,
                    0xFFEDABDF, 0xFF36152F, 0xFF493554, 0xFFFFE8FC, 0xFF493554, 0xFFFFDDF5,
                    0xFF3A2747, 0xFFFFE3FA, 0xFF4B3820, 0xFFFFE0A6, 0xFFA94454, 0xFFFFFFFF,
                    0xFFEDABDF, 0xFF1A1225, 0x22F8BCE9);
            case "signal" -> new Palette(
                    true, 0xFF080808, 0xFF121212, 0xFF1D1D1D, 0xFF303030, 0xFFC9C9C9,
                    0xFFFFFFFF, 0xFFF4F4F4, 0xFF000000, 0xFFFFFFFF, 0xFFFFFFFF,
                    0xFFFFE24A, 0xFF101010, 0xFF303030, 0xFFFFFFFF, 0xFF303030, 0xFFFFFFFF,
                    0xFF303030, 0xFFFFFFFF, 0xFF4D3B00, 0xFFFFFFFF, 0xFFCC0000, 0xFFFFFFFF,
                    0xFFFFE24A, 0xFF080808, 0x33838383);
            default -> new Palette(
                    true, 0xFF151619, 0xFF1D1F23, 0xFF25282E, 0xFF2E323A, 0xFF555D67,
                    0xFFEEF1F5, 0xFFA5AEB9, 0xFF1A2C25, 0xFFF5F9F1, 0xFFC9DCCD,
                    0xFF3F755C, 0xFFF5F9F1, 0xFF2A3730, 0xFFE7F2E8, 0xFF273C32, 0xFFDAEDDE,
                    0xFF243A31, 0xFFDBEFDF, 0xFF514018, 0xFFFFE7A4, 0xFFA93834, 0xFFFFF3F0,
                    0xFFA6CBB0, 0xFF15221B, 0x22A2C4A7);
        };
    }

    static void applyActivity(Activity activity) {
        Palette palette = current();
        AppCompatDelegate.setDefaultNightMode(palette.dark()
                ? AppCompatDelegate.MODE_NIGHT_YES : AppCompatDelegate.MODE_NIGHT_NO);
        activity.getWindow().setStatusBarColor(palette.background());
        activity.getWindow().setNavigationBarColor(palette.background());
        View decor = activity.getWindow().getDecorView();
        int visibility = decor.getSystemUiVisibility();
        if (palette.dark()) visibility &= ~View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
        else visibility |= View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (palette.dark()) visibility &= ~View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
            else visibility |= View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
        }
        decor.setSystemUiVisibility(visibility);
    }

    static int color(int resourceId) {
        Palette palette = current();
        if (resourceId == R.color.gw_bg) return palette.background();
        if (resourceId == R.color.gw_paper) return palette.paper();
        if (resourceId == R.color.gw_well) return palette.well();
        if (resourceId == R.color.gw_raised) return palette.raised();
        if (resourceId == R.color.gw_line) return palette.line();
        if (resourceId == R.color.gw_ink) return palette.ink();
        if (resourceId == R.color.gw_muted) return palette.muted();
        if (resourceId == R.color.gw_hero) return palette.hero();
        if (resourceId == R.color.gw_hero_ink) return palette.heroInk();
        if (resourceId == R.color.gw_hero_muted) return palette.heroMuted();
        if (resourceId == R.color.gw_primary_bg) return palette.primary();
        if (resourceId == R.color.gw_primary_ink) return palette.primaryInk();
        if (resourceId == R.color.gw_secondary_bg) return palette.secondary();
        if (resourceId == R.color.gw_secondary_ink) return palette.secondaryInk();
        if (resourceId == R.color.gw_pill_bg) return palette.pill();
        if (resourceId == R.color.gw_pill_ink) return palette.pillInk();
        if (resourceId == R.color.gw_banner_bg) return palette.banner();
        if (resourceId == R.color.gw_banner_ink) return palette.bannerInk();
        if (resourceId == R.color.gw_warning_bg) return palette.warning();
        if (resourceId == R.color.gw_warning_ink) return palette.warningInk();
        if (resourceId == R.color.gw_danger_bg) return palette.danger();
        if (resourceId == R.color.gw_danger_ink) return palette.dangerInk();
        if (resourceId == R.color.gw_accent_dot) return palette.accent();
        return 0;
    }

    static void styleDialog(AlertDialog dialog) {
        if (dialog == null || !dialog.isShowing()) return;
        Palette palette = current();
        if (dialog.getWindow() != null) {
            dialog.getWindow().setBackgroundDrawable(new ColorDrawable(palette.paper()));
        }
        styleTree(dialog.getWindow() == null ? null : dialog.getWindow().getDecorView(), palette);
        View positive = dialog.getButton(AlertDialog.BUTTON_POSITIVE);
        if (positive != null) ((TextView) positive).setTextColor(palette.primary());
        View neutral = dialog.getButton(AlertDialog.BUTTON_NEUTRAL);
        if (neutral != null) ((TextView) neutral).setTextColor(palette.secondaryInk());
        View negative = dialog.getButton(AlertDialog.BUTTON_NEGATIVE);
        if (negative != null) ((TextView) negative).setTextColor(palette.ink());
    }

    static void styleTree(View view, Palette palette) {
        if (view == null) return;
        if (view instanceof EditText edit) {
            edit.setTextColor(palette.ink());
            edit.setHintTextColor(palette.muted());
        } else if (view instanceof android.widget.Button button) {
            button.setTextColor(palette.primary());
        } else if (view instanceof TextView text) {
            text.setTextColor(palette.ink());
            if (text.getTextSize() > 18) text.setTypeface(Typeface.DEFAULT_BOLD);
        } else if (view instanceof LinearLayout layout) {
            layout.setBackgroundColor(palette.paper());
        }
        if (view instanceof ViewGroup group) {
            for (int index = 0; index < group.getChildCount(); index++) {
                styleTree(group.getChildAt(index), palette);
            }
        }
    }

    static String migrateLegacy(String value) {
        return switch (value == null ? "" : value) {
            case "system" -> "dark";
            case "light" -> "light";
            case "dark" -> "dark";
            default -> canonical(value);
        };
    }
}
