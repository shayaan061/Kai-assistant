"use client";

import { useState, type FormEvent } from "react";
import { useSession } from "next-auth/react";
import { CalendarDays, MapPin, Pencil, Plus, Trash2, X } from "lucide-react";
import { ApiError, postJson, requestJson } from "@/lib/api";
import { eventDate, eventTime, type CalendarEvent, type CalendarPage } from "@/lib/google-data";
import SettingsDialog from "./SettingsDialog";
import GoogleConnection from "./GoogleConnection";

type EventForm = { id?: string; title: string; start: string; end: string; location: string };
const dateLabel = new Intl.DateTimeFormat(undefined, { weekday: "short", month: "short", day: "numeric" });

function inputDate(date: Date) {
  const local = new Date(date.getTime() - date.getTimezoneOffset() * 60_000);
  return local.toISOString().slice(0, 16);
}

function blankEvent(): EventForm {
  const start = new Date();
  start.setMinutes(start.getMinutes() + (30 - (start.getMinutes() % 30)), 0, 0);
  return { title: "", start: inputDate(start), end: inputDate(new Date(start.getTime() + 3600000)), location: "" };
}

export default function CalendarPanel() {
  const { data: session } = useSession();
  const email = session?.user.googleEmail;
  const [items, setItems] = useState<CalendarEvent[]>([]);
  const [pageToken, setPageToken] = useState<string>();
  const [rangeStart, setRangeStart] = useState("");
  const [form, setForm] = useState<EventForm>();
  const [removing, setRemoving] = useState<CalendarEvent>();
  const [ready, setReady] = useState(false);
  const [busy, setBusy] = useState(false);
  const [reconnect, setReconnect] = useState(false);
  const [error, setError] = useState("");

  function report(failure: unknown) {
    if (failure instanceof ApiError && failure.status === 401) setReconnect(true);
    setError(failure instanceof Error ? failure.message : "Calendar could not complete the request.");
  }

  async function load(next?: string) {
    if (!email || busy) return;
    setBusy(true);
    setError("");
    const from = next ? rangeStart : new Date().toISOString();
    try {
      const params = new URLSearchParams({ from });
      if (next) params.set("pageToken", next);
      const page = await requestJson<CalendarPage>(`/api/calendar/list?${params}`);
      setItems((previous) => next ? [...previous, ...(page.items ?? [])] : page.items ?? []);
      setPageToken(page.nextPageToken);
      setRangeStart(from);
      setReady(true);
      setReconnect(false);
    } catch (failure) {
      report(failure);
    } finally {
      setBusy(false);
    }
  }

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!form || busy) return;
    const start = new Date(form.start);
    const end = new Date(form.end);
    if (!(start < end)) {
      setError("Choose an end time after the start time.");
      return;
    }
    setBusy(true);
    setError("");
    try {
      await postJson("/api/calendar/create", {
        eventId: form.id, summary: form.title, start: start.toISOString(),
        end: end.toISOString(), location: form.location,
      });
      setForm(undefined);
      const from = new Date().toISOString();
      const page = await requestJson<CalendarPage>(`/api/calendar/list?${new URLSearchParams({ from })}`);
      setItems(page.items ?? []);
      setPageToken(page.nextPageToken);
      setRangeStart(from);
      setReady(true);
    } catch (failure) {
      report(failure);
    } finally {
      setBusy(false);
    }
  }

  async function remove() {
    if (!removing || busy) return;
    setBusy(true);
    setError("");
    try {
      const response = await fetch("/api/calendar/delete", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ eventId: removing.id }),
      });
      if (!response.ok) {
        const data = await response.json().catch(() => null);
        throw new ApiError(data?.error ?? "Could not delete the event.", response.status);
      }
      setItems((previous) => previous.filter((event) => event.id !== removing.id));
      setRemoving(undefined);
    } catch (failure) {
      report(failure);
    } finally {
      setBusy(false);
    }
  }

  function edit(event: CalendarEvent) {
    if (!event.start?.dateTime || !event.end?.dateTime) return;
    setRemoving(undefined);
    setForm({
      id: event.id, title: event.summary || "",
      start: inputDate(new Date(event.start.dateTime)), end: inputDate(new Date(event.end.dateTime)),
      location: event.location || "",
    });
  }

  return (
    <SettingsDialog title="Calendar" icon={CalendarDays} returnKey="calendar" onOpen={() => void load()}>
      <GoogleConnection section="calendar" reconnect={reconnect} />
      {email && !reconnect && (
        <>
          <div className="kai-integration-actions">
            <h3>Upcoming events</h3>
            <button className="kai-tool" type="button" onClick={() => void load()} disabled={busy}>Refresh</button>
            <button className="kai-primary" type="button" onClick={() => { setRemoving(undefined); setForm(blankEvent()); }}>
              <Plus size={15} aria-hidden="true" />New event
            </button>
          </div>
          {form && (
            <form className="kai-settings-form kai-integration-form" onSubmit={save}>
              <div className="kai-integration-actions">
                <h3>{form.id ? "Edit event" : "New event"}</h3>
                <button type="button" className="kai-icon-button" aria-label="Close event form" onClick={() => setForm(undefined)}><X size={16} aria-hidden="true" /></button>
              </div>
              <label>Event title<input className="kai-input" value={form.title} required maxLength={1000} onChange={(event) => setForm({ ...form, title: event.target.value })} /></label>
              <div className="kai-event-dates">
                <label>Starts<input type="datetime-local" className="kai-input" value={form.start} required onChange={(event) => setForm({ ...form, start: event.target.value })} /></label>
                <label>Ends<input type="datetime-local" className="kai-input" value={form.end} required onChange={(event) => setForm({ ...form, end: event.target.value })} /></label>
              </div>
              <label>Location (optional)<input className="kai-input" value={form.location} maxLength={500} onChange={(event) => setForm({ ...form, location: event.target.value })} /></label>
              <div className="kai-dialog-actions"><button type="submit" className="kai-primary" disabled={busy}>{form.id ? "Save changes" : "Create event"}</button></div>
            </form>
          )}
          {removing && (
            <div className="kai-integration-form">
              <p>Delete <strong>{removing.summary || "this event"}</strong> in Google Calendar?</p>
              <div className="kai-dialog-actions">
                <button type="button" className="kai-tool" onClick={() => setRemoving(undefined)} disabled={busy}>Cancel</button>
                <button type="button" className="kai-danger" onClick={remove} disabled={busy}>Delete event</button>
              </div>
            </div>
          )}
          {busy && <p className="kai-muted" role="status">Loading Calendar…</p>}
          {ready && !items.length && !busy && <p className="kai-muted">No upcoming events.</p>}
          <ul className="kai-integration-list">
            {items.map((event) => {
              const day = eventDate(event);
              return (
                <li key={event.id}>
                  <span className="kai-integration-glyph"><CalendarDays size={17} aria-hidden="true" /></span>
                  <div className="kai-integration-detail">
                    <strong>{event.summary || "Untitled event"}</strong>
                    <p className="kai-muted">{day && Number.isFinite(day.getTime()) ? dateLabel.format(day) : ""} {eventTime(event)}</p>
                    {event.location && <p className="kai-location kai-muted"><MapPin size={13} aria-hidden="true" />{event.location}</p>}
                  </div>
                  {event.start?.dateTime && event.end?.dateTime && event.organizer?.self !== false && (
                    <button type="button" className="kai-icon-button" aria-label={`Edit ${event.summary || "event"}`} onClick={() => edit(event)}><Pencil size={16} aria-hidden="true" /></button>
                  )}
                  <button type="button" className="kai-icon-button kai-danger-text" aria-label={`Delete ${event.summary || "event"}`}
                    onClick={() => { setForm(undefined); setRemoving(event); }}><Trash2 size={16} aria-hidden="true" /></button>
                </li>
              );
            })}
          </ul>
          {pageToken && <button className="kai-tool" type="button" onClick={() => void load(pageToken)} disabled={busy}>Load more</button>}
        </>
      )}
      {error && <p role="alert" className="kai-error">{error}</p>}
    </SettingsDialog>
  );
}
