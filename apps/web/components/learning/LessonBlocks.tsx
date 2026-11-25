import type { LearningDictionary } from "@/lib/i18n-learning";
import type { Block } from "@/lib/learning";

import { RichText } from "./RichText";

// Rendu des blocs d'une version de leçon (schéma blocks/v1, validé par l'API). Chaque bloc porte son
// identifiant stable (data-block-id) : il sert à la reprise et au suivi de la position de lecture.
const str = (v: unknown): string => (typeof v === "string" ? v : "");
const list = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string") : []);

function BlockView({ block, t }: { block: Block; t: LearningDictionary }) {
  switch (block.type) {
    case "heading": {
      const level = block.level === 3 ? 3 : block.level === 4 ? 4 : 2;
      const Tag = `h${level}` as "h2" | "h3" | "h4";
      const size = level === 2 ? "text-2xl" : level === 3 ? "text-xl" : "text-lg";
      return <Tag className={`${size} font-semibold`}>{str(block.text)}</Tag>;
    }
    case "paragraph":
      return (
        <p className="leading-relaxed">
          <RichText text={str(block.text)} />
        </p>
      );
    case "list": {
      const items = list(block.items);
      const children = items.map((x, i) => (
        <li key={i}>
          <RichText text={x} />
        </li>
      ));
      return block.ordered ? (
        <ol className="list-decimal space-y-1 pl-6">{children}</ol>
      ) : (
        <ul className="list-disc space-y-1 pl-6">{children}</ul>
      );
    }
    case "steps":
      return (
        <ol aria-label={t.lesson.stepsLabel} className="list-decimal space-y-2 pl-6">
          {list(block.items).map((x, i) => (
            <li key={i}>
              <RichText text={x} />
            </li>
          ))}
        </ol>
      );
    case "key_points":
      return (
        <aside aria-label={t.lesson.keyPoints} className="rounded-md border border-border bg-surface p-4">
          <p className="mb-2 font-semibold">{t.lesson.keyPoints}</p>
          <ul className="list-disc space-y-1 pl-6">
            {list(block.items).map((x, i) => (
              <li key={i}>
                <RichText text={x} />
              </li>
            ))}
          </ul>
        </aside>
      );
    case "callout": {
      const tone = str(block.tone);
      const style =
        tone === "safety"
          ? "border-danger bg-danger-soft"
          : tone === "important"
            ? "border-warning bg-warning-soft"
            : "border-primary bg-primary-soft";
      return (
        <div role="note" className={`rounded-md border-l-4 p-4 ${style}`}>
          <p className="mb-1 font-semibold">{t.lesson.callout[tone] ?? t.lesson.callout.info}</p>
          <p>
            <RichText text={str(block.text)} />
          </p>
        </div>
      );
    }
    case "definition":
      return (
        <dl className="rounded-md border border-border p-4">
          <dt className="font-semibold">{str(block.term)}</dt>
          <dd className="mt-1">
            <RichText text={str(block.text)} />
          </dd>
        </dl>
      );
    case "table": {
      const headers = list(block.headers);
      const rows = Array.isArray(block.rows) ? (block.rows as unknown[]).map(list) : [];
      return (
        <div className="overflow-x-auto">
          <table className="w-full border-collapse text-left text-sm">
            <thead>
              <tr>
                {headers.map((h, i) => (
                  <th key={i} scope="col" className="border-b border-border-strong p-2 font-semibold">
                    {h}
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {rows.map((r, i) => (
                <tr key={i} className="border-b border-border">
                  {r.map((c, j) => (
                    <td key={j} className="p-2">
                      <RichText text={c} />
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      );
    }
    case "reference":
      return (
        <p className="text-sm text-fg-muted">
          {t.lesson.reference}
          {block.locator ? ` — ${str(block.locator)}` : ""}
        </p>
      );
    case "image":
    case "video":
    case "document":
      // Ressources de l'ancien registre (learning_resources) : les médias protégés sont listés plus bas.
      return <p className="text-sm text-fg-muted">{t.lesson.resourceUnavailable}</p>;
    default:
      return null;
  }
}

export function LessonBlocks({
  blocks,
  t,
  resumeBlock,
}: {
  blocks: Block[];
  t: LearningDictionary;
  resumeBlock?: string | null;
}) {
  return (
    <div className="space-y-5" data-testid="lesson-blocks">
      {blocks.map((b) => (
        <div key={b.id} id={`bloc-${b.id}`} data-block-id={b.id} className="scroll-mt-24">
          {resumeBlock === b.id ? (
            <p className="mb-2 text-sm font-semibold text-primary" data-testid="resume-marker">
              {t.lesson.resumeHere}
            </p>
          ) : null}
          <BlockView block={b} t={t} />
        </div>
      ))}
    </div>
  );
}
