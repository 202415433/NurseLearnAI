import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { FormCard, FormStatus } from "@/components/Form";
import { Notice } from "@/components/Notice";
import {
  DecisionHistory,
  DemoBanner,
  EditorialStatus,
  LINK_BUTTON,
  LoadError,
  MetaList,
  dateFormatter,
} from "@/components/edition/EditorialUi";
import { LifecycleActions } from "@/components/edition/LifecycleActions";
import { ModuleVersionEditor, jurisdictionLabel } from "@/components/edition/ModuleVersionEditor";
import { PendingSubmit } from "@/components/edition/PendingSubmit";
import { ReauthCard } from "@/components/media/ReauthCard";
import { submitForReviewAction } from "@/lib/editorial-actions";
import {
  editorial,
  failedLoad,
  isUuid,
  jurisdictionMix,
  mayCreate,
  pickText,
  shortRef,
  type LessonWithVersions,
} from "@/lib/editorial";
import { readProposal } from "@/lib/editorial-pending";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { getMediaDictionary } from "@/lib/i18n-media";
import { localeFrom, statusParams, type SearchParams } from "@/lib/route";

// Version de module (2.2.6-b, B1) : consultation, composition d'un brouillon (If-Match), soumission,
// archivage ou abandon motivé (B2), historique. Une version d'un AUTRE module que celui de l'adresse
// est introuvable (aucune fuite). Une version figée est en lecture seule.
export default async function ModuleVersionPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; id: string; vid: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params.then((p) => ({ locale: p.locale })));
  const { id, vid } = await params;
  if (!isUuid(id) || !isUuid(vid)) notFound();
  const path = `/${locale}/edition/modules/${id}/versions/${vid}`;
  const { me, allowed } = await editorOrRedirect(locale, path);
  const t = getEditionDictionary(locale);
  const tv = t.moduleVersions;
  const base = getDictionary(locale);
  const query = await searchParams;
  const { status, error } = statusParams(query);
  if (!allowed) return <Notice tone="warning">{t.forbiddenPage}</Notice>;
  const [got, mod] = await Promise.all([editorial.moduleVersion(vid, locale), editorial.module(id, locale)]);
  if (!got.ok) return <LoadError code={failedLoad(got.status, locale, path)} t={t} />;
  if (!mod.ok) return <LoadError code={failedLoad(mod.status, locale, path)} t={t} />;
  const v = got.data;
  if (v.module_id !== id) notFound();
  const [details, history, proposal] = await Promise.all([
    Promise.all(mod.data.lessons.map((l) => editorial.lesson(l.id, locale))),
    editorial.decisions("module-versions", vid, locale),
    readProposal(vid),
  ]);
  const lessonMap = new Map<string, LessonWithVersions>();
  for (const d of details) if (d.ok) lessonMap.set(d.data.id, d.data);
  const versionInfo = new Map(
    [...lessonMap.values()].flatMap((l) => l.versions.map((x) => [x.id, { ...x, code: l.code }] as const)),
  );
  const codeOf = (lessonId: string) => lessonMap.get(lessonId)?.code ?? shortRef(lessonId);
  const mix = jurisdictionMix(
    v.lessons.flatMap((l) => Object.values(l.versions).map((x) => versionInfo.get(x)?.jurisdiction_id)),
  );
  const editable = v.status === "draft" && mayCreate(me);
  const fmt = dateFormatter(locale, true);
  const moduleTitle = pickText(mod.data.title, locale) || mod.data.code;
  const title = tv.pageTitle(v.module_code, v.version_no);
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: moduleTitle, href: `/${locale}/edition/modules/${id}` },
    { label: title },
  ];

  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="space-y-3">
        <h1 className="text-3xl font-bold break-words" data-testid="module-version-title">
          {title}
        </h1>
        <div className="flex flex-wrap items-center gap-3">
          <EditorialStatus status={v.status} t={t} />
          <Link
            href={`/${locale}/edition/relecture/module-versions/${vid}`}
            className="inline-flex min-h-11 items-center text-primary underline-offset-4 hover:underline"
            data-testid="open-review"
          >
            {tv.history}
          </Link>
        </div>
      </header>
      <DemoBanner t={t} />
      <FormStatus status={status} error={error} messages={t.messages} errors={t.errors} />

      {error === "stale" ? (
        <div data-testid="conflict-notice">
          <Notice tone="warning" title={tv.conflictTitle}>
            <p>{tv.conflictLead}</p>
            <Link href={path} className={`${LINK_BUTTON} mt-3`} data-testid="conflict-reload">
              {tv.reload}
            </Link>
          </Notice>
        </div>
      ) : null}
      {proposal && proposal.lessons.length ? (
        <section
          aria-labelledby="proposition-titre"
          className="space-y-2 rounded-lg border border-border bg-surface p-5"
          data-testid="kept-proposal"
        >
          <h2 id="proposition-titre" className="text-lg font-semibold">
            {tv.proposal}
          </h2>
          <ol className="space-y-1">
            {[...proposal.lessons]
              .sort((a, b) => a.position - b.position)
              .map((l) => (
                <li key={l.lesson_id}>
                  {tv.proposalLine(codeOf(l.lesson_id), l.position, l.required)} — FR v
                  {versionInfo.get(l.fr)?.version_no ?? "?"}
                  {l.en ? ` · EN v${versionInfo.get(l.en)?.version_no ?? "?"}` : ""}
                </li>
              ))}
          </ol>
          {proposal.summary ? <p className="text-fg-muted">{proposal.summary}</p> : null}
        </section>
      ) : null}

      {v.status !== "draft" ? (
        <div data-testid="frozen-notice">
          <Notice>{tv.readOnly}</Notice>
        </div>
      ) : null}

      {mix.length > 1 ? (
        <div data-testid="jurisdiction-warning">
          <Notice tone="warning" title={tv.mixedTitle}>
            <p>{tv.mixedLead}</p>
            <ul className="mt-2 list-disc pl-6">
              {mix.map((j) => (
                <li key={j}>{jurisdictionLabel(j, t)}</li>
              ))}
            </ul>
          </Notice>
        </div>
      ) : null}

      <section aria-labelledby="meta-titre" className="rounded-lg border border-border bg-surface p-5">
        <h2 id="meta-titre" className="mb-2 text-xl font-semibold">
          {t.version.meta}
        </h2>
        <MetaList
          rows={[
            [t.version.status, t.statuses[v.status] ?? v.status],
            [t.version.versionNo, `v${v.version_no}`],
            [tv.author, v.author_id ? (v.author_id === me.id ? tv.you : tv.other(shortRef(v.author_id))) : "—"],
            [t.version.submitted, v.submitted_at ? fmt(v.submitted_at) : "—"],
            [t.version.reviewed, v.reviewed_at ? fmt(v.reviewed_at) : "—"],
            [tv.archivedOn, v.archived_at ? fmt(v.archived_at) : "—"],
            [t.version.summary, v.change_summary ?? "—"],
            [t.version.fingerprint, v.content_sha256 ? <code key="sha">{v.content_sha256.slice(0, 16)}…</code> : "—"],
          ]}
        />
      </section>

      {editable && !me.sensitive_fresh ? (
        <ReauthCard locale={locale} returnTo={path} t={getMediaDictionary(locale)} />
      ) : null}

      {editable ? (
        <FormCard title={tv.composition}>
          <ModuleVersionEditor
            locale={locale}
            path={path}
            versionId={vid}
            etag={got.etag ?? ""}
            summary={v.change_summary}
            moduleLessons={mod.data.lessons}
            details={lessonMap}
            current={v.lessons}
            t={t}
          />
        </FormCard>
      ) : (
        <section aria-labelledby="composition-titre" className="space-y-3">
          <h2 id="composition-titre" className="text-xl font-semibold">
            {tv.composition}
          </h2>
          {v.lessons.length ? (
            <ol className="space-y-2" data-testid="composition-readonly">
              {[...v.lessons]
                .sort((a, b) => a.position - b.position)
                .map((l) => (
                  <li key={l.lesson_id} className="rounded-md border border-border p-3">
                    <p className="font-medium">
                      {l.position + 1}. {l.lesson_code} — {l.required ? t.version.required : t.version.optional}
                    </p>
                    <ul className="text-sm text-fg-muted">
                      {Object.entries(l.versions).map(([loc, lv]) => {
                        const info = versionInfo.get(lv);
                        return (
                          <li key={lv}>
                            <Link
                              href={`/${locale}/edition/relecture/lesson-versions/${lv}`}
                              className="text-primary underline underline-offset-4"
                            >
                              {loc.toUpperCase()} v{info?.version_no ?? "?"}
                            </Link>{" "}
                            — {tv.jurisdiction} : {info ? jurisdictionLabel(info.jurisdiction_id, t) : "—"}
                          </li>
                        );
                      })}
                    </ul>
                  </li>
                ))}
            </ol>
          ) : (
            <p className="text-fg-muted" data-testid="composition-empty">
              {tv.lessonsEmpty}
            </p>
          )}
        </section>
      )}

      {editable && v.lessons.length > 0 ? (
        <FormCard title={tv.submit}>
          <p className="mb-4 text-fg-muted">{tv.submitLead}</p>
          <form action={submitForReviewAction} data-testid="submit-module-version">
            <input type="hidden" name="locale" value={locale} />
            <input type="hidden" name="retour" value={path} />
            <input type="hidden" name="kind" value="module-versions" />
            <input type="hidden" name="id" value={vid} />
            <PendingSubmit pendingLabel={tv.sending} variant="secondary" testId="submit-module-version-button">
              {tv.submit}
            </PendingSubmit>
          </form>
        </FormCard>
      ) : null}

      <LifecycleActions
        kind="module-versions"
        id={vid}
        status={v.status}
        me={me}
        locale={locale}
        path={path}
        t={t}
        resetKey={`${status ?? ""}:${error ?? ""}`}
        reauthShown={editable && !me.sensitive_fresh}
      />

      <section aria-labelledby="historique-titre" className="space-y-3">
        <h2 id="historique-titre" className="text-xl font-semibold">
          {t.version.history}
        </h2>
        <DecisionHistory decisions={history.ok ? history.data : []} t={t} format={fmt} meId={me.id} />
      </section>

      <Link href={`/${locale}/edition/modules/${id}`} className={LINK_BUTTON}>
        {tv.backToModule}
      </Link>
    </div>
  );
}
