import NextAuth from "next-auth";
import { NextRequest, NextResponse } from "next/server";
import { authOptions, googleLinkOptions } from "@/lib/auth";
import { getGoogleLink, googleLinkCookie, googleLinkCookieOptions } from "@/lib/google-link";

type Context = { params: Promise<{ nextauth: string[] }> };

async function handler(req: NextRequest, context: Context) {
  const { nextauth } = await context.params;
  const intent = req.cookies.get(googleLinkCookie)?.value;
  if (nextauth[0] !== "callback" || nextauth[1] !== "google" || !intent) {
    return NextAuth(authOptions)(req, context);
  }

  const localId = await getGoogleLink(req, intent);
  const raw = localId
    ? await NextAuth(googleLinkOptions(localId))(req, context)
    : NextResponse.redirect(new URL("/?google=retry", process.env.NEXTAUTH_URL ?? req.url));

  const response = new NextResponse(raw.body, raw);
  response.cookies.set(googleLinkCookie, "", { ...googleLinkCookieOptions(req), maxAge: 0 });
  return response;
}

export { handler as GET, handler as POST };
