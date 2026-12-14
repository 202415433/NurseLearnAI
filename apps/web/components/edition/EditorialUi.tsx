import type { ReactNode } from "react";

import { Notice } from "@/components/Notice";
import type { Blocker, Decision, DiffResult, KeyedDiff } from "@/lib/editorial";
import type { EditionDictionary } from "@/lib/i18n-edition";

// Composants de présentation de la relecture et des éditions (2.2.6-a). Aucun ne décide d'une
// autorisation : ils affichent ce que l'API a renvoyé. État = texte + pictogramme (jamais la couleur seule).

const TONE: Record<string, { cls: string; icon: string }> = {
  draft: { cls: "border-border-strong text-fg-muted", icon: "✎" },
  medical_review: { cls: "border-warning bg-warning-soft text-fg", icon: "⏳" },
  approved: { cls: "border-primary text-primary", icon: "✓" },
  published: { cls: "border-success text-success", icon: "●" },
  archived: { cls: "border-border-strong text-fg-muted", icon: "▢" },
};

export function EditorialStatus({ status, t }: { status: string; t: EditionDictionary }) {
  const tone = TONE[status] ?? TONE.draft;
  return (
    <span
      data-testid="editorial-status"
      data-status={status}
      className={`inline-flex items-center gap-1 rounded-full border px-3 py-1 text-sm font-medium ${tone.cls}`}
    >
      <span aria-hidden="true">{tone.icon}</span>
      {t.statuses[status] ?? status}
    </span>
  );
}

export function VerificationBadge({ verified, label }: { verified: boolean; label: string }) {
  return (
    <span
      data-testid="verification"
      data-verified={verified ? "true" : "false"}
      className={`inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-xs font-medium ${
        verified ? "border-success text-success" : "border-warning bg-warning-soft text-fg"
      }`}
    >
      <span aria-hidden="true">{verified ? "✓" : "⚠"}</span>
      {label}
    </span>
  );
}

export function DemoBanner({ t }: { t: EditionDictionary }) {
  return (
    <div data-testid="demo-banner">
      <Notice tone="warning">{t.demo}</Notice>
    </div>
  );
}

export function MetaList({ rows }: { rows: [string, ReactNode][] }) {
  return (
    <dl className="divide-y divide-border">
      {rows.map(([label, value]) => (
        <div key={label} className="grid gap-1 py-2 sm:grid-cols-[12rem_1fr] sm:gap-3">
          <dt className="font-medium text-fg-muted">{label}</dt>
          <dd className="min-w-0 break-words">{value}</dd>
        </div>
      ))}
    </dl>
  );
}

export function DecisionHistory({
  decisions,
  t,
  format,
  meId,
}: {
  decisions: Decision[];
  t: EditionDictionary;
  format: (iso: string) => string;
  /** Compte courant : l'acteur réel de chaque décision est affiché (« vous » ou référence courte). */
  meId?: string;
}) {
  if (decisions.length === 0) return <p className="text-fg-muted">{t.version.noHistory}</p>;
  return (
    <div
      className="overflow-x-auto focus-visible:outline-2 focus-visible:outline-primary"
      tabIndex={0}
      role="region"
      aria-label={t.version.history}
    >
      <table className="w-full text-left text-sm" data-testid="decision-history">
        <caption className="sr-only">{t.version.history}</caption>
        <thead>
          <tr className="border-b border-border">
            <th scope="col" className="py-2 pr-3">
              {t.version.histCols.date}
            </th>
            <th scope="col" className="py-2 pr-3">
              {t.version.histCols.decision}
            </th>
            <th scope="col" className="py-2 pr-3">
              {t.version.histCols.actor}
            </th>
            <th scope="col" className="py-2 pr-3">
              {t.version.histCols.transition}
            </th>
            <th scope="col" className="py-2">
              {t.version.histCols.comment}
            </th>
          </tr>
        </thead>
        <tbody>
          {decisions.map((d) => (
            <tr key={d.id} className="border-b border-border align-top">
              <td className="py-2 pr-3 whitespace-nowrap">
                <time dateTime={d.decided_at}>{format(d.decided_at)}</time>
              </td>
              <td className="py-2 pr-3">{d.decision}</td>
              <td className="py-2 pr-3 whitespace-nowrap" data-testid="decision-actor">
                {meId && d.actor_id === meId ? t.moduleVersions.you : t.moduleVersions.other(d.actor_id.slice(0, 8))}
              </td>
              <td className="py-2 pr-3">
                {t.statuses[d.from_status] ?? d.from_status} → {t.statuses[d.to_status] ?? d.to_status}
              </td>
              <td className="py-2 break-words">{d.comment ?? "—"}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function KeyedSection({ title, diff, t }: { title: string; diff: KeyedDiff; t: EditionDictionary }) {
  const changed = diff.changed.map((c) => {
    const key = Object.entries(c).find(([k]) => k !== "fields")?.[1];
    return `${String(key)} (${c.fields.join(", ")})`;
  });
  if (!diff.added.length && !diff.removed.length && !changed.length) return null;
  return (
    <section className="space-y-2" data-testid={`diff-${title}`}>
      <h3 className="text-lg font-semibold">{title}</h3>
      <ul className="list-disc space-y-1 pl-6">
        {diff.added.length ? (
          <li>
            <strong>{t.diff.added}</strong> : {diff.added.join(", ")}
          </li>
        ) : null}
        {diff.removed.length ? (
          <li>
            <strong>{t.diff.removed}</strong> : {diff.removed.join(", ")}
          </li>
        ) : null}
        {changed.length ? (
          <li>
            <strong>{t.diff.changed}</strong> : {changed.join(" ; ")}
          </li>
        ) : null}
      </ul>
    </section>
  );
}

export function DiffView({ diff, t }: { diff: DiffResult; t: EditionDictionary }) {
  const c = diff.changes;
  const flags = (["title_changed", "change_summary_changed", "blocks_reordered"] as const).filter((k) => c[k]);
  const sections: [string, KeyedDiff | undefined][] = [
    [t.diff.sections.blocks, c.blocks],
    [t.diff.sections.sources, c.sources],
    [t.diff.sections.lessons, c.lessons],
    [t.diff.sections.modules, c.modules],
  ];
  const pre = c.prerequisites;
  const any =
    flags.length > 0 ||
    sections.some(([, d]) => d && (d.added.length || d.removed.length || d.changed.length)) ||
    Boolean(pre && (pre.added.length || pre.removed.length));
  if (!any) return <p data-testid="diff-none">{t.diff.none}</p>;
  return (
    <div className="space-y-4" data-testid="diff-view">
      {flags.length ? (
        <ul className="list-disc pl-6">
          {flags.map((f) => (
            <li key={f}>{t.diff[f]}</li>
          ))}
        </ul>
      ) : null}
      {sections.map(([title, d]) => (d ? <KeyedSection key={title} title={title} diff={d} t={t} /> : null))}
      {pre && (pre.added.length || pre.removed.length) ? (
        <section className="space-y-2">
          <h3 className="text-lg font-semibold">{t.diff.sections.prerequisites}</h3>
          <ul className="list-disc pl-6">
            {pre.added.length ? (
              <li>
                <strong>{t.diff.added}</strong> : {pre.added.join(", ")}
              </li>
            ) : null}
            {pre.removed.length ? (
              <li>
                <strong>{t.diff.removed}</strong> : {pre.removed.join(", ")}
              </li>
            ) : null}
          </ul>
        </section>
      ) : null}
    </div>
  );
}

/** Blocages de publication : explications claires ; aucun bouton de contournement. */
export function Blockers({ blockers, t }: { blockers: Blocker[]; t: EditionDictionary }) {
  if (blockers.length === 0) {
    return (
      <p data-testid="checks-ok" className="font-medium">
        <span aria-hidden="true">✓ </span>
        {t.release.ok}
      </p>
    );
  }
  const medical = blockers.find((b) => b.issue === "medical_publication_disabled");
  const others = blockers.filter((b) => b.issue !== "medical_publication_disabled");
  return (
    <div className="space-y-3" data-testid="checks-blockers">
      {medical ? (
        <div data-testid="medical-block">
          <Notice tone="warning" title={t.release.medicalTitle}>
            <p>{t.release.medicalLead}</p>
            <ul className="mt-2 list-disc pl-6">
              {(medical.conditions ?? []).map((c) => (
                <li key={c}>{t.release.conditions[c] ?? c}</li>
              ))}
            </ul>
          </Notice>
        </div>
      ) : null}
      {others.length ? (
        <ul className="list-disc space-y-1 pl-6">
          {others.map((b, i) => (
            <li key={`${b.issue}-${b.entity_id}-${i}`} data-issue={b.issue}>
              <span aria-hidden="true">✖ </span>
              {t.release.issues[b.issue] ?? b.issue}
            </li>
          ))}
        </ul>
      ) : null}
    </div>
  );
}

export const CONTROL =
  "block min-h-11 w-full rounded-md border border-border-strong bg-bg px-3 text-fg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";
export const TEXTAREA =
  "block min-h-24 w-full rounded-md border border-border-strong bg-bg p-3 text-fg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";
export const LINK_BUTTON =
  "inline-flex min-h-11 items-center rounded-md border border-border-strong bg-surface px-4 font-semibold text-fg hover:border-primary focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";
export const PRIMARY_LINK =
  "inline-flex min-h-11 items-center rounded-md bg-primary px-5 font-semibold text-on-primary hover:bg-primary-hover focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";

export function dateFormatter(locale: string, withTime = false): (iso: string) => string {
  const f = new Intl.DateTimeFormat(locale === "fr" ? "fr-CA" : "en-CA", {
    dateStyle: "medium",
    ...(withTime ? { timeStyle: "short" } : {}),
  });
  return (iso: string) => f.format(new Date(iso));
}

/** Chargement momentanément impossible (limitation de débit, panne) : message explicite, jamais « introuvable ». */
export function LoadError({ code, t }: { code: "too_many" | "unavailable"; t: EditionDictionary }) {
  return (
    <div data-testid="load-error" data-code={code}>
      <Notice tone="danger" title={t.loadError.title}>
        {t.loadError[code]}
      </Notice>
    </div>
  );
}
