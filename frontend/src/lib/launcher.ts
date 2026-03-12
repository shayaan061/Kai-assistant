export const suggestedApps = ["WhatsApp", "Safari", "Notes", "Calendar", "Contacts", "Visual Studio Code"];
const aliases = new Map([
  ["whats app", "WhatsApp"], ["whatspp", "WhatsApp"], ["whastapp", "WhatsApp"],
  ["whatsapp desktop", "WhatsApp"], ["vs code", "Visual Studio Code"],
  ["vscode", "Visual Studio Code"], ["chrome", "Google Chrome"], ["brave", "Brave Browser"],
  ["edge", "Microsoft Edge"], ["teams", "Microsoft Teams"], ["word", "Microsoft Word"],
  ["excel", "Microsoft Excel"], ["powerpoint", "Microsoft PowerPoint"],
]);
const knownApps = [...new Set([
  ...suggestedApps, ...aliases.values(), "Finder", "Calculator", "Music", "Messages", "Mail",
  "Photos", "Spotify", "Google Chrome", "Terminal", "Reminders",
])];

export function appLaunchURL(app: string) {
  return `kai://open-app?name=${encodeURIComponent(app)}`;
}

export function appLaunchRequest(text: string) {
  const match = /^(?:please\s+)?(?:(?:can|could|would|will)\s+(?:you|u)\s+(?:please\s+)?)?(open(?:\s+up)?|launch|start|bring\s+up)\s+(?:the\s+)?([\p{L}\p{N}][\p{L}\p{N} .&+'-]{0,59}?)(\s+app)?(?:\s+for me)?(?:,?\s+please)?[.!?]*$/iu.exec(text);
  if (!match) return;
  const [, verb, candidate, appSuffix] = match;
  const name = candidate.trim();
  if (!name) return undefined;
  return aliases.get(name.toLowerCase())
    ?? knownApps.find((app) => app.toLowerCase() === name.toLowerCase())
    ?? closestKnownApp(name.toLowerCase())
    ?? (appSuffix || verb.toLowerCase() === "launch" ? name : undefined);
}

function closestKnownApp(query: string) {
  const input = Array.from(query);
  if (input.length < 5) return;
  const matches = knownApps.flatMap((name) => {
    const candidate = Array.from(name.toLowerCase());
    const limit = Math.min(input.length, candidate.length) >= 8 ? 2 : 1;
    if (candidate.length < 5 || input[0] !== candidate[0] || Math.abs(input.length - candidate.length) > limit) return [];
    const distance = spellingDistance(input, candidate);
    return distance <= limit ? [{ name, distance }] : [];
  }).sort((first, second) => first.distance - second.distance);
  const [best, runnerUp] = matches;
  if (best && best.distance !== runnerUp?.distance) return best.name;
}

function spellingDistance(input: string[], candidate: string[]) {
  const rows = [Array.from({ length: candidate.length + 1 }, (_, index) => index)];
  for (const [index, letter] of input.entries()) {
    const previous = rows[index];
    const row = [index + 1];
    for (const [column, other] of candidate.entries()) {
      const cost = letter === other ? 0 : 1;
      let best = Math.min(row[column] + 1, previous[column + 1] + 1, previous[column] + cost);
      if (index > 0 && column > 0 && letter === candidate[column - 1] && other === input[index - 1]) {
        best = Math.min(best, rows[index - 1][column - 1] + 1);
      }
      row.push(best);
    }
    rows.push(row);
  }
  return rows[input.length][candidate.length];
}
