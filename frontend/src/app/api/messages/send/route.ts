import { randomUUID } from "node:crypto";
import { decode, encode, getToken, type JWT } from "next-auth/jwt";
import type { NextRequest } from "next/server";
import { googleAccessToken, isSameOrigin } from "@/lib/auth";
import { encodeEmail, gmailMessages } from "@/lib/gmail";
import { googleRequest } from "@/lib/google";
import { gmailSendScope, internationalNumber, isEmail } from "@/lib/message-draft";
import { sendWhatsApp, whatsappRecipient, WhatsAppError } from "@/lib/whatsapp";

const reviewLifetime = 300;
const processState = globalThis as typeof globalThis & { kaiAttemptedMessages?: Map<string, number> };
const attempts = processState.kaiAttemptedMessages ??= new Map();

function gmailAccount(token: JWT) {
  const email = token.googleEmail ?? token.email;
  return typeof email === "string" && isEmail(email) && token.googleScopes?.includes(gmailSendScope)
    ? email : undefined;
}

async function prepare(token: JWT, request: Record<string, unknown>) {
  const { channel, recipient, subject, body } = request;
  if ((channel !== "gmail" && channel !== "whatsapp")
      || typeof recipient !== "string" || typeof body !== "string"
      || !body.trim() || body.length > (channel === "gmail" ? 20_000 : 4096)
      || recipient.length > 254) {
    return Response.json({ error: "Enter a recipient and a valid message." }, { status: 400 });
  }

  let to: string;
  let deliverTo: string;
  let from: string | undefined;
  let title: string | undefined;
  if (channel === "gmail") {
    from = gmailAccount(token);
    if (!from) return Response.json({ error: "Connect Gmail before sending email." }, { status: 403 });
    to = recipient.trim();
    if (!isEmail(to) || typeof subject !== "string" || !subject.trim()
        || subject.length > 160 || /[\r\n]/.test(subject)) {
      return Response.json({ error: "Enter one email address and a subject of up to 160 characters." }, { status: 400 });
    }
    title = subject.trim();
    deliverTo = to;
  } else {
    const phone = internationalNumber(recipient);
    if (!phone) {
      return Response.json({ error: "Enter an international number, for example +91 followed by the number." }, { status: 400 });
    }
    to = phone;
    try {
      deliverTo = await whatsappRecipient(token.kaiUserId!, phone);
    } catch (error) {
      return Response.json({ error: error instanceof WhatsAppError ? error.message : "WhatsApp could not look up this number." }, { status: 503 });
    }
  }

  const review = { channel, to, from, subject: title, body };
  const ticket = await encode({
    secret: process.env.NEXTAUTH_SECRET!,
    maxAge: reviewLifetime,
    token: {
      purpose: "kai-outbound-message", id: randomUUID(), kaiUserId: token.kaiUserId,
      ...review, deliverTo,
    },
  });
  return Response.json({ review, ticket });
}

async function send(req: NextRequest, token: JWT, ticket: unknown) {
  let draft: JWT | null = null;
  if (typeof ticket === "string" && ticket.length <= 160_000) {
    try {
      draft = await decode({ secret: process.env.NEXTAUTH_SECRET!, token: ticket });
    } catch {
      // Expired or modified tickets require a new preview.
    }
  }
  if (draft?.purpose !== "kai-outbound-message" || draft.kaiUserId !== token.kaiUserId
      || typeof draft.id !== "string" || typeof draft.deliverTo !== "string" || typeof draft.body !== "string") {
    return Response.json({ error: "Review this message again before sending." }, { status: 400 });
  }
  if (draft.channel === "gmail") {
    if (!gmailAccount(token) || gmailAccount(token) !== draft.from || typeof draft.subject !== "string") {
      return Response.json({ error: "The Gmail account changed. Review this message again." }, { status: 403 });
    }
  } else if (draft.channel !== "whatsapp") {
    return Response.json({ error: "This message channel is unavailable." }, { status: 403 });
  }

  const now = Date.now();
  for (const [id, expires] of attempts) {
    if (expires < now) attempts.delete(id);
  }
  if (attempts.has(draft.id)) {
    return Response.json({ error: "This message was already submitted. Check your sent messages before trying again." }, { status: 409 });
  }
  attempts.set(draft.id, now + reviewLifetime * 1000);

  if (draft.channel === "gmail") {
    const access = await googleAccessToken(req);
    const response = await googleRequest(access, gmailMessages, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        raw: encodeEmail(draft.from as string, draft.deliverTo, draft.subject as string, draft.body),
      }),
    });
    if (!response.ok) return response;
  } else {
    try {
      await sendWhatsApp(token.kaiUserId!, draft.deliverTo, draft.body);
    } catch (error) {
      return Response.json({ error: error instanceof WhatsAppError ? error.message
        : "Kai couldn’t confirm WhatsApp sent this message. Check the chat before trying again." }, { status: 502 });
    }
  }
  return Response.json({ sent: true, to: draft.to });
}

export async function POST(req: NextRequest) {
  if (!isSameOrigin(req)) return Response.json({ error: "Invalid request origin." }, { status: 403 });
  const token = await getToken({ req });
  if (!token?.kaiUserId) return Response.json({ error: "Sign in to send messages." }, { status: 401 });

  const request = await req.json().catch(() => null);
  if (request?.action === "prepare") return prepare(token, request);
  if (request?.action === "send") return send(req, token, request.ticket);
  return Response.json({ error: "Invalid message request." }, { status: 400 });
}
