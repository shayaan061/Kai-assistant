export type CalendarEvent = {
  id: string;
  summary?: string;
  start?: { dateTime?: string; date?: string };
  end?: { dateTime?: string; date?: string };
  location?: string;
  description?: string;
  organizer?: { self?: boolean };
  htmlLink?: string;
};

export type CalendarPage = { items?: CalendarEvent[]; nextPageToken?: string };

export type Contact = {
  resourceName: string;
  names?: { displayName?: string }[];
  phoneNumbers?: { value: string }[];
  emailAddresses?: { value: string }[];
};

export type ContactPage = { connections?: Contact[]; nextPageToken?: string };

export function calendarRequest(text: string) {
  if (/^(?:please\s+)?(?:can (?:you|kai) (?:access|see|read|check|view)|do you have access to)\s+(?:my|the)\s+(?:google\s+)?calend[ae]r[.!?]*$/i.test(text)) {
    return "access";
  }
  if (/^(?:please\s+)?(?:(?:show(?: me)?|list|check|(?:have|take) a look at|look at)\s+(?:my\s+)?(?:upcoming\s+)?(?:(?:google\s+)?calend[ae]r|events)(?:\s+events)?|what(?:['’]s| is)\s+on\s+my\s+(?:google\s+)?calend[ae]r)[.!?]*$/i.test(text)) {
    return "upcoming";
  }
}

export function eventDate(event: CalendarEvent) {
  const start = event.start?.dateTime ?? (event.start?.date ? `${event.start.date}T00:00:00` : undefined);
  return start ? new Date(start) : undefined;
}

export function eventTime(event: CalendarEvent) {
  if (event.start?.date) return "All day";
  const start = eventDate(event);
  if (!start || !Number.isFinite(start.getTime())) return "";
  const format = new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit" });
  const end = event.end?.dateTime ? new Date(event.end.dateTime) : undefined;
  return end && Number.isFinite(end.getTime()) && start.toDateString() === end.toDateString()
    ? `${format.format(start)} – ${format.format(end)}`
    : format.format(start);
}

export function contactName(contact: Contact) {
  return contact.names?.[0]?.displayName || contact.emailAddresses?.[0]?.value
    || contact.phoneNumbers?.[0]?.value || "Unnamed contact";
}
