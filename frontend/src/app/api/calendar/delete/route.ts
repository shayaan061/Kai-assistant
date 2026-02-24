import type { NextRequest } from "next/server";
import { isSameOrigin } from "@/lib/auth";
import { calendarEvents, googleRequest, isGoogleEventId } from "@/lib/google";

export async function POST(req: NextRequest) {
  if (!isSameOrigin(req)) return new Response(null, { status: 403 });

  const body = await req.json().catch(() => null);
  const eventId = body?.eventId;
  if (!isGoogleEventId(eventId)) {
    return Response.json({ error: "A valid event ID is required." }, { status: 400 });
  }
  return googleRequest(req, `${calendarEvents}/${eventId}`, { method: "DELETE" });
}
