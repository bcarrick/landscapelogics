// Walk and talk: the crew starts a walk, talks while walking the yard and takes photos as they go. The talk is
// recorded in stretches that end at each photo, so what was said goes with the photo taken right after it. Each
// stretch is an ordinary voice memo note with walkId and photoId (docs/field-visit-package.md), transcribed offline
// like any memo. The iPhone (FieldStore.swift) and Android (MainActivity.java) apps follow the same rules.

/** Just enough of a note to tell walk notes apart, for every writer (this app keeps blobs, the phones files). */
interface NoteLike { walkId?: string | null; photoId?: string | null; text: string; created: number }

/** A stretch shorter than this is dropped: a tap on Take photo right after the last one records nothing worth keeping. */
export const WALK_MIN_SEGMENT_MS = 1_500;

export const isWalkNote = (note: NoteLike) => typeof note.walkId === 'string' && note.walkId.length > 0;

/** What was said for a photo during walks, oldest first, empty strings left out. */
export function wordsForPhoto<N extends NoteLike>(notes: readonly N[], photoId: string): N[] {
  return notes.filter((n) => isWalkNote(n) && n.photoId === photoId).sort((a, b) => a.created - b.created);
}

/** The words for a photo as one line (for captions and photo descriptions), cut to `max` characters. */
export function photoWords(notes: readonly NoteLike[], photoId: string, max = 400): string {
  const text = wordsForPhoto(notes, photoId).map((n) => n.text.replace(/\s+/g, ' ').trim()).filter(Boolean).join(' ');
  return text.length > max ? `${text.slice(0, max - 1).trimEnd()}…` : text;
}
