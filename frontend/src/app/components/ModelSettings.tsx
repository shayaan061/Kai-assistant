"use client";

import { Cloud, Cpu, RefreshCw, SlidersHorizontal } from "lucide-react";
import SettingsDialog from "./SettingsDialog";
import { useEffect, useState, type FormEvent } from "react";
import { postJson, requestJson } from "@/lib/api";

type ModelOption = { id: string; label: string; local: boolean; available: boolean };
type ModelList = { options: ModelOption[]; default: string; localError: string };
type Connection = {
  id: number;
  provider: string;
  label: string;
  model: string;
  baseUrl: string;
  hasKey: boolean;
};
type Connections = { connections: Connection[] };
const empty = { provider: "openai", label: "", model: "", baseUrl: "", apiKey: "" };
const inputClass = "kai-input";

export default function ModelSettings({
  model, onModelChange,
}: {
  model: string;
  onModelChange: (next: string) => void;
}) {
  const [models, setModels] = useState<ModelList>();
  const [connections, setConnections] = useState<Connection[]>([]);
  const [fields, setFields] = useState(empty);
  const [editing, setEditing] = useState<Connection>();
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    const controller = new AbortController();
    Promise.all([
      requestJson<ModelList>("/api/kai/providers", { signal: controller.signal }),
      requestJson<Connections>("/api/kai/connections", { signal: controller.signal }),
    ]).then(([options, saved]) => {
      setModels(options);
      setConnections(saved.connections);
    }).catch(() => {
      if (!controller.signal.aborted) setError("Could not load model settings.");
    });
    return () => controller.abort();
  }, []);

  const displayed = models?.options.find((option) => option.id === model)
    ?? models?.options.find((option) => option.id === models.default);

  useEffect(() => {
    if (displayed) onModelChange(displayed.id);
  }, [displayed, onModelChange]);

  async function update(body: object) {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      const saved = await postJson<Connections>("/api/kai/connections", body);
      setConnections(saved.connections);
      setEditing(undefined);
      setFields(empty);
      setModels(await requestJson<ModelList>("/api/kai/providers"));
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Could not update model settings.");
    } finally {
      setBusy(false);
    }
  }

  async function refresh() {
    setError("");
    try {
      setModels(await requestJson<ModelList>("/api/kai/providers"));
    } catch {
      setError("Could not refresh models.");
    }
  }

  function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    void update({ action: "save", id: editing?.id, ...fields });
  }

  function edit(connection: Connection) {
    setEditing(connection);
    setFields({
      provider: connection.provider,
      label: connection.label,
      model: connection.model,
      baseUrl: connection.baseUrl,
      apiKey: "",
    });
  }

  return (
    <>
      <div className="kai-model-picker">
        {displayed?.local === false ? <Cloud size={16} aria-hidden="true" /> : <Cpu size={16} aria-hidden="true" />}
        <label className="sr-only" htmlFor="active-model">Model</label>
        <select
          id="active-model"
          value={displayed?.id ?? ""}
          title={displayed?.label ?? "Model"}
          disabled={!models}
          onChange={(event) => onModelChange(event.target.value)}
        >
          {!models && <option value="">Loading models…</option>}
          {models?.options.map((option) => (
            <option key={option.id} value={option.id}>
              {option.label}{option.available ? "" : " (not installed)"}
            </option>
          ))}
        </select>
      </div>
      <SettingsDialog title="Models" icon={SlidersHorizontal}>
        <div className="kai-model-status">
          <button type="button" onClick={refresh} className="kai-tool">
            <RefreshCw size={15} aria-hidden="true" />Refresh models
          </button>
          {displayed?.local === false && <p className="kai-muted">This provider receives the current chat. Saved memory and other chats stay local.</p>}
          {models?.localError && <p role="status" className="kai-muted">{models.localError}</p>}
        </div>
        {connections.length > 0 && (
          <ul className="kai-setting-list">
            {connections.map((connection) => (
              <li key={connection.id} className="kai-setting-row">
                <span>{connection.label} · {connection.model}</span>
                <button type="button" onClick={() => edit(connection)} className="kai-link-button">Edit</button>
                <button
                  type="button"
                  disabled={busy}
                  onClick={() => update({ action: "delete", id: connection.id })}
                  className="kai-link-button kai-danger-text"
                >
                  Remove
                </button>
              </li>
            ))}
          </ul>
        )}
        <form className="kai-settings-form" onSubmit={save}>
          <label>
            Provider
            <select
              className={inputClass}
              value={fields.provider}
              onChange={(event) => setFields({ ...fields, provider: event.target.value })}
            >
              <option value="openai">OpenAI</option>
              <option value="gemini">Gemini</option>
              <option value="anthropic">Anthropic</option>
              <option value="compatible">OpenAI-compatible API</option>
            </select>
          </label>
          {fields.provider === "compatible" && (
            <label>
              API base URL
              <input type="url" className={inputClass} required value={fields.baseUrl}
                placeholder="https://openrouter.ai/api/v1"
                onChange={(event) => setFields({ ...fields, baseUrl: event.target.value })} />
            </label>
          )}
          <label>
            Model ID
            <input className={inputClass} required maxLength={150} value={fields.model}
              onChange={(event) => setFields({ ...fields, model: event.target.value })} />
          </label>
          <label>
            Display name (optional)
            <input className={inputClass} maxLength={80} value={fields.label}
              onChange={(event) => setFields({ ...fields, label: event.target.value })} />
          </label>
          <label>
            API key
            <input
              className={inputClass} type="password" autoComplete="off" maxLength={4096}
              placeholder={editing?.hasKey ? "Leave blank to keep the saved key" : undefined}
              value={fields.apiKey}
              onChange={(event) => setFields({ ...fields, apiKey: event.target.value })}
            />
          </label>
          <div className="kai-dialog-actions">
            <button disabled={busy} className="kai-primary">
              {editing ? "Save changes" : "Add model"}
            </button>
            {editing && (
              <button type="button" onClick={() => { setEditing(undefined); setFields(empty); }}>
                Cancel
              </button>
            )}
          </div>
        </form>
        {error && <p role="alert" className="kai-error">{error}</p>}
      </SettingsDialog>
    </>
  );
}
