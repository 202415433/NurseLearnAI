// Jauge de progression accessible (rôle progressbar, valeur et texte visibles ; jamais la couleur seule).
// La valeur vient de l'API (calcul serveur) ; l'interface ne fait que l'afficher.
export function ProgressMeter({
  percent,
  label,
  text,
  testId,
  size = "md",
}: {
  percent: number;
  label: string;
  text: string;
  testId?: string;
  size?: "sm" | "md";
}) {
  const value = Math.max(0, Math.min(100, Math.round(percent)));
  return (
    <div className="space-y-1" data-testid={testId}>
      <div
        role="progressbar"
        aria-label={label}
        aria-valuemin={0}
        aria-valuemax={100}
        aria-valuenow={value}
        aria-valuetext={text}
        className={`w-full overflow-hidden rounded-full border border-border-strong bg-surface ${size === "sm" ? "h-2" : "h-3"}`}
      >
        <div className="h-full bg-primary" style={{ width: `${value}%` }} />
      </div>
      <p className="text-sm text-fg-muted">{text}</p>
    </div>
  );
}
