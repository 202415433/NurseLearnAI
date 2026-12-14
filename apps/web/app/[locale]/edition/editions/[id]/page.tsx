import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { FormCard, FormStatus, SubmitButton } from "@/components/Form";
import { Notice } from "@/components/Notice";
import {
  LoadError,
  Blockers,
  CONTROL,
  DemoBanner,
  EditorialStatus,
  LINK_BUTTON,
  TEXTAREA,
} from "@/components/edition/EditorialUi";
import { LifecycleActions } from "@/components/edition/LifecycleActions";
import { ReauthCard } from "@/components/media/ReauthCard";
import { publishReleaseAction, saveReleaseAction, submitForReviewAction } from "@/lib/editorial-actions";
import {
  editorial,
  failedLoad,
  isUuid,
  mayCreate,
  mayPublish,
  pickText,
  type ModuleWithVersions,
} from "@/lib/editorial";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { getMediaDictionary } from "@/lib/i18n-media";
import { localeFrom, single, statusParams, type SearchParams } from "@/lib/route";

const COMPATIBLE = new Set(["approved", "published"]);

// Composition d'une édition (2.2.6-a2). Seul un brouillon est modifiable (If-Match obligatoire) ;
// une édition soumise, approuvée, publiée ou archivée est affichée en lecture seule. La publication
// médicale n'a AUCUN bouton : ses conditions (D9, D10, medical_publication_enabled) sont expliquées.
export default async function ReleaseComposition({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; id: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params.then((p) => ({ locale: p.locale })));
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const path = `/${locale}/edition/editions/${id}`;
  const { me, allowed } = await editorOrRedirect(locale, path);
  const t = getEditionDictionary(locale);
  const base = getDictionary(locale);
  const query = await searchParams;
  const { status, error } = statusParams(query);
  if (!allowed) return <Notice tone="warning">{t.forbiddenPage}</Notice>;
  const got = await editorial.release(id, locale);
  // Hors portée ou inexistante : même réponse ; limitation de débit ou panne : message explicite.
  if (!got.ok) return <LoadError code={failedLoad(got.status, locale, path)} t={t} />;
  const r = got.data;
  const editable = r.status === "draft" && r.structure === "module_versions" && mayCreate(me);
  const addModule = single(query.ajouter);
  const [checks, program, allModules, details, adding] = await Promise.all([
    editorial.checks(id, locale),
    editorial.program(r.program_id, locale),
    editable ? editorial.modules(locale) : Promise.resolve(null),
    editable
      ? Promise.all(r.modules.map((m) => editorial.module(m.module_id, locale)))
      : Promise.resolve([] as Awaited<ReturnType<typeof editorial.module>>[]),
    editable && isUuid(addModule) ? editorial.module(addModule, locale) : Promise.resolve(null),
  ]);
  const versionsOf = new Map<string, ModuleWithVersions>();
  for (const d of details) if (d.ok) versionsOf.set(d.data.id, d.data);
  const code = (moduleId: string) =>
    r.modules.find((m) => m.module_id === moduleId)?.module_code ?? moduleId.slice(0, 8);
  const programTitle = program.ok ? pickText(program.data.title, locale) || r.program_code : r.program_code;
  const title = t.release.title(r.program_code, r.release_no);
  const sensitive = editable || (r.status === "approved" && mayPublish(me));
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: t.programs.title, href: `/${locale}/edition/programmes` },
    { label: programTitle, href: `/${locale}/edition/programmes/${r.program_id}` },
    { label: title },
  ];
  const historical = r.status === "published" || r.status === "archived";
  // 2.2.6-b : une édition non publiée qui cite une version de module archivée est signalée, jamais corrigée
  // en silence ; sa soumission reste refusée par la base.
  const archivedRefs = historical ? [] : r.modules.filter((m) => m.status === "archived");

  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="space-y-3">
        <h1 className="text-3xl font-bold break-words" data-testid="release-title">
          {title}
        </h1>
        <div className="flex flex-wrap items-center gap-3">
          <EditorialStatus status={r.status} t={t} />
          <span className="text-fg-muted">{r.is_medical ? t.programs.medical : t.programs.nonMedical}</span>
          <Link
            href={`/${locale}/edition/relecture/releases/${id}`}
            className="text-primary underline-offset-4 hover:underline"
          >
            {t.version.history}
          </Link>
        </div>
      </header>
      <DemoBanner t={t} />
      <FormStatus status={status} error={error} messages={t.messages} errors={t.errors} />
      {r.status !== "draft" ? (
        <div data-testid="frozen-notice">
          <Notice>{historical ? t.release.historical : t.frozen}</Notice>
        </div>
      ) : null}
      {archivedRefs.length ? (
        <div data-testid="archived-module-warning">
          <Notice tone="warning" title={t.lifecycle.archivedRefTitle}>
            <p>{t.lifecycle.archivedRefLead}</p>
            <ul className="mt-2 list-disc pl-6">
              {archivedRefs.map((m) => (
                <li key={m.module_version_id}>
                  {m.module_code} — v{m.version_no}
                </li>
              ))}
            </ul>
          </Notice>
        </div>
      ) : null}
      {sensitive && !me.sensitive_fresh ? (
        <ReauthCard locale={locale} returnTo={path} t={getMediaDictionary(locale)} />
      ) : null}

      {editable ? (
        <form method="get" action={path} className="flex flex-wrap items-end gap-3" data-testid="add-module-pick">
          <div className="space-y-1">
            <label htmlFor="ajouter" className="block font-semibold">
              {t.release.addModule}
            </label>
            <select id="ajouter" name="ajouter" defaultValue={isUuid(addModule) ? addModule : ""} className={CONTROL}>
              {(allModules && allModules.ok ? allModules.data : [])
                .filter((m) => !r.modules.some((x) => x.module_id === m.id))
                .map((m) => (
                  <option key={m.id} value={m.id}>
                    {m.code} — {pickText(m.title, locale)}
                  </option>
                ))}
            </select>
          </div>
          <button type="submit" className={LINK_BUTTON} data-testid="add-module-choose">
            {t.programs.chooseModule}
          </button>
        </form>
      ) : null}

      {editable ? (
        <FormCard title={t.release.composition}>
          <form action={saveReleaseAction} className="space-y-6" data-testid="composition-form">
            <input type="hidden" name="locale" value={locale} />
            <input type="hidden" name="retour" value={path} />
            <input type="hidden" name="id" value={id} />
            <input type="hidden" name="etag" value={got.etag ?? ""} />
            <fieldset className="space-y-3">
              <legend className="text-lg font-semibold">{t.version.modules}</legend>
              {r.modules.map((m, i) => {
                const versions = (versionsOf.get(m.module_id)?.versions ?? []).filter(
                  (v) => COMPATIBLE.has(v.status) || v.id === m.module_version_id,
                );
                return (
                  <div
                    key={m.module_version_id}
                    className="grid gap-3 rounded-md border border-border p-3 sm:grid-cols-[1fr_8rem_auto_auto] sm:items-end"
                    data-testid="composition-row"
                  >
                    <div className="space-y-1">
                      <label htmlFor={`mv_${i}`} className="block font-medium">
                        {m.module_code} — {t.release.version}
                      </label>
                      <select id={`mv_${i}`} name={`mv_${i}`} defaultValue={m.module_version_id} className={CONTROL}>
                        {versions.map((v) => (
                          <option key={v.id} value={v.id}>
                            v{v.version_no} ({t.statuses[v.status] ?? v.status})
                          </option>
                        ))}
                      </select>
                    </div>
                    <div className="space-y-1">
                      <label htmlFor={`pos_${i}`} className="block font-medium">
                        {t.release.position}
                      </label>
                      <input
                        id={`pos_${i}`}
                        name={`pos_${i}`}
                        type="number"
                        min={0}
                        max={1000}
                        defaultValue={m.position}
                        className={CONTROL}
                      />
                    </div>
                    <div className="flex min-h-11 items-center gap-2">
                      <input
                        id={`req_${i}`}
                        name={`req_${i}`}
                        type="checkbox"
                        defaultChecked={m.required}
                        className="h-5 w-5"
                      />
                      <label htmlFor={`req_${i}`}>{t.release.required}</label>
                    </div>
                    <div className="flex min-h-11 items-center gap-2">
                      <input id={`remove_${i}`} name={`remove_${i}`} type="checkbox" className="h-5 w-5" />
                      <label htmlFor={`remove_${i}`}>{t.release.remove}</label>
                    </div>
                  </div>
                );
              })}
            </fieldset>

            <fieldset className="space-y-2">
              <legend className="text-lg font-semibold">{t.release.addModule}</legend>
              {adding && adding.ok ? (
                <div className="space-y-1">
                  <label htmlFor="add_mv" className="block">
                    {adding.data.code} — {t.release.version}
                  </label>
                  <select id="add_mv" name="add_mv" defaultValue="" className={CONTROL}>
                    <option value="">{t.release.none}</option>
                    {adding.data.versions
                      .filter((v) => COMPATIBLE.has(v.status))
                      .map((v) => (
                        <option key={v.id} value={v.id}>
                          v{v.version_no} ({t.statuses[v.status] ?? v.status})
                        </option>
                      ))}
                  </select>
                </div>
              ) : (
                <p className="text-sm text-fg-muted">{t.release.pickFirst}</p>
              )}
            </fieldset>

            <fieldset className="space-y-2">
              <legend className="text-lg font-semibold">{t.version.prerequisites}</legend>
              {r.prerequisites.length === 0 ? <p className="text-fg-muted">{t.version.noPrerequisites}</p> : null}
              {r.prerequisites.map((p, i) => (
                <div key={`${p.module_id}>${p.requires}`} className="flex flex-wrap items-center gap-3">
                  <input type="hidden" name={`pre_${i}`} value={`${p.module_id}>${p.requires}`} />
                  <span>{t.version.requires(code(p.module_id), code(p.requires))}</span>
                  <input id={`pre_remove_${i}`} name={`pre_remove_${i}`} type="checkbox" className="h-5 w-5" />
                  <label htmlFor={`pre_remove_${i}`}>{t.release.remove}</label>
                </div>
              ))}
              {r.modules.length >= 2 ? (
                <div className="grid gap-3 sm:grid-cols-[1fr_auto_1fr] sm:items-end">
                  <div className="space-y-1">
                    <label htmlFor="add_pre_module" className="block">
                      {t.release.module}
                    </label>
                    <select id="add_pre_module" name="add_pre_module" defaultValue="" className={CONTROL}>
                      <option value="">{t.release.none}</option>
                      {r.modules.map((m) => (
                        <option key={m.module_id} value={m.module_id}>
                          {m.module_code}
                        </option>
                      ))}
                    </select>
                  </div>
                  <p className="pb-3">{t.release.requires}</p>
                  <div className="space-y-1">
                    <label htmlFor="add_pre_requires" className="block">
                      {t.release.module}
                    </label>
                    <select id="add_pre_requires" name="add_pre_requires" defaultValue="" className={CONTROL}>
                      <option value="">{t.release.none}</option>
                      {r.modules.map((m) => (
                        <option key={m.module_id} value={m.module_id}>
                          {m.module_code}
                        </option>
                      ))}
                    </select>
                  </div>
                </div>
              ) : null}
            </fieldset>

            <div className="space-y-1">
              <label htmlFor="change_summary" className="block font-semibold">
                {t.programs.summary}
              </label>
              <textarea
                id="change_summary"
                name="change_summary"
                required
                minLength={3}
                maxLength={4000}
                defaultValue={r.change_summary ?? ""}
                className={TEXTAREA}
              />
            </div>
            <SubmitButton testId="composition-save">{t.release.save}</SubmitButton>
          </form>
        </FormCard>
      ) : (
        <section aria-labelledby="composition-titre" className="space-y-3">
          <h2 id="composition-titre" className="text-xl font-semibold">
            {t.release.composition}
          </h2>
          <ol className="space-y-2" data-testid="release-modules">
            {r.modules.map((m) => (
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
          {r.prerequisites.length ? (
            <ul className="list-disc pl-6">
              {r.prerequisites.map((p) => (
                <li key={`${p.module_id}>${p.requires}`}>{t.version.requires(code(p.module_id), code(p.requires))}</li>
              ))}
            </ul>
          ) : (
            <p className="text-fg-muted">{t.version.noPrerequisites}</p>
          )}
        </section>
      )}

      <section
        aria-labelledby="controles-titre"
        className="space-y-3 rounded-lg border border-border bg-surface p-5"
        data-testid="release-checks"
      >
        <h2 id="controles-titre" className="text-xl font-semibold">
          {t.release.checks}
        </h2>
        <p className="text-fg-muted">{t.release.checksLead}</p>
        {checks.ok ? (
          <Blockers blockers={checks.data.blockers} t={t} />
        ) : (
          <Notice tone="warning">{t.errors.generic}</Notice>
        )}
      </section>

      {r.status === "draft" && mayCreate(me) ? (
        <FormCard title={t.release.submitForReview}>
          <form action={submitForReviewAction} className="space-y-3" data-testid="release-submit-form">
            <p className="text-fg-muted">{t.decision.submitLead}</p>
            <input type="hidden" name="locale" value={locale} />
            <input type="hidden" name="retour" value={path} />
            <input type="hidden" name="kind" value="releases" />
            <input type="hidden" name="id" value={id} />
            <SubmitButton variant="secondary" testId="release-submit">
              {t.release.submitForReview}
            </SubmitButton>
          </form>
        </FormCard>
      ) : null}

      {r.status === "approved" && !r.is_medical && mayPublish(me) && checks.ok && checks.data.publishable ? (
        <FormCard title={t.release.publish}>
          <form action={publishReleaseAction} className="space-y-3" data-testid="release-publish-form">
            <p className="text-fg-muted">{t.release.publishLead}</p>
            <input type="hidden" name="locale" value={locale} />
            <input type="hidden" name="retour" value={path} />
            <input type="hidden" name="id" value={id} />
            <SubmitButton testId="release-publish">{t.release.publish}</SubmitButton>
          </form>
        </FormCard>
      ) : null}

      <LifecycleActions
        kind="releases"
        id={id}
        status={r.status}
        me={me}
        locale={locale}
        path={path}
        t={t}
        resetKey={`${status ?? ""}:${error ?? ""}`}
        reauthShown={sensitive && !me.sensitive_fresh}
      />
    </div>
  );
}
