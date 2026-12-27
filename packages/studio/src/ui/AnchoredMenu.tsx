// A dropdown menu or popover drawn over the whole page, anchored to the button that opened it. Rendered in a portal
// (top-layer safe even inside overflow-hidden panels), positioned by placeAnchoredMenu, trigger-anchored with a
// computed transform-origin, and keyboard accessible.
import { useLayoutEffect, useRef, useState, type ReactNode, type RefObject } from 'react';
import { createPortal } from 'react-dom';
import { computeMenuOrigin, placeAnchoredMenu, type MenuPlacement } from './menuPlacement';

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
  const [placed, setPlaced] = useState<{ place: MenuPlacement; origin: string } | null>(null);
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
      const size = { width: menu.offsetWidth, height: menu.offsetHeight };
      const place = placeAnchoredMenu(
        r,
        size,
        { width: window.innerWidth, height: window.innerHeight },
        5,
        8,
        align,
      );
      const origin = computeMenuOrigin(r, place, size);
      setPlaced({ place, origin });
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
        return;
      }
      if (role === 'menu' && menuRef.current) {
        const items = Array.from(
          menuRef.current.querySelectorAll<HTMLElement>('button[role="menuitem"]:not(:disabled), button[role="menuitemcheckbox"]:not(:disabled), a[role="menuitem"]'),
        );
        if (!items.length) return;
        const idx = items.indexOf(document.activeElement as HTMLElement);
        if (e.key === 'ArrowDown') {
          e.preventDefault();
          items[(idx + 1 + items.length) % items.length].focus();
        } else if (e.key === 'ArrowUp') {
          e.preventDefault();
          items[(idx - 1 + items.length) % items.length].focus();
        } else if (e.key === 'Home') {
          e.preventDefault();
          items[0].focus();
        } else if (e.key === 'End') {
          e.preventDefault();
          items[items.length - 1].focus();
        }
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
  }, [anchorRef, align, role]);

  const place = placed?.place ?? null;
  return createPortal(
    <div
      ref={menuRef}
      role={role}
      aria-label={ariaLabel}
      data-ready={place ? 'true' : 'false'}
      className={className ? `ll-anchored-menu ${className}` : 'll-anchored-menu'}
      onMouseLeave={closeOnMouseLeave ? onClose : undefined}
      onPointerDown={(e) => e.stopPropagation()}
      style={{
        position: 'fixed',
        right: 'auto',
        left: place?.left ?? 0,
        top: place?.top ?? 0,
        maxHeight: place?.maxHeight,
        overflowY: place?.maxHeight !== undefined ? 'auto' : undefined,
        transformOrigin: placed?.origin ?? (align === 'left' ? 'top left' : 'top right'),
        visibility: place ? 'visible' : 'hidden',
        zIndex: 1100,
      }}
    >
      {children}
    </div>,
    document.body,
  );
}
