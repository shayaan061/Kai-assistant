export const gmailSendScope = "https://www.googleapis.com/auth/gmail.send";
export const googleIntegrationScopes = [
  "openid", "email", "profile",
  "https://www.googleapis.com/auth/calendar.events",
  "https://www.googleapis.com/auth/contacts.readonly",
] as const;

export type Channel = "gmail" | "whatsapp";
export type Recipient = { name: string; address: string };
export type ComposeRequest = {
  channel: Channel;
  recipient: string;
  subject: string;
  body: string;
};

export function isEmail(value: string) {
  return value.length <= 254
    && /^[A-Za-z0-9.!#$%&'*+\/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+$/.test(value);
}

export function internationalNumber(value: string) {
  const number = value.trim().replace(/[\s().-]/g, "");
  return /^\+[1-9]\d{6,14}$/.test(number) ? number : undefined;
}

export function composeRequest(text: string): ComposeRequest | undefined {
  const command = /^(?:please\s+)?(?:(?:send\s+(?:an?\s+)?(?:email|e-mail)\s+to)|(?:e-?mail)|(?:send\s+(?:an?\s+)?whatsapp\s+(?:message\s+)?to)|whatsapp|(?:send\s+(?:a\s+)?message\s+to))\b\s*([\s\S]*)$/i.exec(text.trim());
  if (!command) return;

  const channel: Channel = /^(?:please\s+)?(?:send\s+(?:an?\s+)?e-?mail|e-?mail)\b/i.test(text.trim())
    ? "gmail" : "whatsapp";
  const input = command[1].trim();
  const parts = /^(.*?)\s*(?::|\s+(?:saying|that says|with the message)\s+)\s*([\s\S]*)$/i.exec(input);
  return {
    channel,
    recipient: (parts?.[1] ?? input).trim(),
    subject: "",
    body: parts ? parts[2].trim() : "",
  };
}
