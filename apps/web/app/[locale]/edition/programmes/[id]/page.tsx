import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { FormCard, FormStatus, SubmitButton } from "@/components/Form";
import { Notice } from "@/components/Notice";
import {
  LoadError,
  CONTROL,
  DemoBanner,
  EditorialStatus,
  LINK_BUTTON,
  TEXTAREA,
  dateFormatter,
} from "@/components/edition/EditorialUi";
import { ReauthCard } from "@/components/media/ReauthCard";
import { createReleaseAction } from "@/lib/editorial-actions";
import { editorial, failedLoad, isUuid, mayCreate, pickText } from "@/lib/editorial";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { getMediaDictionary } from "@/lib/i18n-media";
import { localeFrom, single, statusParams, type SearchParams } from "@/lib/route";

const COMPATIBLE = new Set(["approved", "published"]);

// Programme et ses éditions (2.2.6-a2) : éditions historiques en lecture seule, nouveau brouillon par
// copie d'une édition existante ou à partir d'une version de module approuvée.
export default async function ProgramReleases({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; id: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params.then((p) => ({ locale: p.locale })));
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const path = `/${locale}/edition/programmes/${id}`;
  const { me, allowed } = await editorOrRedirect(locale, path);
  const t = getEditionDictionary(locale);
  const base = getDictionary(locale);
  const query = await searchParams;
  const { status, error } = statusParams(query);
  if (!allowed) return <Notice tone="warning">{t.forbiddenPage}</Notice>;
  const program = await editorial.program(id, locale);
  if (!program.ok) return <LoadError code={failedLoad(program.status, locale, path)} t={t} />;
  const p = program.data;
  const chosenModule = single(query.module);
  const [releases, modules, chosen] = await Promise.all([
    editorial.releases(id, locale),
    mayCreate(me) ? editorial.modules(locale) : Promise.resolve(null),
    isUuid(chosenModule) ? editorial.module(chosenModule, locale) : Promise.resolve(null),
  ]);
  const list = releases.ok ? releases.data : [];
  const latest = [...list].sort((a, b) => b.release_no - a.release_no)[0];
  const latestFull = latest ? await editorial.release(latest.id, locale) : null;
  const day = dateFormatter(locale);
  const title = pickText(p.title, locale) || p.code;
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: t.programs.title, href: `/${locale}/edition/programmes` },
    { label: title },
  ];
  const approvedVersions = chosen && chosen.ok ? chosen.data.versions.filter((v) => COMPATIBLE.has(v.status)) : [];

  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="space-y-2">
        <h1 className="text-3xl font-bold break-words">{title}</h1>
        <p className="text-fg-muted">
          <code>{p.code}</code> — {p.is_medical ? t.programs.medical : t.programs.nonMedical}
        </p>
      </header>
      <DemoBanner t={t} />
      <FormStatus status={status} error={error} messages={t.messages} errors={t.errors} />

      <section aria-labelledby="editions-titre" className="space-y-3">
        <h2 id="editions-titre" className="text-xl font-semibold">
          {t.programs.releases}
        </h2>
        {list.length === 0 ? (
          <p className="text-fg-muted">{t.programs.noReleases}</p>
        ) : (
          <div
            className="overflow-x-auto rounded-lg border border-border focus-visible:outline-2 focus-visible:outline-primary"
            tabIndex={0}
            role="region"
            aria-label={t.programs.releases}
          >
            <table className="w-full text-left" data-testid="releases-table">
              <caption className="sr-only">{t.programs.releases}</caption>
              <thead className="bg-surface">
                <tr>
                  <th scope="col" className="px-4 py-2">
                    {t.programs.releaseCols.no}
                  </th>
                  <th scope="col" className="px-4 py-2">
                    {t.programs.releaseCols.status}
                  </th>
                  <th scope="col" className="px-4 py-2">
                    {t.programs.releaseCols.published}
                  </th>
                  <th scope="col" className="px-4 py-2">
                    {t.programs.releaseCols.action}
                  </th>
                </tr>
              </thead>
              <tbody>
                {list.map((r) => (
                  <tr key={r.id} className="border-t border-border" data-testid="release-row" data-status={r.status}>
                    <td className="px-4 py-3">{r.release_no}</td>
                    <td className="px-4 py-3">
                      <EditorialStatus status={r.status} t={t} />
                    </td>
                    <td className="px-4 py-3">{r.published_at ? day(r.published_at) : "—"}</td>
                    <td className="px-4 py-3">
                      <Link
                        href={`/${locale}/edition/editions/${r.id}`}
                        className="font-semibold text-primary underline-offset-4 hover:underline"
                      >
                        {t.programs.open}
                      </Link>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      {mayCreate(me) ? (
        <>
          {!me.sensitive_fresh ? <ReauthCard locale={locale} returnTo={path} t={getMediaDictionary(locale)} /> : null}
          <FormCard title={t.programs.newDraft}>
            <div className="space-y-6">
              {latestFull && latestFull.ok && latestFull.data.structure === "module_versions" ? (
                <form action={createReleaseAction} className="space-y-3" data-testid="release-copy-form">
                  <input type="hidden" name="locale" value={locale} />
                  <input type="hidden" name="retour" value={path} />
                  <input type="hidden" name="program" value={id} />
                  {latestFull.data.modules.map((m, i) => (
                    <span key={m.module_version_id}>
                      <input type="hidden" name={`mv_${i}`} value={m.module_version_id} />
                      <input type="hidden" name={`pos_${i}`} value={m.position} />
                      {m.required ? <input type="hidden" name={`req_${i}`} value="on" /> : null}
                    </span>
                  ))}
                  {latestFull.data.prerequisites.map((x, i) => (
                    <input
                      key={`${x.module_id}>${x.requires}`}
                      type="hidden"
                      name={`pre_${i}`}
                      value={`${x.module_id}>${x.requires}`}
                    />
                  ))}
                  <label htmlFor="copy-summary" className="block font-semibold">
                    {t.programs.summary}
                  </label>
                  <textarea
                    id="copy-summary"
                    name="change_summary"
                    required
                    minLength={3}
                    maxLength={4000}
                    className={TEXTAREA}
                  />
                  <SubmitButton variant="secondary" testId="release-copy">
                    {t.programs.copyFrom(latestFull.data.release_no)}
                  </SubmitButton>
                </form>
              ) : null}

              <div className="space-y-3">
                <p className="font-semibold">{t.programs.fromModule}</p>
                <form
                  method="get"
                  action={path}
                  className="flex flex-wrap items-end gap-3"
                  data-testid="release-module-pick"
                >
                  <div className="space-y-1">
                    <label htmlFor="pick-module" className="block">
                      {t.programs.chooseModule}
                    </label>
                    <select id="pick-module" name="module" defaultValue={chosenModule ?? ""} className={CONTROL}>
                      {(modules && modules.ok ? modules.data : []).map((m) => (
                        <option key={m.id} value={m.id}>
                          {m.code} — {pickText(m.title, locale)}
                        </option>
                      ))}
                    </select>
                  </div>
                  <button type="submit" className={LINK_BUTTON}>
                    {t.queue.apply}
                  </button>
                </form>
                {chosen && chosen.ok ? (
                  approvedVersions.length ? (
                    <form action={createReleaseAction} className="space-y-3" data-testid="release-new-form">
                      <input type="hidden" name="locale" value={locale} />
                      <input type="hidden" name="retour" value={path} />
                      <input type="hidden" name="program" value={id} />
                      <input type="hidden" name="req_0" value="on" />
                      <input type="hidden" name="pos_0" value="0" />
                      <div className="space-y-1">
                        <label htmlFor="new-mv" className="block">
                          {t.programs.chooseVersion}
                        </label>
                        <select id="new-mv" name="mv_0" required className={CONTROL}>
                          {approvedVersions.map((v) => (
                            <option key={v.id} value={v.id}>
                              {chosen.data.code} — v{v.version_no} ({t.statuses[v.status] ?? v.status})
                            </option>
                          ))}
                        </select>
                      </div>
                      <label htmlFor="new-summary" className="block font-semibold">
                        {t.programs.summary}
                      </label>
                      <textarea
                        id="new-summary"
                        name="change_summary"
                        required
                        minLength={3}
                        maxLength={4000}
                        className={TEXTAREA}
                      />
                      <SubmitButton testId="release-create">{t.programs.create}</SubmitButton>
                    </form>
                  ) : (
                    <p className="text-fg-muted">{t.programs.noApproved}</p>
                  )
                ) : null}
              </div>
            </div>
          </FormCard>
        </>
      ) : null}
    </div>
  );
}
