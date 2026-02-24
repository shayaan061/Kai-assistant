import "server-only";

import type { NextRequest } from "next/server";
import { googleAccessToken } from "./auth";

export const calendarEvents = "https://www.googleapis.com/calendar/v3/calendars/primary/events";

export function isGoogleEventId(value: unknown): value is string {
  return typeof value === "string" && /^[A-Za-z0-9_-]{1,1024}$/.test(value);
}

export async function googleRequest(auth: NextRequest | string | undefined, url: string, init: RequestInit = {}) {
  const accessToken = typeof auth === "string" ? auth : auth && await googleAccessToken(auth);
  if (!accessToken) {
    return Response.json({ error: "Connect your Google account to use Calendar and Contacts." }, { status: 401 });
  }

  const headers = new Headers(init.headers);
  headers.set("Authorization", `Bearer ${accessToken}`);

  try {
    const response = await fetch(url, {
      ...init,
      headers,
      cache: "no-store",
      signal: AbortSignal.timeout(15_000),
    });
    if (response.status === 204) return new Response(null, { status: 204 });
    if (!response.ok) {
      const error = response.status === 401
        ? "Your Google connection expired. Reconnect to continue."
        : response.status === 403
          ? "Google denied access. Check the connection permissions and that the API is enabled."
          : response.status === 404
            ? "Google could not find this item."
            : "Google could not complete the request.";
      return Response.json({ error }, { status: response.status });
    }
    return Response.json(await response.json(), { status: response.status });
  } catch {
    return Response.json({ error: "Google is unavailable. Try again." }, { status: 502 });
  }
}
