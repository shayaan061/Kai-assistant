import type { DefaultSession } from "next-auth";

declare module "next-auth" {
  interface Session {
    user: NonNullable<DefaultSession["user"]> & { id?: string; localAccount?: boolean; googleEmail?: string; gmailSend?: boolean };
  }
}

declare module "next-auth/jwt" {
  interface JWT {
    kaiUserId?: string;
    kaiLocalAccount?: boolean;
    googleEmail?: string;
    googleScopes?: string[];
    accessToken?: string;
    accessTokenExpires?: number;
    refreshToken?: string;
  }
}
