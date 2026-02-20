export type ChatMessage = {
  role: "user" | "assistant";
  content: string;
  launchApp?: string;
};

export type Conversation = {
  conversation_id: number;
  title: string;
  messages: ChatMessage[];
};

export class ApiError extends Error {
  constructor(message: string, readonly status: number) {
    super(message);
    this.name = "ApiError";
  }
}

export async function requestJson<T>(url: string, options?: RequestInit): Promise<T> {
  const response = await fetch(url, options);
  const data = await response.json().catch(() => null);
  if (!response.ok || data === null) {
    const message = typeof data?.error === "string"
      ? data.error
      : "The request could not be completed. Try again.";
    throw new ApiError(message, response.status);
  }
  return data;
}

export function postJson<T>(url: string, body: unknown): Promise<T> {
  return requestJson<T>(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

export type MemoryState = {
  enabled: boolean;
  preferredName: string;
  shareWithCloud: boolean;
  notes: { id: number; text: string }[];
};
