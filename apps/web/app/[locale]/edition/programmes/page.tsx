import Link from "next/link";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { EmptyState } from "@/components/EmptyState";
import { Notice } from "@/components/Notice";
import { DemoBanner, EditorialStatus } from "@/components/edition/EditorialUi";
import { editorial, pickText } from "@/lib/editorial";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { localeFrom } from "@/lib/route";

// Programmes de la portée éditoriale (2.2.6-a2) : point d'entrée de la composition des éditions.
export default async function Programs({ params }: { params: Promise<{ locale: string }> }) {
  const locale = await localeFrom(params);
  const path = `/${locale}/edition/programmes`;
  const { allowed } = await editorOrRedirect(locale, path);
  const t = getEditionDictionary(locale);
  const base = getDictionary(locale);
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: t.programs.title },
  ];
  if (!allowed) {
    return (
      <div className="space-y-6">
        <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
        <h1 className="text-3xl font-bold">{t.programs.title}</h1>
        <Notice tone="warning">{t.forbiddenPage}</Notice>
      </div>
    );
  }
  const list = await editorial.programs(locale);
  const items = list.ok ? list.data : [];
  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="space-y-2">
        <h1 className="text-3xl font-bold">{t.programs.title}</h1>
        <p className="max-w-prose text-fg-muted">{t.programs.lead}</p>
      </header>
      <DemoBanner t={t} />
      {!list.ok ? (
        <Notice tone="warning">{t.errors.generic}</Notice>
      ) : items.length === 0 ? (
        <EmptyState title={t.programs.empty} testId="programs-empty" />
      ) : (
        <div
          className="overflow-x-auto rounded-lg border border-border focus-visible:outline-2 focus-visible:outline-primary"
          tabIndex={0}
          role="region"
          aria-label={t.programs.caption}
        >
          <table className="w-full text-left" data-testid="programs-table">
            <caption className="sr-only">{t.programs.caption}</caption>
            <thead className="bg-surface">
              <tr>
                <th scope="col" className="px-4 py-2">
                  {t.programs.cols.code}
                </th>
                <th scope="col" className="px-4 py-2">
                  {t.programs.cols.title}
                </th>
                <th scope="col" className="px-4 py-2">
                  {t.programs.cols.nature}
                </th>
                <th scope="col" className="px-4 py-2">
                  {t.programs.cols.status}
                </th>
              </tr>
            </thead>
            <tbody>
              {items.map((p) => (
                <tr key={p.id} className="border-t border-border align-top" data-testid="program-row">
                  <td className="px-4 py-3">
                    <code>{p.code}</code>
                  </td>
                  <td className="px-4 py-3 break-words">
                    <Link
                      href={`${path}/${p.id}`}
                      className="font-medium text-primary underline-offset-4 hover:underline"
                    >
                      {pickText(p.title, locale) || p.code}
                    </Link>
                  </td>
                  <td className="px-4 py-3">{p.is_medical ? t.programs.medical : t.programs.nonMedical}</td>
                  <td className="px-4 py-3">
                    <EditorialStatus status={p.status} t={t} />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
