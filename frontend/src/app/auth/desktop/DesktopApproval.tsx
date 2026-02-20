"use client";

import { useState } from "react";
import { signIn, useSession } from "next-auth/react";
import { postJson } from "@/lib/api";

export default function DesktopApproval({ request }: { request: string }) {
  const { data: session, status } = useSession();
  const [approved, setApproved] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const google = !session?.user.localAccount && session?.user.googleEmail;

  async function approve() {
    setBusy(true);
    setError("");
    try {
      await postJson("/api/auth/desktop", { action: "approve", id: request });
      setApproved(true);
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Could not approve Kai sign-in.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      {approved
        ? <p role="status">Approved. Return to the Kai app.</p>
        : <>
          <p className="kai-muted">Check that this code matches the one in your Kai app.</p>
          <p className="kai-pair-code"><code>{request.slice(0, 6).toUpperCase()}</code></p>
          {google ? (
            <button className="kai-primary" disabled={busy} onClick={approve}>
              Continue as {google}
            </button>
          ) : (
            <button className="kai-primary" disabled={status === "loading"} onClick={() => signIn("google", {
              callbackUrl: `/auth/desktop?request=${request}`,
            })}>Sign in with Google</button>
          )}
        </>}
      {error && <p role="alert" className="kai-error">{error}</p>}
    </>
  );
}
