// Accès serveur à l'API pédagogique (2.2.4). Réservé au serveur : la session (cookie HttpOnly) part en
// Authorization vers l'API interne ; rien n'est exposé au navigateur. Les indicateurs affichés viennent
// TOUS de ces réponses (aucune statistique calculée ou inventée côté interface).
import { BASE_URL, visitorAddress } from "./api";
import { sessionToken, type Me } from "./auth";
import type { Locale } from "./i18n";

export type Progress = { total_lessons: number; completed_lessons: number; percent: number };
export type EnrollmentStatus = "pending" | "active" | "suspended" | "completed" | "revoked" | "withdrawn";
export type LessonStatus = "not_started" | "in_progress" | "completed";
export type ConditionReason =
  "open" | "enrolled" | "organization_only" | "subscription_required" | "jurisdiction" | "unavailable";

export type AccessibleProgram = {
  id: string;
  code: string;
  title: string;
  summary: string | null;
  level: string;
  access_tier: string;
  profession_code: string;
  profession_title: string;
  jurisdiction_code: string;
  specialty_code: string | null;
  specialty_name: string | null;
  locales: string[];
  module_count: number;
  release_id: string;
  release_no: number;
  private: boolean;
  conditions: {
    self_enrollable: boolean;
    reason: ConditionReason;
    access_tier: string;
    jurisdiction_restricted: boolean;
    jurisdiction_code: string;
    organization_id: string | null;
  };
  enrollment: { id: string; status: EnrollmentStatus } | null;
};

export type Enrollment = {
  id: string;
  status: EnrollmentStatus;
  origin: "self" | "organization" | "platform";
  program_id: string;
  program_code: string;
  program_title: string;
  level: string;
  organization_id: string | null;
  organization_name: string | null;
  release_id: string;
  release_no: number;
  release_status: "current" | "archived" | "retracted";
  newer_release_available: boolean;
  enrolled_at: string;
  activated_at: string | null;
  completed_at: string | null;
  suspended_at: string | null;
  revoked_at: string | null;
  last_activity_at: string;
  last_lesson_id: string | null;
  progress: Progress;
  can_learn: boolean;
  access_reason: string;
};

export type LessonItem = {
  lesson_id: string;
  lesson_version_id: string;
  code: string;
  position: number;
  kind: string;
  estimated_minutes: number;
  title: string;
  locale: string;
  status: LessonStatus;
  locked: boolean;
};
export type ModuleItem = {
  module_id: string;
  module_version_id: string | null;
  code: string;
  title: string;
  summary: string | null;
  position: number;
  required: boolean;
  prerequisites: string[];
  locked: boolean;
  objectives: string[];
  progress: Progress;
  status: LessonStatus;
  lessons: LessonItem[];
};
export type ResumeTarget = { lesson_id: string; lesson_version_id: string; block_id: string | null; title: string };
export type EnrollmentDetail = Enrollment & {
  program_summary: string | null;
  profession_title: string;
  jurisdiction_code: string;
  modules: ModuleItem[];
  resume: ResumeTarget | null;
};

export type Block = { id: string; type: string; [key: string]: unknown };
export type LessonMedia = {
  media_id: string;
  kind: "image" | "video" | "document" | "captions";
  mime_type: string;
  display_name: string;
  alt_text: string | null;
  captions_id: string | null;
};
export type NavItem = { lesson_id: string; title: string; locked: boolean };
export type LessonContent = {
  enrollment_id: string;
  release_id: string;
  module_id: string;
  module_title: string;
  lesson_id: string;
  lesson_version_id: string;
  title: string;
  locale: string;
  kind: string;
  estimated_minutes: number;
  objectives: string[];
  blocks: Block[];
  media: LessonMedia[];
  status: LessonStatus;
  last_block_id: string | null;
  read_only: boolean;
  previous: NavItem | null;
  next: NavItem | null;
  program_progress: Progress;
  notice: string;
};

export type OrgEnrollment = {
  id: string;
  user_id: string;
  learner_name: string;
  learner_email: string;
  program_id: string;
  program_title: string;
  release_no: number;
  status: EnrollmentStatus;
  origin: string;
  enrolled_at: string;
  activated_at: string | null;
  suspended_at: string | null;
  revoked_at: string | null;
  completed_at: string | null;
  last_activity_at: string;
  percent: number;
};
export type EligibleLearner = { user_id: string; display_name: string; email: string; live_programs: string[] };
export type EnrollableProgram = {
  id: string;
  code: string;
  title: string;
  level: string;
  access_tier: string;
  private: boolean;
  release_id: string;
  release_no: number;
  jurisdiction_code: string;
};
export type HistoryEvent = {
  from_status: EnrollmentStatus | null;
  to_status: EnrollmentStatus;
  reason: string | null;
  actor: string | null;
  created_at: string;
};
export type Page<T> = { items: T[]; total: number; limit: number; offset: number };

export type Fetched<T> = { ok: true; data: T } | { ok: false; status: number; code?: string };

async function get<T>(path: string, locale: Locale): Promise<Fetched<T>> {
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
  if (!response.ok) {
    let code: string | undefined;
    try {
      code = ((await response.json()) as { code?: string }).code;
    } catch {
      code = undefined;
    }
    return { ok: false, status: response.status, code };
  }
  return { ok: true, data: (await response.json()) as T };
}

const q = (params: Record<string, string | undefined>) => {
  const s = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) if (v) s.set(k, v);
  const out = s.toString();
  return out ? `?${out}` : "";
};

export const learning = {
  programs: (locale: Locale, filters: Record<string, string | undefined> = {}) =>
    get<Page<AccessibleProgram>>(`/api/v1/learning/programs${q({ limit: "100", ...filters, lang: locale })}`, locale),
  enrollments: (locale: Locale) => get<Enrollment[]>(`/api/v1/learning/enrollments?lang=${locale}`, locale),
  enrollment: (id: string, locale: Locale) =>
    get<EnrollmentDetail>(`/api/v1/learning/enrollments/${encodeURIComponent(id)}?lang=${locale}`, locale),
  lesson: (id: string, lesson: string, locale: Locale) =>
    get<LessonContent>(
      `/api/v1/learning/enrollments/${encodeURIComponent(id)}/lessons/${encodeURIComponent(lesson)}?lang=${locale}`,
      locale,
    ),
  orgEnrollments: (org: string, locale: Locale, filters: Record<string, string | undefined> = {}) =>
    get<Page<OrgEnrollment>>(
      `/api/v1/organizations/${encodeURIComponent(org)}/enrollments${q({ limit: "100", ...filters, lang: locale })}`,
      locale,
    ),
  orgEnrollment: (org: string, id: string, locale: Locale) =>
    get<OrgEnrollment>(
      `/api/v1/organizations/${encodeURIComponent(org)}/enrollments/${encodeURIComponent(id)}?lang=${locale}`,
      locale,
    ),
  eligible: (org: string, locale: Locale, search?: string) =>
    get<EligibleLearner[]>(
      `/api/v1/organizations/${encodeURIComponent(org)}/eligible-learners${q({ q: search })}`,
      locale,
    ),
  enrollable: (org: string, locale: Locale) =>
    get<EnrollableProgram[]>(
      `/api/v1/organizations/${encodeURIComponent(org)}/enrollable-programs?lang=${locale}`,
      locale,
    ),
  history: (org: string, id: string, locale: Locale) =>
    get<HistoryEvent[]>(
      `/api/v1/organizations/${encodeURIComponent(org)}/enrollments/${encodeURIComponent(id)}/history`,
      locale,
    ),
};

/** Établissements où le compte gère les inscriptions (affichage seulement ; l'API revérifie cohort:manage). */
export function managedOrganizations(me: Me | null): { id: string; name: string }[] {
  if (!me) return [];
  const seen = new Map<string, string>();
  for (const r of me.roles) {
    if (r.organization_id && (r.role === "org_admin" || r.role === "instructor")) {
      seen.set(r.organization_id, r.organization_name ?? r.organization_id);
    }
  }
  return [...seen].map(([id, name]) => ({ id, name }));
}

export const ENROLLMENT_STATUSES: EnrollmentStatus[] = [
  "pending",
  "active",
  "suspended",
  "completed",
  "revoked",
  "withdrawn",
];
export const isEnrollmentStatus = (v: unknown): v is EnrollmentStatus =>
  typeof v === "string" && (ENROLLMENT_STATUSES as string[]).includes(v);

/** Pourcentage affiché tel que calculé par le serveur, borné et arrondi (jamais recalculé ici). */
export function displayPercent(p: Progress): number {
  return Math.max(0, Math.min(100, Math.round(p.percent)));
}
