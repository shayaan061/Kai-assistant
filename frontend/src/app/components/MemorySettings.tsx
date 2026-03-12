"use client";

import { Library } from "lucide-react";
import SettingsDialog from "./SettingsDialog";
import { useEffect, useState } from "react";
import { postJson, requestJson, type MemoryState } from "@/lib/api";

type MemoryChange =
  | { action: "toggle" | "share"; enabled: boolean }
  | { action: "name" | "save"; text: string }
  | { action: "delete"; id: number };

export default function MemorySettings({
  state, onChange,
}: {
  state?: MemoryState;
  onChange: (state: MemoryState) => void;
}) {
  const [note, setNote] = useState("");
  const [nameDraft, setNameDraft] = useState<string | null>(null);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    const controller = new AbortController();
    requestJson<MemoryState>("/api/kai/memory", { signal: controller.signal })
      .then(onChange, () => {
        if (!controller.signal.aborted) setError("Could not load memory settings.");
      });
    return () => controller.abort();
  }, [onChange]);

  async function update(body: MemoryChange) {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      onChange(await postJson<MemoryState>("/api/kai/memory", body));
      if (body.action === "save") setNote("");
      if (body.action === "name") setNameDraft(null);
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Could not update memory.");
    } finally {
      setBusy(false);
    }
  }

  const savedName = state?.preferredName ?? "";
  const name = nameDraft ?? savedName;

  return (
    <SettingsDialog title="Memory" icon={Library} onOpen={() => {
      requestJson<MemoryState>("/api/kai/memory").then(onChange, () => setError("Could not load memory settings."));
    }}>
      {state && (
        <>
          <label className="kai-memory-toggle">
            <input
              type="checkbox" checked={state.enabled} disabled={busy}
              onChange={(event) => update({ action: "toggle", enabled: event.target.checked })}
            />
            Use memory across chats
          </label>
          <form
            className="kai-inline-form"
            onSubmit={(event) => { event.preventDefault(); void update({ action: "name", text: name }); }}
          >
            <input
              aria-label="What Kai should call you"
              maxLength={80}
              value={name}
              onChange={(event) => setNameDraft(event.target.value)}
              placeholder="What should Kai call you?"
              className="kai-input"
            />
            <button disabled={busy || name.trim() === savedName} className="kai-primary">Save name</button>
          </form>
          <form
            className="kai-inline-form"
            onSubmit={(event) => { event.preventDefault(); void update({ action: "save", text: note }); }}
          >
            <input
              aria-label="Fact to remember"
              maxLength={400}
              value={note}
              onChange={(event) => setNote(event.target.value)}
              placeholder="Something Kai should remember"
              className="kai-input"
            />
            <button disabled={busy || !note.trim()} className="kai-primary">
              Save
            </button>
          </form>
          <ul className="kai-setting-list">
            {state.notes.map((item) => (
              <li key={item.id} className="kai-setting-row">
                <span className="break-words">{item.text}</span>
                <button
                  type="button" disabled={busy}
                  onClick={() => update({ action: "delete", id: item.id })}
                  className="kai-link-button kai-danger-text"
                >
                  Forget
                </button>
              </li>
            ))}
          </ul>
          <label className="kai-memory-toggle">
            <input
              type="checkbox" checked={state.shareWithCloud ?? false} disabled={busy || !state.enabled}
              onChange={(event) => update({ action: "share", enabled: event.target.checked })}
            />
            Share my name and saved notes with cloud models
          </label>
          <p className="kai-muted">Cloud models receive this chat. When sharing is on, they also receive your name and recent saved notes. Past-chat excerpts stay local.</p>
        </>
      )}
      {error && <p role="alert" className="kai-error">{error}</p>}
    </SettingsDialog>
  );
}
