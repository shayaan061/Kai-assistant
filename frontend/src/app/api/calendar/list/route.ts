import type { NextRequest } from "next/server";
import { calendarEvents, googleRequest } from "@/lib/google";

export function GET(req: NextRequest) {
  const from = req.nextUrl.searchParams.get("from");
  const pageToken = req.nextUrl.searchParams.get("pageToken");
  if ((from && !Number.isFinite(Date.parse(from))) || (pageToken && pageToken.length > 4096)) {
    return Response.json({ error: "Invalid calendar page." }, { status: 400 });
  }
  const url = new URL(calendarEvents);
  url.searchParams.set("timeMin", from ? new Date(from).toISOString() : new Date().toISOString());
  url.searchParams.set("singleEvents", "true");
  url.searchParams.set("orderBy", "startTime");
  url.searchParams.set("maxResults", "30");
  url.searchParams.set("fields", "nextPageToken,items(id,summary,start,end,description,location,organizer,htmlLink)");
  if (pageToken) url.searchParams.set("pageToken", pageToken);
  return googleRequest(req, url.toString());
}
