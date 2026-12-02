import Link from "next/link";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { EmptyState } from "@/components/EmptyState";
import { Notice } from "@/components/Notice";
import { CONTROL, DemoBanner, LINK_BUTTON, dateFormatter } from "@/components/edition/EditorialUi";
import { CODE, JURISDICTION, REVIEW_KINDS, editorial, isReviewKind, isUuid, type QueueFilter } from "@/lib/editorial";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { localeFrom, single, type SearchParams } from "@/lib/route";

// File de relecture (2.2.6-a1, M1). Les filtres sont validés ici PUIS par l'API, qui n'élargit jamais
// la portée de relecture de l'utilisateur.
export default async function ReviewQueue({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params);
  const path = `/${locale}/edition/relecture`;
  const { me, allowed } = await editorOrRedirect(locale, path);
  const t = getEditionDictionary(locale);
  const base = getDictionary(locale);
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: t.queue.title },
  ];
  if (!allowed) {
    return (
      <div className="space-y-6">
        <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
        <h1 className="text-3xl font-bold">{t.queue.title}</h1>
        <Notice tone="warning">{t.forbiddenPage}</Notice>
      </div>
    );
  }
  const query = await searchParams;
  const kind = single(query.type);
  const org = single(query.etablissement);
  const prof = single(query.metier);
  const spec = single(query.specialite);
  const jur = single(query.juridiction);
  const filter: QueueFilter = {
    kind: isReviewKind(kind) ? kind : undefined,
    organization: isUuid(org) ? org : undefined,
    profession: prof && CODE.test(prof) ? prof : undefined,
    specialty: spec && CODE.test(spec) ? spec : undefined,
    jurisdiction: jur && JURISDICTION.test(jur) ? jur : undefined,
  };
  const invalid = Boolean(
    (kind && !filter.kind) ||
    (org && !filter.organization) ||
    (prof && !filter.profession) ||
    (spec && !filter.specialty) ||
    (jur && !filter.jurisdiction),
  );
  const list = await editorial.queue(filter, locale);
  const items = list.ok ? list.data : [];
  const fmt = dateFormatter(locale, true);
  const orgs = me.roles
    .filter((r) => r.organization_id)
    .map((r) => [r.organization_id!, r.organization_name ?? r.organization_id!]);
  const uniqueOrgs = [...new Map(orgs.map(([id, name]) => [id, name])).entries()];

  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="space-y-2">
        <h1 className="text-3xl font-bold">{t.queue.title}</h1>
        <p className="max-w-prose text-fg-muted">{t.queue.lead}</p>
      </header>
      <DemoBanner t={t} />
      {invalid ? <Notice tone="warning">{t.queue.invalidFilter}</Notice> : null}

      <form
        method="get"
        action={path}
        role="search"
        className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5"
        data-testid="queue-filters"
      >
        <div className="space-y-1">
          <label htmlFor="f-type" className="block font-semibold">
            {t.queue.kind}
          </label>
          <select id="f-type" name="type" defaultValue={filter.kind ?? ""} className={CONTROL}>
            <option value="">{t.queue.any}</option>
            {REVIEW_KINDS.map((k) => (
              <option key={k} value={k}>
                {t.kinds[k]}
              </option>
            ))}
          </select>
        </div>
        <div className="space-y-1">
          <label htmlFor="f-org" className="block font-semibold">
            {t.queue.organization}
          </label>
          <select id="f-org" name="etablissement" defaultValue={filter.organization ?? ""} className={CONTROL}>
            <option value="">{t.queue.any}</option>
            {uniqueOrgs.map(([id, name]) => (
              <option key={id} value={id}>
                {name}
              </option>
            ))}
          </select>
        </div>
        <div className="space-y-1">
          <label htmlFor="f-metier" className="block font-semibold">
            {t.queue.profession}
          </label>
          <input
            id="f-metier"
            name="metier"
            maxLength={60}
            defaultValue={filter.profession ?? ""}
            className={CONTROL}
          />
        </div>
        <div className="space-y-1">
          <label htmlFor="f-specialite" className="block font-semibold">
            {t.queue.specialty}
          </label>
          <input
            id="f-specialite"
            name="specialite"
            maxLength={60}
            defaultValue={filter.specialty ?? ""}
            className={CONTROL}
          />
        </div>
        <div className="space-y-1">
          <label htmlFor="f-juridiction" className="block font-semibold">
            {t.queue.jurisdiction}
          </label>
          <input
            id="f-juridiction"
            name="juridiction"
            maxLength={20}
            defaultValue={filter.jurisdiction ?? ""}
            className={CONTROL}
          />
        </div>
        <div className="flex flex-wrap gap-3 sm:col-span-2 lg:col-span-5">
          <button type="submit" className={LINK_BUTTON} data-testid="queue-apply">
            {t.queue.apply}
          </button>
          <Link href={path} className={LINK_BUTTON}>
            {t.queue.reset}
          </Link>
        </div>
      </form>

      {!list.ok ? (
        <Notice tone="warning">
          {list.status === 403 ? t.queue.notReviewer : list.status === 422 ? t.queue.invalidFilter : t.errors.generic}
        </Notice>
      ) : items.length === 0 ? (
        <EmptyState title={t.queue.empty} testId="queue-empty" />
      ) : (
        <section aria-labelledby="queue-count" className="space-y-2">
          <p id="queue-count" className="font-medium" aria-live="polite">
            {t.queue.results(items.length)}
          </p>
          <div
            className="overflow-x-auto rounded-lg border border-border focus-visible:outline-2 focus-visible:outline-primary"
            tabIndex={0}
            role="region"
            aria-label={t.queue.caption}
          >
            <table className="w-full text-left" data-testid="queue-table">
              <caption className="sr-only">{t.queue.caption}</caption>
              <thead className="bg-surface">
                <tr>
                  <th scope="col" className="px-4 py-2">
                    {t.queue.cols.kind}
                  </th>
                  <th scope="col" className="px-4 py-2">
                    {t.queue.cols.title}
                  </th>
                  <th scope="col" className="px-4 py-2">
                    {t.queue.cols.submitted}
                  </th>
                  <th scope="col" className="px-4 py-2">
                    {t.queue.cols.action}
                  </th>
                </tr>
              </thead>
              <tbody>
                {items.map((item) => (
                  <tr
                    key={item.id}
                    className="border-t border-border align-top"
                    data-testid="queue-row"
                    data-kind={item.kind}
                  >
                    <td className="px-4 py-3">{t.kinds[item.kind]}</td>
                    <td className="px-4 py-3 break-words">{item.title}</td>
                    <td className="px-4 py-3 whitespace-nowrap">
                      {item.submitted_at ? <time dateTime={item.submitted_at}>{fmt(item.submitted_at)}</time> : "—"}
                    </td>
                    <td className="px-4 py-3">
                      <Link
                        href={`${path}/${item.kind}/${item.id}`}
                        className="font-semibold text-primary underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
                        data-testid="queue-open"
                      >
                        {item.can_review ? t.queue.open : t.queue.view}
                      </Link>
                      {!item.can_review ? (
                        <p className="mt-1 text-sm text-fg-muted" data-testid="queue-own">
                          {t.queue.author}
                        </p>
                      ) : null}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
    </div>
  );
}
