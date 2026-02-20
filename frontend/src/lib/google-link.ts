import "server-only";

import { decode, encode } from "next-auth/jwt";
import type { NextRequest } from "next/server";
import { getToken } from "next-auth/jwt";
import { isLocalAccount } from "./auth";

export const googleLinkCookie = "kai-google-connect";
export const googleLinkMaxAge = 600;

export function createGoogleLink(userId: string) {
  return encode({
    secret: process.env.NEXTAUTH_SECRET!,
    maxAge: googleLinkMaxAge,
    token: { purpose: "kai-google-connect", kaiUserId: userId },
  });
}

export async function getGoogleLink(req: NextRequest, intent: string) {
  try {
    const [previous, link] = await Promise.all([
      getToken({ req }),
      decode({ secret: process.env.NEXTAUTH_SECRET!, token: intent }),
    ]);
    if (isLocalAccount(previous) && link?.purpose === "kai-google-connect"
        && previous?.kaiUserId === link.kaiUserId) {
      return previous?.kaiUserId;
    }
  } catch {
    // An expired or invalid intent requires the user to restart the connection.
  }
  return undefined;
}

export function googleLinkCookieOptions(req: NextRequest) {
  return {
    httpOnly: true,
    sameSite: "lax" as const,
    secure: new URL(process.env.NEXTAUTH_URL ?? req.url).protocol === "https:",
    path: "/api/auth/callback/google",
  };
}
