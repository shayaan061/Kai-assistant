import { getToken } from "next-auth/jwt";
import type { NextRequest } from "next/server";
import { isSameOrigin } from "@/lib/auth";
import { disconnectWhatsApp, startWhatsApp, WhatsAppError, whatsappStatus } from "@/lib/whatsapp";

function accessError(error: unknown) {
  return Response.json({ error: error instanceof WhatsAppError
    ? error.message : "Could not access WhatsApp on this Mac." }, { status: 503 });
}

export async function GET(req: NextRequest) {
  const token = await getToken({ req });
  if (!token?.kaiUserId) return Response.json({ error: "Sign in to Kai to use WhatsApp." }, { status: 401 });
  try {
    return Response.json(await whatsappStatus(token.kaiUserId));
  } catch (error) {
    return accessError(error);
  }
}

export async function POST(req: NextRequest) {
  if (!isSameOrigin(req)) return Response.json({ error: "Invalid request origin." }, { status: 403 });
  const token = await getToken({ req });
  if (!token?.kaiUserId) return Response.json({ error: "Sign in to Kai to use WhatsApp." }, { status: 401 });
  const body = await req.json().catch(() => null);
  try {
    if (body?.action === "connect") return Response.json(await startWhatsApp(token.kaiUserId));
    if (body?.action === "disconnect") {
      await disconnectWhatsApp(token.kaiUserId);
      return Response.json(await whatsappStatus(token.kaiUserId));
    }
    return Response.json({ error: "Invalid WhatsApp action." }, { status: 400 });
  } catch (error) {
    return accessError(error);
  }
}
