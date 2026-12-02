import Link from "next/link";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { EmptyState } from "@/components/EmptyState";
import { FormStatus } from "@/components/Form";
import { Notice } from "@/components/Notice";
import {
  CONTROL,
  DemoBanner,
  LINK_BUTTON,
  PRIMARY_LINK,
  VerificationBadge,
  dateFormatter,
} from "@/components/edition/EditorialUi";
import {
  JURISDICTION,
  SOURCE_KINDS,
  SOURCE_STATUSES,
  editorial,
  mayCreate,
  type SourceFilter,
  type SourceKind,
  type SourceStatus,
} from "@/lib/editorial";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { localeFrom, single, statusParams, type SearchParams } from "@/lib/route";

// Liste des sources (2.2.6-a3, M5). « Vérifiée » = vérification enregistrée par un relecteur habilité,
// jamais une déduction tirée de l'adresse.
export default async function SourceList({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params);
  const path = `/${locale}/edition/sources`;
  const { me, allowed } = await editorOrRedirect(locale, path);
  const t = getEditionDictionary(locale);
  const base = getDictionary(locale);
  const query = await searchParams;
  const { status, error } = statusParams(query);
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: t.sources.title },
  ];
  if (!allowed) {
    return (
      <div className="space-y-6">
        <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
        <h1 className="text-3xl font-bold">{t.sources.title}</h1>
        <Notice tone="warning">{t.forbiddenPage}</Notice>
      </div>
    );
  }
  const q = (single(query.q) ?? "").trim().slice(0, 100);
  const st = single(query.statut);
  const kd = single(query.type);
  const jur = single(query.juridiction);
  const ver = single(query.verification);
  const filter: SourceFilter = {
    q: q.length >= 2 ? q : undefined,
    status: (SOURCE_STATUSES as readonly string[]).includes(st ?? "") ? (st as SourceStatus) : undefined,
    kind: (SOURCE_KINDS as readonly string[]).includes(kd ?? "") ? (kd as SourceKind) : undefined,
    jurisdiction: jur && JURISDICTION.test(jur) ? jur : undefined,
    verified: ver === "true" || ver === "false" ? ver : undefined,
  };
  const list = await editorial.sources(filter, locale);
  const items = list.ok ? list.data : [];
  const day = dateFormatter(locale);

  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="flex flex-wrap items-end justify-between gap-4">
        <div className="space-y-2">
          <h1 className="text-3xl font-bold">{t.sources.title}</h1>
          <p className="max-w-prose text-fg-muted">{t.sources.lead}</p>
        </div>
        {mayCreate(me) ? (
          <Link href={`${path}/nouvelle`} className={PRIMARY_LINK} data-testid="source-new">
            {t.sources.new}
          </Link>
        ) : null}
      </header>
      <DemoBanner t={t} />
      <FormStatus status={status} error={error} messages={t.messages} errors={t.errors} />

      <form
        method="get"
        action={path}
        role="search"
        className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5"
        data-testid="source-filters"
      >
        <div className="space-y-1 sm:col-span-2 lg:col-span-1">
          <label htmlFor="s-q" className="block font-semibold">
            {t.sources.search}
          </label>
          <input
            id="s-q"
            name="q"
            type="search"
            minLength={2}
            maxLength={100}
            defaultValue={filter.q ?? ""}
            className={CONTROL}
          />
        </div>
        <div className="space-y-1">
          <label htmlFor="s-type" className="block font-semibold">
            {t.sources.kind}
          </label>
          <select id="s-type" name="type" defaultValue={filter.kind ?? ""} className={CONTROL}>
            <option value="">{t.sources.any}</option>
            {SOURCE_KINDS.map((k) => (
              <option key={k} value={k}>
                {t.sources.kinds[k]}
              </option>
            ))}
          </select>
        </div>
        <div className="space-y-1">
          <label htmlFor="s-statut" className="block font-semibold">
            {t.sources.status}
          </label>
          <select id="s-statut" name="statut" defaultValue={filter.status ?? ""} className={CONTROL}>
            <option value="">{t.sources.any}</option>
            {SOURCE_STATUSES.map((k) => (
              <option key={k} value={k}>
                {t.sources.states[k]}
              </option>
            ))}
          </select>
        </div>
        <div className="space-y-1">
          <label htmlFor="s-verif" className="block font-semibold">
            {t.sources.verification}
          </label>
          <select id="s-verif" name="verification" defaultValue={filter.verified ?? ""} className={CONTROL}>
            <option value="">{t.sources.any}</option>
            <option value="true">{t.sources.verifiedOnly}</option>
            <option value="false">{t.sources.unverifiedOnly}</option>
          </select>
        </div>
        <div className="space-y-1">
          <label htmlFor="s-jur" className="block font-semibold">
            {t.sources.jurisdiction}
          </label>
          <input
            id="s-jur"
            name="juridiction"
            maxLength={20}
            defaultValue={filter.jurisdiction ?? ""}
            className={CONTROL}
          />
        </div>
        <div className="flex flex-wrap gap-3 sm:col-span-2 lg:col-span-5">
          <button type="submit" className={LINK_BUTTON} data-testid="source-apply">
            {t.sources.apply}
          </button>
          <Link href={path} className={LINK_BUTTON}>
            {t.sources.reset}
          </Link>
        </div>
      </form>

      {!list.ok ? (
        <Notice tone="warning">{list.status === 422 ? t.errors.invalid : t.errors.generic}</Notice>
      ) : items.length === 0 ? (
        <EmptyState title={t.sources.empty} testId="sources-empty" />
      ) : (
        <div
          className="overflow-x-auto rounded-lg border border-border focus-visible:outline-2 focus-visible:outline-primary"
          tabIndex={0}
          role="region"
          aria-label={t.sources.caption}
        >
          <table className="w-full text-left" data-testid="sources-table">
            <caption className="sr-only">{t.sources.caption}</caption>
            <thead className="bg-surface">
              <tr>
                <th scope="col" className="px-4 py-2">
                  {t.sources.cols.title}
                </th>
                <th scope="col" className="px-4 py-2">
                  {t.sources.cols.kind}
                </th>
                <th scope="col" className="px-4 py-2">
                  {t.sources.cols.publisher}
                </th>
                <th scope="col" className="px-4 py-2">
                  {t.sources.cols.year}
                </th>
                <th scope="col" className="px-4 py-2">
                  {t.sources.cols.state}
                </th>
              </tr>
            </thead>
            <tbody>
              {items.map((s) => (
                <tr key={s.id} className="border-t border-border align-top" data-testid="source-row">
                  <td className="px-4 py-3 break-words">
                    <Link
                      href={`${path}/${s.id}`}
                      className="font-medium text-primary underline-offset-4 hover:underline"
                    >
                      {s.title}
                    </Link>
                    {s.status !== "active" ? (
                      <span className="ml-2 text-sm text-fg-muted">({t.sources.states[s.status]})</span>
                    ) : null}
                  </td>
                  <td className="px-4 py-3">{t.sources.kinds[s.kind]}</td>
                  <td className="px-4 py-3 break-words">{s.publisher ?? "—"}</td>
                  <td className="px-4 py-3">{s.publication_year ?? "—"}</td>
                  <td className="px-4 py-3">
                    <VerificationBadge
                      verified={s.verified}
                      label={
                        s.verified && s.last_verified_at
                          ? `${t.sources.verified} — ${day(s.last_verified_at)}`
                          : t.sources.unverified
                      }
                    />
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
