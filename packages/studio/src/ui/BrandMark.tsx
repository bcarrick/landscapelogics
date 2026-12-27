// Official Landscape Logics app mark (brand/landscape-logics-mark.svg):
// white L + yellow leaf on a lime-emerald-teal squircle tile.
import { useId } from 'react';
import { cx } from './kit';

export function BrandMark({ size = 28, className }: { size?: number; className?: string }) {
  const gradId = useId();
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 1024 1024"
      className={cx('brand-mark', className)}
      aria-hidden="true"
      style={{ display: 'block', flex: 'none' }}
    >
      <defs>
        <linearGradient id={gradId} x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stopColor="#B6F23A" />
          <stop offset="0.55" stopColor="#19C37D" />
          <stop offset="1" stopColor="#0B9FC4" />
        </linearGradient>
      </defs>
      <rect width="1024" height="1024" rx="232" fill={`url(#${gradId})`} />
      <path d="M308 300 A64 64 0 0 1 436 300 V626 H720 A64 64 0 0 1 720 754 H372 A64 64 0 0 1 308 690 Z" fill="#FFFFFF" />
      <path d="M488 590 Q 488 352 726 352 Q 726 590 488 590 Z" fill="#FFE14D" />
    </svg>
  );
}
