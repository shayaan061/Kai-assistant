"use client";

import KaiLogo from "@/app/components/KaiLogo";
import Link from "next/link";
import { signOut, useSession } from "next-auth/react";
import { Ellipsis, LogIn, LogOut, MessageSquare, PanelLeftClose, SquarePen } from "lucide-react";
import type { Conversation } from "@/lib/api";

type SidebarProps = {
  conversations: Conversation[];
  selected: number | null;
  signedIn: boolean;
  historyError: string;
  open: boolean;
  onClose: () => void;
  onChatOptions: (conversation: Conversation) => void;
  onSelectConversation: (id: number | null) => void;
};

export default function Sidebar({
  conversations, selected, signedIn, historyError, open, onClose, onSelectConversation, onChatOptions,
}: SidebarProps) {
  const { data: session } = useSession();
  const name = session?.user.name || session?.user.email || "Local account";

  return (
    <aside id="kai-sidebar" className="kai-sidebar" data-open={open} aria-label="Chat sidebar">
      <div className="kai-sidebar-top">
        <div className="kai-brand">
          <KaiLogo />
          <span>Kai</span>
          <button type="button" className="kai-icon-button kai-sidebar-close" onClick={onClose} aria-label="Close sidebar">
            <PanelLeftClose size={18} aria-hidden="true" />
          </button>
        </div>
        {signedIn && (
          <button type="button" className="kai-new-chat" onClick={() => onSelectConversation(null)}>
            <SquarePen size={17} aria-hidden="true" />
            <span>New chat</span>
          </button>
        )}
      </div>
      {signedIn && (
        <nav className="kai-history" aria-label="Recent chats">
          <h2>Recent chats</h2>
          {conversations.map((conversation) => (
            <div className="kai-history-row" key={conversation.conversation_id} data-current={selected === conversation.conversation_id}>
              <button
                type="button" className="kai-history-item"
                aria-current={selected === conversation.conversation_id || undefined}
                onClick={() => onSelectConversation(conversation.conversation_id)}
                title={conversation.title}
              >
                <MessageSquare size={16} aria-hidden="true" />
                <span>{conversation.title}</span>
              </button>
              <button
                type="button" className="kai-icon-button kai-chat-options"
                aria-label={`Options for ${conversation.title}`}
                onClick={() => onChatOptions(conversation)}
              >
                <Ellipsis size={17} aria-hidden="true" />
              </button>
            </div>
          ))}
          {historyError ? (
            <p role="alert" className="kai-error">{historyError}</p>
          ) : conversations.length === 0 && <p className="kai-muted">No conversations yet</p>}
        </nav>
      )}
      <div className="kai-account">
        {signedIn ? (
          <>
            <span className="kai-avatar" aria-hidden="true">{name.slice(0, 1).toUpperCase()}</span>
            <span className="kai-account-name">{name}</span>
            {session?.user.localAccount && (
              <Link href="/auth/signin" className="kai-icon-button" title="Switch to Google sign-in" aria-label="Switch to Google sign-in">
                <LogIn size={16} aria-hidden="true" />
              </Link>
            )}
            <button type="button" onClick={() => signOut()} className="kai-icon-button" title="Sign out" aria-label="Sign out">
              <LogOut size={17} aria-hidden="true" />
            </button>
          </>
        ) : (
          <Link href="/auth/signin" className="kai-primary kai-signin-link">Sign in</Link>
        )}
      </div>
    </aside>
  );
}
