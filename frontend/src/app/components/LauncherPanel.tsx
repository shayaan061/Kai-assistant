"use client";

import { useState, type FormEvent } from "react";
import { AppWindow, ArrowUpRight, Search } from "lucide-react";
import { appLaunchURL, suggestedApps } from "@/lib/launcher";
import SettingsDialog from "./SettingsDialog";

export default function LauncherPanel() {
  const [name, setName] = useState("");

  function open(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (name.trim()) window.location.assign(appLaunchURL(name.trim()));
  }

  return (
    <SettingsDialog title="Apps" icon={AppWindow}>
      <p className="kai-muted">Open an installed Mac app through Kai. The desktop app will ask you to confirm.</p>
      <form className="kai-inline-form" onSubmit={open}>
        <input aria-label="App name" className="kai-input" maxLength={60} required
          placeholder="Enter an app name" value={name} onChange={(event) => setName(event.target.value)} />
        <button className="kai-primary" disabled={!name.trim()} type="submit"><Search size={15} aria-hidden="true" />Open</button>
      </form>
      <div className="kai-app-links">
        {suggestedApps.map((app) => (
          <a className="kai-tool" key={app} href={appLaunchURL(app)}>{app}<ArrowUpRight size={14} aria-hidden="true" /></a>
        ))}
      </div>
    </SettingsDialog>
  );
}
