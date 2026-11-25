import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { Notice } from "@/components/Notice";
import { ProgressMeter } from "@/components/learning/ProgressMeter";
import { EnrollmentBadge, LessonBadge } from "@/components/learning/StatusBadge";
import { getDictionary } from "@/lib/i18n";
import { getLearningDictionary } from "@/lib/i18n-learning";
import { displayPercent, learning } from "@/lib/learning";
import { known, signedInOrRedirect } from "@/lib/learning-guard";
import { isUuid } from "@/lib/media";
import { localeFrom, single, type SearchParams } from "@/lib/route";

const BUTTON =
  "inline-flex min-h-11 items-center rounded-md bg-primary px-5 font-semibold text-on-primary hover:bg-primary-hover focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";

export default async function ProgramPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; id: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params);
  const { id } = await params;
  if (!isUuid(id)) notFound();
  await signedInOrRedirect(locale, `/${locale}/apprendre/formations/${id}`);
  const t = getLearningDictionary(locale);
  const base = getDictionary(locale);
  const res = await learning.enrollment(id, locale);
  if (!res.ok && res.status === 404) notFound();
  const sp = await searchParams;
  const state = known(single(sp.etat), t.states);
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.dashboard.title, href: `/${locale}/apprendre` },
    { label: res.ok ? res.data.program_title : t.common.loading },
  ];
  if (!res.ok) {
    return (
      <div className="space-y-6">
        <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
        <Notice tone="danger">{t.common.unavailable}</Notice>
      </div>
    );
  }
  const e = res.data;
  const percent = displayPercent(e.progress);
  return (
    <div className="space-y-8">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      {state ? (
        <div data-testid="form-status" role="status">
          <Notice>{state}</Notice>
        </div>
      ) : null}
      <header className="space-y-3">
        <div className="flex flex-wrap items-center gap-3">
          <h1 className="text-3xl font-bold">{e.program_title}</h1>
          <EnrollmentBadge status={e.status} t={t} />
        </div>
        <p className="text-fg-muted" data-testid="program-edition">
          {t.common.release(e.release_no)} · {t.release[e.release_status]} · {e.profession_title} ·{" "}
          {e.jurisdiction_code}
        </p>
        <p className="text-sm text-fg-muted">
          {t.program.origin[e.origin]}
          {e.organization_name ? ` — ${e.organization_name}` : ""}
        </p>
        {e.program_summary ? <p className="max-w-prose">{e.program_summary}</p> : null}
        {e.newer_release_available ? <Notice>{t.release.newer}</Notice> : null}
      </header>
      {!e.can_learn ? (
        <div data-testid="access-blocked">
          <Notice tone="danger" title={t.program.blocked}>
            {t.errors[e.access_reason] ?? t.dashboard.blocked}
          </Notice>
        </div>
      ) : null}
      <section
        aria-labelledby="progression-titre"
        className="grid gap-4 rounded-lg border border-border bg-surface-raised p-5 sm:grid-cols-2"
      >
        <div>
          <h2 id="progression-titre" className="text-lg font-semibold">
            {t.dashboard.overall}
          </h2>
          <ProgressMeter
            percent={percent}
            label={t.dashboard.overall}
            text={`${t.common.progress(percent)} · ${t.common.lessons(e.progress.completed_lessons, e.progress.total_lessons)}`}
            testId="program-progress"
          />
        </div>
        <div className="flex flex-col items-start gap-2">
          {e.resume ? (
            <>
              <p className="text-sm text-fg-muted">
                {t.program.next} : {e.resume.title}
              </p>
              <Link
                href={`/${locale}/apprendre/formations/${e.id}/lecons/${e.resume.lesson_id}`}
                className={BUTTON}
                data-testid="resume-program"
              >
                {e.progress.completed_lessons > 0 || e.last_lesson_id ? t.program.resume : t.program.start}
              </Link>
            </>
          ) : e.status === "completed" ? (
            <p data-testid="program-done">{t.program.done}</p>
          ) : null}
        </div>
      </section>
      <section aria-labelledby="modules-titre" className="space-y-4">
        <h2 id="modules-titre" className="text-xl font-semibold">
          {t.program.modules}
        </h2>
        <ol className="space-y-4" data-testid="module-list">
          {e.modules.map((m) => (
            <li
              key={m.module_id}
              className="rounded-lg border border-border bg-surface p-5"
              data-testid="module"
              data-locked={m.locked}
            >
              <div className="flex flex-wrap items-start justify-between gap-2">
                <h3 className="text-lg font-semibold">
                  {m.position + 1}. {m.title}
                </h3>
                <div className="flex flex-wrap gap-2 text-sm">
                  <span className="rounded-full border border-border-strong px-3 py-1">
                    {m.required ? t.program.required : t.program.optional}
                  </span>
                  <LessonBadge status={m.status} t={t} />
                </div>
              </div>
              {m.summary ? <p className="mt-1 text-fg-muted">{m.summary}</p> : null}
              {m.prerequisites.length ? (
                <p className="mt-1 text-sm">{t.program.prerequisites(m.prerequisites.join(", "))}</p>
              ) : null}
              {m.locked ? (
                <p className="mt-2 text-sm font-semibold text-warning" data-testid="module-locked">
                  <span aria-hidden="true">🔒 </span>
                  {t.program.locked}
                </p>
              ) : null}
              {m.objectives.length ? (
                <div className="mt-3">
                  <p className="font-semibold">{t.program.objectives}</p>
                  <ul className="list-disc pl-6">
                    {m.objectives.map((o, i) => (
                      <li key={i}>{o}</li>
                    ))}
                  </ul>
                </div>
              ) : null}
              <div className="mt-3">
                <ProgressMeter
                  percent={displayPercent(m.progress)}
                  label={t.program.progressOf(m.title)}
                  text={t.common.lessons(m.progress.completed_lessons, m.progress.total_lessons)}
                  size="sm"
                />
              </div>
              <ol
                aria-label={t.program.lessonsOf(m.title)}
                className="mt-3 divide-y divide-border rounded-md border border-border"
              >
                {m.lessons.map((l) => (
                  <li key={l.lesson_id} className="flex flex-wrap items-center justify-between gap-2 px-4 py-2">
                    {m.locked || !e.can_learn ? (
                      <span className="text-fg-muted">{l.title}</span>
                    ) : (
                      <Link
                        href={`/${locale}/apprendre/formations/${e.id}/lecons/${l.lesson_id}`}
                        className="inline-flex min-h-11 items-center font-medium text-primary underline underline-offset-2"
                        data-testid="lesson-link"
                      >
                        {l.title}
                      </Link>
                    )}
                    <span className="flex items-center gap-2 text-sm text-fg-muted">
                      {t.common.minutes(l.estimated_minutes)}
                      <LessonBadge status={l.status} t={t} />
                    </span>
                  </li>
                ))}
              </ol>
            </li>
          ))}
        </ol>
      </section>
      <p className="text-sm text-fg-muted" data-testid="progress-notice">
        {t.common.notice}
      </p>
    </div>
  );
}
