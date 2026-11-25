import { randomUUID } from "node:crypto";

import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { Notice } from "@/components/Notice";
import { LessonBlocks } from "@/components/learning/LessonBlocks";
import { LessonTracker } from "@/components/learning/LessonTracker";
import { ProgressMeter } from "@/components/learning/ProgressMeter";
import { LessonBadge } from "@/components/learning/StatusBadge";
import { MediaPlayer } from "@/components/media/MediaPlayer";
import { getDictionary } from "@/lib/i18n";
import { getLearningDictionary } from "@/lib/i18n-learning";
import { displayPercent, learning } from "@/lib/learning";
import { completeLessonAction } from "@/lib/learning-actions";
import { known, signedInOrRedirect } from "@/lib/learning-guard";
import { isUuid } from "@/lib/media";
import { localeFrom, single, type SearchParams } from "@/lib/route";

const NAV =
  "inline-flex min-h-11 items-center rounded-md border border-border-strong px-4 font-semibold hover:border-primary focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";

export default async function LessonPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; id: string; lessonId: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params);
  const { id, lessonId } = await params;
  if (!isUuid(id) || !isUuid(lessonId)) notFound();
  const path = `/${locale}/apprendre/formations/${id}/lecons/${lessonId}`;
  await signedInOrRedirect(locale, path);
  const t = getLearningDictionary(locale);
  const base = getDictionary(locale);
  const sp = await searchParams;
  const res = await learning.lesson(id, lessonId, locale);
  const program = `/${locale}/apprendre/formations/${id}`;
  if (!res.ok && res.status === 404 && res.code !== "lesson_not_in_release") notFound();
  if (!res.ok) {
    // Refus pédagogique (suspension, révocation, retrait d'édition, prérequis…) : message clair, aucun contenu.
    return (
      <div className="space-y-6">
        <Breadcrumbs
          items={[
            { label: base.crumbs.home, href: `/${locale}` },
            { label: t.dashboard.title, href: `/${locale}/apprendre` },
            { label: t.lesson.back, href: program },
          ]}
          label={base.a11y.breadcrumb}
        />
        <div data-testid="lesson-denied" data-code={res.code ?? res.status}>
          <Notice tone="danger">
            {(res.code && t.errors[res.code]) || (res.status >= 500 ? t.common.unavailable : t.errors.forbidden)}
          </Notice>
        </div>
        <Link href={program} className={NAV}>
          {t.lesson.back}
        </Link>
      </div>
    );
  }
  const l = res.data;
  const state = known(single(sp.etat), t.states);
  const error = known(single(sp.erreur), t.errors);
  const percent = displayPercent(l.program_progress);
  return (
    <article className="space-y-8" data-testid="lesson" data-lesson-version={l.lesson_version_id}>
      <Breadcrumbs
        items={[
          { label: base.crumbs.home, href: `/${locale}` },
          { label: t.dashboard.title, href: `/${locale}/apprendre` },
          { label: l.module_title, href: program },
          { label: l.title },
        ]}
        label={base.a11y.breadcrumb}
      />
      <LessonTracker
        enrollment={l.enrollment_id}
        lessonVersion={l.lesson_version_id}
        readOnly={l.read_only}
        resumeBlock={l.status === "completed" ? null : l.last_block_id}
      />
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
      <header className="space-y-2">
        <p className="text-sm text-fg-muted">{l.module_title}</p>
        <div className="flex flex-wrap items-center gap-3">
          <h1 className="text-3xl font-bold" lang={l.locale}>
            {l.title}
          </h1>
          <LessonBadge status={l.status} t={t} />
        </div>
        <p className="text-sm text-fg-muted">{t.common.minutes(l.estimated_minutes)}</p>
        <ProgressMeter
          percent={percent}
          label={t.dashboard.overall}
          text={`${t.common.progress(percent)} · ${t.common.lessons(l.program_progress.completed_lessons, l.program_progress.total_lessons)}`}
          testId="lesson-program-progress"
          size="sm"
        />
      </header>
      {l.read_only ? <Notice>{t.lesson.readOnly}</Notice> : null}
      {l.objectives.length ? (
        <section aria-labelledby="objectifs-titre" className="rounded-lg border border-border bg-surface p-5">
          <h2 id="objectifs-titre" className="text-lg font-semibold">
            {t.lesson.objectives}
          </h2>
          <ul className="mt-2 list-disc pl-6">
            {l.objectives.map((o, i) => (
              <li key={i}>{o}</li>
            ))}
          </ul>
        </section>
      ) : null}
      <div lang={l.locale}>
        <LessonBlocks blocks={l.blocks} t={t} resumeBlock={l.status === "completed" ? null : l.last_block_id} />
      </div>
      {l.media.length ? (
        <section aria-labelledby="ressources-titre" className="space-y-4" data-testid="lesson-media">
          <h2 id="ressources-titre" className="text-xl font-semibold">
            {t.lesson.resources}
          </h2>
          {l.media.map((m) => (
            <div key={m.media_id} data-testid="lesson-media-item" data-kind={m.kind}>
              <MediaPlayer
                media={{
                  id: m.media_id,
                  kind: m.kind,
                  mime_type: m.mime_type,
                  display_name: m.display_name,
                  alt_text: m.alt_text ? { [locale]: m.alt_text } : null,
                }}
                source={{ mode: "learner", release: l.release_id, lessonVersion: l.lesson_version_id }}
                captions={
                  m.captions_id
                    ? [{ id: m.captions_id, srclang: l.locale, label: t.catalog.locales[l.locale] ?? l.locale }]
                    : []
                }
                locale={locale}
              />
            </div>
          ))}
        </section>
      ) : null}
      {!l.read_only && l.status !== "completed" ? (
        <form action={completeLessonAction} className="rounded-lg border border-border bg-surface-raised p-5">
          <input type="hidden" name="locale" value={locale} />
          <input type="hidden" name="enrollment" value={l.enrollment_id} />
          <input type="hidden" name="lesson" value={l.lesson_id} />
          <input type="hidden" name="version" value={l.lesson_version_id} />
          <input type="hidden" name="event" value={randomUUID()} />
          <button
            type="submit"
            data-testid="complete-lesson"
            className="inline-flex min-h-11 items-center rounded-md bg-primary px-5 font-semibold text-on-primary hover:bg-primary-hover focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
          >
            {t.lesson.complete}
          </button>
          <p className="mt-2 text-sm text-fg-muted">{l.notice}</p>
        </form>
      ) : l.status === "completed" ? (
        <p className="font-semibold text-success" data-testid="lesson-completed">
          <span aria-hidden="true">✓ </span>
          {t.lesson.completed}
        </p>
      ) : null}
      <nav aria-label={t.lesson.back} className="flex flex-wrap justify-between gap-3 border-t border-border pt-6">
        {l.previous ? (
          <Link href={`${program}/lecons/${l.previous.lesson_id}`} className={NAV} data-testid="lesson-previous">
            ← {t.lesson.previous}
            <span className="sr-only"> : {l.previous.title}</span>
          </Link>
        ) : (
          <Link href={program} className={NAV}>
            {t.lesson.back}
          </Link>
        )}
        {l.next ? (
          l.next.locked ? (
            <span className="inline-flex min-h-11 items-center text-fg-muted" data-testid="lesson-next-locked">
              🔒 {t.lesson.lockedNext}
            </span>
          ) : (
            <Link href={`${program}/lecons/${l.next.lesson_id}`} className={NAV} data-testid="lesson-next">
              {t.lesson.next} →<span className="sr-only"> : {l.next.title}</span>
            </Link>
          )
        ) : (
          <Link href={program} className={NAV}>
            {t.lesson.back}
          </Link>
        )}
      </nav>
    </article>
  );
}
