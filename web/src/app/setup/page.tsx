import { Nav } from "@/components/Nav";
import { SetupClient } from "./SetupClient";

export const dynamic = "force-dynamic";

export default function Setup() {
  return (
    <main className="mx-auto max-w-md px-5 pb-24 pt-8">
      <h1 className="text-2xl font-semibold">Setup</h1>
      <p className="mt-1 text-muted">Each step is ticked by evidence, not by you.</p>
      <SetupClient />
      <form action="/signout" method="post" className="mt-12">
        <button type="submit" className="text-sm text-muted underline-offset-2 hover:underline">Sign out</button>
      </form>
      <Nav />
    </main>
  );
}
