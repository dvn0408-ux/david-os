"use client";

// Sign in with a 6-digit code typed inside the installed app. A link would open
// in Safari, which does not share the installed app's session. Brief section 4.

import { useState } from "react";
import { useRouter } from "next/navigation";
import { createClient } from "@/lib/supabase/client";

type Stage = "email" | "code" | "done";

export default function SignIn() {
  const router = useRouter();
  const supabase = createClient();
  const [stage, setStage] = useState<Stage>("email");
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function sendCode(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    const { error } = await supabase.auth.signInWithOtp({
      email: email.trim().toLowerCase(),
      options: { shouldCreateUser: true },
    });
    setBusy(false);
    if (error) {
      setError(
        error.status === 429
          ? "Too many codes sent. Wait a few minutes, then try again."
          : "The code could not be sent. Check the address, then try again.",
      );
      return;
    }
    setStage("code");
  }

  async function verify(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    const { error } = await supabase.auth.verifyOtp({
      email: email.trim().toLowerCase(),
      token: code.replace(/\D/g, ""),
      type: "email",
    });
    setBusy(false);
    if (error) {
      setError("That code did not match or has expired. Send a new one.");
      return;
    }
    setStage("done");
    router.replace("/");
    router.refresh();
  }

  return (
    <main className="mx-auto flex min-h-dvh max-w-sm flex-col justify-center px-6 py-10">
      <h1 className="text-2xl font-semibold">David OS</h1>
      <p className="mt-1 text-muted">Private. Sign in to continue.</p>

      {stage === "email" && (
        <form onSubmit={sendCode} className="mt-8 flex flex-col gap-3">
          <label className="text-sm font-medium" htmlFor="email">Your email</label>
          <input
            id="email"
            type="email"
            inputMode="email"
            autoComplete="email"
            autoCapitalize="none"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            className="rounded-lg border border-line bg-white px-4 py-3 text-base outline-none focus:border-accent focus:ring-2 focus:ring-accent/30"
          />
          <button
            type="submit"
            disabled={busy || !email}
            className="mt-2 rounded-lg bg-accent px-4 py-3 text-base font-medium text-accent-ink disabled:opacity-50"
          >
            {busy ? "Sending…" : "Send me a code"}
          </button>
        </form>
      )}

      {stage === "code" && (
        <form onSubmit={verify} className="mt-8 flex flex-col gap-3">
          <p className="text-sm text-muted">
            A 6-digit code is on its way to <span className="font-medium text-ink">{email}</span>. It lasts 10 minutes.
          </p>
          <label className="text-sm font-medium" htmlFor="code">The code</label>
          <input
            id="code"
            type="text"
            inputMode="numeric"
            autoComplete="one-time-code"
            pattern="[0-9]*"
            maxLength={8}
            required
            value={code}
            onChange={(e) => setCode(e.target.value)}
            className="rounded-lg border border-line bg-white px-4 py-3 text-center font-mono text-2xl tracking-[0.4em] outline-none focus:border-accent focus:ring-2 focus:ring-accent/30"
          />
          <button
            type="submit"
            disabled={busy || code.replace(/\D/g, "").length < 6}
            className="mt-2 rounded-lg bg-accent px-4 py-3 text-base font-medium text-accent-ink disabled:opacity-50"
          >
            {busy ? "Checking…" : "Sign in"}
          </button>
          <button
            type="button"
            onClick={() => { setStage("email"); setCode(""); setError(null); }}
            className="py-2 text-sm text-muted underline-offset-2 hover:underline"
          >
            Send a new code
          </button>
        </form>
      )}

      {stage === "done" && <p className="mt-8 text-muted">Signed in. Opening Today…</p>}

      {error && (
        <p role="alert" className="mt-4 rounded-lg border border-bad/30 bg-bad/5 px-4 py-3 text-sm text-bad">
          {error}
        </p>
      )}
    </main>
  );
}
