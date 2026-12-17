"use client";

// Bouton d'envoi protégé contre la double soumission (2.2.6-b) : désactivé et libellé d'attente pendant
// l'envoi (React `useFormStatus`, aucune dépendance). Sans JavaScript, le formulaire reste utilisable ;
// l'API refuse de toute façon une seconde transition (409) et une modification périmée (412).
import type { ReactNode } from "react";
import { useFormStatus } from "react-dom";

const STYLES = {
  primary: "bg-primary text-on-primary hover:bg-primary-hover",
  secondary: "border border-border-strong bg-surface text-fg hover:border-primary",
  danger: "border border-danger bg-surface text-danger hover:bg-danger-soft",
} as const;

export function PendingSubmit({
  children,
  pendingLabel,
  variant = "primary",
  testId,
}: {
  children: ReactNode;
  pendingLabel: string;
  variant?: keyof typeof STYLES;
  testId?: string;
}) {
  const { pending } = useFormStatus();
  return (
    <button
      type="submit"
      data-testid={testId}
      disabled={pending}
      aria-disabled={pending}
      className={`inline-flex min-h-11 items-center rounded-md px-5 font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary disabled:cursor-wait disabled:opacity-70 ${STYLES[variant]}`}
    >
      {pending ? pendingLabel : children}
    </button>
  );
}
