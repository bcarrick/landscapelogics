package app.groundwork.field;

import org.json.JSONArray;
import org.json.JSONObject;

final class FieldVisitAccess {
    static final String EXPLICITLY_UNOWNED = "explicitlyUnowned";
    static final String LEGACY_CLAIMABLE = "legacyClaimable";
    private static final String PREVIOUS_EXPLICITLY_UNOWNED = "cloudExplicitlyUnowned";

    record LegacyClaim(int visitCount, long migrationMarker) {}
    record LegacyOwnerUpgrade(String lastVerifiedUserId, boolean migrationComplete) {}

    private FieldVisitAccess() {}

    static boolean isVisible(JSONObject visit, String currentUserId) {
        if (visit == null) return false;
        if (visit.optBoolean("practice", false)) return true;
        return isVisible(
                visit.optString("cloudSyncOwner", ""),
                visit.optString("cloudProjectOwner", ""),
                currentUserId,
                visit.optBoolean(EXPLICITLY_UNOWNED, false)
                        || visit.optBoolean(PREVIOUS_EXPLICITLY_UNOWNED, false),
                visit.optBoolean(LEGACY_CLAIMABLE, false));
    }

    static boolean isVisible(String cloudSyncOwner, String cloudProjectOwner, String currentUserId) {
        return isVisible(
                cloudSyncOwner, cloudProjectOwner, currentUserId, false, false);
    }

    static boolean isVisible(
            String cloudSyncOwner, String cloudProjectOwner, String currentUserId,
            boolean explicitlyUnowned, boolean legacyClaimable) {
        String syncOwner = cloudSyncOwner == null ? "" : cloudSyncOwner;
        String projectOwner = cloudProjectOwner == null ? "" : cloudProjectOwner;
        if (syncOwner.isEmpty() && projectOwner.isEmpty()) {
            return (currentUserId == null || currentUserId.isEmpty())
                    && explicitlyUnowned && !legacyClaimable;
        }
        if (!syncOwner.isEmpty() && !projectOwner.isEmpty() && !syncOwner.equals(projectOwner)) {
            return false;
        }
        return currentUserId != null && !currentUserId.isEmpty()
                && (syncOwner.isEmpty() || syncOwner.equals(currentUserId))
                && (projectOwner.isEmpty() || projectOwner.equals(currentUserId));
    }

    static boolean isLocalLegacy(JSONObject visit, String currentUserId) {
        return visit != null
                && (currentUserId == null || currentUserId.isEmpty())
                && !visit.optBoolean("practice", false)
                && !hasOwner(visit)
                && !isExplicitlyUnowned(visit)
                && visit.optBoolean(LEGACY_CLAIMABLE, false);
    }

    static boolean canExport(JSONObject visit, String currentUserId) {
        return isVisible(visit, currentUserId) || isLocalLegacy(visit, currentUserId);
    }

    static void bindNewVisitOwner(JSONObject visit, String currentUserId) {
        if (visit == null || visit.optBoolean("practice", false)) return;
        if (hasOwner(visit)) return;
        visit.remove(PREVIOUS_EXPLICITLY_UNOWNED);
        visit.remove(LEGACY_CLAIMABLE);
        if (currentUserId == null || currentUserId.isEmpty()) {
            FieldData.set(visit, EXPLICITLY_UNOWNED, true);
            return;
        }
        FieldData.set(visit, "cloudRemoteRevision", 0);
        visit.remove(EXPLICITLY_UNOWNED);
        FieldData.set(visit, "cloudSyncOwner", currentUserId);
        if (!visit.optString("projectId", "").isEmpty()) {
            FieldData.set(visit, "cloudProjectOwner", currentUserId);
        }
    }

    static int prepareLegacyVisits(JSONArray visits) {
        if (visits == null) return 0;
        int changed = 0;
        for (int index = 0; index < visits.length(); index++) {
            JSONObject visit = visits.optJSONObject(index);
            if (visit == null || visit.optBoolean("practice", false) || hasOwner(visit)) continue;
            if (isExplicitlyUnowned(visit)) {
                if (!visit.optBoolean(EXPLICITLY_UNOWNED, false)) {
                    FieldData.set(visit, EXPLICITLY_UNOWNED, true);
                    changed++;
                }
                if (visit.has(LEGACY_CLAIMABLE)) {
                    visit.remove(LEGACY_CLAIMABLE);
                    changed++;
                }
                if (visit.has(PREVIOUS_EXPLICITLY_UNOWNED)) {
                    visit.remove(PREVIOUS_EXPLICITLY_UNOWNED);
                    changed++;
                }
            } else if (!visit.optBoolean(LEGACY_CLAIMABLE, false)) {
                FieldData.set(visit, LEGACY_CLAIMABLE, true);
                changed++;
            }
        }
        return changed;
    }

    static int claimableVisitCount(JSONArray visits) {
        if (visits == null) return 0;
        int count = 0;
        for (int index = 0; index < visits.length(); index++) {
            if (isLegacyClaimable(visits.optJSONObject(index))) count++;
        }
        return count;
    }

    static LegacyClaim claimLegacyVisits(JSONArray visits, String currentUserId, long migrationMarker) {
        if (visits == null || currentUserId == null || currentUserId.isEmpty()) {
            return new LegacyClaim(0, migrationMarker);
        }
        int count = 0;
        for (int index = 0; index < visits.length(); index++) {
            JSONObject visit = visits.optJSONObject(index);
            if (!canClaim(visit, currentUserId)) continue;
            FieldData.set(visit, "cloudSyncOwner", currentUserId);
            if (!visit.optString("projectId", "").isEmpty()) {
                FieldData.set(visit, "cloudProjectOwner", currentUserId);
            }
            visit.remove(EXPLICITLY_UNOWNED);
            visit.remove(PREVIOUS_EXPLICITLY_UNOWNED);
            visit.remove(LEGACY_CLAIMABLE);
            FieldData.set(visit, "cloudSyncedRevision", 0);
            FieldData.set(visit, "cloudRemoteRevision", 0);
            count++;
        }
        return count == 0
                ? new LegacyClaim(0, migrationMarker)
                : new LegacyClaim(count, migrationMarker + 1);
    }

    static boolean canClaim(JSONObject visit, String currentUserId) {
        return currentUserId != null && !currentUserId.isEmpty()
                && isLegacyClaimable(visit);
    }

    private static boolean isLegacyClaimable(JSONObject visit) {
        return visit != null
                && !visit.optBoolean("practice", false)
                && !hasOwner(visit)
                && !isExplicitlyUnowned(visit)
                && visit.optBoolean(LEGACY_CLAIMABLE, false);
    }

    private static boolean isExplicitlyUnowned(JSONObject visit) {
        return visit != null && (visit.optBoolean(EXPLICITLY_UNOWNED, false)
                || visit.optBoolean(PREVIOUS_EXPLICITLY_UNOWNED, false));
    }

    static LegacyOwnerUpgrade upgradeLegacyOwners(
            JSONArray visits, String previousUserId, boolean migrationComplete, String currentUserId) {
        prepareLegacyVisits(visits);
        String nextUser = currentUserId == null || currentUserId.isEmpty()
                ? (previousUserId == null ? "" : previousUserId)
                : currentUserId;
        return new LegacyOwnerUpgrade(nextUser, true);
    }

    static boolean migrateLegacyOwners(
            JSONArray visits, String migrationUserId, boolean alreadyMigrated, String currentUserId) {
        return prepareLegacyVisits(visits) > 0;
    }

    static boolean hasOwner(JSONObject visit) {
        return visit != null && (!visit.optString("cloudSyncOwner", "").isEmpty()
                || !visit.optString("cloudProjectOwner", "").isEmpty());
    }
}
