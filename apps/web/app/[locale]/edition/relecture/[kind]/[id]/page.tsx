import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { FormCard, FormStatus, SubmitButton } from "@/components/Form";
import { Notice } from "@/components/Notice";
import {
  CONTROL,
  DecisionHistory,
  DemoBanner,
  EditorialStatus,
  LoadError,
  LINK_BUTTON,
  MetaList,
  TEXTAREA,
  VerificationBadge,
  dateFormatter,
} from "@/components/edition/EditorialUi";
import { LifecycleActions } from "@/components/edition/LifecycleActions";
import { LessonBlocks } from "@/components/learning/LessonBlocks";
import { ReauthCard } from "@/components/media/ReauthCard";
import { StateBadge } from "@/components/media/StateBadge";
import { edition } from "@/lib/edition";
import { decideAction, submitForReviewAction } from "@/lib/editorial-actions";
import {
  editorial,
  failedLoad,
  isFrozen,
  isReviewKind,
  isUuid,
  mayCreate,
  mayReview,
  type LessonVersionFull,
  type ModuleVersionFull,
  type ReleaseFull,
  type ReviewKind,
} from "@/lib/editorial";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { getLearningDictionary } from "@/lib/i18n-learning";
import { getMediaDictionary } from "@/lib/i18n-media";
import type { Block } from "@/lib/learning";
import { localeFrom, statusParams, type SearchParams } from "@/lib/route";

type Loaded =
  | { kind: "lesson-versions"; v: LessonVersionFull }
  | { kind: "module-versions"; v: ModuleVersionFull }
  | { kind: "releases"; v: ReleaseFull };

async function load(kind: ReviewKind, id: string, locale: "fr" | "en"): Promise<Loaded | { failed: number }> {
  if (kind === "lesson-versions") {
    const r = await editorial.lessonVersion(id, locale);
    return r.ok ? { kind, v: r.data } : { failed: r.status };
  }
  if (kind === "module-versions") {
    const r = await editorial.moduleVersion(id, locale);
    return r.ok ? { kind, v: r.data } : { failed: r.status };
  }
  const r = await editorial.release(id, locale);
  return r.ok ? { kind, v: r.data } : { failed: r.status };
}

/** Autres versions du même élément (pour la comparaison). */
async function siblings(item: Loaded, locale: "fr" | "en"): Promise<{ id: string; label: string }[]> {
  if (item.kind === "lesson-versions") {
    const r = await editorial.lesson(item.v.lesson_id, locale);
    return r.ok
      ? r.data.versions
          .filter((x) => x.id !== item.v.id)
          .map((x) => ({ id: x.id, label: `v${x.version_no} (${x.locale}) — ${x.status}` }))
      : [];
  }
  if (item.kind === "module-versions") {
    const r = await editorial.module(item.v.module_id, locale);
    return r.ok
      ? r.data.versions
          .filter((x) => x.id !== item.v.id)
          .map((x) => ({ id: x.id, label: `v${x.version_no} — ${x.status}` }))
      : [];
  }
  const r = await editorial.releases(item.v.program_id, locale);
  return r.ok
    ? r.data.filter((x) => x.id !== item.v.id).map((x) => ({ id: x.id, label: `#${x.release_no} — ${x.status}` }))
    : [];
}

export default async function ReviewVersion({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; kind: string; id: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params.then((p) => ({ locale: p.locale })));
  const { kind, id } = await params;
  if (!isReviewKind(kind) || !isUuid(id)) notFound();
  const path = `/${locale}/edition/relecture/${kind}/${id}`;
  const { me, allowed } = await editorOrRedirect(locale, path);
  const t = getEditionDictionary(locale);
  const base = getDictionary(locale);
  const tm = getMediaDictionary(locale);
  const { status, error } = statusParams(await searchParams);
  if (!allowed) return <Notice tone="warning">{t.forbiddenPage}</Notice>;
  const item = await load(kind, id, locale);
  // Hors portée ou inexistant : même réponse (existence non révélée) ; limitation de débit ou panne : message.
  if ("failed" in item) return <LoadError code={failedLoad(item.failed, locale, path)} t={t} />;
  const v = item.v;
  const [history, others, media] = await Promise.all([
    editorial.decisions(kind, id, locale),
    siblings(item, locale),
    item.kind === "lesson-versions" ? edition.versionMedia(id, locale) : Promise.resolve(null),
  ]);
  const fmt = dateFormatter(locale, true);
  const day = dateFormatter(locale);
  const title =
    item.kind === "lesson-versions"
      ? item.v.title
      : item.kind === "module-versions"
        ? `${item.v.module_code} — v${item.v.version_no}`
        : t.release.title(item.v.program_code, item.v.release_no);
  const isAuthor = v.author_id === me.id;
  const canDecide = v.status === "medical_review" && mayReview(me) && !isAuthor;
  const canSubmit = v.status === "draft" && mayCreate(me);
  const needsReauth = (canDecide || canSubmit) && !me.sensitive_fresh;
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: t.queue.title, href: `/${locale}/edition/relecture` },
    { label: title },
  ];
  const tomorrow = new Date(Date.now() + 86400000).toISOString().slice(0, 10);
  const maxDue = new Date(Date.now() + 3 * 365 * 86400000).toISOString().slice(0, 10);
  const defaultDue = new Date(Date.now() + 365 * 86400000).toISOString().slice(0, 10);
  const moduleCode = (moduleId: string) =>
    item.kind === "releases"
      ? (item.v.modules.find((m) => m.module_id === moduleId)?.module_code ?? moduleId)
      : moduleId;

  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="space-y-3">
        <p className="text-sm font-semibold uppercase tracking-wide text-fg-muted">{t.kinds[kind]}</p>
        <h1 className="text-3xl font-bold break-words" data-testid="version-title">
          {title}
        </h1>
        <EditorialStatus status={v.status} t={t} />
      </header>
      <DemoBanner t={t} />
      <FormStatus status={status} error={error} messages={t.messages} errors={t.errors} />
      {isFrozen(v.status) ? (
        <div data-testid="frozen-notice">
          <Notice>{t.frozen}</Notice>
        </div>
      ) : null}

      <section aria-labelledby="meta-titre" className="rounded-lg border border-border bg-surface p-5">
        <h2 id="meta-titre" className="mb-2 text-xl font-semibold">
          {t.version.meta}
        </h2>
        <MetaList
          rows={[
            [t.version.status, t.statuses[v.status] ?? v.status],
            ...(item.kind === "lesson-versions"
              ? ([
                  [t.version.versionNo, `v${item.v.version_no}`],
                  [t.version.locale, item.v.locale],
                  [t.version.nextReview, item.v.next_review_due ? day(item.v.next_review_due) : "—"],
                ] as [string, string][])
              : item.kind === "module-versions"
                ? ([[t.version.versionNo, `v${item.v.version_no}`]] as [string, string][])
                : []),
            [t.version.submitted, v.submitted_at ? fmt(v.submitted_at) : "—"],
            [t.version.reviewed, v.reviewed_at ? fmt(v.reviewed_at) : "—"],
            [t.version.summary, v.change_summary ?? "—"],
            [t.version.fingerprint, v.content_sha256 ? <code key="sha">{v.content_sha256.slice(0, 16)}…</code> : "—"],
          ]}
        />
      </section>

      {item.kind === "lesson-versions" ? (
        <>
          <section aria-labelledby="contenu-titre" className="space-y-3">
            <h2 id="contenu-titre" className="text-xl font-semibold">
              {t.version.content}
            </h2>
            {item.v.body?.blocks?.length ? (
              <div className="rounded-lg border border-border bg-bg p-5">
                <LessonBlocks blocks={item.v.body.blocks as Block[]} t={getLearningDictionary(locale)} />
              </div>
            ) : (
              <p className="text-fg-muted">{t.version.emptyContent}</p>
            )}
          </section>
          <section aria-labelledby="sources-titre" className="space-y-3">
            <h2 id="sources-titre" className="text-xl font-semibold">
              {t.version.sources}
            </h2>
            {item.v.sources.length === 0 ? (
              <p className="text-fg-muted">{t.version.noSources}</p>
            ) : (
              <ul className="space-y-2" data-testid="cited-sources">
                {item.v.sources.map((s) => (
                  <li key={s.reference_id} className="flex flex-wrap items-center gap-2">
                    <Link
                      href={`/${locale}/edition/sources/${s.reference_id}`}
                      className="font-medium text-primary underline-offset-4 hover:underline"
                    >
                      {s.title}
                    </Link>
                    {s.locator ? <span className="text-fg-muted">— {s.locator}</span> : null}
                    <VerificationBadge
                      verified={s.verified && s.status === "active"}
                      label={
                        s.status !== "active"
                          ? t.version.sourceInactive
                          : s.verified && s.last_verified_at
                            ? t.version.verified(day(s.last_verified_at))
                            : t.version.unverified
                      }
                    />
                  </li>
                ))}
              </ul>
            )}
          </section>
          <section aria-labelledby="medias-titre" className="space-y-3">
            <h2 id="medias-titre" className="text-xl font-semibold">
              {t.version.media}
            </h2>
            {media && media.ok && media.data.items.length ? (
              <ul className="space-y-2" data-testid="version-media">
                {media.data.items.map((m) => (
                  <li key={m.media_id} className="flex flex-wrap items-center gap-2">
                    <Link
                      href={`/${locale}/edition/medias/${m.media_id}`}
                      className="font-medium text-primary underline-offset-4 hover:underline"
                    >
                      {m.display_name}
                    </Link>
                    <StateBadge state={m.state} t={tm} />
                  </li>
                ))}
              </ul>
            ) : (
              <p className="text-fg-muted">{t.version.noMedia}</p>
            )}
          </section>
        </>
      ) : null}

      {item.kind === "module-versions" ? (
        <section aria-labelledby="lecons-titre" className="space-y-3">
          <h2 id="lecons-titre" className="text-xl font-semibold">
            {t.version.lessons}
          </h2>
          <ol className="space-y-2" data-testid="module-version-lessons">
            {item.v.lessons.map((l) => (
              <li key={l.lesson_id} className="rounded-md border border-border p-3">
                <p className="font-medium">
                  {l.position + 1}. {l.lesson_code} — {l.required ? t.version.required : t.version.optional}
                </p>
                <p className="text-sm text-fg-muted">
                  {t.version.lessonVersions} :{" "}
                  {Object.entries(l.versions).map(([loc, lv], i) => (
                    <span key={lv}>
                      {i ? ", " : ""}
                      <Link
                        href={`/${locale}/edition/relecture/lesson-versions/${lv}`}
                        className="text-primary underline-offset-4 hover:underline"
                      >
                        {loc}
                      </Link>
                    </span>
                  ))}
                </p>
              </li>
            ))}
          </ol>
        </section>
      ) : null}

      {item.kind === "releases" ? (
        <section aria-labelledby="modules-titre" className="space-y-3">
          <h2 id="modules-titre" className="text-xl font-semibold">
            {t.version.modules}
          </h2>
          <ol className="space-y-2" data-testid="release-modules">
            {item.v.modules.map((m) => (
              <li
                key={m.module_version_id}
                className="flex flex-wrap items-center gap-2 rounded-md border border-border p-3"
              >
                <Link
                  href={`/${locale}/edition/relecture/module-versions/${m.module_version_id}`}
                  className="font-medium text-primary underline-offset-4 hover:underline"
                >
                  {m.module_code} — v{m.version_no}
                </Link>
                <EditorialStatus status={m.status} t={t} />
                <span className="text-sm text-fg-muted">{m.required ? t.version.required : t.version.optional}</span>
              </li>
            ))}
          </ol>
          <h3 className="text-lg font-semibold">{t.version.prerequisites}</h3>
          {item.v.prerequisites.length ? (
            <ul className="list-disc pl-6">
              {item.v.prerequisites.map((p) => (
                <li key={`${p.module_id}>${p.requires}`}>
                  {t.version.requires(moduleCode(p.module_id), moduleCode(p.requires))}
                </li>
              ))}
            </ul>
          ) : (
            <p className="text-fg-muted">{t.version.noPrerequisites}</p>
          )}
          <Link href={`/${locale}/edition/editions/${id}`} className={LINK_BUTTON} data-testid="open-release">
            {t.version.openRelease}
          </Link>
        </section>
      ) : null}

      {others.length ? (
        <form
          method="get"
          action={`${path}/comparer`}
          className="flex flex-wrap items-end gap-3"
          data-testid="compare-form"
        >
          <div className="space-y-1">
            <label htmlFor="avec" className="block font-semibold">
              {t.version.compare}
            </label>
            <select id="avec" name="avec" className={CONTROL}>
              {others.map((o) => (
                <option key={o.id} value={o.id}>
                  {o.label}
                </option>
              ))}
            </select>
          </div>
          <button type="submit" className={LINK_BUTTON}>
            {t.version.compareSubmit}
          </button>
        </form>
      ) : null}

      <section aria-labelledby="historique-titre" className="space-y-3">
        <h2 id="historique-titre" className="text-xl font-semibold">
          {t.version.history}
        </h2>
        <DecisionHistory decisions={history.ok ? history.data : []} t={t} format={fmt} meId={me.id} />
      </section>

      {needsReauth ? <ReauthCard locale={locale} returnTo={path} t={tm} /> : null}

      <LifecycleActions
        kind={kind}
        id={id}
        status={v.status}
        me={me}
        locale={locale}
        path={path}
        t={t}
        resetKey={`${status ?? ""}:${error ?? ""}`}
        reauthShown={needsReauth}
      />

      {v.status === "medical_review" ? (
        canDecide ? (
          <FormCard title={t.decision.title}>
            <form action={decideAction} className="space-y-4" data-testid="decision-form">
              <p className="text-fg-muted">{t.decision.lead}</p>
              <input type="hidden" name="locale" value={locale} />
              <input type="hidden" name="retour" value={path} />
              <input type="hidden" name="kind" value={kind} />
              <input type="hidden" name="id" value={id} />
              <fieldset className="space-y-3">
                <legend className="font-semibold">{t.decision.title}</legend>
                <div className="flex items-start gap-3">
                  <input
                    id="d-approve"
                    type="radio"
                    name="decision"
                    value="approve"
                    required
                    className="mt-1 h-5 w-5"
                  />
                  <label htmlFor="d-approve">{t.decision.approve}</label>
                </div>
                {kind === "lesson-versions" ? (
                  <div className="space-y-1 pl-8">
                    <label htmlFor="d-due" className="block">
                      {t.decision.due}
                    </label>
                    <input
                      id="d-due"
                      name="due"
                      type="date"
                      min={tomorrow}
                      max={maxDue}
                      defaultValue={defaultDue}
                      className={CONTROL}
                    />
                  </div>
                ) : null}
                <div className="flex items-start gap-3">
                  <input id="d-changes" type="radio" name="decision" value="request-changes" className="mt-1 h-5 w-5" />
                  <label htmlFor="d-changes">{t.decision.requestChanges}</label>
                </div>
                <div className="space-y-1 pl-8">
                  <label htmlFor="d-comment" className="block">
                    {t.decision.comment}
                  </label>
                  <textarea id="d-comment" name="comment" maxLength={4000} className={TEXTAREA} />
                </div>
              </fieldset>
              <SubmitButton testId="decision-submit">{t.decision.submit}</SubmitButton>
            </form>
          </FormCard>
        ) : (
          <div data-testid="decision-unavailable">
            <Notice tone="warning">{isAuthor ? t.decision.selfReview : t.decision.notReviewer}</Notice>
          </div>
        )
      ) : null}

      {canSubmit ? (
        <FormCard title={t.decision.submitForReview}>
          <form action={submitForReviewAction} className="space-y-3" data-testid="submit-form">
            <p className="text-fg-muted">{t.decision.submitLead}</p>
            <input type="hidden" name="locale" value={locale} />
            <input type="hidden" name="retour" value={path} />
            <input type="hidden" name="kind" value={kind} />
            <input type="hidden" name="id" value={id} />
            <SubmitButton variant="secondary" testId="submit-review">
              {t.decision.submitForReview}
            </SubmitButton>
          </form>
        </FormCard>
      ) : null}
    </div>
  );
}
