"use client";

import { useEffect, useState, type FormEvent } from "react";
import { signIn, useSession } from "next-auth/react";
import { Check, Mail, MessageSquare, Send } from "lucide-react";
import { postJson, requestJson } from "@/lib/api";
import { contactName, type ContactPage } from "@/lib/google-data";
import {
  gmailSendScope, googleIntegrationScopes, internationalNumber, isEmail,
  type ComposeRequest, type Recipient,
} from "@/lib/message-draft";
import SettingsDialog from "./SettingsDialog";

type Review = {
  ticket: string;
  review: { channel: "gmail" | "whatsapp"; to: string; from?: string; subject?: string; body: string };
};

type WhatsAppStatus = {
  state: "disconnected" | "starting" | "pairing" | "ready" | "error";
  error?: string;
};

export type MessageRequest = { key: number; draft: ComposeRequest };

const blank = { channel: "gmail", recipient: "", subject: "", body: "" } satisfies ComposeRequest;

export default function MessagesPanel({ incoming }: { incoming?: MessageRequest }) {
  return (
    <SettingsDialog title="Messages" icon={Send} returnKey="messages" openRequest={incoming}>
      <MessageForm key={incoming?.key ?? 0} initial={incoming?.draft ?? blank} />
    </SettingsDialog>
  );
}

function MessageForm({ initial }: { initial: ComposeRequest }) {
  const { data: session } = useSession();
  const user = session?.user;
  const [draft, setDraft] = useState(initial);
  const [review, setReview] = useState<Review>();
  const [whatsapp, setWhatsApp] = useState<WhatsAppStatus>();
  const [matches, setMatches] = useState<Recipient[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [sentTo, setSentTo] = useState("");
  const [sentChannel, setSentChannel] = useState<ComposeRequest["channel"]>();
  const [unlink, setUnlink] = useState(false);
  const isGmail = draft.channel === "gmail";
  const ready = isGmail ? user?.gmailSend : whatsapp?.state === "ready";
  const recipient = draft.recipient.trim();
  const direct = isGmail ? isEmail(recipient) : !!internationalNumber(recipient);

  useEffect(() => {
    if (isGmail || !user?.id) return;
    const controller = new AbortController();
    requestJson<WhatsAppStatus>("/api/messages/whatsapp", { signal: controller.signal })
      .then(setWhatsApp, (failure) => { if (!controller.signal.aborted) setError(failure.message); });
    return () => controller.abort();
  }, [isGmail, user?.id]);

  useEffect(() => {
    if (isGmail || !user?.id || !["starting", "pairing"].includes(whatsapp?.state ?? "")) return;
    const controller = new AbortController();
    const poll = window.setInterval(() => {
      requestJson<WhatsAppStatus>("/api/messages/whatsapp", { signal: controller.signal })
        .then(setWhatsApp, (failure) => { if (!controller.signal.aborted) setError(failure.message); });
    }, 2200);
    return () => { window.clearInterval(poll); controller.abort(); };
  }, [isGmail, user?.id, whatsapp?.state]);

  async function connectGmail() {
    setBusy(true);
    setError("");
    try {
      if (user?.localAccount) await postJson("/api/google/link", {});
      await signIn("google", { callbackUrl: "/?integration=messages" }, {
        scope: [...googleIntegrationScopes, gmailSendScope].join(" "),
        include_granted_scopes: "true",
      });
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Could not connect Gmail.");
      setBusy(false);
    }
  }

  async function linkWhatsApp(action: "connect" | "disconnect") {
    setBusy(true);
    setError("");
    try {
      setWhatsApp(await postJson<WhatsAppStatus>("/api/messages/whatsapp", { action }));
      setUnlink(false);
      setReview(undefined);
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Could not connect WhatsApp.");
    } finally {
      setBusy(false);
    }
  }

  async function lookup() {
    setBusy(true);
    setError("");
    setMatches([]);
    try {
      const query = new URLSearchParams({ query: recipient });
      if (!user?.googleEmail) {
        setError("Connect Google Contacts to search by name, or enter the recipient’s address directly.");
        return;
      }
      const page = await requestJson<ContactPage>(`/api/contacts?${query}`);
      const results = (page.connections ?? []).flatMap((contact) => {
        const values = isGmail ? contact.emailAddresses : contact.phoneNumbers;
        return (values ?? [])
          .map(({ value }) => ({ name: contactName(contact), address: isGmail ? value : internationalNumber(value) ?? "" }))
          .filter(({ address }) => isGmail ? isEmail(address) : !!address);
      });
      const unique = [...new Map(results.map((item) => [item.address, item])).values()];
      setMatches(unique);
      if (!unique.length) setError("No matching contact with an address for this channel.");
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Could not find this contact.");
    } finally {
      setBusy(false);
    }
  }

  async function prepare(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setBusy(true);
    setError("");
    try {
      setReview(await postJson<Review>("/api/messages/send", { action: "prepare", ...draft }));
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Could not review this message.");
    } finally {
      setBusy(false);
    }
  }

  async function send() {
    if (!review || busy) return;
    const confirmation = review;
    setBusy(true);
    setError("");
    try {
      const result = await postJson<{ sent: true; to: string }>("/api/messages/send", {
        action: "send", ticket: confirmation.ticket,
      });
      setSentTo(result.to);
      setSentChannel(confirmation.review.channel);
      setDraft({ ...blank, channel: confirmation.review.channel });
      setMatches([]);
    } catch (failure) {
      setError(failure instanceof Error ? failure.message : "Kai couldn’t confirm sending.");
    } finally {
      setReview(undefined);
      setBusy(false);
    }
  }

  return (
    <>
      <label className="kai-message-channel">
        Channel
        <select className="kai-input" value={draft.channel} disabled={busy || !!review}
          onChange={(event) => {
            setDraft({ ...draft, channel: event.target.value === "whatsapp" ? "whatsapp" : "gmail" });
            setSentTo("");
            setMatches([]);
            setError("");
          }}>
          <option value="gmail">Email via Gmail</option>
          <option value="whatsapp">WhatsApp</option>
        </select>
      </label>

      {isGmail && !ready && (
        <div className="kai-google-connection">
          <div><strong>Connect Gmail</strong><p className="kai-muted">Approve permission for Kai to send email from your Google account.</p></div>
          <button type="button" className="kai-primary" onClick={connectGmail} disabled={busy}>
            <Mail size={15} aria-hidden="true" />Connect Gmail
          </button>
        </div>
      )}
      {!isGmail && (
        <div className="kai-google-connection">
          <div>
            <strong>{ready ? "WhatsApp linked" : "Link WhatsApp"}</strong>
            <p className="kai-muted">{ready ? "Messages are sent from your linked account."
              : "Connect this Mac as a linked device using WhatsApp Web."}</p>
          </div>
          {user?.id && ["disconnected", "error"].includes(whatsapp?.state ?? "disconnected") && (
            <button type="button" className="kai-primary" onClick={() => linkWhatsApp("connect")} disabled={busy}>
              <MessageSquare size={15} aria-hidden="true" />Link WhatsApp
            </button>
          )}
          {whatsapp?.state === "starting" && <p role="status" className="kai-muted">Starting WhatsApp Web…</p>}
          {ready && !review && (
            <button type="button" className="kai-tool" onClick={() => setUnlink(true)} disabled={busy}>Unlink</button>
          )}
        </div>
      )}
      {!isGmail && whatsapp?.state === "pairing" && (
        <p className="kai-muted">In the WhatsApp Web window, scan the code using WhatsApp → Linked Devices → Link a Device on your phone.</p>
      )}
      {!isGmail && whatsapp?.error && <p className="kai-error" role="alert">{whatsapp.error}</p>}
      {!isGmail && unlink && ready && (
        <div className="kai-integration-form">
          <p>Remove the WhatsApp browser profile from Kai? You can revoke the linked device on your phone.</p>
          <div className="kai-dialog-actions">
            <button type="button" className="kai-tool" onClick={() => setUnlink(false)}>Cancel</button>
            <button type="button" className="kai-danger" onClick={() => linkWhatsApp("disconnect")} disabled={busy}>Unlink device</button>
          </div>
        </div>
      )}

      {review ? (
        <div className="kai-integration-form kai-message-review">
          <h3>Review before sending</h3>
          <p><strong>To</strong> {review.review.to}</p>
          {review.review.from && <p><strong>From</strong> {review.review.from}</p>}
          {review.review.subject && <p><strong>Subject</strong> {review.review.subject}</p>}
          <pre>{review.review.body}</pre>
          <div className="kai-dialog-actions">
            <button type="button" className="kai-tool" disabled={busy} onClick={() => setReview(undefined)}>Back</button>
            <button type="button" className="kai-primary" disabled={busy} onClick={send}>
              <Send size={15} aria-hidden="true" />{busy ? "Sending…" : "Send now"}
            </button>
          </div>
        </div>
      ) : ready ? (
        <form className="kai-settings-form" onSubmit={prepare}>
          <label htmlFor="kai-recipient">Recipient</label>
          <div className="kai-inline-form">
            <input id="kai-recipient" className="kai-input" maxLength={254} value={draft.recipient}
              placeholder={isGmail ? "Name or email address" : "Name or +country-number"}
              onChange={(event) => { setDraft({ ...draft, recipient: event.target.value }); setMatches([]); }} />
            <button type="button" className="kai-tool" disabled={busy || direct || !recipient} onClick={lookup}>Find</button>
          </div>
          {!!matches.length && (
            <ul className="kai-setting-list" aria-label="Matching contacts">
              {matches.map(({ name, address }) => (
                <li className="kai-setting-row" key={address}>
                  <span>{name} · {address}</span>
                  <button type="button" className="kai-link-button" onClick={() => {
                    setDraft({ ...draft, recipient: address }); setMatches([]);
                  }}>Choose</button>
                </li>
              ))}
            </ul>
          )}
          {isGmail && (
            <label>Subject<input className="kai-input" maxLength={160} value={draft.subject} required
              onChange={(event) => setDraft({ ...draft, subject: event.target.value })} /></label>
          )}
          <label>Message<textarea className="kai-input" rows={4} maxLength={isGmail ? 20_000 : 4096}
            value={draft.body} required onChange={(event) => setDraft({ ...draft, body: event.target.value })} /></label>
          <div className="kai-dialog-actions">
            <button type="submit" className="kai-primary" disabled={busy || !direct || !draft.body.trim() || (isGmail && !draft.subject.trim())}>
              Review message
            </button>
          </div>
        </form>
      ) : null}
      {sentTo && (
        <p role="status" className="kai-message-sent">
          <Check size={16} aria-hidden="true" />{sentChannel === "gmail" ? "Gmail" : "WhatsApp"} sent your message to {sentTo}.
        </p>
      )}
      {error && <p className="kai-error" role="alert">{error}</p>}
    </>
  );
}
