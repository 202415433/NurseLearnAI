import Link from "next/link";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { Notice } from "@/components/Notice";
import { getDictionary } from "@/lib/i18n";
import { getLearningDictionary } from "@/lib/i18n-learning";
import { managedOrganizations } from "@/lib/learning";
import { signedInOrRedirect } from "@/lib/learning-guard";
import { localeFrom } from "@/lib/route";

export default async function ManageHome({ params }: { params: Promise<{ locale: string }> }) {
  const locale = await localeFrom(params);
  const me = await signedInOrRedirect(locale, `/${locale}/etablissement`);
  const t = getLearningDictionary(locale);
  const base = getDictionary(locale);
  const orgs = managedOrganizations(me);
  return (
    <div className="space-y-6">
      <Breadcrumbs
        items={[{ label: base.crumbs.home, href: `/${locale}` }, { label: t.manage.chooseTitle }]}
        label={base.a11y.breadcrumb}
      />
      <header className="space-y-2">
        <h1 className="text-3xl font-bold">{t.manage.chooseTitle}</h1>
        <p className="text-fg-muted">{t.manage.chooseLead}</p>
      </header>
      {orgs.length ? (
        <ul className="grid gap-4 sm:grid-cols-2" data-testid="org-list">
          {orgs.map((o) => (
            <li key={o.id}>
              <Link
                href={`/${locale}/etablissement/${o.id}/inscriptions`}
                className="block rounded-lg border border-border bg-surface p-5 font-semibold text-primary hover:border-primary focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
              >
                {o.name}
              </Link>
            </li>
          ))}
        </ul>
      ) : (
        <Notice tone="warning">{t.manage.none}</Notice>
      )}
    </div>
  );
}
