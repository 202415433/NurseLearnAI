import { notFound } from "next/navigation";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { Field, FormCard, SubmitButton } from "@/components/Form";
import { Notice } from "@/components/Notice";
import { EnrollmentBadge } from "@/components/learning/StatusBadge";
import { getDictionary } from "@/lib/i18n";
import { getLearningDictionary } from "@/lib/i18n-learning";
import { learning } from "@/lib/learning";
import { confirmLearningPasswordAction, orgTransitionAction } from "@/lib/learning-actions";
import { known, signedInOrRedirect } from "@/lib/learning-guard";
import { isUuid } from "@/lib/media";
import { localeFrom, single, type SearchParams } from "@/lib/route";

export default async function OrgEnrollmentDetail({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; org: string; id: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params);
  const { org, id } = await params;
  if (!isUuid(org) || !isUuid(id)) notFound();
  const path = `/${locale}/etablissement/${org}/inscriptions/${id}`;
  await signedInOrRedirect(locale, path);
  const t = getLearningDictionary(locale);
  const base = getDictionary(locale);
  const [res, history] = await Promise.all([
    learning.orgEnrollment(org, id, locale),
    learning.history(org, id, locale),
  ]);
  if (!res.ok && res.status === 404) notFound();
  const sp = await searchParams;
  const errorCode = single(sp.erreur);
  const state = known(single(sp.etat), t.states);
  const error = known(errorCode, t.errors);
  const dt = new Intl.DateTimeFormat(locale === "en" ? "en-CA" : "fr-CA", { dateStyle: "medium", timeStyle: "short" });
  const list = `/${locale}/etablissement/${org}/inscriptions`;
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.manage.chooseTitle, href: `/${locale}/etablissement` },
    { label: t.manage.title, href: list },
    { label: t.manage.detailTitle },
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
  const action = (
    status: "active" | "suspended" | "revoked",
    label: string,
    variant: "primary" | "secondary" | "danger",
    needsReason: boolean,
  ) => (
    <form
      action={orgTransitionAction}
      className="space-y-3 rounded-md border border-border p-4"
      data-testid={`transition-${status}`}
    >
      <input type="hidden" name="locale" value={locale} />
      <input type="hidden" name="org" value={org} />
      <input type="hidden" name="enrollment" value={id} />
      <input type="hidden" name="status" value={status} />
      {needsReason ? (
        <Field id={`motif-${status}`} name="reason" label={t.manage.reason} minLength={5} maxLength={1000} />
      ) : null}
      {status === "revoked" ? <p className="text-sm text-danger">{t.manage.revokeWarning}</p> : null}
      <SubmitButton variant={variant} testId={`transition-${status}-submit`}>
        {label}
      </SubmitButton>
    </form>
  );
  return (
    <div className="space-y-8">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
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
        <h1 className="text-3xl font-bold">
          {t.manage.detailTitle} — {e.learner_name || e.learner_email}
        </h1>
        <div className="flex flex-wrap items-center gap-3">
          <EnrollmentBadge status={e.status} t={t} />
          <span className="text-fg-muted">
            {e.program_title} · {t.common.release(e.release_no)} · {Math.round(e.percent)} %
          </span>
        </div>
      </header>
      {errorCode === "reauth" ? (
        <div data-testid="learning-reauth">
          <FormCard title={t.manage.reauthTitle}>
            <form action={confirmLearningPasswordAction} className="space-y-4">
              <p className="text-fg-muted">{t.manage.reauthLead}</p>
              <input type="hidden" name="locale" value={locale} />
              <input type="hidden" name="retour" value={path} />
              <Field
                id="reauth-password"
                name="password"
                type="password"
                label={t.manage.password}
                autoComplete="current-password"
                maxLength={1024}
              />
              <SubmitButton variant="secondary" testId="learning-reauth-submit">
                {t.manage.confirm}
              </SubmitButton>
            </form>
          </FormCard>
        </div>
      ) : null}
      {e.status !== "revoked" ? (
        <section aria-labelledby="actions-titre" className="space-y-3">
          <h2 id="actions-titre" className="text-xl font-semibold">
            {t.manage.actionsTitle}
          </h2>
          <div className="grid gap-4 md:grid-cols-2">
            {e.status === "pending" ? action("active", t.manage.activateAction, "primary", false) : null}
            {e.status === "suspended" || e.status === "withdrawn"
              ? action("active", t.manage.reactivate, "primary", false)
              : null}
            {e.status === "active" ? action("suspended", t.manage.suspend, "secondary", true) : null}
            {action("revoked", t.manage.revoke, "danger", true)}
          </div>
        </section>
      ) : null}
      <section aria-labelledby="historique-titre" className="space-y-3">
        <h2 id="historique-titre" className="text-xl font-semibold">
          {t.manage.historyTitle}
        </h2>
        {history.ok ? (
          <div className="overflow-x-auto rounded-lg border border-border">
            <table className="w-full text-left text-sm" data-testid="enrollment-history">
              <caption className="sr-only">{t.manage.historyCaption}</caption>
              <thead className="bg-surface">
                <tr>
                  {Object.values(t.manage.historyCols).map((c) => (
                    <th key={c} scope="col" className="p-3 font-semibold">
                      {c}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {history.data.map((h, i) => (
                  <tr key={i} className="border-t border-border">
                    <td className="p-3">
                      <time dateTime={h.created_at}>{dt.format(new Date(h.created_at))}</time>
                    </td>
                    <td className="p-3">
                      {h.from_status ? `${t.status[h.from_status]} → ` : `${t.manage.created} → `}
                      {t.status[h.to_status]}
                    </td>
                    <td className="p-3">{h.actor ?? t.manage.system}</td>
                    <td className="p-3">{h.reason ?? "—"}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          <Notice tone="danger">{t.common.unavailable}</Notice>
        )}
      </section>
    </div>
  );
}
