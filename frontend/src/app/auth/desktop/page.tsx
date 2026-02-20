import KaiLogo from "@/app/components/KaiLogo";
import DesktopApproval from "./DesktopApproval";

export default async function DesktopSignIn({
  searchParams,
}: {
  searchParams: Promise<{ request?: string | string[] }>;
}) {
  const { request } = await searchParams;
  return (
    <main className="kai-login">
      <div className="kai-login-panel">
        <KaiLogo size="large" />
        <h1>Sign in to Kai on your Mac</h1>
        {typeof request === "string" && /^[a-f\d]{48}$/.test(request)
          ? <DesktopApproval request={request} />
          : <p className="kai-error">Start Google sign-in again from the Kai app.</p>}
      </div>
    </main>
  );
}
