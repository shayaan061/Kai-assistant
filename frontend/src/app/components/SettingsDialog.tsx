"use client";

import { useEffect, useId, useRef, type ReactNode } from "react";
import { X, type LucideIcon } from "lucide-react";

export default function SettingsDialog({
  title, icon: Icon, children, onOpen, returnKey, openRequest,
}: {
  title: string;
  icon: LucideIcon;
  children: ReactNode;
  onOpen?: () => void;
  returnKey?: string;
  openRequest?: object;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const titleID = useId();

  useEffect(() => {
    if (!returnKey) return;
    const url = new URL(window.location.href);
    if (url.searchParams.get("integration") === returnKey) {
      dialog.current?.showModal();
      url.searchParams.delete("integration");
      window.history.replaceState(window.history.state, "", url);
      onOpen?.();
    }
  }, [returnKey, onOpen]);

  useEffect(() => {
    if (openRequest && !dialog.current?.open) dialog.current?.showModal();
  }, [openRequest]);

  return (
    <>
      <button type="button" className="kai-tool" aria-label={title} onClick={() => { dialog.current?.showModal(); onOpen?.(); }} title={title}>
        <Icon size={17} aria-hidden="true" />
        <span>{title}</span>
      </button>
      <dialog
        ref={dialog}
        className="kai-dialog"
        aria-labelledby={titleID}
        onClick={(event) => { if (event.target === event.currentTarget) dialog.current?.close(); }}
      >
        <div className="kai-dialog-inner">
          <header className="kai-dialog-header">
            <span className="kai-settings-icon"><Icon size={20} aria-hidden="true" /></span>
            <h2 id={titleID}>{title}</h2>
            <button
              type="button" className="kai-icon-button"
              aria-label={`Close ${title.toLowerCase()}`}
              onClick={() => dialog.current?.close()}
            >
              <X size={18} aria-hidden="true" />
            </button>
          </header>
          {children}
        </div>
      </dialog>
    </>
  );
}
