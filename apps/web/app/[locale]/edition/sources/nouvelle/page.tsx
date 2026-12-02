import { Breadcrumbs } from "@/components/Breadcrumbs";
import { Field, FormCard, FormStatus, SubmitButton } from "@/components/Form";
import { Notice } from "@/components/Notice";
import { CONTROL, DemoBanner } from "@/components/edition/EditorialUi";
import { ReauthCard } from "@/components/media/ReauthCard";
import { SOURCE_KINDS, mayCreate } from "@/lib/editorial";
import { createSourceAction } from "@/lib/editorial-actions";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { getMediaDictionary } from "@/lib/i18n-media";
import { localeFrom, statusParams, type SearchParams } from "@/lib/route";

// Enregistrement d'une source (2.2.6-a3). Elle naît NON vérifiée ; aucun champ absent du modèle n'est
// proposé (ni version du document, ni date de publication complète).
export default async function NewSource({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params);
  const path = `/${locale}/edition/sources/nouvelle`;
  const { me, allowed } = await editorOrRedirect(locale, path);
  const t = getEditionDictionary(locale);
  const base = getDictionary(locale);
  const { status, error } = statusParams(await searchParams);
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: t.sources.title, href: `/${locale}/edition/sources` },
    { label: t.sources.createTitle },
  ];
  if (!allowed || !mayCreate(me)) {
    return (
      <div className="space-y-6">
        <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
        <h1 className="text-3xl font-bold">{t.sources.createTitle}</h1>
        <Notice tone="warning">{t.errors.forbidden}</Notice>
      </div>
    );
  }
  const f = t.sources.fields;
  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <h1 className="text-3xl font-bold">{t.sources.createTitle}</h1>
      <DemoBanner t={t} />
      <FormStatus status={status} error={error} messages={t.messages} errors={t.errors} />
      {!me.sensitive_fresh ? <ReauthCard locale={locale} returnTo={path} t={getMediaDictionary(locale)} /> : null}
      <FormCard title={t.sources.createTitle}>
        <form action={createSourceAction} className="space-y-4" data-testid="source-form">
          <p className="text-fg-muted">{t.sources.createLead}</p>
          <p className="text-fg-muted">{t.sources.limits}</p>
          <input type="hidden" name="locale" value={locale} />
          <input type="hidden" name="retour" value={path} />
          <div className="space-y-1">
            <label htmlFor="src-kind" className="block font-semibold">
              {f.kind}
            </label>
            <select id="src-kind" name="kind" required className={CONTROL}>
              {SOURCE_KINDS.map((k) => (
                <option key={k} value={k}>
                  {t.sources.kinds[k]}
                </option>
              ))}
            </select>
          </div>
          <Field id="src-title" name="title" label={f.title} minLength={3} maxLength={500} />
          <Field id="src-authors" name="authors" label={f.authors} required={false} maxLength={500} />
          <Field id="src-publisher" name="publisher" label={f.publisher} required={false} maxLength={200} />
          <Field id="src-year" name="publication_year" label={f.year} type="number" required={false} />
          <Field
            id="src-url"
            name="url"
            label={f.url}
            type="url"
            required={false}
            maxLength={2000}
            hint={t.sources.lead}
          />
          <Field id="src-doi" name="doi" label={f.doi} required={false} maxLength={220} />
          <Field id="src-isbn" name="isbn" label={f.isbn} required={false} maxLength={17} />
          <div className="space-y-1">
            <p className="font-semibold">{f.jurisdiction}</p>
            <p className="text-fg-muted" data-testid="source-jurisdiction-limit">
              {t.sources.jurisdictionNone} — {t.sources.jurisdictionLimit}
            </p>
          </div>
          <SubmitButton testId="source-create">{t.sources.create}</SubmitButton>
        </form>
      </FormCard>
    </div>
  );
}
