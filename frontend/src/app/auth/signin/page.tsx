"use client";

import KaiLogo from "@/app/components/KaiLogo";
import { useEffect, useState, type FormEvent } from "react";
import { getProviders, signIn, type ClientSafeProvider } from "next-auth/react";

export default function LoginPage() {
  const [providers, setProviders] = useState<Record<string, ClientSafeProvider> | null>();
  const [password, setPassword] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  useEffect(() => {
    getProviders().then(setProviders, () => setProviders(null));
  }, []);

  async function unlock(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      const result = await signIn("local", { password, redirect: false, callbackUrl: "/" });
      if (!result?.ok || result.error) {
        setError("Could not sign in. Check your local passphrase and make sure Kai’s backend is running.");
        return;
      }
      window.location.assign(result.url ?? "/");
    } catch {
      setError("Could not reach Kai. Try again.");
    } finally {
      setBusy(false);
    }
  }

  return (
    <main className="kai-login">
      <div className="kai-login-panel">
        <KaiLogo size="large" />
        <h1>Sign in to Kai</h1>
        <p className="kai-muted">Open your chats, models, and memory.</p>
        {providers === undefined && <p role="status">Loading sign-in options…</p>}
        {providers !== undefined && !providers?.local && !providers?.google && (
          <p>Set a local passphrase in Kai’s frontend settings, or configure Google sign-in.</p>
        )}
        {providers?.google && (
          <button
            onClick={() => signIn("google", { callbackUrl: "/" })}
            className="kai-primary kai-google"
          >
            Sign in with Google
          </button>
        )}
        {providers?.local && (
          <details open={!providers.google} className="kai-local-unlock">
            <summary>Use local account</summary>
            <form onSubmit={unlock} className="kai-settings-form">
              <label htmlFor="kai-password">Local passphrase</label>
              <input
                id="kai-password"
                type="password"
                autoComplete="current-password"
                required
                value={password}
                onChange={(event) => setPassword(event.target.value)}
                className="kai-input"
              />
              <button disabled={busy} className="kai-tool">Unlock Kai</button>
            </form>
          </details>
        )}
        {error && <p role="alert" className="kai-error">{error}</p>}
      </div>
    </main>
  );
}
