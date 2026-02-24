"use client";

import { useState } from "react";
import { signIn, useSession } from "next-auth/react";
import { Cable, Link2Off } from "lucide-react";
import { postJson } from "@/lib/api";

export default function GoogleConnection({
  section, reconnect = false,
}: { section: "calendar" | "contacts"; reconnect?: boolean }) {
  const { data: session, update } = useSession();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const email = session?.user.googleEmail;

  async function connect() {
    setBusy(true);
    setError("");
    try {
      if (session?.user.localAccount) {
        await postJson("/api/google/link", {});
      }
      await signIn("google", { callbackUrl: `/?integration=${section}` });
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Could not connect to Google.");
      setBusy(false);
    }
  }

  async function disconnect() {
    setBusy(true);
    setError("");
    try {
      const result = await update({ disconnectGoogle: true });
      if (!result || result.user.googleEmail) throw new Error("Could not disconnect Google.");
    } catch {
      setError("Could not disconnect Google. Try again.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <div className="kai-google-connection">
        <div>
          <strong>{email ? "Google account" : "Connect Google"}</strong>
          <p className="kai-muted">{email || "Use Google Calendar and Contacts with your Kai account."}</p>
        </div>
        {(!email || reconnect) && (
          <button type="button" className="kai-primary" onClick={connect} disabled={busy}>
            <Cable size={15} aria-hidden="true" />{email ? "Reconnect" : "Connect Google"}
          </button>
        )}
        {email && !reconnect && session?.user.localAccount && (
          <button type="button" className="kai-tool" onClick={disconnect} disabled={busy}>
            <Link2Off size={15} aria-hidden="true" />Disconnect
          </button>
        )}
      </div>
      {error && <p className="kai-error" role="alert">{error}</p>}
    </>
  );
}
