"use client";

// Bottom tabs, safe-area aware. Five screens: Today, Clean, Money, Inbox,
// Setup. Timeline and Feeds are reached from Today and Setup, not tabs. Active
// is the pathname's first segment, so /clean?log=1 and /money/latest both
// light their tab.

import Link from "next/link";
import { usePathname } from "next/navigation";

const tabs = [
  { href: "/", label: "Today", glyph: "◆" },
  { href: "/clean", label: "Clean", glyph: "○" },
  { href: "/money", label: "Money", glyph: "$" },
  { href: "/inbox", label: "Inbox", glyph: "≡" },
  { href: "/setup", label: "Setup", glyph: "✓" },
];

export function Nav({ inline = false }: { inline?: boolean }) {
  const path = usePathname() ?? "/";
  const root = "/" + (path.split("/")[1] ?? "");
  return (
    <nav aria-label="Screens" className={`border-t border-line bg-background/95 backdrop-blur ${inline ? "" : "nav fixed inset-x-0 bottom-0 z-30"}`}>
      <ul className="mx-auto flex max-w-md">
        {tabs.map((t) => {
          const active = root === t.href;
          return (
            <li key={t.href} className="flex-1">
              <Link
                href={t.href}
                aria-current={active ? "page" : undefined}
                className={`flex min-h-14 flex-col items-center justify-center gap-0.5 text-[11px] font-medium tracking-wide no-underline ${
                  active ? "text-accent" : "text-muted"
                }`}
              >
                <span aria-hidden className="text-base leading-none">{t.glyph}</span>
                <span>{t.label}</span>
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
