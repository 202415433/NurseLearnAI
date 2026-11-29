"use server";

// Actions serveur du parcours apprenant et de la gestion des inscriptions (2.2.4). Formulaires utilisables
// sans JavaScript ; chaque action contrôle l'origine (CSRF), valide les identifiants, appelle l'API avec la
// session (cookie HttpOnly) et redirige avec un code pris dans une liste FERMÉE (aucun texte de l'API
// réfléchi dans l'adresse). Les contrôles d'interface ne remplacent jamais les autorisations de l'API.
import { randomUUID } from "node:crypto";

import { redirect } from "next/navigation";

import { assertSameOrigin, callApi, sessionToken, setSessionCookie } from "./auth";
import { isLocale, type Locale } from "./i18n";
import { isUuid } from "./media";

const KNOWN = new Set([
  "forbidden",
  "not_found",
  "reauth",
  "too_many",
  "private_program",
  "premium",
  "jurisdiction",
  "not_available",
  "already_enrolled",
  "not_member",
  "reason_required",
  "transition_forbidden",
  "enrollment_pending",
  "enrollment_suspended",
  "enrollment_revoked",
  "enrollment_withdrawn",
  "retracted",
  "prerequisite",
  "membership",
  "role",
  "inactive_enrollment",
  "lesson_not_in_release",
]);
const BLOCK_ID = /^[a-z0-9][a-z0-9_-]{0,63}$/;

function field(form: FormData, name: string, max = 1000): string {
  const value = form.get(name);
  return typeof value === "string" ? value.slice(0, max) : "";
}

function localeOf(form: FormData): Locale {
  const value = field(form, "locale", 5);
  return isLocale(value) ? value : "fr";
}

function codeOf(status: number, data: { code?: string; type?: string }): string {
  if (status === 429) return "too_many";
  const type = data.type ?? "";
  if (type.endsWith("reauthentication-required")) return "reauth";
  const code = data.code ?? "";
  if (KNOWN.has(code)) return code;
  if (status === 404) return "not_found";
  if (status === 403) return "forbidden";
  return "generic";
}

/** Retour vers une page du parcours ou de la gestion seulement (aucune redirection ouverte). */
function back(locale: Locale, path: string, param: "etat" | "erreur", code: string, fallback: string): never {
  const allowed = [`/${locale}/apprendre`, `/${locale}/etablissement`];
  const safe =
    allowed.some((p) => path === p || path.startsWith(`${p}/`)) && !path.includes("//") && !path.includes("\\")
      ? path
      : fallback;
  const [base] = safe.split("?");
  redirect(`${base}?${param}=${encodeURIComponent(code)}`);
}

async function prepare(form: FormData): Promise<{ locale: Locale; token: string | null; returnTo: string }> {
  await assertSameOrigin();
  const locale = localeOf(form);
  return { locale, token: await sessionToken(), returnTo: field(form, "retour", 300) };
}

// =============================================================================================
// Apprenant
// =============================================================================================
export async function enrollAction(form: FormData): Promise<void> {
  const { locale, token } = await prepare(form);
  const program = field(form, "program", 36);
  const catalog = `/${locale}/apprendre/catalogue`;
  if (!isUuid(program)) back(locale, catalog, "erreur", "not_found", catalog);
  const r = await callApi<{ enrollment_id: string }>(`/api/v1/learning/programs/${program}/enroll`, { token, locale });
  if (r.ok && isUuid(r.data.enrollment_id))
    redirect(`/${locale}/apprendre/formations/${r.data.enrollment_id}?etat=enrolled`);
  back(locale, catalog, "erreur", codeOf(r.status, r.data), catalog);
}

export async function completeLessonAction(form: FormData): Promise<void> {
  const { locale, token } = await prepare(form);
  const enrollment = field(form, "enrollment", 36);
  const lesson = field(form, "lesson", 36);
  const version = field(form, "version", 36);
  const event = field(form, "event", 36);
  const page = `/${locale}/apprendre/formations/${enrollment}/lecons/${lesson}`;
  const home = `/${locale}/apprendre`;
  if (![enrollment, lesson, version].every(isUuid)) back(locale, home, "erreur", "not_found", home);
  // Identifiant d'événement posé au rendu de la page : un double envoi du formulaire est idempotent.
  const r = await callApi(`/api/v1/learning/enrollments/${enrollment}/progress`, {
    token,
    locale,
    body: { lesson_version_id: version, action: "complete", client_event_id: isUuid(event) ? event : randomUUID() },
  });
  if (r.ok) back(locale, page, "etat", "completedLesson", home);
  back(locale, page, "erreur", codeOf(r.status, r.data), home);
}

export type ProgressSignal = {
  enrollment: string;
  lessonVersion: string;
  action: "open" | "position";
  block?: string | null;
  clientEvent: string;
};

/** Signal de consultation (ouverture, position atteinte) envoyé par la page de leçon. */
export async function recordProgressAction(signal: ProgressSignal): Promise<{ ok: boolean; code?: string }> {
  await assertSameOrigin();
  if (
    !isUuid(signal.enrollment) ||
    !isUuid(signal.lessonVersion) ||
    !isUuid(signal.clientEvent) ||
    (signal.action !== "open" && signal.action !== "position") ||
    (signal.action === "position" && !(typeof signal.block === "string" && BLOCK_ID.test(signal.block)))
  ) {
    return { ok: false, code: "invalid" };
  }
  const r = await callApi(`/api/v1/learning/enrollments/${signal.enrollment}/progress`, {
    token: await sessionToken(),
    body: {
      lesson_version_id: signal.lessonVersion,
      action: signal.action,
      client_event_id: signal.clientEvent,
      ...(signal.action === "position" ? { block_id: signal.block } : {}),
    },
  });
  return r.ok ? { ok: true } : { ok: false, code: codeOf(r.status, r.data) };
}

// =============================================================================================
// Responsables d'établissement
// =============================================================================================
export async function orgEnrollAction(form: FormData): Promise<void> {
  const { locale, token } = await prepare(form);
  const org = field(form, "org", 36);
  const user = field(form, "user", 36);
  const program = field(form, "program", 36);
  const list = `/${locale}/etablissement/${org}/inscriptions`;
  const home = `/${locale}/etablissement`;
  if (!isUuid(org)) back(locale, home, "erreur", "not_found", home);
  if (!isUuid(user) || !isUuid(program)) back(locale, list, "erreur", "not_found", home);
  const r = await callApi(`/api/v1/organizations/${org}/enrollments`, {
    token,
    locale,
    body: { user_id: user, program_id: program, activate: field(form, "activate", 5) === "on" },
  });
  if (r.ok) back(locale, list, "etat", "created", home);
  back(locale, list, "erreur", codeOf(r.status, r.data), home);
}

export async function orgTransitionAction(form: FormData): Promise<void> {
  const { locale, token } = await prepare(form);
  const org = field(form, "org", 36);
  const enrollment = field(form, "enrollment", 36);
  const status = field(form, "status", 12);
  const reason = field(form, "reason").trim();
  const page = `/${locale}/etablissement/${org}/inscriptions/${enrollment}`;
  const home = `/${locale}/etablissement`;
  if (!isUuid(org) || !isUuid(enrollment) || !["active", "suspended", "revoked"].includes(status)) {
    back(locale, home, "erreur", "not_found", home);
  }
  if (status !== "active" && reason.length < 5) back(locale, page, "erreur", "reason_required", home);
  const r = await callApi(`/api/v1/organizations/${org}/enrollments/${enrollment}/status`, {
    token,
    locale,
    body: { status, ...(reason ? { reason } : {}) },
  });
  if (r.ok) back(locale, page, "etat", "updated", home);
  back(locale, page, "erreur", codeOf(r.status, r.data), home);
}

/** Confirmation du mot de passe (session sensible) puis retour à la page de gestion d'origine. */
export async function confirmLearningPasswordAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const home = `/${locale}/etablissement`;
  const r = await callApi<{ session_token: string; expires_at: string }>("/api/v1/auth/reauthenticate", {
    token,
    body: { password: field(form, "password", 1024) },
  });
  if (r.ok) {
    await setSessionCookie(r.data.session_token, r.data.expires_at);
    back(locale, returnTo, "etat", "confirmed", home);
  }
  back(locale, returnTo, "erreur", r.status === 429 ? "too_many" : "reauth", home);
}
