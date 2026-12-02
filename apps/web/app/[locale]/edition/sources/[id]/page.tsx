import Link from "next/link";
import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { FormCard, FormStatus, SubmitButton } from "@/components/Form";
import { Notice } from "@/components/Notice";
import {
  DemoBanner,
  LoadError,
  MetaList,
  TEXTAREA,
  VerificationBadge,
  dateFormatter,
} from "@/components/edition/EditorialUi";
import { ReauthCard } from "@/components/media/ReauthCard";
import { editorial, failedLoad, isUuid, mayVerifySources } from "@/lib/editorial";
import { verifySourceAction, withdrawSourceAction } from "@/lib/editorial-actions";
import { editorOrRedirect } from "@/lib/edition-guard";
import { getDictionary } from "@/lib/i18n";
import { getEditionDictionary } from "@/lib/i18n-edition";
import { getMediaDictionary } from "@/lib/i18n-media";
import { localeFrom, statusParams, type SearchParams } from "@/lib/route";

// Fiche d'une source (2.2.6-a3). Aucune route de lecture unitaire n'existe : la fiche est retrouvée
// dans la liste de l'API (500 premières sources) ; au-delà, elle est signalée introuvable (limite
// documentée, aucun point d'accès ajouté hors du périmètre approuvé).
export default async function SourceDetail({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; id: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params.then((p) => ({ locale: p.locale })));
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const path = `/${locale}/edition/sources/${id}`;
  const { me, allowed } = await editorOrRedirect(locale, path);
  const t = getEditionDictionary(locale);
  const base = getDictionary(locale);
  const { status, error } = statusParams(await searchParams);
  if (!allowed) return <Notice tone="warning">{t.forbiddenPage}</Notice>;
  const list = await editorial.sources({}, locale);
  if (!list.ok) return <LoadError code={failedLoad(list.status, locale, path)} t={t} />;
  const s = list.data.find((x) => x.id === id);
  if (!s) notFound();
  const day = dateFormatter(locale);
  const f = t.sources.fields;
  const none = <span className="text-fg-muted">{t.sources.notProvided}</span>;
  const canVerify = mayVerifySources(me);
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.workspace, href: `/${locale}/edition` },
    { label: t.sources.title, href: `/${locale}/edition/sources` },
    { label: s.title },
  ];
  return (
    <div className="space-y-6">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="space-y-3">
        <h1 className="text-3xl font-bold break-words" data-testid="source-title">
          {s.title}
        </h1>
        <VerificationBadge
          verified={s.verified}
          label={
            s.verified && s.last_verified_at
              ? `${t.sources.verified} — ${day(s.last_verified_at)}`
              : t.sources.unverified
          }
        />
      </header>
      <DemoBanner t={t} />
      <FormStatus status={status} error={error} messages={t.messages} errors={t.errors} />
      <section aria-labelledby="fiche-titre" className="rounded-lg border border-border bg-surface p-5">
        <h2 id="fiche-titre" className="mb-2 text-xl font-semibold">
          {t.sources.detail}
        </h2>
        <MetaList
          rows={[
            [f.kind, t.sources.kinds[s.kind]],
            [f.authors, s.authors ?? none],
            [f.publisher, s.publisher ?? none],
            [f.year, s.publication_year ?? none],
            [
              f.url,
              s.url && /^https?:\/\//.test(s.url) ? (
                <a
                  href={s.url}
                  rel="noopener noreferrer nofollow"
                  target="_blank"
                  className="break-all text-primary underline"
                >
                  {s.url}
                </a>
              ) : (
                none
              ),
            ],
            [f.doi, s.doi ?? none],
            [f.isbn, s.isbn ?? none],
            [f.jurisdiction, s.jurisdiction_code ?? t.sources.jurisdictionNone],
            [f.status, t.sources.states[s.status]],
            [f.verifiedAt, s.verified && s.last_verified_at ? day(s.last_verified_at) : t.sources.unverified],
            [
              f.supersededBy,
              s.superseded_by ? (
                <Link href={`/${locale}/edition/sources/${s.superseded_by}`} className="text-primary underline">
                  {s.superseded_by.slice(0, 8)}
                </Link>
              ) : (
                "—"
              ),
            ],
            [f.created, day(s.created_at)],
          ]}
        />
        <p className="mt-3 text-sm text-fg-muted">{t.sources.limits}</p>
      </section>
      <section aria-labelledby="usages-titre" className="space-y-2">
        <h2 id="usages-titre" className="text-xl font-semibold">
          {t.sources.usagesTitle}
        </h2>
        <p className="text-fg-muted">{t.sources.usagesUnavailable}</p>
      </section>

      {canVerify && s.status === "active" && !me.sensitive_fresh ? (
        <ReauthCard locale={locale} returnTo={path} t={getMediaDictionary(locale)} />
      ) : null}
      {canVerify && s.status === "active" ? (
        <div className="grid gap-6 lg:grid-cols-2">
          <FormCard title={t.sources.verify}>
            <form action={verifySourceAction} className="space-y-3" data-testid="source-verify-form">
              <p className="text-fg-muted">{t.sources.verifyLead}</p>
              <input type="hidden" name="locale" value={locale} />
              <input type="hidden" name="retour" value={path} />
              <input type="hidden" name="id" value={s.id} />
              <SubmitButton testId="source-verify">{t.sources.verify}</SubmitButton>
            </form>
          </FormCard>
          <FormCard title={t.sources.withdraw}>
            <form action={withdrawSourceAction} className="space-y-3" data-testid="source-withdraw-form">
              <input type="hidden" name="locale" value={locale} />
              <input type="hidden" name="retour" value={path} />
              <input type="hidden" name="id" value={s.id} />
              <label htmlFor="w-reason" className="block font-semibold">
                {t.sources.reason}
              </label>
              <textarea id="w-reason" name="reason" required minLength={5} maxLength={1000} className={TEXTAREA} />
              <SubmitButton variant="danger" testId="source-withdraw">
                {t.sources.withdraw}
              </SubmitButton>
            </form>
          </FormCard>
        </div>
      ) : null}
    </div>
  );
}
