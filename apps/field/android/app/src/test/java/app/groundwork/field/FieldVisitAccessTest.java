package app.groundwork.field;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

public class FieldVisitAccessTest {
    @Test
    public void unclassifiedUnownedVisitsAreNotAccountVisible() throws Exception {
        JSONObject visit = new JSONObject();

        assertFalse(FieldVisitAccess.isVisible(visit, null));
        assertFalse(FieldVisitAccess.isVisible(visit, "owner-a"));
    }

    @Test
    public void ownedVisitsRequireTheMatchingVerifiedUser() {
        assertTrue(FieldVisitAccess.isVisible("owner-a", "", "owner-a"));
        assertTrue(FieldVisitAccess.isVisible("", "owner-a", "owner-a"));
        assertTrue(FieldVisitAccess.isVisible("owner-a", "owner-a", "owner-a"));
        assertFalse(FieldVisitAccess.isVisible("owner-a", "", null));
        assertFalse(FieldVisitAccess.isVisible("", "owner-a", "owner-b"));
        assertFalse(FieldVisitAccess.isVisible("owner-a", "", "owner-b"));
    }

    @Test
    public void incompatibleDualOwnersAreVisibleToNobody() {
        assertFalse(FieldVisitAccess.isVisible("owner-a", "owner-b", null));
        assertFalse(FieldVisitAccess.isVisible("owner-a", "owner-b", "owner-a"));
        assertFalse(FieldVisitAccess.isVisible("owner-a", "owner-b", "owner-b"));
        assertFalse(FieldVisitAccess.isVisible("owner-a", "owner-b", "owner-c"));
    }

    @Test
    public void practiceVisitsRemainVisibleForEveryone() throws Exception {
        JSONObject practice = new JSONObject()
                .put("practice", true)
                .put("cloudSyncOwner", "owner-a");

        assertTrue(FieldVisitAccess.isVisible(practice, null));
        assertTrue(FieldVisitAccess.isVisible(practice, "owner-b"));
    }

    @Test
    public void newSignedOutVisitsAreExplicitlyUnownedAndNeverLegacyClaimable() throws Exception {
        JSONObject visit = new JSONObject().put("projectId", "project-a");

        FieldVisitAccess.bindNewVisitOwner(visit, null);

        assertTrue(visit.optBoolean(FieldVisitAccess.EXPLICITLY_UNOWNED));
        assertFalse(visit.optBoolean(FieldVisitAccess.LEGACY_CLAIMABLE));
        assertTrue(FieldVisitAccess.isVisible(visit, null));
        assertFalse(FieldVisitAccess.isVisible(visit, "owner-a"));

        FieldVisitAccess.LegacyClaim claim =
                FieldVisitAccess.claimLegacyVisits(new JSONArray().put(visit), "owner-a", 3);
        assertEquals(0, claim.visitCount());
        assertEquals(3, claim.migrationMarker());
        assertEquals("", visit.optString("cloudSyncOwner"));
    }

    @Test
    public void newVisitsBindTheVerifiedOwnerAndLinkedProject() throws Exception {
        JSONObject visit = new JSONObject().put("projectId", "project-a");

        FieldVisitAccess.bindNewVisitOwner(visit, "owner-a");

        assertEquals("owner-a", visit.optString("cloudSyncOwner"));
        assertEquals("owner-a", visit.optString("cloudProjectOwner"));
        assertFalse(visit.optBoolean(FieldVisitAccess.EXPLICITLY_UNOWNED));
    }

    @Test
    public void preUpgradeOwnerlessVisitsBecomeLocalLegacyOnly() throws Exception {
        JSONObject legacy = new JSONObject();
        JSONArray visits = new JSONArray().put(legacy);

        assertEquals(1, FieldVisitAccess.prepareLegacyVisits(visits));

        assertTrue(legacy.optBoolean(FieldVisitAccess.LEGACY_CLAIMABLE));
        assertFalse(FieldVisitAccess.isVisible(legacy, null));
        assertFalse(FieldVisitAccess.isVisible(legacy, "owner-a"));
        assertTrue(FieldVisitAccess.isLocalLegacy(legacy, null));
        assertFalse(FieldVisitAccess.isLocalLegacy(legacy, "owner-a"));
        assertTrue(FieldVisitAccess.canExport(legacy, null));
        assertFalse(FieldVisitAccess.canExport(legacy, "owner-a"));
        assertEquals(1, FieldVisitAccess.claimableVisitCount(visits));
    }

    @Test
    public void previousExplicitUnownedMarkerIsNormalizedWithoutBecomingClaimable() throws Exception {
        JSONObject visit = new JSONObject().put("cloudExplicitlyUnowned", true);

        FieldVisitAccess.prepareLegacyVisits(new JSONArray().put(visit));

        assertTrue(visit.optBoolean(FieldVisitAccess.EXPLICITLY_UNOWNED));
        assertFalse(visit.has("cloudExplicitlyUnowned"));
        assertFalse(visit.optBoolean(FieldVisitAccess.LEGACY_CLAIMABLE));
        assertTrue(FieldVisitAccess.isVisible(visit, null));
        assertFalse(FieldVisitAccess.canClaim(visit, "owner-a"));
    }

    @Test
    public void explicitClaimSetsBothOwnersAndAdvancesMigrationOnce() throws Exception {
        JSONObject linked = new JSONObject()
                .put("projectId", "project-a")
                .put(FieldVisitAccess.LEGACY_CLAIMABLE, true);
        JSONObject unlinked = new JSONObject()
                .put(FieldVisitAccess.LEGACY_CLAIMABLE, true);
        JSONObject explicitlyUnowned = new JSONObject()
                .put(FieldVisitAccess.EXPLICITLY_UNOWNED, true);
        JSONObject alreadyOwned = new JSONObject()
                .put(FieldVisitAccess.LEGACY_CLAIMABLE, true)
                .put("cloudSyncOwner", "owner-a");
        JSONArray visits = new JSONArray()
                .put(linked).put(unlinked).put(explicitlyUnowned).put(alreadyOwned);

        FieldVisitAccess.LegacyClaim claim =
                FieldVisitAccess.claimLegacyVisits(visits, "owner-a", 7);

        assertEquals(2, claim.visitCount());
        assertEquals(8, claim.migrationMarker());
        assertEquals("owner-a", linked.optString("cloudSyncOwner"));
        assertEquals("owner-a", linked.optString("cloudProjectOwner"));
        assertEquals("owner-a", unlinked.optString("cloudSyncOwner"));
        assertEquals("", unlinked.optString("cloudProjectOwner"));
        assertFalse(linked.optBoolean(FieldVisitAccess.LEGACY_CLAIMABLE));
        assertEquals(0, linked.optInt("cloudSyncedRevision"));
        assertEquals(0, linked.optInt("cloudRemoteRevision"));
        assertEquals("", explicitlyUnowned.optString("cloudSyncOwner"));
        assertTrue(FieldVisitAccess.isVisible(linked, "owner-a"));
        assertFalse(FieldVisitAccess.isVisible(linked, "owner-b"));

        FieldVisitAccess.LegacyClaim second =
                FieldVisitAccess.claimLegacyVisits(visits, "owner-b", claim.migrationMarker());
        assertEquals(0, second.visitCount());
        assertEquals(8, second.migrationMarker());
        assertEquals("owner-a", linked.optString("cloudSyncOwner"));
    }

    @Test
    public void accountMustBePresentToClaimAndMarkerDoesNotAdvance() throws Exception {
        JSONObject legacy = new JSONObject().put(FieldVisitAccess.LEGACY_CLAIMABLE, true);

        FieldVisitAccess.LegacyClaim claim =
                FieldVisitAccess.claimLegacyVisits(new JSONArray().put(legacy), null, 4);

        assertEquals(0, claim.visitCount());
        assertEquals(4, claim.migrationMarker());
        assertEquals("", legacy.optString("cloudSyncOwner"));
    }

    @Test
    public void upgradingOldIndexDoesNotSilentlyClaimVisits() throws Exception {
        JSONObject legacy = new JSONObject();

        FieldVisitAccess.LegacyOwnerUpgrade upgrade =
                FieldVisitAccess.upgradeLegacyOwners(
                        new JSONArray().put(legacy), "owner-a", false, "owner-a");

        assertTrue(upgrade.migrationComplete());
        assertEquals("", legacy.optString("cloudSyncOwner"));
        assertTrue(legacy.optBoolean(FieldVisitAccess.LEGACY_CLAIMABLE));
    }
}
