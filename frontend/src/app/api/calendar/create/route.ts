import type { NextRequest } from "next/server";
import { isSameOrigin } from "@/lib/auth";
import { calendarEvents, googleRequest, isGoogleEventId } from "@/lib/google";

export async function POST(req: NextRequest) {
  if (!isSameOrigin(req)) return Response.json({ error: "Invalid request origin." }, { status: 403 });

  const body = await req.json().catch(() => null);
  const { summary, start, end, eventId, location, description } = body ?? {};
  if (typeof summary !== "string" || !summary.trim() || summary.length > 1000
      || typeof start !== "string" || typeof end !== "string"
      || !(Date.parse(start) < Date.parse(end))
      || (eventId !== undefined && !isGoogleEventId(eventId))
      || (location !== undefined && (typeof location !== "string" || location.length > 500))
      || (description !== undefined && (typeof description !== "string" || description.length > 5000))) {
    return Response.json({ error: "Enter a valid event title and time range." }, { status: 400 });
  }

  return googleRequest(req, eventId ? `${calendarEvents}/${eventId}` : calendarEvents, {
    method: eventId ? "PATCH" : "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      summary: summary.trim(),
      start: { dateTime: new Date(start).toISOString() },
      end: { dateTime: new Date(end).toISOString() },
      ...(location !== undefined ? { location: location.trim() } : {}),
      ...(description !== undefined ? { description: description.trim() } : {}),
    }),
  });
}
