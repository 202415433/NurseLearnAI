import Link from "next/link";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { EmptyState } from "@/components/EmptyState";
import { Notice } from "@/components/Notice";
import { ProgressMeter } from "@/components/learning/ProgressMeter";
import { EnrollmentBadge } from "@/components/learning/StatusBadge";
import { getDictionary } from "@/lib/i18n";
import { getLearningDictionary, type LearningDictionary } from "@/lib/i18n-learning";
import { displayPercent, learning, type Enrollment } from "@/lib/learning";
import { signedInOrRedirect } from "@/lib/learning-guard";
import { localeFrom } from "@/lib/route";

function dateTime(value: string, locale: string): string {
  return new Intl.DateTimeFormat(locale === "en" ? "en-CA" : "fr-CA", {
    dateStyle: "medium",
    timeStyle: "short",
  }).format(new Date(value));
}

function EnrollmentCard({ e, locale, t }: { e: Enrollment; locale: string; t: LearningDictionary }) {
  const percent = displayPercent(e.progress);
  return (
    <li className="rounded-lg border border-border bg-surface p-5" data-testid="enrollment-card" data-enrollment={e.id}>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="space-y-1">
          <h3 className="text-lg font-semibold">{e.program_title}</h3>
          <p className="text-sm text-fg-muted">
            {t.common.release(e.release_no)}
            {e.organization_name ? ` · ${e.organization_name}` : ""}
          </p>
        </div>
        <EnrollmentBadge status={e.status} t={t} />
      </div>
      <div className="mt-4">
        <ProgressMeter
          percent={percent}
          label={`${t.dashboard.overall} — ${e.program_title}`}
          text={`${t.common.progress(percent)} · ${t.common.lessons(e.progress.completed_lessons, e.progress.total_lessons)}`}
          testId="enrollment-progress"
          size="sm"
        />
      </div>
      <p className="mt-2 text-sm text-fg-muted">
        {t.common.lastActivity} : <time dateTime={e.last_activity_at}>{dateTime(e.last_activity_at, locale)}</time>
      </p>
      {e.release_status !== "current" ? (
        <p className="mt-2 text-sm" data-testid="release-status">
          {t.release[e.release_status]}
        </p>
      ) : null}
      {!e.can_learn && e.status !== "completed" ? (
        <p className="mt-2 text-sm text-danger" data-testid="enrollment-blocked">
          {t.errors[e.access_reason] ?? t.dashboard.blocked}
        </p>
      ) : null}
      <div className="mt-4 flex flex-wrap gap-3">
        <Link
          href={`/${locale}/apprendre/formations/${e.id}`}
          className="inline-flex min-h-11 items-center rounded-md bg-primary px-5 font-semibold text-on-primary hover:bg-primary-hover focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
          data-testid="open-enrollment"
        >
          {e.status === "active" && e.progress.completed_lessons > 0 ? t.dashboard.resume : t.dashboard.open}
          <span className="sr-only"> — {e.program_title}</span>
        </Link>
      </div>
    </li>
  );
}

export default async function LearnerDashboard({ params }: { params: Promise<{ locale: string }> }) {
  const locale = await localeFrom(params);
  await signedInOrRedirect(locale, `/${locale}/apprendre`);
  const t = getLearningDictionary(locale);
  const base = getDictionary(locale);
  const crumbs = [{ label: base.crumbs.home, href: `/${locale}` }, { label: t.dashboard.title }];
  const res = await learning.enrollments(locale);
  const all = res.ok ? res.data : [];
  const inProgress = all.filter((e) => e.status === "active");
  const completed = all.filter((e) => e.status === "completed");
  const other = all.filter((e) => e.status !== "active" && e.status !== "completed");
  // Indicateur global : sommes des leçons renvoyées par l'API pour les formations actives (aucune estimation).
  const total = inProgress.reduce((n, e) => n + e.progress.total_lessons, 0);
  const done = inProgress.reduce((n, e) => n + e.progress.completed_lessons, 0);
  const latest = [...inProgress].sort((a, b) => b.last_activity_at.localeCompare(a.last_activity_at))[0];

  return (
    <div className="space-y-8">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="space-y-2">
        <h1 className="text-3xl font-bold">{t.dashboard.title}</h1>
        <p className="text-fg-muted">{t.dashboard.lead}</p>
      </header>
      {!res.ok ? <Notice tone="danger">{t.common.unavailable}</Notice> : null}
      {res.ok && all.length === 0 ? (
        <EmptyState title={t.dashboard.emptyTitle} testId="dashboard-empty">
          <p>{t.dashboard.emptyText}</p>
          <p className="mt-4">
            <Link href={`/${locale}/apprendre/catalogue`} className="font-semibold text-primary underline">
              {t.dashboard.catalog}
            </Link>
          </p>
        </EmptyState>
      ) : null}
      {all.length > 0 ? (
        <section
          aria-labelledby="global-titre"
          className="grid gap-4 rounded-lg border border-border bg-surface-raised p-5 sm:grid-cols-2"
        >
          <div>
            <h2 id="global-titre" className="text-lg font-semibold">
              {t.dashboard.overall}
            </h2>
            <ProgressMeter
              percent={total ? (done * 100) / total : 0}
              label={t.dashboard.overall}
              text={t.dashboard.overallValue(done, total)}
              testId="overall-progress"
            />
          </div>
          <div className="space-y-2">
            {latest ? (
              <>
                <p className="text-sm text-fg-muted">
                  {t.common.lastActivity} : {latest.program_title}
                </p>
                <Link
                  href={`/${locale}/apprendre/formations/${latest.id}`}
                  className="inline-flex min-h-11 items-center rounded-md bg-primary px-5 font-semibold text-on-primary hover:bg-primary-hover focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
                  data-testid="resume-latest"
                >
                  {t.dashboard.resume} — {latest.program_title}
                </Link>
              </>
            ) : null}
            <p>
              <Link
                href={`/${locale}/apprendre/catalogue`}
                className="font-semibold text-primary underline"
                data-testid="catalog-link"
              >
                {t.dashboard.catalog}
              </Link>
            </p>
          </div>
        </section>
      ) : null}
      {all.length > 0 ? (
        <>
          <section aria-labelledby="encours-titre" className="space-y-3">
            <h2 id="encours-titre" className="text-xl font-semibold">
              {t.dashboard.inProgress}
            </h2>
            {inProgress.length ? (
              <ul className="grid gap-4 md:grid-cols-2" data-testid="in-progress-list">
                {inProgress.map((e) => (
                  <EnrollmentCard key={e.id} e={e} locale={locale} t={t} />
                ))}
              </ul>
            ) : (
              <p className="text-fg-muted">{t.dashboard.noneInProgress}</p>
            )}
          </section>
          <section aria-labelledby="terminees-titre" className="space-y-3">
            <h2 id="terminees-titre" className="text-xl font-semibold">
              {t.dashboard.completed}
            </h2>
            {completed.length ? (
              <ul className="grid gap-4 md:grid-cols-2" data-testid="completed-list">
                {completed.map((e) => (
                  <EnrollmentCard key={e.id} e={e} locale={locale} t={t} />
                ))}
              </ul>
            ) : (
              <p className="text-fg-muted">{t.dashboard.noneCompleted}</p>
            )}
          </section>
          {other.length ? (
            <section aria-labelledby="autres-titre" className="space-y-3">
              <h2 id="autres-titre" className="text-xl font-semibold">
                {t.dashboard.other}
              </h2>
              <ul className="grid gap-4 md:grid-cols-2" data-testid="other-list">
                {other.map((e) => (
                  <EnrollmentCard key={e.id} e={e} locale={locale} t={t} />
                ))}
              </ul>
            </section>
          ) : null}
        </>
      ) : null}
      <p className="text-sm text-fg-muted" data-testid="progress-notice">
        {t.common.notice}
      </p>
    </div>
  );
}
