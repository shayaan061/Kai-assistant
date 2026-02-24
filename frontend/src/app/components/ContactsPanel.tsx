"use client";

import { useState, type FormEvent } from "react";
import { useSession } from "next-auth/react";
import { ContactRound, Mail, Phone, Search } from "lucide-react";
import { ApiError, requestJson } from "@/lib/api";
import { contactName, type Contact, type ContactPage } from "@/lib/google-data";
import SettingsDialog from "./SettingsDialog";
import GoogleConnection from "./GoogleConnection";

export default function ContactsPanel() {
  const { data: session } = useSession();
  const email = session?.user.googleEmail;
  const [contacts, setContacts] = useState<Contact[]>([]);
  const [query, setQuery] = useState("");
  const [searched, setSearched] = useState("");
  const [pageToken, setPageToken] = useState<string>();
  const [busy, setBusy] = useState(false);
  const [ready, setReady] = useState(false);
  const [reconnect, setReconnect] = useState(false);
  const [error, setError] = useState("");

  async function load(text = "", next?: string) {
    if (!email || busy) return;
    setBusy(true);
    setError("");
    try {
      const params = new URLSearchParams();
      if (text) params.set("query", text);
      if (next) params.set("pageToken", next);
      const page = await requestJson<ContactPage>(`/api/contacts?${params}`);
      setContacts((previous) => next ? [...previous, ...(page.connections ?? [])] : page.connections ?? []);
      setPageToken(page.nextPageToken);
      setSearched(text);
      setReady(true);
      setReconnect(false);
    } catch (failure) {
      if (failure instanceof ApiError && failure.status === 401) setReconnect(true);
      setError(failure instanceof Error ? failure.message : "Could not load contacts.");
    } finally {
      setBusy(false);
    }
  }

  function search(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    void load(query.trim());
  }

  return (
    <SettingsDialog title="Contacts" icon={ContactRound} returnKey="contacts" onOpen={() => void load(query.trim())}>
      <GoogleConnection section="contacts" reconnect={reconnect} />
      {email && !reconnect && (
        <>
          <form className="kai-inline-form" onSubmit={search}>
            <input aria-label="Search contacts" className="kai-input" maxLength={200}
              placeholder="Name, email, or phone" value={query} onChange={(event) => setQuery(event.target.value)} />
            <button className="kai-tool" disabled={busy} type="submit"><Search size={15} aria-hidden="true" />Search</button>
          </form>
          {busy && <p role="status" className="kai-muted">{query.trim() ? "Searching Google Contacts…" : "Loading contacts…"}</p>}
          {ready && !contacts.length && !busy && (
            <p className="kai-muted">{searched ? "No contacts match that search." : "Your Google Contacts list is empty."}</p>
          )}
          <ul className="kai-integration-list">
            {contacts.map((contact) => (
              <li key={contact.resourceName}>
                <span className="kai-integration-glyph"><ContactRound size={17} aria-hidden="true" /></span>
                <div className="kai-integration-detail">
                  <strong>{contactName(contact)}</strong>
                  {[...new Set(contact.emailAddresses?.map(({ value }) => value))].map((value) => (
                    <p className="kai-location kai-muted" key={value}><Mail size={13} aria-hidden="true" />{value}</p>
                  ))}
                  {[...new Set(contact.phoneNumbers?.map(({ value }) => value))].map((value) => (
                    <p className="kai-location kai-muted" key={value}><Phone size={13} aria-hidden="true" />{value}</p>
                  ))}
                </div>
              </li>
            ))}
          </ul>
          {pageToken && <button type="button" className="kai-tool" disabled={busy} onClick={() => void load(searched, pageToken)}>Load more</button>}
        </>
      )}
      {error && <p role="alert" className="kai-error">{error}</p>}
    </SettingsDialog>
  );
}
