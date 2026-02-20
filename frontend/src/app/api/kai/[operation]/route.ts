import { getToken } from "next-auth/jwt";
import { NextRequest } from "next/server";
import { isSameOrigin } from "@/lib/auth";
import { backendRequest } from "@/lib/backend";

type RouteContext = { params: Promise<{ operation: string }> };

async function forward(req: NextRequest, operation: string, body?: unknown) {
  const token = await getToken({ req });
  if (!token?.kaiUserId) {
    return Response.json({ error: "Sign in to continue." }, { status: 401 });
  }

  try {
    const response = await backendRequest(operation, { userId: token.kaiUserId, body });
    return Response.json(await response.json(), { status: response.status });
  } catch {
    return Response.json({ error: "Kai’s backend is unavailable." }, { status: 502 });
  }
}

export async function GET(req: NextRequest, { params }: RouteContext) {
  const { operation } = await params;
  if (!["history", "providers", "memory", "connections"].includes(operation)) return new Response(null, { status: 404 });
  return forward(req, operation);
}

export async function POST(req: NextRequest, { params }: RouteContext) {
  if (!isSameOrigin(req)) {
    return Response.json({ error: "Invalid request origin." }, { status: 403 });
  }
  const { operation } = await params;
  if (!["chat", "start-call", "memory", "connections", "conversation"].includes(operation)) {
    return new Response(null, { status: 404 });
  }
  try {
    const body: unknown = await req.json();
    return forward(req, operation, body);
  } catch {
    return Response.json({ error: "Invalid request body." }, { status: 400 });
  }
}
