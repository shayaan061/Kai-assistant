"use client";

import KaiLogo from "@/app/components/KaiLogo";
import { ArrowUpRight, Check, Copy } from "lucide-react";
import { useEffect, useState } from "react";
import Markdown from "react-markdown";
import { appLaunchURL } from "@/lib/launcher";
import remarkGfm from "remark-gfm";

export default function Message({
  role,
  text,
  launchApp,
}: {
  role: "user" | "assistant";
  text: string;
  launchApp?: string;
}) {
  if (role === "user") {
    return (
      <div className="kai-message-user">
        <div className="kai-user-bubble">
          {text}
        </div>
      </div>
    );
  }

  return (
    <div className="kai-message-assistant">
      <KaiLogo size="small" />
      <div className="chat-markdown">
        <Markdown
          remarkPlugins={[remarkGfm]}
          skipHtml
          components={{
            img: ({ alt }) => alt ? <span>{alt}</span> : null,
            table: ({ children }) => (
              <div className="overflow-x-auto">
                <table>{children}</table>
              </div>
            ),
          }}
        >
          {text}
        </Markdown>
        {launchApp && (
          <a className="kai-tool kai-launch-link" href={appLaunchURL(launchApp)}>
            Open {launchApp}<ArrowUpRight size={15} aria-hidden="true" />
          </a>
        )}
        <CopyReply key={text} text={text} />
      </div>
    </div>
  );
}

function CopyReply({ text }: { text: string }) {
  const [status, setStatus] = useState<"copied" | "failed" | null>(null);

  useEffect(() => {
    if (status === null) return;
    const timeout = window.setTimeout(() => setStatus(null), 2500);
    return () => window.clearTimeout(timeout);
  }, [status]);

  async function copy() {
    try {
      await navigator.clipboard.writeText(text);
      setStatus("copied");
    } catch {
      setStatus("failed");
    }
  }

  return (
    <div className="kai-reply-actions">
      <button className="kai-reply-copy" type="button" onClick={copy} aria-label="Copy response">
        {status === "copied" ? <Check size={14} aria-hidden="true" /> : <Copy size={14} aria-hidden="true" />}
        {status === "copied" ? "Copied" : "Copy"}
      </button>
      <span className={status === "failed" ? "kai-error" : "sr-only"} role="status">
        {status === "copied" ? "Response copied." : status === "failed" ? "Could not copy response." : ""}
      </span>
    </div>
  );
}
