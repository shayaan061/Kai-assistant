import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { getToken } from "next-auth/jwt";
import type { NextRequest } from "next/server";
import { isLocalAccount, isSameOrigin } from "@/lib/auth";

type Attempt = { challenge: string; until: number; token?: string };
const runtime = globalThis as typeof globalThis & { kaiDesktopSignIns?: Map<string, Attempt> };
const attempts = runtime.kaiDesktopSignIns ??= new Map<string, Attempt>();
const lifetime = 5 * 60 * 1000;

function result(body: object, status = 200) {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

export async function POST(req: NextRequest) {
  if (!isSameOrigin(req)) return result({ error: "Invalid request origin." }, 403);
  const origin = new URL(req.url);
  if (!["localhost", "127.0.0.1", "[::1]"].includes(origin.hostname)) {
    return result({ error: "Desktop sign-in is only available on this Mac." }, 403);
  }
  const body = await req.json().catch(() => null);
  const now = Date.now();
  for (const [id, attempt] of attempts) {
    if (attempt.until <= now) attempts.delete(id);
  }
  if (body?.action === "begin") {
    if (typeof body.challenge !== "string" || !/^[a-f\d]{64}$/.test(body.challenge)) {
      return result({ error: "Invalid desktop sign-in request." }, 400);
    }
    if (attempts.size >= 40) return result({ error: "Too many sign-in requests. Try again shortly." }, 429);
    const id = randomBytes(24).toString("hex");
    attempts.set(id, { challenge: body.challenge, until: now + lifetime });
    return result({ id });
  }
  if (typeof body?.id !== "string" || !/^[a-f\d]{48}$/.test(body.id)) {
    return result({ error: "Invalid desktop sign-in request." }, 400);
  }
  const attempt = attempts.get(body.id);
  if (!attempt) return result({ error: "This sign-in request expired. Start over in Kai." }, 404);

  if (body.action === "approve") {
    if (attempt.token) return result({ error: "This request has already been approved." }, 409);
    const session = await getToken({ req });
    if (!session?.kaiUserId || isLocalAccount(session) || !session.googleEmail) {
      return result({ error: "Sign in directly with Google to approve this request." }, 401);
    }
    const token = await getToken({ req, raw: true });
    if (!token) return result({ error: "Google session unavailable. Sign in again." }, 401);
    if (attempt.token) return result({ error: "This request has already been approved." }, 409);
    attempt.token = token;
    return result({ approved: true });
  }
  if (body.action === "exchange") {
    if (typeof body.verifier !== "string" || !/^[a-f\d]{64}$/.test(body.verifier)) {
      return result({ error: "Invalid desktop sign-in verification." }, 400);
    }
    const calculated = createHash("sha256").update(body.verifier).digest();
    if (!timingSafeEqual(calculated, Buffer.from(attempt.challenge, "hex"))) {
      return result({ error: "Invalid desktop sign-in verification." }, 403);
    }
    if (!attempt.token) return result({ pending: true });
    attempts.delete(body.id);
    return result({ token: attempt.token });
  }
  return result({ error: "Invalid desktop sign-in action." }, 400);
}
