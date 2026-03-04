import "server-only";

import { isEmail } from "./message-draft";

export const gmailMessages = "https://gmail.googleapis.com/gmail/v1/users/me/messages/send";

function encodedSubject(subject: string) {
  const words: string[] = [];
  let segment = "";
  for (const character of subject) {
    if (Buffer.byteLength(segment + character) > 42) {
      words.push(`=?UTF-8?B?${Buffer.from(segment, "utf8").toString("base64")}?=`);
      segment = "";
    }
    segment += character;
  }
  if (segment) words.push(`=?UTF-8?B?${Buffer.from(segment, "utf8").toString("base64")}?=`);
  return words.join("\r\n ");
}

export function encodeEmail(from: string, to: string, subject: string, body: string) {
  if (!isEmail(from) || !isEmail(to) || !subject.trim() || /[\r\n]/.test(subject)) {
    throw new Error("The email address or subject is invalid.");
  }
  const encodedBody = Buffer.from(body, "utf8").toString("base64").match(/.{1,76}/g)?.join("\r\n") ?? "";
  const mimeMessage = [
    `From: ${from}`,
    `To: ${to}`,
    `Subject: ${encodedSubject(subject)}`,
    "MIME-Version: 1.0",
    'Content-Type: text/plain; charset="UTF-8"',
    "Content-Transfer-Encoding: base64",
    "",
    encodedBody,
  ].join("\r\n");
  return Buffer.from(mimeMessage, "utf8").toString("base64url");
}
