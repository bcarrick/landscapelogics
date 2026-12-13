package app.groundwork.field;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import java.util.ArrayList;
import java.util.List;

import org.junit.Test;

public class FieldVisitPackagePolicyTest {
    @Test
    public void staleRejectionKeepsTheAcknowledgementThenEditRebasesAndUploads() {
        FieldVisitPackagePolicy.CloudSyncState before =
                new FieldVisitPackagePolicy.CloudSyncState(4, 0);

        FieldVisitUploadResult stale =
                FieldVisitPackagePolicy.uploadResult(5, 10);
        assertTrue(stale instanceof FieldVisitUploadResult.StaleRemoteRevision);
        FieldVisitPackagePolicy.CloudSyncState rejected =
                FieldVisitPackagePolicy.applyUploadResult(before, stale);

        assertEquals(4, rejected.syncedRevision());
        assertEquals(10, rejected.remoteRevision());
        assertTrue(FieldVisitPackagePolicy.needsCloudUpload(
                5, rejected.syncedRevision(), rejected.remoteRevision()));
        assertFalse(FieldVisitPackagePolicy.canUploadCloudRevision(
                5, rejected.syncedRevision(), rejected.remoteRevision()));

        int editedRevision = FieldVisitPackagePolicy.nextRevisionAfterEdit(
                5, rejected.remoteRevision());
        assertEquals(11, editedRevision);
        FieldVisitUploadResult accepted =
                FieldVisitPackagePolicy.uploadResult(
                        editedRevision, rejected.remoteRevision());
        assertTrue(accepted instanceof FieldVisitUploadResult.AcceptedLocalRevision);
        FieldVisitPackagePolicy.CloudSyncState uploaded =
                FieldVisitPackagePolicy.applyUploadResult(rejected, accepted);

        assertEquals(11, uploaded.syncedRevision());
        assertEquals(10, uploaded.remoteRevision());
        assertFalse(FieldVisitPackagePolicy.needsCloudUpload(
                editedRevision, uploaded.syncedRevision(), uploaded.remoteRevision()));
    }

    @Test
    public void legacyRemoteAcknowledgementBecomesAConflictFloor() {
        FieldVisitPackagePolicy.CloudSyncState normalized =
                FieldVisitPackagePolicy.normalizeLegacyAcknowledgement(
                        5, new FieldVisitPackagePolicy.CloudSyncState(10, 0));

        assertEquals(5, normalized.syncedRevision());
        assertEquals(10, normalized.remoteRevision());
        assertTrue(FieldVisitPackagePolicy.needsCloudUpload(
                5, normalized.syncedRevision(), normalized.remoteRevision()));
        assertEquals(11, FieldVisitPackagePolicy.nextRevisionAfterEdit(
                5, normalized.remoteRevision()));
    }

    @Test
    public void successfulPointerDeletesOldPackageButNeverCurrentPackage() {
        List<String> candidates = FieldVisitPackagePolicy.cleanupCandidates(
                true, "old.zip", "current.zip");

        assertEquals(List.of("old.zip"), FieldVisitPackagePolicy.packagesToDelete(
                candidates, "current.zip"));
    }

    @Test
    public void losingUploadDeletesOnlyItsNewPackage() {
        List<String> candidates = FieldVisitPackagePolicy.cleanupCandidates(
                false, "current.zip", "loser.zip");

        assertEquals(List.of("loser.zip"), FieldVisitPackagePolicy.packagesToDelete(
                candidates, "current.zip"));
        assertEquals(List.of(), FieldVisitPackagePolicy.packagesToDelete(
                List.of("current.zip"), "current.zip"));
    }

    @Test
    public void supersededSuccessfulUploadCanCleanBothOrphanedPackages() {
        List<String> candidates = FieldVisitPackagePolicy.cleanupCandidates(
                true, "old.zip", "middle.zip");

        assertEquals(List.of("old.zip", "middle.zip"),
                FieldVisitPackagePolicy.packagesToDelete(candidates, "newer.zip"));
    }

    @Test
    public void storagePathsAndRetryQueueAreBoundedAndSafe() {
        assertTrue(FieldVisitPackagePolicy.safeAccountId("account_1-A"));
        assertFalse(FieldVisitPackagePolicy.safeAccountId("../account"));
        assertFalse(FieldVisitPackagePolicy.safeAccountId("account\n"));
        assertTrue(FieldVisitPackagePolicy.safePathId("visit-1.zip"));
        assertFalse(FieldVisitPackagePolicy.safePathId("../visit.zip"));
        assertFalse(FieldVisitPackagePolicy.safePathId(".."));
        assertFalse(FieldVisitPackagePolicy.safePathId("package.zip\n"));
        assertNotNull(FieldVisitPackagePolicy.storagePath("account", "visit", "package.zip"));
        assertNull(FieldVisitPackagePolicy.storagePath("../account", "visit", "package.zip"));

        List<String> packages = new ArrayList<>();
        for (int index = 0; index <= FieldVisitPackagePolicy.MAX_STALE_PACKAGES; index++) {
            packages.add("package-" + index + ".zip");
        }
        assertEquals(FieldVisitPackagePolicy.MAX_STALE_PACKAGES,
                FieldVisitPackagePolicy.boundedQueue(List.of(), packages).size());
    }
}
