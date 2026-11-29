import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { Notice } from "@/components/Notice";
import { DemoBanner, DiffView, LINK_BUTTON } from "@/components/edition/EditorialUi";
import { editorial, isReviewKind, isUuid } from "@/lib/editorial";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { localeFrom, single, type SearchParams } from "@/lib/route";

// Comparaison de deux versions d'un même élément (lecture seule, calculée par l'API).
export default async function CompareVersions({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; kind: string; id: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params.then((p) => ({ locale: p.locale })));
  const { kind, id } = await params;
  const against = single((await searchParams).avec);
  if (!isReviewKind(kind) || !isUuid(id) || !isUuid(against)) notFound();
  const versionPath = `/${locale}/edition/relecture/${kind}/${id}`;
  const { allowed } = await editorOrRedirect(locale, `${versionPath}/comparer?avec=${against}`);
  const t = getEditionDictionary(locale);
  const base = getDictionary(locale);
  if (!allowed) return <Notice tone="warning">{t.forbiddenPage}</Notice>;
  const diff = await editorial.diff(kind, id, against, locale);
  if (!diff.ok && diff.status === 404) notFound();
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: t.queue.title, href: `/${locale}/edition/relecture` },
    { label: t.kinds[kind], href: versionPath },
    { label: t.diff.title },
  ];
  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <h1 className="text-3xl font-bold">{t.diff.title}</h1>
      <DemoBanner t={t} />
      <dl className="grid gap-2 sm:grid-cols-2">
        <div>
          <dt className="font-medium text-fg-muted">{t.diff.from}</dt>
          <dd>
            <Link
              href={`/${locale}/edition/relecture/${kind}/${against}`}
              className="text-primary underline-offset-4 hover:underline"
            >
              <code>{against.slice(0, 8)}</code>
            </Link>
          </dd>
        </div>
        <div>
          <dt className="font-medium text-fg-muted">{t.diff.to}</dt>
          <dd>
            <Link href={versionPath} className="text-primary underline-offset-4 hover:underline">
              <code>{id.slice(0, 8)}</code>
            </Link>
          </dd>
        </div>
      </dl>
      {diff.ok ? (
        <DiffView diff={diff.data} t={t} />
      ) : (
        <Notice tone="warning">{diff.status === 422 ? t.diff.incomparable : t.errors.generic}</Notice>
      )}
      <Link href={versionPath} className={LINK_BUTTON}>
        {t.diff.back}
      </Link>
    </div>
  );
}
