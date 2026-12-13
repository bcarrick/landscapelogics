package app.groundwork.field;

sealed interface FieldVisitUploadResult
        permits FieldVisitUploadResult.AcceptedLocalRevision,
        FieldVisitUploadResult.StaleRemoteRevision {
    record AcceptedLocalRevision(int revision) implements FieldVisitUploadResult {}

    record StaleRemoteRevision(int revision) implements FieldVisitUploadResult {}
}
