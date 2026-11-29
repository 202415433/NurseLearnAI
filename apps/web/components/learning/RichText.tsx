import { Fragment, type ReactNode } from "react";

// Balisage minimal du schéma blocks/v1 (**gras**, *italique*, [libellé](lien)) rendu en éléments React :
// aucun HTML interprété, liens https:// ou internes seulement (règle déjà imposée par l'API).
const TOKEN = /(\*\*[^*]+\*\*|\*[^*]+\*|\[[^\]]*\]\([^)\s]*\))/g;
const LINK = /^\[([^\]]*)\]\(([^)\s]*)\)$/;

function safeHref(target: string): string | null {
  if (target.startsWith("https://")) return target;
  if (target.startsWith("/") && !target.startsWith("//")) return target;
  return null;
}

export function RichText({ text }: { text: string }) {
  const parts = text.split(TOKEN).filter((p) => p !== "");
  const nodes: ReactNode[] = parts.map((part, i) => {
    if (part.startsWith("**") && part.endsWith("**") && part.length > 4)
      return <strong key={i}>{part.slice(2, -2)}</strong>;
    if (part.startsWith("*") && part.endsWith("*") && part.length > 2) return <em key={i}>{part.slice(1, -1)}</em>;
    const link = LINK.exec(part);
    if (link) {
      const href = safeHref(link[2]);
      if (!href) return <Fragment key={i}>{link[1]}</Fragment>;
      const external = href.startsWith("https://");
      return (
        <a
          key={i}
          href={href}
          className="text-primary underline underline-offset-2"
          {...(external ? { rel: "noopener noreferrer", target: "_blank" } : {})}
        >
          {link[1]}
        </a>
      );
    }
    return <Fragment key={i}>{part}</Fragment>;
  });
  return <>{nodes}</>;
}
