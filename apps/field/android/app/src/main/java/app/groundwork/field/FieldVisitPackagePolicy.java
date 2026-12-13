package app.groundwork.field;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Objects;

final class FieldVisitPackagePolicy {
    static final int MAX_STALE_PACKAGES = 32;

    record CloudSyncState(int syncedRevision, int remoteRevision) {}

    private FieldVisitPackagePolicy() {}

    static FieldVisitUploadResult uploadResult(int localRevision, Integer remoteRevision) {
        if (remoteRevision != null && remoteRevision >= localRevision) {
            return new FieldVisitUploadResult.StaleRemoteRevision(remoteRevision);
        }
        return new FieldVisitUploadResult.AcceptedLocalRevision(localRevision);
    }

    static CloudSyncState applyUploadResult(
            CloudSyncState state, FieldVisitUploadResult result) {
        if (result instanceof FieldVisitUploadResult.AcceptedLocalRevision accepted) {
            return new CloudSyncState(accepted.revision(), state.remoteRevision());
        }
        FieldVisitUploadResult.StaleRemoteRevision stale =
                (FieldVisitUploadResult.StaleRemoteRevision) result;
        return new CloudSyncState(
                state.syncedRevision(),
                Math.max(state.remoteRevision(), stale.revision()));
    }

    static CloudSyncState normalizeLegacyAcknowledgement(
            int localRevision, CloudSyncState state) {
        if (state.syncedRevision() <= localRevision) return state;
        return new CloudSyncState(
                localRevision,
                Math.max(state.remoteRevision(), state.syncedRevision()));
    }

    static int nextRevisionAfterEdit(int currentRevision, int remoteRevision) {
        return Math.max(currentRevision, remoteRevision) + 1;
    }

    static boolean hasCloudRevisionConflict(int localRevision, int remoteRevision) {
        return remoteRevision >= localRevision;
    }

    static boolean needsCloudUpload(
            int localRevision, int syncedRevision, int remoteRevision) {
        return syncedRevision < localRevision
                || hasCloudRevisionConflict(localRevision, remoteRevision);
    }

    static boolean canUploadCloudRevision(
            int localRevision, int syncedRevision, int remoteRevision) {
        return syncedRevision < localRevision && remoteRevision < localRevision;
    }

    static boolean safeAccountId(String value) {
        return safeCharacters(value, 256, false);
    }

    static boolean safePathId(String value) {
        return safeCharacters(value, 200, true)
                && !".".equals(value) && !"..".equals(value);
    }

    private static boolean safeCharacters(String value, int maxLength, boolean dot) {
        if (value == null || value.isEmpty() || value.length() > maxLength) return false;
        for (int index = 0; index < value.length(); index++) {
            char character = value.charAt(index);
            if ((character >= 'A' && character <= 'Z')
                    || (character >= 'a' && character <= 'z')
                    || (character >= '0' && character <= '9')
                    || character == '_' || character == '-'
                    || (dot && character == '.')) continue;
            return false;
        }
        return true;
    }

    static String storagePath(String ownerId, String visitId, String packageId) {
        if (!safeAccountId(ownerId) || !safePathId(visitId) || !safePathId(packageId)) {
            return null;
        }
        return "users/" + ownerId + "/fieldVisits/" + visitId + "/" + packageId;
    }

    static List<String> cleanupCandidates(
            boolean pointerSucceeded, String priorPackageId, String uploadedPackageId) {
        LinkedHashSet<String> candidates = new LinkedHashSet<>();
        if (pointerSucceeded && safePathId(priorPackageId)) candidates.add(priorPackageId);
        if (safePathId(uploadedPackageId)) candidates.add(uploadedPackageId);
        return new ArrayList<>(candidates);
    }

    static List<String> packagesToDelete(List<String> candidates, String currentPackageId) {
        LinkedHashSet<String> packages = new LinkedHashSet<>();
        for (String candidate : candidates) {
            if (safePathId(candidate) && !Objects.equals(candidate, currentPackageId)) {
                packages.add(candidate);
            }
        }
        return new ArrayList<>(packages);
    }

    static List<String> boundedQueue(List<String> existing, List<String> additions) {
        LinkedHashSet<String> queued = new LinkedHashSet<>();
        for (String packageId : existing) {
            if (safePathId(packageId)) queued.add(packageId);
        }
        for (String packageId : additions) {
            if (safePathId(packageId)) queued.add(packageId);
        }
        List<String> result = new ArrayList<>(queued);
        return result.size() <= MAX_STALE_PACKAGES
                ? result
                : new ArrayList<>(result.subList(result.size() - MAX_STALE_PACKAGES, result.size()));
    }
}
