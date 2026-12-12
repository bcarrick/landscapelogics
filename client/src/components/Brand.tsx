import { ArrowUpRight } from "lucide-react";
import { brand } from "@/lib/brand";

export function Brand({
  light = false,
  small = false,
}: {
  light?: boolean;
  small?: boolean;
}) {
  return (
    <a
      href="#top"
      className={`brand ${light ? "brand-light" : ""} ${small ? "brand-small" : ""}`}
      aria-label="Landscape Logics home"
    >
      <span className="brand-mark" aria-hidden="true">
        <LogoMark />
      </span>
      <span>
        landscape logics<span className="brand-period">.</span>
      </span>
    </a>
  );
}

export function PrimeBrand() {
  return (
    <span className="prime-brand">
      <span className="prime-symbol" aria-hidden="true">
        <i />
        <i />
        <i />
      </span>
      <span>
        <b>PRIME</b>
        <span>PROTOTYPES</span>
      </span>
    </span>
  );
}

export function ParentBrandBanner() {
  return (
    <div className="parent-brand-banner">
      <a
        className="parent-brand-inner section-width"
        href={brand.companyUrl}
        aria-label="Landscape Logics is a product of PRIME Prototypes. Visit PRIMEprototypes.com"
      >
        <span className="parent-brand-lockup">
          <span className="parent-brand-descriptor">A product of</span>
          <PrimeBrand />
        </span>
        <span className="parent-brand-destination">
          <span>PRIMEprototypes.com</span>
          <ArrowUpRight size={17} aria-hidden="true" />
        </span>
      </a>
    </div>
  );
}

export function AppleIcon({ size = 24 }: { size?: number }) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="currentColor"
      aria-hidden="true"
    >
      <path d="M17.1 12.7c0-2 1.6-3 1.7-3.1-1-1.5-2.6-1.7-3.2-1.7-1.3-.1-2.6.8-3.3.8-.7 0-1.7-.8-2.8-.7-1.5 0-2.9.9-3.7 2.2-1.6 2.7-.4 6.8 1.1 9 .7 1 1.5 2.1 2.6 2.1 1.1 0 1.5-.7 2.8-.7s1.7.7 2.9.7c1.2 0 1.9-1 2.6-2 .8-1.2 1.2-2.3 1.2-2.4-.1 0-2.3-.9-2.3-4.2ZM15 6.5c.6-.8 1.1-1.9 1-3-.9 0-2.1.7-2.8 1.5-.6.7-1.2 1.8-1 2.9 1 .1 2.1-.6 2.8-1.4Z" />
    </svg>
  );
}

/** The Landscape Logics mark: a white L and a yellow leaf on a bright green tile. */
export function LogoMark({ size = 30 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 64 64" aria-hidden="true">
      <defs>
        <linearGradient id="ll-mark" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stopColor="#B6F23A" />
          <stop offset=".55" stopColor="#19C37D" />
          <stop offset="1" stopColor="#0B9FC4" />
        </linearGradient>
      </defs>
      <rect width="64" height="64" rx="14.5" fill="url(#ll-mark)" />
      <path
        d="M19.25 18.75a4 4 0 0 1 8 0v20.375H45a4 4 0 0 1 0 8H23.25a4 4 0 0 1-4-4z"
        fill="#fff"
      />
      <path d="M30.5 36.875Q30.5 22 45.375 22q0 14.875-14.875 14.875z" fill="#FFE14D" />
    </svg>
  );
}
