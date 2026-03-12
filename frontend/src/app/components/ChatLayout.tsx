"use client";

import KaiLogo from "@/app/components/KaiLogo";
import { useCallback, useEffect, useRef, useState } from "react";
import Link from "next/link";
import { Ellipsis, PanelLeft } from "lucide-react";
import { useSession } from "next-auth/react";
import { requestJson, type Conversation, type MemoryState } from "@/lib/api";
import ChatBox from "./ChatBox";
import ChatActions from "./ChatActions";
import CalendarPanel from "./CalendarPanel";
import ContactsPanel from "./ContactsPanel";
import LauncherPanel from "./LauncherPanel";
import Sidebar from "./Sidebar";
import ModelSettings from "./ModelSettings";
import MemorySettings from "./MemorySettings";
import MessagesPanel, { type MessageRequest } from "./MessagesPanel";

export default function ChatLayout() {
  const { data: session, status } = useSession();
  const userId = session?.user.id;

  return (
    <main className="kai-shell">
      <Workspace key={userId ?? "signed-out"} userId={userId} loading={status === "loading"} />
    </main>
  );
}

function Workspace({ userId, loading }: { userId?: string; loading: boolean }) {
  const signedIn = !!userId;
  const preferenceKey = userId ? `kai-model-${userId}` : undefined;
  const [conversations, setConversations] = useState<Conversation[]>([]);
  const [selection, setSelection] = useState<{ id: number | null; version: number }>({
    id: null, version: 0,
  });
  const [historyError, setHistoryError] = useState("");
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const [actionChat, setActionChat] = useState<Conversation>();
  const removed = useRef(new Set<number>());
  const renamed = useRef(new Map<number, string>());
  const [modelReady, setModelReady] = useState(false);
  const [model, setModel] = useState(() => {
    if (!preferenceKey || typeof window === "undefined") return "";
    try {
      return window.localStorage.getItem(preferenceKey) ?? "";
    } catch {
      return "";
    }
  });
  const changeModel = useCallback((selection: string) => {
    setModel(selection);
    setModelReady(true);
    if (preferenceKey) {
      try {
        window.localStorage.setItem(preferenceKey, selection);
      } catch {
        // Session selection still works when browser storage is disabled.
      }
    }
  }, [preferenceKey]);
  const [memory, setMemory] = useState<MemoryState>();
  const [messageRequest, setMessageRequest] = useState<MessageRequest>();

  useEffect(() => {
    if (!signedIn) return;
    const controller = new AbortController();
    requestJson<Conversation[]>("/api/kai/history", { signal: controller.signal })
      .then((history) => {
        if (controller.signal.aborted) return;
        setConversations((current) => [
          ...current,
          ...history.filter((item) => !removed.current.has(item.conversation_id) && !current.some(
            (saved) => saved.conversation_id === item.conversation_id,
          )),
        ]);
      })
      .catch(() => {
        if (!controller.signal.aborted) setHistoryError("Could not load conversations.");
      });
    return () => controller.abort();
  }, [signedIn]);

  function selectConversation(id: number | null) {
    setSelection((previous) => ({ id, version: previous.version + 1 }));
    setSidebarOpen(false);
  }

  const conversation = conversations.find((item) => item.conversation_id === selection.id);

  return (
    <>
      {sidebarOpen && (
        <button type="button" className="kai-sidebar-backdrop" aria-label="Close chat sidebar" onClick={() => setSidebarOpen(false)} />
      )}
      <Sidebar
        conversations={conversations}
        selected={selection.id}
        signedIn={signedIn}
        historyError={historyError}
        onSelectConversation={selectConversation}
        onChatOptions={setActionChat}
        open={sidebarOpen}
        onClose={() => setSidebarOpen(false)}
      />
      <section className="kai-main" aria-label="Kai workspace" onKeyDown={(event) => {
        if (event.key === "Escape" && sidebarOpen) setSidebarOpen(false);
      }}>
        <header className="kai-toolbar">
          <div className="kai-toolbar-title">
            <button
              type="button" className="kai-icon-button kai-sidebar-open"
              aria-label="Open chat sidebar" aria-controls="kai-sidebar" aria-expanded={sidebarOpen}
              onClick={() => setSidebarOpen(true)}
            >
              <PanelLeft size={19} aria-hidden="true" />
            </button>
            <h1>{conversation?.title || (signedIn ? "New chat" : "Kai")}</h1>
            {conversation && (
              <button type="button" className="kai-icon-button" aria-label="Chat options" onClick={() => setActionChat(conversation)}>
                <Ellipsis size={18} aria-hidden="true" />
              </button>
            )}
          </div>
          {signedIn && (
            <div className="kai-toolbar-controls">
              <ModelSettings model={model} onModelChange={changeModel} />
              <MemorySettings state={memory} onChange={setMemory} />
              <CalendarPanel />
              <ContactsPanel />
              <LauncherPanel />
              <MessagesPanel incoming={messageRequest} />
            </div>
          )}
        </header>
        {signedIn ? (
          <ChatBox
            key={selection.version}
            model={model}
            modelReady={modelReady}
            onMemoryChange={setMemory}
            onCompose={(draft) => setMessageRequest((previous) => ({ draft, key: (previous?.key ?? 0) + 1 }))}
            conversation={conversation}
            onSave={(saved) => {
              if (removed.current.has(saved.conversation_id)) return;
              const title = renamed.current.get(saved.conversation_id) ?? saved.title;
              setConversations((current) => [
                { ...saved, title },
                ...current.filter((item) => item.conversation_id !== saved.conversation_id),
              ]);
              setSelection((current) => current.version === selection.version
                ? { ...current, id: saved.conversation_id }
                : current);
            }}
          />
        ) : (
          <div className="kai-welcome kai-signed-out">
            <KaiLogo size="large" />
            <h2>{loading ? "Unlocking your workspace…" : "Welcome to Kai"}</h2>
            {!loading && <Link className="kai-primary" href="/auth/signin">Sign in to chat</Link>}
          </div>
        )}
      </section>
      {actionChat && (
        <ChatActions
          key={actionChat.conversation_id}
          conversation={actionChat}
          onClose={() => setActionChat(undefined)}
          onRename={(title) => {
            renamed.current.set(actionChat.conversation_id, title);
            setConversations((current) => current.map((item) =>
              item.conversation_id === actionChat.conversation_id ? { ...item, title } : item,
            ));
          }}
          onDelete={() => {
            removed.current.add(actionChat.conversation_id);
            setConversations((current) => current.filter((item) => item.conversation_id !== actionChat.conversation_id));
            setSelection((current) => current.id === actionChat.conversation_id
              ? { id: null, version: current.version + 1 }
              : current);
          }}
        />
      )}
    </>
  );
}
