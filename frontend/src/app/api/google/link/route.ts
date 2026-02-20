import { getToken } from "next-auth/jwt";
import { NextRequest, NextResponse } from "next/server";
import { isLocalAccount, isSameOrigin } from "@/lib/auth";
import { createGoogleLink, googleLinkCookie, googleLinkCookieOptions, googleLinkMaxAge } from "@/lib/google-link";

export async function POST(req: NextRequest) {
  if (!isSameOrigin(req)) return Response.json({ error: "Invalid request origin." }, { status: 403 });

  const token = await getToken({ req });
  if (!token?.kaiUserId || !isLocalAccount(token)) {
    return Response.json({ error: "Unlock your local Kai account first." }, { status: 401 });
  }
  if (!process.env.GOOGLE_CLIENT_ID || !process.env.GOOGLE_CLIENT_SECRET) {
    return Response.json({ error: "Google sign-in has not been configured for Kai." }, { status: 503 });
  }

  const response = NextResponse.json({ ready: true });
  response.cookies.set(googleLinkCookie, await createGoogleLink(token.kaiUserId), {
    ...googleLinkCookieOptions(req),
    maxAge: googleLinkMaxAge,
  });
  return response;
}
