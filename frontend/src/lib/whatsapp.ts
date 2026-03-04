import "server-only";

import { access, mkdir, readFile, rm, unlink, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { chromium, type BrowserContext, type Page } from "playwright-core";

const whatsapp = "https://web.whatsapp.com";
const defaultChrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const dataPath = process.env.KAI_WHATSAPP_DATA_DIR
  || join(homedir(), "Library", "Application Support", "Kai", "WhatsApp");
const ownerFile = join(dataPath, "kai-owner");
const browserProfile = join(dataPath, "browser-profile");
type Status = "disconnected" | "starting" | "pairing" | "ready" | "error";

type Bridge = {
  context?: BrowserContext;
  page?: Page;
  owner?: string;
  state: Status;
  error?: string;
};

const runtime = globalThis as typeof globalThis & { kaiWhatsApp?: Bridge };
const bridge = runtime.kaiWhatsApp ??= { state: "disconnected" };

export class WhatsAppError extends Error {}

async function assertOwner(userId: string, claim = false) {
  let owner: string | undefined;
  try {
    owner = (await readFile(ownerFile, "utf8")).trim();
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    if (claim) {
      await mkdir(dataPath, { recursive: true, mode: 0o700 });
      try {
        await writeFile(ownerFile, userId, { flag: "wx", mode: 0o600 });
        owner = userId;
      } catch (error) {
        if ((error as NodeJS.ErrnoException).code !== "EEXIST") throw error;
        owner = (await readFile(ownerFile, "utf8")).trim();
      }
    }
  }
  if ((owner && owner !== userId) || (bridge.owner && bridge.owner !== userId)) {
    throw new WhatsAppError("WhatsApp is linked to a different Kai account on this Mac.");
  }
}

export async function whatsappStatus(userId: string) {
  await assertOwner(userId);
  if (bridge.page && !bridge.page.isClosed()) {
    const paired = bridge.page.url().startsWith(`${whatsapp}/`)
      && await bridge.page.locator("#pane-side").isVisible().catch(() => false);
    if (bridge.state !== "starting") bridge.state = paired ? "ready" : "pairing";
  }
  return { state: bridge.state, error: bridge.error };
}

export async function startWhatsApp(userId: string) {
  const executablePath = process.env.KAI_WHATSAPP_CHROME_PATH || defaultChrome;
  try {
    await access(executablePath);
  } catch {
    throw new WhatsAppError("Kai couldn’t find Chrome. Set KAI_WHATSAPP_CHROME_PATH if it is installed elsewhere.");
  }

  await assertOwner(userId, true);
  if (bridge.state === "starting") return whatsappStatus(userId);
  if (bridge.context && bridge.page && !bridge.page.isClosed()) {
    await bridge.page.bringToFront();
    return whatsappStatus(userId);
  }

  bridge.owner = userId;
  bridge.state = "starting";
  bridge.error = undefined;
  try {
    const context = bridge.context ?? await chromium.launchPersistentContext(browserProfile, {
      executablePath,
      headless: false,
      chromiumSandbox: true,
      acceptDownloads: false,
    });
    bridge.context = context;
    context.once("close", () => {
      if (bridge.context !== context) return;
      bridge.context = undefined;
      bridge.page = undefined;
      bridge.state = "disconnected";
    });
    const page = context.pages()[0] ?? await context.newPage();
    bridge.page = page;
    await page.goto(whatsapp, { waitUntil: "domcontentloaded", timeout: 30_000 });
    bridge.state = "pairing";
    return whatsappStatus(userId);
  } catch {
    bridge.state = "error";
    bridge.error = "Kai couldn’t open WhatsApp Web. Close the Kai WhatsApp browser window before retrying.";
    await bridge.context?.close().catch(() => {});
    bridge.context = undefined;
    bridge.page = undefined;
    bridge.state = "error";
    return whatsappStatus(userId);
  }
}

export async function disconnectWhatsApp(userId: string) {
  await assertOwner(userId);
  const owner = (await readFile(ownerFile, "utf8").catch(() => "")).trim();
  if (owner !== userId) throw new WhatsAppError("This account has no WhatsApp browser profile.");
  await bridge.context?.close();
  await rm(browserProfile, { recursive: true, force: true });
  await unlink(ownerFile);
  bridge.owner = undefined;
  bridge.error = undefined;
  bridge.state = "disconnected";
}

export async function whatsappRecipient(userId: string, phone: string) {
  if ((await whatsappStatus(userId)).state !== "ready") {
    throw new WhatsAppError("Link WhatsApp before reviewing a message.");
  }
  return phone;
}

export async function sendWhatsApp(userId: string, phone: string, body: string) {
  if (!/^\+[1-9]\d{6,14}$/.test(phone)) throw new WhatsAppError("That phone number is invalid.");
  const status = await whatsappStatus(userId);
  const context = bridge.context;
  if (status.state !== "ready" || !context || bridge.owner !== userId) {
    throw new WhatsAppError("Link WhatsApp before sending a message.");
  }

  const page = await context.newPage();
  let submitted = false;
  try {
    const url = new URL("/send", whatsapp);
    url.searchParams.set("phone", phone.slice(1));
    await page.goto(url.toString(), { waitUntil: "domcontentloaded", timeout: 25_000 });

    const composer = page.locator('footer [contenteditable="true"][role="textbox"]');
    const outgoing = page.locator('[data-id^="true_"], .message-out')
      .filter({ hasText: body });
    await composer.waitFor({ state: "visible", timeout: 25_000 });
    if (new URL(page.url()).origin !== whatsapp) throw new Error("WhatsApp navigation changed origin.");
    await composer.fill(body);
    // Stop if the page did not preserve the reviewed message.
    const value = (await composer.innerText()).replace(/\r\n/g, "\n");
    if (value !== body.replace(/\r\n/g, "\n")) throw new Error("The WhatsApp composer changed the message.");

    const sendButton = page.locator('footer button[aria-label="Send"], footer button:has([data-icon="send"])');
    await sendButton.waitFor({ state: "visible", timeout: 8_000 });
    const before = await outgoing.count();
    submitted = true;
    await sendButton.click({ timeout: 8_000 });
    await outgoing.nth(before).waitFor({ state: "visible", timeout: 12_000 });
  } catch {
    throw new WhatsAppError(submitted
      ? "Kai couldn’t verify the send. Check WhatsApp Web before trying again."
      : "Kai couldn’t find the right WhatsApp composer. Check the number and your linked-device connection.");
  } finally {
    if (!submitted || await page.locator('footer [contenteditable="true"][role="textbox"]').innerText({ timeout: 500 }).catch(() => null) === "") {
      await page.close().catch(() => {});
    }
  }
}
