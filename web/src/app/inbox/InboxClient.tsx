"use client";

// The note form. ?new=1 opens it; the text goes to the ledger as
// note.captured {via: 'app'} through /api/record with an idem key made once
// per form, so a double tap counts once. Nothing is logged.

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Button, Notice } from "@/components/ui";

type Reply = { accepted?: number; duplicates?: number; rejected?: { reason?: string }[] };

export function NoteForm() {
  const router = useRouter();
  const [text, setText] = useState("");
  const [idem] = useState(() => `note-app-${crypto.randomUUID()}`);
  const [busy, setBusy] = useState(false);
  const [fault, setFault] = useState<string | null>(null);

  async function save() {
    const t = text.trim();
    if (!t) return;
    setBusy(true);
    setFault(null);
    try {
      const res = await fetch("/api/record", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ kind: "note.captured", payload: { text: t.slice(0, 10000), via: "app" }, idem }),
      });
      if (res.status === 401 || res.redirected) {
        setFault("Signed out. Reload and sign in again.");
        return;
      }
      if (res.status === 400) {
        setFault("The app's record route does not take notes yet. The note was not saved; speak it with Back Tap instead.");
        return;
      }
      if (!res.ok) {
        setFault("The ledger did not take it. Try again.");
        return;
      }
      const body = (await res.json().catch(() => ({}))) as Reply;
      if (body.rejected && body.rejected.length > 0) {
        setFault(`Rejected: ${body.rejected[0].reason ?? "bad shape"}.`);
        return;
      }
      router.replace("/inbox");
      router.refresh();
    } catch {
      setFault("No connection. The note stays in the box; try again when you are back online.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <form
      className="mt-4"
      onSubmit={(e) => {
        e.preventDefault();
        save();
      }}
    >
      <label htmlFor="note" className="block text-[13px] text-muted">
        Raw is fine. It is filed later.
      </label>
      <textarea
        id="note"
        value={text}
        onChange={(e) => setText(e.target.value)}
        rows={5}
        autoFocus
        maxLength={10000}
        placeholder="What is on your mind"
        className="mt-1 w-full rounded-xl border border-line bg-surface p-3 text-[17px] leading-snug text-ink outline-none focus:border-accent"
      />
      <div className="mt-3 grid grid-cols-[1fr_auto] gap-3">
        <Button type="submit" disabled={busy || text.trim().length === 0}>
          {busy ? "Saving…" : "Save the note"}
        </Button>
        <Button kind="quiet" onClick={() => router.replace("/inbox")}>
          Not now
        </Button>
      </div>
      {fault && <Notice kind="bad">{fault}</Notice>}
    </form>
  );
}
