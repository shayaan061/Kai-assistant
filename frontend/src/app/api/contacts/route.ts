import type { NextRequest } from "next/server";
import { googleAccessToken } from "@/lib/auth";
import { googleRequest } from "@/lib/google";

const fields = "names,phoneNumbers,emailAddresses";
const searchURL = "https://people.googleapis.com/v1/people:searchContacts";

export async function GET(req: NextRequest) {
  const query = req.nextUrl.searchParams.get("query")?.trim();
  const pageToken = req.nextUrl.searchParams.get("pageToken");
  if ((query && query.length > 200) || (pageToken && pageToken.length > 4096)) {
    return Response.json({ error: "Search text or page token is too long." }, { status: 400 });
  }

  const accessToken = await googleAccessToken(req);
  if (!query) {
    const url = new URL("https://people.googleapis.com/v1/people/me/connections");
    url.searchParams.set("personFields", fields);
    url.searchParams.set("sortOrder", "FIRST_NAME_ASCENDING");
    url.searchParams.set("pageSize", "50");
    if (pageToken) url.searchParams.set("pageToken", pageToken);
    return googleRequest(accessToken, url.toString());
  }

  const url = new URL(searchURL);
  url.searchParams.set("readMask", fields);
  url.searchParams.set("pageSize", "30");
  url.searchParams.set("query", "");
  const warmup = await googleRequest(accessToken, url.toString());
  if (!warmup.ok) return warmup;
  // The People API refreshes its lazy search cache after a warmup request.
  await new Promise((resolve) => setTimeout(resolve, 4000));
  if (req.signal.aborted) return new Response(null, { status: 499 });

  url.searchParams.set("query", query);
  const search = await googleRequest(accessToken, url.toString());
  if (!search.ok) return search;
  const data: { results?: { person: unknown }[] } = await search.json();
  return Response.json({ connections: data.results?.map((result) => result.person) ?? [] });
}
