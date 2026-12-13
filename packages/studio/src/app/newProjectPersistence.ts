export interface NewProjectPersistence<P extends { id: string }> {
  insert(project: P): Promise<boolean>;
  writeIndex(project: P): Promise<void>;
  rollback(project: P): Promise<void>;
}

/**
 * Create the body and its list entry as one compensated operation. The insertion is atomic within its
 * store; callers must only roll back the exact body inserted by this call.
 */
export async function saveNewProjectCompensated<P extends { id: string }>(
  project: P,
  persistence: NewProjectPersistence<P>,
  canContinue: () => boolean = () => true,
): Promise<void> {
  const abort = () => {
    if (!canContinue()) throw new DOMException('The account session changed before storage completed.', 'AbortError');
  };
  abort();
  const inserted = await persistence.insert(project);
  if (!inserted) {
    throw new Error(`A project with id ${project.id} already exists`);
  }
  try {
    abort();
    await persistence.writeIndex(project);
    abort();
  } catch (indexError) {
    try {
      await persistence.rollback(project);
    } catch (rollbackError) {
      throw new AggregateError([indexError, rollbackError], `Could not roll back new project ${project.id}`);
    }
    throw indexError;
  }
}
