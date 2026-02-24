export async function searchContact(query: string) {
  const res = await fetch("/api/contacts");
  if (!res.ok) return null;
  const data: {
    connections?: {
      names?: { displayName?: string }[];
      phoneNumbers?: { value?: string }[];
    }[];
  } = await res.json();

  const match = data.connections?.find((c) => {
    const name = c.names?.[0]?.displayName?.toLowerCase() || "";
    return name.includes(query.toLowerCase());
  });

  if (!match) return null;

  return {
    name: match.names?.[0]?.displayName,
    phone: match.phoneNumbers?.[0]?.value,
  };
}
