"use client";

import { useEffect, useRef, useState, type FormEvent } from "react";
import { Copy, Pencil, Trash2, X } from "lucide-react";
import { postJson, type Conversation } from "@/lib/api";

export default function ChatActions({
  conversation, onClose, onRename, onDelete,
}: {
  conversation: Conversation;
  onClose: () => void;
  onRename: (title: string) => void;
  onDelete: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [action, setAction] = useState<"choose" | "rename" | "delete">("choose");
  const [title, setTitle] = useState(conversation.title);
  const [error, setError] = useState("");
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    dialog.current?.showModal();
  }, []);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (busy || action === "choose") return;
    setBusy(true);
    setError("");
    try {
      const result = await postJson<{ title?: string; deleted?: true }>("/api/kai/conversation", {
        action, conversation_id: conversation.conversation_id, title: title.trim(),
      });
      if (result.deleted) onDelete();
      else if (result.title) onRename(result.title);
      dialog.current?.close();
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Could not update this chat.");
    } finally {
      setBusy(false);
    }
  }

  async function copy() {
    try {
      const transcript = conversation.messages.map(({ role, content }) =>
        `${role === "user" ? "You" : "Kai"}\n${content}`,
      ).join("\n\n");
      await navigator.clipboard.writeText(`${conversation.title}\n\n${transcript}`);
      dialog.current?.close();
    } catch {
      setError("Could not copy this chat.");
    }
  }

  return (
    <dialog ref={dialog} className="kai-dialog kai-dialog-small" onClose={onClose} aria-labelledby="kai-chat-actions-title">
      <div className="kai-dialog-inner">
        <header className="kai-dialog-header">
          <h2 id="kai-chat-actions-title">
            {action === "rename" ? "Rename chat" : action === "delete" ? "Delete chat?" : "Chat options"}
          </h2>
          <button type="button" className="kai-icon-button" aria-label="Close chat options" onClick={() => dialog.current?.close()}>
            <X size={18} aria-hidden="true" />
          </button>
        </header>
        {action === "choose" ? (
          <div className="kai-action-list">
            <button type="button" onClick={() => setAction("rename")}><Pencil size={16} aria-hidden="true" />Rename</button>
            <button type="button" onClick={copy}><Copy size={16} aria-hidden="true" />Copy chat</button>
            <button type="button" className="kai-danger-text" onClick={() => setAction("delete")}><Trash2 size={16} aria-hidden="true" />Delete</button>
          </div>
        ) : (
          <form className="kai-settings-form" onSubmit={submit}>
            {action === "rename" ? (
              <label>Chat title<input className="kai-input" value={title} maxLength={100} onChange={(event) => setTitle(event.target.value)} required /></label>
            ) : (
              <p className="kai-muted">Delete “{conversation.title}” and all its messages? This can’t be undone.</p>
            )}
            <div className="kai-dialog-actions">
              <button type="button" className="kai-tool" onClick={() => setAction("choose")} disabled={busy}>Cancel</button>
              <button type="submit" className={action === "delete" ? "kai-danger" : "kai-primary"} disabled={busy || (action === "rename" && !title.trim())}>
                {action === "delete" ? "Delete chat" : "Save title"}
              </button>
            </div>
          </form>
        )}
        {error && <p role="alert" className="kai-error">{error}</p>}
      </div>
    </dialog>
  );
}
