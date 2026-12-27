// Where a dropdown menu opens next to the button that opened it. By default the menu lines up with the button's
// right edge (pass align: 'left' for left-aligned triggers), opens below it (or above when there is no room below),
// and stays inside the window, so a narrow panel or narrow window never cuts it off.

export interface Box {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface MenuPlacement {
  left: number;
  top: number;
  /** Set when the menu is taller than the room on either side, so it scrolls instead of running off screen. */
  maxHeight?: number;
}

export function placeAnchoredMenu(
  anchor: Box,
  menu: { width: number; height: number },
  viewport: { width: number; height: number },
  gap = 5,
  margin = 8,
  align: 'left' | 'right' = 'right',
): MenuPlacement {
  const maxLeft = Math.max(margin, viewport.width - margin - menu.width);
  const preferredLeft = align === 'left' ? anchor.left : anchor.right - menu.width;
  const left = Math.min(Math.max(preferredLeft, margin), maxLeft);

  const below = viewport.height - margin - (anchor.bottom + gap);
  const above = anchor.top - gap - margin;
  if (menu.height <= below || below >= above) {
    const top = anchor.bottom + gap;
    return menu.height <= below ? { left, top } : { left, top, maxHeight: Math.max(below, 0) };
  }
  if (menu.height <= above) return { left, top: anchor.top - gap - menu.height };
  return { left, top: margin, maxHeight: Math.max(above, 0) };
}
