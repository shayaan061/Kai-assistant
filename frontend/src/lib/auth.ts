import "server-only";

import { createHash, timingSafeEqual } from "node:crypto";
import type { Account, NextAuthOptions } from "next-auth";
import { getToken, type JWT } from "next-auth/jwt";
import CredentialsProvider from "next-auth/providers/credentials";
import GoogleProvider from "next-auth/providers/google";
import type { NextRequest } from "next/server";
import { backendRequest } from "./backend";
import { gmailSendScope, googleIntegrationScopes } from "./message-draft";

async function refreshGoogleAccess(token: JWT): Promise<JWT> {
  if (token.accessToken && (token.accessTokenExpires ?? 0) > Date.now() + 60_000) {
    return token;
  }
  if (!token.refreshToken) return { ...token, accessToken: undefined };

  try {
    const response = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      body: new URLSearchParams({
        client_id: process.env.GOOGLE_CLIENT_ID!,
        client_secret: process.env.GOOGLE_CLIENT_SECRET!,
        grant_type: "refresh_token",
        refresh_token: token.refreshToken,
      }),
      cache: "no-store",
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) return { ...token, accessToken: undefined };

    const data = await response.json();
    return {
      ...token,
      accessToken: data.access_token,
      accessTokenExpires: Date.now() + data.expires_in * 1000,
      refreshToken: data.refresh_token ?? token.refreshToken,
    };
  } catch {
    return { ...token, accessToken: undefined };
  }
}

export function isLocalAccount(token: JWT | null) {
  return !!token?.kaiUserId && (token.kaiLocalAccount === true || token.sub === token.kaiUserId);
}

function googleCredentials(account: Account, email?: string) {
  return {
    googleEmail: email,
    googleScopes: account.scope?.split(/\s+/) ?? [],
    accessToken: account.access_token,
    accessTokenExpires: (account.expires_at ?? 0) * 1000,
    refreshToken: account.refresh_token,
  };
}

export async function googleAccessToken(req: NextRequest) {
  const token = await getToken({ req });
  if (!token?.kaiUserId) return undefined;
  return (await refreshGoogleAccess(token)).accessToken;
}

export function isSameOrigin(req: NextRequest) {
  const origin = process.env.NEXTAUTH_URL
    ? new URL(process.env.NEXTAUTH_URL).origin
    : req.nextUrl.origin;
  return req.headers.get("origin") === origin;
}

async function syncAccount(body: { email?: string; local?: true }) {
  const response = await backendRequest("sync-user", { body });
  if (!response.ok) throw new Error("Kai could not sync the account.");
  const data = await response.json();
  if (!Number.isSafeInteger(data.user_id) || data.user_id < 1) {
    throw new Error("Kai returned an invalid account.");
  }
  return String(data.user_id);
}

function matchesPassphrase(value: string, expected: string) {
  const hash = (text: string) => createHash("sha256").update(text).digest();
  return timingSafeEqual(hash(value), hash(expected));
}

const providers: NextAuthOptions["providers"] = [];
const localPassphrase = process.env.KAI_LOCAL_PASSWORD;
const frontendOrigin = new URL(process.env.NEXTAUTH_URL ?? "http://localhost:3000");
if (localPassphrase && localPassphrase.length >= 24
    && ["localhost", "127.0.0.1", "[::1]"].includes(frontendOrigin.hostname)) {
  providers.push(CredentialsProvider({
    id: "local",
    name: "Local account",
    credentials: { password: { label: "Local passphrase", type: "password" } },
    async authorize(credentials) {
      const password = credentials?.password;
      if (!password || password.length > 1024 || !matchesPassphrase(password, localPassphrase)) {
        return null;
      }
      const id = await syncAccount({ local: true });
      return { id, name: "Local account" };
    },
  }));
}

if (process.env.GOOGLE_CLIENT_ID && process.env.GOOGLE_CLIENT_SECRET) {
  providers.push(GoogleProvider({
    clientId: process.env.GOOGLE_CLIENT_ID,
    clientSecret: process.env.GOOGLE_CLIENT_SECRET,
    authorization: {
      params: {
        prompt: "consent",
        access_type: "offline",
        scope: googleIntegrationScopes.join(" "),
        include_granted_scopes: "true",
      },
    },
  }));
}

export const authOptions: NextAuthOptions = {
  providers,
  session: { strategy: "jwt" },
  callbacks: {
    async signIn({ account, profile }) {
      if (account?.provider === "local") return true;
      return account?.provider === "google" && !!profile?.email
        && "email_verified" in profile && profile.email_verified === true;
    },
    async jwt({ token, account, user, trigger, session }) {
      if (trigger === "update" && session?.disconnectGoogle === true && isLocalAccount(token)) {
        return {
          ...token, googleEmail: undefined, googleScopes: undefined, accessToken: undefined,
          accessTokenExpires: undefined, refreshToken: undefined,
        };
      }
      if (!account) return token.refreshToken ? refreshGoogleAccess(token) : token;
      if (account.provider === "local") {
        return { ...token, kaiUserId: user.id, kaiLocalAccount: true };
      }

      return {
        ...token,
        ...googleCredentials(account, token.email ?? undefined),
        kaiUserId: await syncAccount({ email: token.email ?? undefined }),
      };
    },
    async session({ session, token }) {
      session.user.id = token.kaiUserId;
      session.user.localAccount = isLocalAccount(token);
      session.user.googleEmail = token.googleEmail ?? (!session.user.localAccount && token.accessToken ? token.email ?? undefined : undefined);
      session.user.gmailSend = token.googleScopes?.includes(gmailSendScope) ?? false;
      return session;
    },
  },
  pages: { signIn: "/auth/signin" },
};


export function googleLinkOptions(userId: string): NextAuthOptions {
  return {
    ...authOptions,
    callbacks: {
      ...authOptions.callbacks,
      async jwt({ token, account }) {
        if (account?.provider !== "google") return token;
        return {
          ...token,
          ...googleCredentials(account, token.email ?? undefined),
          sub: userId,
          name: "Local account",
          email: undefined,
          picture: undefined,
          kaiUserId: userId,
          kaiLocalAccount: true,
        };
      },
    },
  };
}
