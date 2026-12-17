// Accès serveur à l'API éditoriale pour la relecture, les sources et la composition des éditions
// (2.2.6-a). Réservé au serveur : la session (cookie HttpOnly) part en Authorization vers l'API
// interne ; rien n'est exposé au navigateur. L'interface n'autorise rien : chaque action est
// revérifiée par l'API (portée, permission, état, indépendance du relecteur, ETag).
import { notFound, redirect } from "next/navigation";

import { BASE_URL, visitorAddress } from "./api";
import { sessionToken, type Me } from "./auth";
import type { Locale } from "./i18n";

export type ReviewKind = "lesson-versions" | "module-versions" | "releases";
export const REVIEW_KINDS: readonly ReviewKind[] = ["lesson-versions", "module-versions", "releases"];
export const isReviewKind = (v: string | undefined): v is ReviewKind =>
  typeof v === "string" && (REVIEW_KINDS as readonly string[]).includes(v);

export type ReviewItem = {
  kind: ReviewKind;
  id: string;
  title: string;
  organization_id: string | null;
  author_id: string | null;
  submitted_at: string | null;
  can_review: boolean;
};

export type Decision = {
  id: number;
  decision: string;
  from_status: string;
  to_status: string;
  actor_id: string;
  organization_id: string | null;
  content_sha256: string | null;
  comment: string | null;
  decided_at: string;
};

export type CitedSource = {
  reference_id: string;
  locator: string | null;
  title: string;
  status: string;
  last_verified_at: string | null;
  verified: boolean;
};

type Review = {
  id: string;
  organization_id: string | null;
  status: string;
  author_id: string | null;
  submitted_at: string | null;
  reviewed_by: string | null;
  reviewed_at: string | null;
  published_at: string | null;
  content_sha256: string | null;
  change_summary: string | null;
};

export type LessonVersionFull = Review & {
  lesson_id: string;
  module_id: string;
  locale: string;
  jurisdiction_id: string | null;
  version_no: number;
  title: string;
  body: { schema?: string; blocks?: { id: string; type: string; [key: string]: unknown }[] } | null;
  next_review_due: string | null;
  sources: CitedSource[];
};

export type ModuleVersionLesson = {
  lesson_id: string;
  lesson_code: string;
  position: number;
  required: boolean;
  versions: Record<string, string>;
};
export type ModuleVersionFull = Review & {
  module_id: string;
  module_code: string;
  version_no: number;
  archived_at: string | null;
  lessons: ModuleVersionLesson[];
};

export type ReleaseModule = {
  module_id: string;
  module_code: string;
  module_version_id: string;
  version_no: number;
  status: string;
  position: number;
  required: boolean;
};
export type ReleasePrerequisite = { module_id: string; requires: string };
export type ReleaseFull = Review & {
  program_id: string;
  program_code: string;
  is_medical: boolean;
  release_no: number;
  structure: string;
  published_by: string | null;
  archived_at: string | null;
  modules: ReleaseModule[];
  prerequisites: ReleasePrerequisite[];
};

export type ReleaseSummary = {
  id: string;
  release_no: number;
  structure: string;
  status: string;
  author_id: string | null;
  submitted_at: string | null;
  reviewed_by: string | null;
  reviewed_at: string | null;
  published_at: string | null;
  archived_at: string | null;
};

export type Blocker = { issue: string; entity_id: string; status?: string; conditions?: string[] };
export type ReleaseChecks = {
  release_id: string;
  status: string;
  is_medical: boolean;
  publishable: boolean;
  blockers: Blocker[];
  scope: string;
};

export type KeyedDiff = { added: string[]; removed: string[]; changed: { fields: string[]; [k: string]: unknown }[] };
export type DiffResult = {
  kind: ReviewKind;
  from: string;
  to: string;
  changes: {
    title_changed?: boolean;
    change_summary_changed?: boolean;
    blocks_reordered?: boolean;
    blocks?: KeyedDiff;
    sources?: KeyedDiff;
    lessons?: KeyedDiff;
    modules?: KeyedDiff;
    prerequisites?: { added: string[]; removed: string[] };
  };
};

export type Program = {
  id: string;
  code: string;
  profession_id: string;
  specialty_id: string | null;
  organization_id: string | null;
  title: Record<string, string>;
  level: string;
  status: string;
  is_medical: boolean;
};

/** Version de leçon telle que listée par `GET /lessons/{id}` (2.2.6-b : juridiction affichée). */
export type LessonVersionRow = {
  id: string;
  locale: string;
  jurisdiction_id: string | null;
  version_no: number;
  status: string;
  author_id: string | null;
};
export type LessonWithVersions = { id: string; module_id: string; code: string; versions: LessonVersionRow[] };

export type ModuleVersionSummary = {
  id: string;
  version_no: number;
  status: string;
  author_id: string | null;
  submitted_at: string | null;
  reviewed_at: string | null;
  published_at: string | null;
};
export type ModuleWithVersions = {
  id: string;
  code: string;
  organization_id: string | null;
  title: Record<string, string>;
  status: string;
  lessons: { id: string; code: string; position: number; kind: string }[];
  versions: ModuleVersionSummary[];
};
export type EditorialModuleRow = {
  id: string;
  code: string;
  organization_id: string | null;
  title: Record<string, string>;
  status: string;
};

export type SourceKind = "guideline" | "regulation" | "textbook" | "article" | "official_website" | "standard";
export const SOURCE_KINDS: readonly SourceKind[] = [
  "guideline",
  "regulation",
  "textbook",
  "article",
  "official_website",
  "standard",
];
export type SourceStatus = "active" | "superseded" | "withdrawn";
export const SOURCE_STATUSES: readonly SourceStatus[] = ["active", "superseded", "withdrawn"];
export type Source = {
  id: string;
  kind: SourceKind;
  title: string;
  authors: string | null;
  publisher: string | null;
  publication_year: number | null;
  url: string | null;
  doi: string | null;
  isbn: string | null;
  jurisdiction_id: string | null;
  jurisdiction_code: string | null;
  status: SourceStatus;
  superseded_by: string | null;
  last_verified_at: string | null;
  verified_by: string | null;
  verified: boolean;
  created_at: string;
  updated_at: string;
};

export type Got<T> = { ok: true; data: T; etag: string | null } | { ok: false; status: number };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: string | undefined | null): v is string => typeof v === "string" && UUID.test(v);
export const CODE = /^[a-z0-9_]{1,60}$/;
export const JURISDICTION = /^[A-Za-z0-9-]{2,20}$/;

async function get<T>(path: string, locale: Locale): Promise<Got<T>> {
  const token = await sessionToken();
  if (!token) return { ok: false, status: 401 };
  const visitor = await visitorAddress();
  let response: Response;
  try {
    response = await fetch(`${BASE_URL}${path}`, {
      headers: {
        Authorization: `Bearer ${token}`,
        Accept: "application/json",
        "Accept-Language": locale,
        ...(visitor ? { "X-Forwarded-For": visitor } : {}),
      },
      cache: "no-store",
      signal: AbortSignal.timeout(10000),
    });
  } catch {
    return { ok: false, status: 503 };
  }
  if (!response.ok) return { ok: false, status: response.status };
  return { ok: true, data: (await response.json()) as T, etag: response.headers.get("etag") };
}

const enc = encodeURIComponent;
const E = "/api/v1/editorial";

export type QueueFilter = {
  kind?: ReviewKind;
  organization?: string;
  profession?: string;
  specialty?: string;
  jurisdiction?: string;
};
export type SourceFilter = {
  q?: string;
  status?: SourceStatus;
  kind?: SourceKind;
  jurisdiction?: string;
  verified?: "true" | "false";
};

/** Construit une requête à partir de valeurs déjà validées (aucune valeur brute du client). */
export function query(params: Record<string, string | undefined>): string {
  const q = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) if (v) q.set(k, v);
  return q.size ? `?${q.toString()}` : "";
}

export const editorial = {
  queue: (f: QueueFilter, l: Locale) => get<ReviewItem[]>(`${E}/review-queue${query(f)}`, l),
  lessonVersion: (id: string, l: Locale) => get<LessonVersionFull>(`${E}/lesson-versions/${enc(id)}`, l),
  moduleVersion: (id: string, l: Locale) => get<ModuleVersionFull>(`${E}/module-versions/${enc(id)}`, l),
  release: (id: string, l: Locale) => get<ReleaseFull>(`${E}/releases/${enc(id)}`, l),
  checks: (id: string, l: Locale) => get<ReleaseChecks>(`${E}/releases/${enc(id)}/checks`, l),
  decisions: (kind: ReviewKind, id: string, l: Locale) => get<Decision[]>(`${E}/${kind}/${enc(id)}/decisions`, l),
  diff: (kind: ReviewKind, id: string, against: string, l: Locale) =>
    get<DiffResult>(`${E}/${kind}/${enc(id)}/diff?against=${enc(against)}`, l),
  lesson: (id: string, l: Locale) => get<LessonWithVersions>(`${E}/lessons/${enc(id)}`, l),
  module: (id: string, l: Locale) => get<ModuleWithVersions>(`${E}/modules/${enc(id)}`, l),
  modules: (l: Locale) => get<EditorialModuleRow[]>(`${E}/modules`, l),
  programs: (l: Locale) => get<Program[]>(`${E}/programs`, l),
  program: (id: string, l: Locale) => get<Program>(`${E}/programs/${enc(id)}`, l),
  releases: (programId: string, l: Locale) => get<ReleaseSummary[]>(`${E}/programs/${enc(programId)}/releases`, l),
  sources: (f: SourceFilter, l: Locale) => get<Source[]>(`${E}/references${query(f)}`, l),
};

// --------------------------------------------------------------------------- affichage seulement
// Ces fonctions décident uniquement de ce qui est PROPOSÉ à l'écran ; l'API reste la seule autorité.
const has = (me: Me | null, perm: string, roles: string[]) =>
  Boolean(me && (me.permissions.includes(perm) || me.roles.some((r) => roles.includes(r.role))));
export const mayReview = (me: Me | null) => has(me, "content:review", ["medical_reviewer", "admin"]);
export const mayCreate = (me: Me | null) => has(me, "content:create", ["instructor", "admin"]);
export const mayPublish = (me: Me | null) => has(me, "content:publish", ["medical_reviewer", "admin"]);
/** Vérification d'une source : permission `content:review` GLOBALE (règle de l'API). */
export const mayVerifySources = (me: Me | null) => Boolean(me?.permissions.includes("content:review"));

/** Libellé d'un texte multilingue (langue demandée, sinon français, sinon première valeur). */
export function pickText(text: Record<string, string> | null | undefined, locale: Locale): string {
  if (!text) return "";
  return text[locale] ?? text.fr ?? Object.values(text)[0] ?? "";
}

/** Cycle de vie proposé à l'écran (2.2.6-b) : abandon d'un brouillon (`content:create`), archivage d'une version
 * approuvée ou publiée (`content:review` ou `content:publish`). L'API revérifie état, portée et permission. */
export function lifecycleOptions(me: Me | null, status: string): { abandon: boolean; archive: boolean } {
  return {
    abandon: status === "draft" && mayCreate(me),
    archive: (status === "approved" || status === "published") && (mayReview(me) || mayPublish(me)),
  };
}

/** Juridiction d'une version de leçon : `null` = valable pour toutes les juridictions. */
export const shortRef = (id: string) => id.slice(0, 8);

/** Juridictions distinctes (hors « toutes ») des versions retenues : plus d'une → avertissement (D-B4). */
export function jurisdictionMix(ids: (string | null | undefined)[]): string[] {
  return [...new Set(ids.filter((x): x is string => typeof x === "string" && x.length > 0))].sort();
}

/** Une version figée ne présente aucun formulaire de modification. */
export const isFrozen = (status: string) => status !== "draft";

/** Échec de chargement d'une page de détail : « introuvable » seulement quand l'API le dit (404, et 403/422 qui
 * ne doivent pas révéler l'existence) ; une limitation de débit (429) ou une panne (5xx, délai) n'est JAMAIS
 * présentée comme une absence de l'élément. 401 : session révoquée ou expirée. */
export type LoadFailure = "not_found" | "signed_out" | "too_many" | "unavailable";
export function loadFailure(status: number): LoadFailure {
  if (status === 401) return "signed_out";
  if (status === 429) return "too_many";
  if (status === 404 || status === 403 || status === 422) return "not_found";
  return "unavailable";
}

/** Aiguillage d'un échec de chargement : « introuvable » ou retour à la connexion, sinon code d'erreur affichable. */
export function failedLoad(status: number, locale: Locale, path: string): "too_many" | "unavailable" {
  const why = loadFailure(status);
  if (why === "not_found") notFound();
  if (why === "signed_out") redirect(`/${locale}/connexion?suite=${encodeURIComponent(path)}`);
  return why;
}
