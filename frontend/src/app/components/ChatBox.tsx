"use client";

import KaiLogo from "@/app/components/KaiLogo";
import { useEffect, useRef, useState, type FormEvent } from "react";
import { ArrowUp, BookOpen, Brain, PencilLine } from "lucide-react";
import * as chrono from "chrono-node";
import { composeRequest, type ComposeRequest } from "@/lib/message-draft";
import { appLaunchRequest } from "@/lib/launcher";
import { calendarRequest, contactName, eventDate, eventTime, type CalendarPage, type ContactPage } from "@/lib/google-data";
import { ApiError, postJson, requestJson, type ChatMessage, type Conversation, type MemoryState } from "@/lib/api";
import Message from "./Message";

type ChatReply = {
  conversation_id: number;
  title: string;
  reply: string;
};

type ChatBoxProps = {
  conversation?: Conversation;
  model: string;
  modelReady: boolean;
  onMemoryChange: (state: MemoryState) => void;
  onCompose: (draft: ComposeRequest) => void;
  onSave: (conversation: Conversation) => void;
};

export default function ChatBox({ conversation, model, modelReady, onMemoryChange, onCompose, onSave }: ChatBoxProps) {
  const [messages, setMessages] = useState<ChatMessage[]>(conversation?.messages ?? []);
  const [savedConversation, setSavedConversation] = useState(conversation);
  const [message, setMessage] = useState("");
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");
  const sending = useRef(false);
  const transcript = useRef<HTMLDivElement>(null);
  const composer = useRef<HTMLTextAreaElement>(null);

  useEffect(() => {
    if (transcript.current) transcript.current.scrollTop = transcript.current.scrollHeight;
  }, [messages, loading]);

  async function sendMessage(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const text = message.trim();
    if (!text || sending.current) return;
    const draft = composeRequest(text);
    if (draft) {
      setError("");
      setMessage("");
      onCompose(draft);
      return;
    }
    const calendarIntent = calendarRequest(text);
    const launchApp = appLaunchRequest(text);
    if (!modelReady && !calendarIntent && !launchApp) return;

    sending.current = true;
    setLoading(true);
    setError("");
    setMessage("");
    const userMessage: ChatMessage = { role: "user", content: text };
    setMessages((previous) => [...previous, userMessage]);

    try {
      let reply: string;
      const contact = /^(?:find|search for|look up)\s+(?:my\s+)?contacts?\s+(.+)$/i.exec(text);
      const contactIn = /^(?:find|search for|look up)\s+(.+?)\s+in\s+(?:my\s+)?contacts[.!?]?$/i.exec(text);
      const remember = /^remember that\s+([\s\S]+)$/i.exec(text);
      if (launchApp) {
        setMessages((previous) => [...previous, {
          role: "assistant", content: "Use the button below to open the app on your Mac.", launchApp,
        }]);
        return;
      }
      const contactQuery = (contact?.[1] ?? contactIn?.[1])?.trim();
      if (contactQuery) {
        const contacts = await requestJson<ContactPage>(`/api/contacts?${new URLSearchParams({ query: contactQuery })}`);
        reply = contacts.connections?.length
          ? contacts.connections.slice(0, 8).map((item) => {
            const details = [item.emailAddresses?.[0]?.value, item.phoneNumbers?.[0]?.value].filter(Boolean);
            return [contactName(item), ...details].join(" · ");
          }).join("\n\n")
          : "No Google Contacts match that search.";
      } else if (calendarIntent) {
        try {
          const calendar = await requestJson<CalendarPage>("/api/calendar/list");
          reply = calendarIntent === "access"
            ? "Yes, I can access your connected Google Calendar."
            : calendar.items?.length
              ? calendar.items.slice(0, 8).map((event) =>
                [event.summary || "Untitled event", eventDate(event)?.toLocaleDateString(), eventTime(event)].filter(Boolean).join(" · "),
              ).join("\n\n")
              : "You have no upcoming events on your Google Calendar.";
        } catch (failure) {
          if (!(failure instanceof ApiError) || ![401, 403].includes(failure.status)) throw failure;
          reply = "I need a Google connection with Calendar access. [Open Calendar in Kai](/?integration=calendar) to connect or reconnect Google.";
        }
      } else if (remember) {
        onMemoryChange(await postJson<MemoryState>("/api/kai/memory", {
          action: "save", text: remember[1],
        }));
        reply = "Saved to memory.";
      } else if (/^call\s+\+?\d/i.test(text)) {
        const match = /^call\s+(\+?\d[\d\s()-]*\d)$/i.exec(text);
        if (!match) throw new Error("To place a call, enter Call followed by the phone number.");
        const result = await postJson<{ phone: string }>("/api/kai/start-call", { phone: match[1] });
        reply = `Call started to ${result.phone}.`;
      } else if (/^schedule\b/i.test(text)) {
        const parsed = chrono.parse(text, new Date(), { forwardDate: true })[0];
        if (!parsed) throw new Error("Include the date and time for the event.");
        const start = parsed.start.date();
        const end = parsed.end?.date() ?? new Date(start.getTime() + 60 * 60 * 1000);
        const result = await postJson<{ summary: string }>("/api/calendar/create", {
          summary: text, start: start.toISOString(), end: end.toISOString(),
        });
        reply = `Event created: ${result.summary}`;
      } else {
        const result = await postJson<ChatReply>("/api/kai/chat", {
          message: text, model: model || undefined, conversation_id: savedConversation?.conversation_id ?? null,
        });
        reply = result.reply;
        const saved: Conversation = {
          conversation_id: result.conversation_id,
          title: result.title,
          messages: [
            ...(savedConversation?.messages ?? []),
            userMessage,
            { role: "assistant", content: reply },
          ],
        };
        setSavedConversation(saved);
        onSave(saved);
      }
      setMessages((previous) => [...previous, { role: "assistant", content: reply }]);
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "The request could not be completed.");
      setMessages((previous) => previous.filter((item) => item !== userMessage));
      setMessage((current) => current || text);
    } finally {
      sending.current = false;
      setLoading(false);
    }
  }

  return (
    <section className="kai-chat">
      <div className="kai-scroll" ref={transcript}>
        {!messages.length ? (
          <div className="kai-welcome">
            <KaiLogo size="large" />
            <h2>What’s on your mind?</h2>
            <p>Start a conversation or tell Kai something to remember.</p>
            <div className="kai-starters">
              {[
                { name: "Explain an idea", icon: BookOpen, prompt: "Help me understand " },
                { name: "Write a draft", icon: PencilLine, prompt: "Help me write " },
                { name: "Save a memory", icon: Brain, prompt: "Remember that " },
              ].map(({ name, icon: Icon, prompt }) => (
                <button type="button" key={name} onClick={() => { setMessage(prompt); composer.current?.focus(); }}>
                  <Icon size={19} aria-hidden="true" />
                  <span>{name}</span>
                </button>
              ))}
            </div>
          </div>
        ) : (
          <div className="kai-transcript" aria-live="polite">
            {messages.map((item, index) => (
              <Message key={index} role={item.role} text={item.content} launchApp={item.launchApp} />
            ))}
            {loading && <p className="kai-thinking" role="status"><span />Kai is thinking…</p>}
          </div>
        )}
      </div>
      <div className="kai-composer-wrap">
        {error && <p role="alert" className="kai-error">{error}</p>}
        {modelReady && !model.startsWith("ollama:") && (
          <p className="kai-composer-hint">Check Models for where this chat is processed.</p>
        )}
        <form className="kai-composer" onSubmit={sendMessage}>
          <textarea
            ref={composer}
            aria-label="Message"
            rows={1}
            maxLength={12000}
            value={message}
            onChange={(event) => setMessage(event.target.value)}
            onKeyDown={(event) => {
              if (event.key === "Enter" && !event.shiftKey && !event.nativeEvent.isComposing) {
                event.preventDefault();
                event.currentTarget.form?.requestSubmit();
              }
            }}
            placeholder="Message Kai…"
          />
          <button type="submit" className="kai-send" aria-label="Send message" disabled={loading || !message.trim() || (!modelReady && !composeRequest(message) && !calendarRequest(message.trim()) && !appLaunchRequest(message.trim()))}>
            <ArrowUp size={20} strokeWidth={2.4} aria-hidden="true" />
          </button>
        </form>
        <p className="kai-composer-hint">Enter to send <span>·</span> Shift + Enter for a new line</p>
      </div>
    </section>
  );
}
