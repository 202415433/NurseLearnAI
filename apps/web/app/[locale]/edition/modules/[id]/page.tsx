import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { FormCard, FormStatus } from "@/components/Form";
import { Notice } from "@/components/Notice";
import { CONTROL, EditorialStatus, TEXTAREA, dateFormatter } from "@/components/edition/EditorialUi";
import { PendingSubmit } from "@/components/edition/PendingSubmit";
import { ReauthCard } from "@/components/media/ReauthCard";
import { edition, pick } from "@/lib/edition";
import { createModuleVersionAction } from "@/lib/editorial-actions";
import { editorial, mayCreate, shortRef } from "@/lib/editorial";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { getMediaDictionary } from "@/lib/i18n-media";
import { isUuid } from "@/lib/media";
import { localeFrom, statusParams, type SearchParams } from "@/lib/route";

// Module : leçons et médias (2.2.3-e) ; versions du module et création d'un brouillon (2.2.6-b, B1).
// Aucune suppression n'est proposée : un brouillon s'abandonne avec un motif depuis sa page.
export default async function ModulePage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; id: string }>;
  searchParams?: SearchParams;
}) {
  const locale = await localeFrom(params);
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const path = `/${locale}/edition/modules/${id}`;
  const { me, allowed } = await editorOrRedirect(locale, path);
  const t = getMediaDictionary(locale);
  const te = getEditionDictionary(locale);
  const base = getDictionary(locale);
  const { status, error } = statusParams(searchParams ? await searchParams : {});
  if (!allowed) return <Notice tone="warning">{t.hub.forbidden}</Notice>;
  const [mod, withVersions] = await Promise.all([edition.module(id, locale), editorial.module(id, locale)]);
  if (!mod.ok) notFound();
  const lessons = await Promise.all(mod.data.lessons.map((l) => edition.lesson(l.id, locale)));
  const title = pick(mod.data.title, locale) || mod.data.code;
  const versions = withVersions.ok ? [...withVersions.data.versions].sort((a, b) => b.version_no - a.version_no) : [];
  const fmt = dateFormatter(locale);
  const tv = te.moduleVersions;
  const canCreate = mayCreate(me);
  return (
    <div className="space-y-6">
      <Breadcrumbs
        items={[
          { label: base.crumbs.home, href: `/${locale}` },
          { label: t.hub.title, href: `/${locale}/edition` },
          { label: title },
        ]}
        label={base.a11y.breadcrumb}
      />
      <h1 className="text-3xl font-bold">{title}</h1>
      <FormStatus status={status} error={error} messages={te.messages} errors={te.errors} />
      <section aria-labelledby="lecons-titre" className="space-y-3">
        <h2 id="lecons-titre" className="text-xl font-semibold">
          {t.modules.lessons}
        </h2>
        {lessons.length ? (
          <ol className="space-y-3" data-testid="lesson-list">
            {lessons.map((l, i) =>
              l.ok ? (
                <li key={l.data.id} className="rounded-lg border border-border p-4">
                  <p className="font-medium">
                    {i + 1}. {l.data.code}
                  </p>
                  {l.data.versions.length ? (
                    <ul className="mt-2 flex flex-wrap gap-2">
                      {l.data.versions.map((v) => (
                        <li key={v.id}>
                          <Link
                            href={`/${locale}/edition/versions/${v.id}/medias`}
                            className="inline-flex min-h-11 items-center rounded-md border border-border-strong px-3 hover:border-primary focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
                            data-testid="version-link"
                          >
                            {t.modules.manageMedia(v.version_no, v.locale)} — {t.picker.statuses[v.status] ?? v.status}
                          </Link>
                        </li>
                      ))}
                    </ul>
                  ) : (
                    <p className="text-fg-muted">{t.modules.noVersion}</p>
                  )}
                </li>
              ) : null,
            )}
          </ol>
        ) : (
          <p className="text-fg-muted">{t.modules.noLessons}</p>
        )}
      </section>

      <section aria-labelledby="versions-titre" className="space-y-3" data-testid="module-versions">
        <h2 id="versions-titre" className="text-xl font-semibold">
          {tv.title}
        </h2>
        <p className="text-fg-muted">{tv.lead}</p>
        {versions.length ? (
          <div
            className="overflow-x-auto focus-visible:outline-2 focus-visible:outline-primary"
            tabIndex={0}
            role="region"
            aria-label={tv.title}
          >
            <table className="w-full text-left text-sm" data-testid="module-version-list">
              <caption className="sr-only">{tv.title}</caption>
              <thead>
                <tr className="border-b border-border">
                  <th scope="col" className="py-2 pr-3">
                    {tv.cols.version}
                  </th>
                  <th scope="col" className="py-2 pr-3">
                    {tv.cols.status}
                  </th>
                  <th scope="col" className="py-2 pr-3">
                    {tv.cols.author}
                  </th>
                  <th scope="col" className="py-2">
                    {tv.cols.dates}
                  </th>
                </tr>
              </thead>
              <tbody>
                {versions.map((v) => (
                  <tr key={v.id} className="border-b border-border align-top" data-testid="module-version-row">
                    <td className="py-2 pr-3">
                      <Link
                        href={`${path}/versions/${v.id}`}
                        className="inline-flex min-h-11 items-center font-semibold text-primary underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
                        data-testid="module-version-link"
                      >
                        {tv.open(v.version_no)}
                      </Link>
                    </td>
                    <td className="py-2 pr-3">
                      <EditorialStatus status={v.status} t={te} />
                    </td>
                    <td className="py-2 pr-3">
                      {v.author_id ? (v.author_id === me.id ? tv.you : tv.other(shortRef(v.author_id))) : "—"}
                    </td>
                    <td className="py-2">
                      <ul className="space-y-1">
                        {v.submitted_at ? <li>{tv.submittedOn(fmt(v.submitted_at))}</li> : null}
                        {v.reviewed_at ? <li>{tv.reviewedOn(fmt(v.reviewed_at))}</li> : null}
                        {v.published_at ? <li>{tv.publishedOn(fmt(v.published_at))}</li> : null}
                        {!v.submitted_at && !v.reviewed_at && !v.published_at ? <li>—</li> : null}
                      </ul>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <p className="text-fg-muted" data-testid="module-versions-empty">
            {withVersions.ok ? tv.none : te.loadError.unavailable}
          </p>
        )}
      </section>

      {canCreate && withVersions.ok ? (
        <>
          {!me.sensitive_fresh ? <ReauthCard locale={locale} returnTo={path} t={getMediaDictionary(locale)} /> : null}
          <FormCard title={tv.create}>
            <p className="mb-4 text-fg-muted">{tv.createLead}</p>
            <form action={createModuleVersionAction} className="space-y-4" data-testid="create-module-version">
              <input type="hidden" name="locale" value={locale} />
              <input type="hidden" name="retour" value={path} />
              <input type="hidden" name="module" value={id} />
              <div className="space-y-1">
                <label htmlFor="mv-from" className="block font-semibold">
                  {tv.from}
                </label>
                <select id="mv-from" name="from" defaultValue="" className={CONTROL} data-testid="create-from">
                  <option value="">{tv.fromEmpty}</option>
                  {versions.map((v) => (
                    <option key={v.id} value={v.id}>
                      {tv.fromVersion(v.version_no, te.statuses[v.status] ?? v.status)}
                    </option>
                  ))}
                </select>
              </div>
              <div className="space-y-1">
                <label htmlFor="mv-summary" className="block font-semibold">
                  {tv.summary}
                </label>
                <textarea id="mv-summary" name="change_summary" maxLength={4000} className={TEXTAREA} />
              </div>
              <PendingSubmit pendingLabel={tv.sending} testId="create-module-version-submit">
                {tv.createSubmit}
              </PendingSubmit>
            </form>
          </FormCard>
        </>
      ) : null}
    </div>
  );
}
