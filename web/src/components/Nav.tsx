"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

const tabs = [
  { href: "/", label: "Today" },
  { href: "/clean", label: "Clean" },
  { href: "/setup", label: "Setup" },
];

export function Nav() {
  const path = usePathname();
  return (
    <nav
      aria-label="Screens"
      className="fixed inset-x-0 bottom-0 border-t border-line bg-white/95 backdrop-blur"
      style={{ paddingBottom: "env(safe-area-inset-bottom)" }}
    >
      <ul className="mx-auto flex max-w-md">
        {tabs.map((t) => {
          const active = path === t.href;
          return (
            <li key={t.href} className="flex-1">
              <Link
                href={t.href}
                aria-current={active ? "page" : undefined}
                className={`block py-3 text-center text-sm ${active ? "font-semibold text-accent" : "text-muted"}`}
              >
                {t.label}
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
