import "server-only";

export function backendRequest(
  path: string,
  options: { userId?: string; body?: unknown } = {},
) {
  const secret = process.env.KAI_BACKEND_TOKEN;
  if (!secret) throw new Error("Kai backend authentication is not configured.");

  const base = process.env.KAI_BACKEND_URL || "http://127.0.0.1:8000";
  const headers = new Headers({ Authorization: `Bearer ${secret}` });
  if (options.userId) headers.set("X-Kai-User-Id", options.userId);
  if (options.body !== undefined) headers.set("Content-Type", "application/json");

  return fetch(new URL(`/api/${path}/`, base), {
    method: options.body === undefined ? "GET" : "POST",
    headers,
    body: options.body === undefined ? undefined : JSON.stringify(options.body),
    cache: "no-store",
    signal: AbortSignal.timeout(125_000),
  });
}
