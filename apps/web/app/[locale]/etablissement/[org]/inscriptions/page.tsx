import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { EmptyState } from "@/components/EmptyState";
import { FormCard, SubmitButton } from "@/components/Form";
import { Notice } from "@/components/Notice";
import { EnrollmentBadge } from "@/components/learning/StatusBadge";
import { getDictionary } from "@/lib/i18n";
import { getLearningDictionary } from "@/lib/i18n-learning";
import { ENROLLMENT_STATUSES, isEnrollmentStatus, learning, managedOrganizations } from "@/lib/learning";
import { orgEnrollAction } from "@/lib/learning-actions";
import { known, signedInOrRedirect } from "@/lib/learning-guard";
import { isUuid } from "@/lib/media";
import { localeFrom, single, type SearchParams } from "@/lib/route";

const SELECT =
  "block min-h-11 w-full rounded-md border border-border-strong bg-bg px-3 text-fg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";

export default async function OrgEnrollments({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; org: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params);
  const { org } = await params;
  if (!isUuid(org)) notFound();
  const path = `/${locale}/etablissement/${org}/inscriptions`;
  const me = await signedInOrRedirect(locale, path);
  const t = getLearningDictionary(locale);
  const base = getDictionary(locale);
  const sp = await searchParams;
  const status = single(sp.etat_inscription);
  const search = single(sp.q)?.slice(0, 100);
  const [list, eligible, programs] = await Promise.all([
    learning.orgEnrollments(org, locale, { status: isEnrollmentStatus(status) ? status : undefined }),
    learning.eligible(org, locale, search || undefined),
    learning.enrollable(org, locale),
  ]);
  if (!list.ok && list.status === 404) notFound(); // établissement hors de portée : existence non révélée
  const orgName = managedOrganizations(me).find((o) => o.id === org)?.name ?? t.manage.title;
  const state = known(single(sp.etat), t.states);
  const error = known(single(sp.erreur), t.errors);
  const dt = new Intl.DateTimeFormat(locale === "en" ? "en-CA" : "fr-CA", { dateStyle: "medium" });
  return (
    <div className="space-y-8">
      <Breadcrumbs
        items={[
          { label: base.crumbs.home, href: `/${locale}` },
          { label: t.manage.chooseTitle, href: `/${locale}/etablissement` },
          { label: orgName },
        ]}
        label={base.a11y.breadcrumb}
      />
      <header className="space-y-2">
        <h1 className="text-3xl font-bold">{t.manage.title}</h1>
        <p className="text-lg">{orgName}</p>
        <p className="text-fg-muted">{t.manage.lead}</p>
      </header>
      {state ? (
        <div data-testid="form-status" role="status">
          <Notice>{state}</Notice>
        </div>
      ) : null}
      {error ? (
        <div data-testid="form-error">
          <Notice tone="danger">{error}</Notice>
        </div>
      ) : null}
      {!list.ok ? <Notice tone="danger">{t.common.unavailable}</Notice> : null}

      <FormCard title={t.manage.createTitle}>
        <form method="get" role="search" className="mb-6 flex flex-wrap items-end gap-3">
          <div className="min-w-60 flex-1 space-y-1">
            <label htmlFor="recherche-apprenant" className="block font-semibold">
              {t.manage.searchLearners}
            </label>
            <input
              id="recherche-apprenant"
              name="q"
              type="search"
              maxLength={100}
              defaultValue={search}
              className={SELECT}
            />
          </div>
          <SubmitButton variant="secondary" testId="learner-search">
            {t.manage.searchSubmit}
          </SubmitButton>
        </form>
        <form action={orgEnrollAction} className="space-y-4" data-testid="org-enroll-form">
          <input type="hidden" name="locale" value={locale} />
          <input type="hidden" name="org" value={org} />
          <div className="space-y-1">
            <label htmlFor="inscription-apprenant" className="block font-semibold">
              {t.manage.learner}
            </label>
            {eligible.ok && eligible.data.length ? (
              <select id="inscription-apprenant" name="user" required className={SELECT}>
                {eligible.data.map((u) => (
                  <option key={u.user_id} value={u.user_id}>
                    {u.display_name ? `${u.display_name} — ${u.email}` : u.email}
                  </option>
                ))}
              </select>
            ) : (
              <p className="text-fg-muted">{t.manage.noLearners}</p>
            )}
          </div>
          <div className="space-y-1">
            <label htmlFor="inscription-programme" className="block font-semibold">
              {t.manage.program}
            </label>
            {programs.ok && programs.data.length ? (
              <select id="inscription-programme" name="program" required className={SELECT}>
                {programs.data.map((p) => (
                  <option key={p.id} value={p.id}>
                    {p.title} — {t.common.release(p.release_no)} ({p.private ? t.manage.privateTag : t.manage.publicTag}
                    )
                  </option>
                ))}
              </select>
            ) : (
              <p className="text-fg-muted">{t.manage.noPrograms}</p>
            )}
          </div>
          <div className="flex items-center gap-3">
            <input
              id="inscription-activer"
              name="activate"
              type="checkbox"
              defaultChecked
              className="h-5 w-5 accent-[var(--color-primary)]"
            />
            <label htmlFor="inscription-activer">{t.manage.activate}</label>
          </div>
          {eligible.ok && eligible.data.length && programs.ok && programs.data.length ? (
            <SubmitButton testId="org-enroll-submit">{t.manage.create}</SubmitButton>
          ) : null}
        </form>
      </FormCard>

      <section aria-labelledby="liste-titre" className="space-y-4">
        <h2 id="liste-titre" className="text-xl font-semibold">
          {t.manage.listTitle}
        </h2>
        <form method="get" className="flex flex-wrap items-end gap-3">
          <div className="space-y-1">
            <label htmlFor="filtre-etat" className="block font-semibold">
              {t.manage.filter}
            </label>
            <select
              id="filtre-etat"
              name="etat_inscription"
              defaultValue={isEnrollmentStatus(status) ? status : ""}
              className={SELECT}
            >
              <option value="">{t.catalog.any}</option>
              {ENROLLMENT_STATUSES.map((s) => (
                <option key={s} value={s}>
                  {t.status[s]}
                </option>
              ))}
            </select>
          </div>
          <SubmitButton variant="secondary" testId="status-filter">
            {t.catalog.apply}
          </SubmitButton>
        </form>
        {list.ok && list.data.items.length === 0 ? (
          <EmptyState title={t.manage.empty} testId="org-enrollments-empty" />
        ) : null}
        {list.ok && list.data.items.length ? (
          <div className="overflow-x-auto rounded-lg border border-border">
            <table className="w-full text-left text-sm" data-testid="org-enrollments">
              <caption className="sr-only">{t.manage.caption}</caption>
              <thead className="bg-surface">
                <tr>
                  {Object.values(t.manage.cols).map((c) => (
                    <th key={c} scope="col" className="p-3 font-semibold">
                      {c}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {list.data.items.map((e) => (
                  <tr key={e.id} className="border-t border-border" data-enrollment={e.id}>
                    <th scope="row" className="p-3 font-medium">
                      {e.learner_name || e.learner_email}
                      <span className="block text-xs font-normal text-fg-muted">{e.learner_email}</span>
                    </th>
                    <td className="p-3">
                      {e.program_title}
                      <span className="block text-xs text-fg-muted">{t.common.release(e.release_no)}</span>
                    </td>
                    <td className="p-3">
                      <EnrollmentBadge status={e.status} t={t} />
                    </td>
                    <td className="p-3">{Math.round(e.percent)} %</td>
                    <td className="p-3">
                      <time dateTime={e.last_activity_at}>{dt.format(new Date(e.last_activity_at))}</time>
                    </td>
                    <td className="p-3">
                      <Link
                        href={`${path}/${e.id}`}
                        className="inline-flex min-h-11 items-center font-semibold text-primary underline"
                        data-testid="org-enrollment-link"
                      >
                        {t.manage.details}
                        <span className="sr-only"> — {e.learner_name || e.learner_email}</span>
                      </Link>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : null}
      </section>
    </div>
  );
}
