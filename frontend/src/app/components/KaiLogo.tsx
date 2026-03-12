import Image from "next/image";

export default function KaiLogo({ size = "default" }: { size?: "default" | "small" | "large" }) {
  return (
    <Image
      src="/kai-logo.png"
      alt=""
      aria-hidden="true"
      unoptimized
      width={128}
      height={128}
      className={`kai-mark${size === "large" ? " kai-mark-large" : size === "small" ? " kai-mark-mini" : ""}`}
    />
  );
}
