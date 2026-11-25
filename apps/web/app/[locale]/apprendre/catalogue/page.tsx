import Link from "next/link";

import { Breadcrumbs } from "@/components/Breadcrumbs";
import { EmptyState } from "@/components/EmptyState";
import { SubmitButton } from "@/components/Form";
import { Notice } from "@/components/Notice";
import { EnrollmentBadge } from "@/components/learning/StatusBadge";
import { getDictionary } from "@/lib/i18n";
import { getLearningDictionary } from "@/lib/i18n-learning";
import { learning, type AccessibleProgram } from "@/lib/learning";
import { enrollAction } from "@/lib/learning-actions";
import { known, signedInOrRedirect } from "@/lib/learning-guard";
import { localeFrom, single, type SearchParams } from "@/lib/route";

// Filtres : seules des valeurs bornées sont transmises à l'API (qui les revalide).
const CODE = /^[A-Za-z0-9_-]{1,60}$/;
const LEVELS = ["beginner", "fundamental", "intermediate", "advanced", "professional_prep"];
const ACCESS = ["free", "premium", "organization"];
const LANGS = ["fr", "en"];

function pickFilter(value: string | undefined, allowed?: string[]): string | undefined {
  if (!value) return undefined;
  if (allowed) return allowed.includes(value) ? value : undefined;
  return CODE.test(value) ? value : undefined;
}

function options(
  items: AccessibleProgram[],
  key: (p: AccessibleProgram) => [string, string] | null,
): [string, string][] {
  const map = new Map<string, string>();
  for (const p of items) {
    const kv = key(p);
    if (kv) map.set(kv[0], kv[1]);
  }
  return [...map].sort((a, b) => a[1].localeCompare(b[1]));
}

const SELECT =
  "block min-h-11 w-full rounded-md border border-border-strong bg-bg px-3 text-fg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";

export default async function Catalogue({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: SearchParams;
}) {
  const locale = await localeFrom(params);
  await signedInOrRedirect(locale, `/${locale}/apprendre/catalogue`);
  const t = getLearningDictionary(locale);
  const base = getDictionary(locale);
  const sp = await searchParams;
  const filters = {
    q: single(sp.q)?.slice(0, 100) || undefined,
    jurisdiction: pickFilter(single(sp.juridiction)),
    profession: pickFilter(single(sp.metier)),
    specialty: pickFilter(single(sp.specialite)),
    language: pickFilter(single(sp.langue), LANGS),
    level: pickFilter(single(sp.niveau), LEVELS),
    access: pickFilter(single(sp.acces), ACCESS),
  };
  const [allRes, res] = await Promise.all([learning.programs(locale), learning.programs(locale, filters)]);
  const all = allRes.ok ? allRes.data.items : [];
  const items = res.ok ? res.data.items : [];
  const error = known(single(sp.erreur), t.errors);
  const crumbs = [
    { label: base.crumbs.home, href: `/${locale}` },
    { label: t.dashboard.title, href: `/${locale}/apprendre` },
    { label: t.catalog.title },
  ];
  const selects: { name: string; label: string; value?: string; opts: [string, string][] }[] = [
    {
      name: "juridiction",
      label: t.catalog.jurisdiction,
      value: filters.jurisdiction,
      opts: options(all, (p) => [p.jurisdiction_code, p.jurisdiction_code]),
    },
    {
      name: "metier",
      label: t.catalog.profession,
      value: filters.profession,
      opts: options(all, (p) => [p.profession_code, p.profession_title]),
    },
    {
      name: "specialite",
      label: t.catalog.specialty,
      value: filters.specialty,
      opts: options(all, (p) => (p.specialty_code ? [p.specialty_code, p.specialty_name ?? p.specialty_code] : null)),
    },
    {
      name: "langue",
      label: t.catalog.language,
      value: filters.language,
      opts: LANGS.map((l) => [l, t.catalog.locales[l]]),
    },
    { name: "niveau", label: t.catalog.level, value: filters.level, opts: LEVELS.map((l) => [l, t.catalog.levels[l]]) },
    { name: "acces", label: t.catalog.access, value: filters.access, opts: ACCESS.map((a) => [a, t.catalog.tiers[a]]) },
  ];

  return (
    <div className="space-y-8">
      <Breadcrumbs items={crumbs} label={base.a11y.breadcrumb} />
      <header className="space-y-2">
        <h1 className="text-3xl font-bold">{t.catalog.title}</h1>
        <p className="text-fg-muted">{t.catalog.lead}</p>
      </header>
      {error ? (
        <div data-testid="form-error">
          <Notice tone="danger">{error}</Notice>
        </div>
      ) : null}
      <form
        method="get"
        className="grid gap-4 rounded-lg border border-border bg-surface p-4 sm:grid-cols-2 lg:grid-cols-4"
        role="search"
        data-testid="catalog-filters"
      >
        <div className="space-y-1 sm:col-span-2 lg:col-span-4">
          <label htmlFor="filtre-q" className="block font-semibold">
            {t.catalog.search}
          </label>
          <input id="filtre-q" name="q" type="search" maxLength={100} defaultValue={filters.q} className={SELECT} />
        </div>
        {selects.map((s) => (
          <div key={s.name} className="space-y-1">
            <label htmlFor={`filtre-${s.name}`} className="block font-semibold">
              {s.label}
            </label>
            <select id={`filtre-${s.name}`} name={s.name} defaultValue={s.value ?? ""} className={SELECT}>
              <option value="">{t.catalog.any}</option>
              {s.opts.map(([v, l]) => (
                <option key={v} value={v}>
                  {l}
                </option>
              ))}
            </select>
          </div>
        ))}
        <div className="flex flex-wrap items-end gap-3 sm:col-span-2 lg:col-span-4">
          <SubmitButton testId="catalog-apply">{t.catalog.apply}</SubmitButton>
          <Link
            href={`/${locale}/apprendre/catalogue`}
            className="inline-flex min-h-11 items-center font-semibold text-primary underline"
          >
            {t.catalog.reset}
          </Link>
        </div>
      </form>
      {!res.ok ? <Notice tone="danger">{t.common.unavailable}</Notice> : null}
      <p aria-live="polite" className="font-semibold" data-testid="catalog-count">
        {t.catalog.results(items.length)}
      </p>
      {res.ok && items.length === 0 ? <EmptyState title={t.catalog.empty} testId="catalog-empty" /> : null}
      <ul className="grid gap-4 md:grid-cols-2" data-testid="catalog-list">
        {items.map((p) => (
          <li
            key={p.id}
            className="flex flex-col gap-3 rounded-lg border border-border bg-surface p-5"
            data-testid="catalog-item"
            data-program={p.id}
          >
            <div className="flex flex-wrap items-start justify-between gap-2">
              <h2 className="text-lg font-semibold">{p.title}</h2>
              {p.enrollment ? <EnrollmentBadge status={p.enrollment.status} t={t} /> : null}
            </div>
            {p.summary ? <p className="text-fg-muted">{p.summary}</p> : null}
            <dl className="grid grid-cols-2 gap-x-4 gap-y-1 text-sm">
              <dt className="text-fg-muted">{t.catalog.profession}</dt>
              <dd>{p.profession_title}</dd>
              <dt className="text-fg-muted">{t.catalog.jurisdiction}</dt>
              <dd>{p.jurisdiction_code}</dd>
              <dt className="text-fg-muted">{t.catalog.level}</dt>
              <dd>{t.catalog.levels[p.level] ?? p.level}</dd>
              <dt className="text-fg-muted">{t.catalog.languages}</dt>
              <dd>{p.locales.map((l) => t.catalog.locales[l] ?? l).join(", ")}</dd>
              <dt className="text-fg-muted">{t.catalog.access}</dt>
              <dd>{p.private ? t.catalog.private : (t.catalog.tiers[p.access_tier] ?? p.access_tier)}</dd>
              <dt className="text-fg-muted">{t.common.release(p.release_no)}</dt>
              <dd>{t.catalog.modules(p.module_count)}</dd>
            </dl>
            <div
              className="rounded-md border border-border p-3 text-sm"
              data-testid="enrollment-conditions"
              data-reason={p.conditions.reason}
            >
              <p className="font-semibold">{t.catalog.conditions}</p>
              <p>{t.catalog.reasons[p.conditions.reason]}</p>
              {p.conditions.jurisdiction_restricted ? <p className="text-fg-muted">{t.catalog.restricted}</p> : null}
            </div>
            <div className="mt-auto">
              {p.enrollment && ["active", "completed", "pending", "suspended"].includes(p.enrollment.status) ? (
                <Link
                  href={`/${locale}/apprendre/formations/${p.enrollment.id}`}
                  className="inline-flex min-h-11 items-center rounded-md border border-border-strong px-5 font-semibold hover:border-primary focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
                >
                  {t.catalog.goTo}
                  <span className="sr-only"> — {p.title}</span>
                </Link>
              ) : p.conditions.self_enrollable ? (
                <form action={enrollAction}>
                  <input type="hidden" name="locale" value={locale} />
                  <input type="hidden" name="program" value={p.id} />
                  <button
                    type="submit"
                    data-testid="enroll-button"
                    className="inline-flex min-h-11 items-center rounded-md bg-primary px-5 font-semibold text-on-primary hover:bg-primary-hover focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
                  >
                    {t.catalog.enroll}
                    <span className="sr-only"> — {p.title}</span>
                  </button>
                </form>
              ) : null}
            </div>
          </li>
        ))}
      </ul>
    </div>
  );
}
