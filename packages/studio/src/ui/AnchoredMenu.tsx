// A dropdown menu drawn over the whole page, next to the button that opened it. It is rendered at the end of the
// page (a portal), so a panel that hides its overflow can't clip it, and it is placed by placeAnchoredMenu so it
// stays inside the window.
import { useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from 'react';
import { createPortal } from 'react-dom';
import { placeAnchoredMenu, type MenuPlacement } from './menuPlacement';

export function AnchoredMenu({
  anchorRef,
  onClose,
  className,
  closeOnMouseLeave = false,
  role,
  children,
}: {
  anchorRef: RefObject<HTMLElement | null>;
  onClose: () => void;
  className?: string;
  /** Close when the pointer leaves the menu (the CRM export menus work this way). */
  closeOnMouseLeave?: boolean;
  role?: string;
  children: ReactNode;
}) {
  const menuRef = useRef<HTMLDivElement>(null);
  const [place, setPlace] = useState<MenuPlacement | null>(null);
  // Callers pass a fresh onClose each render; keep the listeners set up once per open.
  const closeRef = useRef(onClose);
  closeRef.current = onClose;

  useLayoutEffect(() => {
    const update = () => {
      const anchor = anchorRef.current;
      const menu = menuRef.current;
      if (!anchor || !menu) return;
      const r = anchor.getBoundingClientRect();
      // Measure at natural size: clear an earlier height limit first.
      menu.style.maxHeight = '';
      setPlace(
        placeAnchoredMenu(
          r,
          { width: menu.offsetWidth, height: menu.offsetHeight },
          { width: window.innerWidth, height: window.innerHeight },
        ),
      );
    };
    update();
    const onPointerDown = (e: PointerEvent) => {
      const t = e.target as Node | null;
      if (t && (menuRef.current?.contains(t) || anchorRef.current?.contains(t))) return;
      closeRef.current();
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') closeRef.current();
    };
    // Follow the button when the page or a panel scrolls, but not when the menu's own list scrolls.
    const onScroll = (e: Event) => {
      const t = e.target as Node | null;
      if (t && menuRef.current?.contains(t)) return;
      update();
    };
    window.addEventListener('resize', update);
    window.addEventListener('scroll', onScroll, true);
    window.addEventListener('pointerdown', onPointerDown);
    window.addEventListener('keydown', onKey);
    return () => {
      window.removeEventListener('resize', update);
      window.removeEventListener('scroll', onScroll, true);
      window.removeEventListener('pointerdown', onPointerDown);
      window.removeEventListener('keydown', onKey);
    };
  }, [anchorRef]);

  return createPortal(
    <div
      ref={menuRef}
      role={role}
      className={className}
      onMouseLeave={closeOnMouseLeave ? onClose : undefined}
      style={{
        position: 'fixed',
        right: 'auto',
        left: place?.left ?? 0,
        top: place?.top ?? 0,
        maxHeight: place?.maxHeight,
        overflowY: place?.maxHeight !== undefined ? 'auto' : undefined,
        visibility: place ? 'visible' : 'hidden',
        zIndex: 1100,
      }}
    >
      {children}
    </div>,
    document.body,
  );
}
