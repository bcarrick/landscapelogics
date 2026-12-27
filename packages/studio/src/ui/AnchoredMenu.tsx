// A dropdown menu or popover drawn over the whole page, anchored to the button that opened it. Rendered in a portal
// (top-layer safe even inside overflow-hidden panels), positioned by placeAnchoredMenu, and keyboard accessible.
import { useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from 'react';
import { createPortal } from 'react-dom';
import { placeAnchoredMenu, type MenuPlacement } from './menuPlacement';

export function AnchoredMenu({
  anchorRef,
  onClose,
  className,
  closeOnMouseLeave = false,
  align = 'right',
  role,
  ariaLabel,
  children,
}: {
  anchorRef: RefObject<HTMLElement | null>;
  onClose: () => void;
  className?: string;
  /** Close when the pointer leaves the menu (the CRM export menus work this way). */
  closeOnMouseLeave?: boolean;
  align?: 'left' | 'right';
  role?: string;
  ariaLabel?: string;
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
          5,
          8,
          align,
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
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        closeRef.current();
        anchorRef.current?.focus();
      }
    };
    // Follow the button when the page or a panel scrolls, but not when the menu's own list scrolls.
    const onScroll = (e: Event) => {
      const t = e.target as Node | null;
      if (t && menuRef.current?.contains(t)) return;
      update();
    };
    window.addEventListener('resize', update);
    window.addEventListener('scroll', onScroll, true);
    window.addEventListener('pointerdown', onPointerDown, true);
    window.addEventListener('keydown', onKey, true);
    return () => {
      window.removeEventListener('resize', update);
      window.removeEventListener('scroll', onScroll, true);
      window.removeEventListener('pointerdown', onPointerDown, true);
      window.removeEventListener('keydown', onKey, true);
    };
  }, [anchorRef, align]);

  return createPortal(
    <div
      ref={menuRef}
      role={role}
      aria-label={ariaLabel}
      className={className}
      onMouseLeave={closeOnMouseLeave ? onClose : undefined}
      onPointerDown={(e) => e.stopPropagation()}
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
