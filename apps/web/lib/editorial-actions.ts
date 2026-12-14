"use server";

// Actions serveur de la relecture, des sources et de la composition des éditions (2.2.6-a).
// Formulaires sans JavaScript client. Chaque action : contrôle d'origine (CSRF), validation des
// identifiants, appel de l'API avec la session (cookie HttpOnly) et, pour une modification de
// brouillon, l'en-tête If-Match relu à l'affichage. Le retour se fait par un code pris dans une liste
// fermée (aucun texte de l'API réfléchi dans l'adresse). L'API décide de tout.
import { redirect } from "next/navigation";

import { BASE_URL, visitorAddress } from "./api";
import { assertSameOrigin, sessionToken } from "./auth";
import { editorial, isReviewKind, isUuid, SOURCE_KINDS, type ReviewKind, type SourceKind } from "./editorial";
import {
  dropProposal,
  dropReason,
  keepProposal,
  keepReason,
  type LifecycleVerb,
  type ProposalLine,
} from "./editorial-pending";
import { isLocale, type Locale } from "./i18n";

const KNOWN = new Set([
  "reauth",
  "forbidden",
  "not_found",
  "not_draft",
  "immutable",
  "in_use",
  "transition_forbidden",
  "self_approval",
  "reviewer_required",
  "comment_required",
  "review_date_required",
  "source_unverified",
  "missing_source",
  "incoherent_reference",
  "empty_content",
  "stale",
  "duplicate_module",
  "prerequisite_scope",
  "prerequisite_cycle",
  "organization_scope",
  "unapproved_component",
  "unsubmitted_component",
  "empty_release",
  "empty_module_version",
  "legacy_structure",
  "medical_publication_disabled",
  "publication_requirements",
  "reason_required",
  "invalid",
  "too_many",
  // 2.2.6-b
  "missing_base_locale",
  "reviewer_not_independent",
  "history",
  "born_draft",
  "version_sequence",
  "forged_review",
  "tampered",
  "missing_author",
  "no_change",
  "state_changed",
  "confirm_required",
]);

type Sent = { ok: boolean; status: number; data: { code?: string; type?: string; id?: string } };

async function send(
  path: string,
  options: { method?: string; body?: unknown; ifMatch?: string; token: string | null; locale: Locale },
): Promise<Sent> {
  const visitor = await visitorAddress();
  let response: Response;
  try {
    response = await fetch(`${BASE_URL}${path}`, {
      method: options.method ?? "POST",
      headers: {
        Accept: "application/json",
        "Accept-Language": options.locale,
        ...(options.body !== undefined ? { "Content-Type": "application/json" } : {}),
        ...(options.token ? { Authorization: `Bearer ${options.token}` } : {}),
        ...(options.ifMatch ? { "If-Match": options.ifMatch } : {}),
        ...(visitor ? { "X-Forwarded-For": visitor } : {}),
      },
      body: options.body !== undefined ? JSON.stringify(options.body) : undefined,
      cache: "no-store",
      signal: AbortSignal.timeout(15000),
    });
  } catch {
    return { ok: false, status: 503, data: {} };
  }
  let data: Sent["data"] = {};
  try {
    data = (await response.json()) as Sent["data"];
  } catch {
    // corps vide ou non JSON : ignoré
  }
  return { ok: response.ok, status: response.status, data };
}

function codeOf(r: Sent): string {
  if (r.status === 429) return "too_many";
  if (r.status === 412) return "stale";
  const type = r.data.type ?? "";
  if (type.endsWith("reauthentication-required")) return "reauth";
  const code = r.data.code ?? type.split("/").pop()?.replace(/-/g, "_") ?? "";
  if (KNOWN.has(code)) return code;
  if (r.status === 404) return "not_found";
  if (r.status === 403) return "forbidden";
  if (r.status === 422) return "invalid";
  return "generic";
}

function field(form: FormData, name: string, max = 1000): string {
  const value = form.get(name);
  return typeof value === "string" ? value.slice(0, max) : "";
}

function localeOf(form: FormData): Locale {
  const value = field(form, "locale", 5);
  return isLocale(value) ? value : "fr";
}

/** Retour vers une page de l'espace d'édition seulement (aucune redirection ouverte). */
function back(locale: Locale, path: string, param: "etat" | "erreur", code: string): never {
  const safe =
    path.startsWith(`/${locale}/edition/`) && !path.includes("//") && !path.includes("\\")
      ? path
      : `/${locale}/edition`;
  const [base] = safe.split("?");
  redirect(`${base}?${param}=${encodeURIComponent(code)}`);
}

/** Relecture impossible avant une mutation : session expirée → connexion puis retour ; sinon code explicite
 * (une limitation de débit ou une panne n'est jamais présentée comme une absence). */
function loadFailed(locale: Locale, returnTo: string, status: number): never {
  const safe = returnTo.startsWith(`/${locale}/edition/`) && !returnTo.includes("//") ? returnTo.split("?")[0] : "";
  if (status === 401) redirect(`/${locale}/connexion?suite=${encodeURIComponent(safe || `/${locale}/edition`)}`);
  if (status === 429) back(locale, returnTo, "erreur", "too_many");
  if (status === 404 || status === 403 || status === 422) back(locale, returnTo, "erreur", "not_found");
  back(locale, returnTo, "erreur", "generic");
}

async function prepare(form: FormData): Promise<{ locale: Locale; token: string | null; returnTo: string }> {
  await assertSameOrigin();
  return { locale: localeOf(form), token: await sessionToken(), returnTo: field(form, "retour", 300) };
}

const E = "/api/v1/editorial";
const DATE = /^\d{4}-\d{2}-\d{2}$/;

// ----------------------------------------------------------------------------------- relecture
/** Décision de relecture : approbation ou demande de correction motivée. */
export async function decideAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const kind = field(form, "kind", 20);
  const id = field(form, "id", 36);
  const decision = field(form, "decision", 20);
  if (!isReviewKind(kind) || !isUuid(id)) back(locale, returnTo, "erreur", "not_found");
  if (decision === "request-changes") {
    const comment = field(form, "comment", 4000).trim();
    if (comment.length < 5) back(locale, returnTo, "erreur", "comment_required");
    const r = await send(`${E}/${kind}/${id}/request-changes`, { token, locale, body: { comment } });
    if (r.ok) back(locale, returnTo, "etat", "changes_requested");
    back(locale, returnTo, "erreur", codeOf(r));
  }
  if (decision === "approve") {
    const due = field(form, "due", 10);
    if (kind === "lesson-versions" && !DATE.test(due)) back(locale, returnTo, "erreur", "review_date_required");
    const body = kind === "lesson-versions" ? { next_review_due: due } : {};
    const r = await send(`${E}/${kind}/${id}/approve`, { token, locale, body });
    if (r.ok) back(locale, returnTo, "etat", "approved");
    back(locale, returnTo, "erreur", codeOf(r));
  }
  back(locale, returnTo, "erreur", "invalid");
}

/** Soumission d'un brouillon à la relecture (auteur). */
export async function submitForReviewAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const kind = field(form, "kind", 20);
  const id = field(form, "id", 36);
  if (!isReviewKind(kind) || !isUuid(id)) back(locale, returnTo, "erreur", "not_found");
  const r = await send(`${E}/${kind}/${id}/submit`, { token, locale });
  if (r.ok) back(locale, returnTo, "etat", "submitted");
  back(locale, returnTo, "erreur", codeOf(r));
}

// ------------------------------------------------------------------------------------- sources
const YEAR = /^\d{4}$/;

export async function createSourceAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const kind = field(form, "kind", 30);
  if (!(SOURCE_KINDS as readonly string[]).includes(kind)) back(locale, returnTo, "erreur", "invalid");
  const opt = (name: string, max: number) => field(form, name, max).trim() || null;
  const year = field(form, "publication_year", 4).trim();
  const jurisdiction = field(form, "jurisdiction_id", 36);
  const body = {
    kind: kind as SourceKind,
    title: field(form, "title", 500).trim(),
    authors: opt("authors", 500),
    publisher: opt("publisher", 200),
    publication_year: YEAR.test(year) ? Number(year) : null,
    url: opt("url", 2000),
    doi: opt("doi", 220),
    isbn: opt("isbn", 17),
    jurisdiction_id: isUuid(jurisdiction) ? jurisdiction : null,
  };
  if (body.title.length < 3 || !(body.url || body.doi || body.isbn)) back(locale, returnTo, "erreur", "invalid");
  const r = await send(`${E}/references`, { token, locale, body });
  if (r.ok && isUuid(r.data.id)) redirect(`/${locale}/edition/sources/${r.data.id}?etat=created`);
  back(locale, returnTo, "erreur", codeOf(r));
}

export async function verifySourceAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const id = field(form, "id", 36);
  if (!isUuid(id)) back(locale, returnTo, "erreur", "not_found");
  const r = await send(`${E}/references/${id}/verify`, { token, locale });
  if (r.ok) back(locale, returnTo, "etat", "verified");
  back(locale, returnTo, "erreur", codeOf(r));
}

export async function withdrawSourceAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const id = field(form, "id", 36);
  const reason = field(form, "reason").trim();
  if (!isUuid(id)) back(locale, returnTo, "erreur", "not_found");
  if (reason.length < 5) back(locale, returnTo, "erreur", "reason_required");
  const r = await send(`${E}/references/${id}/withdraw`, { token, locale, body: { reason } });
  if (r.ok) back(locale, returnTo, "etat", "withdrawn");
  back(locale, returnTo, "erreur", codeOf(r));
}

// ---------------------------------------------------------------------------------- éditions
type ModuleItem = { module_version_id: string; position: number; required: boolean };
type Prereq = { module_id: string; requires: string };
const POS = /^\d{1,4}$/;

/** Lit la composition envoyée par le formulaire (lignes indexées) ; toute valeur invalide est ignorée. */
function composition(form: FormData): { modules: ModuleItem[]; prerequisites: Prereq[] } {
  const modules: ModuleItem[] = [];
  for (let i = 0; i < 50; i += 1) {
    const mv = field(form, `mv_${i}`, 36);
    if (!isUuid(mv) || field(form, `remove_${i}`, 5) === "on") continue;
    const pos = field(form, `pos_${i}`, 4);
    modules.push({
      module_version_id: mv,
      position: POS.test(pos) ? Number(pos) : i,
      required: field(form, `req_${i}`, 5) === "on",
    });
  }
  const added = field(form, "add_mv", 36);
  if (isUuid(added) && !modules.some((m) => m.module_version_id === added)) {
    modules.push({ module_version_id: added, position: modules.length, required: true });
  }
  const prerequisites: Prereq[] = [];
  for (let i = 0; i < 200; i += 1) {
    const raw = field(form, `pre_${i}`, 80);
    if (!raw || field(form, `pre_remove_${i}`, 5) === "on") continue;
    const [m, r] = raw.split(">");
    if (isUuid(m) && isUuid(r)) prerequisites.push({ module_id: m, requires: r });
  }
  const pm = field(form, "add_pre_module", 36);
  const pr = field(form, "add_pre_requires", 36);
  if (isUuid(pm) && isUuid(pr)) prerequisites.push({ module_id: pm, requires: pr });
  return { modules, prerequisites };
}

export async function saveReleaseAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const id = field(form, "id", 36);
  const etag = field(form, "etag", 200);
  if (!isUuid(id)) back(locale, returnTo, "erreur", "not_found");
  const summary = field(form, "change_summary", 4000).trim();
  if (summary.length < 3) back(locale, returnTo, "erreur", "invalid");
  const { modules, prerequisites } = composition(form);
  if (modules.length === 0) back(locale, returnTo, "erreur", "empty_release");
  const r = await send(`${E}/releases/${id}`, {
    method: "PATCH",
    token,
    locale,
    ifMatch: etag || undefined,
    body: { modules, prerequisites, change_summary: summary },
  });
  if (r.ok) back(locale, returnTo, "etat", "saved");
  back(locale, returnTo, "erreur", codeOf(r));
}

/** Nouveau brouillon d'édition : copie de la composition d'une édition existante, ou une version de module. */
export async function createReleaseAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const program = field(form, "program", 36);
  if (!isUuid(program)) back(locale, returnTo, "erreur", "not_found");
  const summary = field(form, "change_summary", 4000).trim();
  if (summary.length < 3) back(locale, returnTo, "erreur", "invalid");
  const { modules, prerequisites } = composition(form);
  if (modules.length === 0) back(locale, returnTo, "erreur", "empty_release");
  const r = await send(`${E}/programs/${program}/releases`, {
    token,
    locale,
    body: { modules, prerequisites, change_summary: summary },
  });
  if (r.ok && isUuid(r.data.id)) redirect(`/${locale}/edition/editions/${r.data.id}?etat=created`);
  back(locale, returnTo, "erreur", codeOf(r));
}

/** Publication d'une édition approuvée NON médicale : l'API revérifie tout et refuse le médical. */
export async function publishReleaseAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const id = field(form, "id", 36);
  if (!isUuid(id)) back(locale, returnTo, "erreur", "not_found");
  const r = await send(`${E}/releases/${id}/publish`, { token, locale });
  if (r.ok) back(locale, returnTo, "etat", "published");
  back(locale, returnTo, "erreur", codeOf(r));
}

// ------------------------------------------------------------------------ versions de module (2.2.6-b)
// Aucune action de ce fichier n'appelle `DELETE` sur une version pédagogique (D-B2) : abandon motivé seulement.

/** Nouveau brouillon : vide (`lessons: []`) ou recopie d'une version du MÊME module (l'API le revérifie, 404 sinon).
 * La recopie ne modifie jamais l'original et ne recopie aucun rattachement de quiz. */
export async function createModuleVersionAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const moduleId = field(form, "module", 36);
  const from = field(form, "from", 36);
  if (!isUuid(moduleId)) back(locale, returnTo, "erreur", "not_found");
  if (from !== "" && !isUuid(from)) back(locale, returnTo, "erreur", "invalid");
  const summary = field(form, "change_summary", 4000).trim() || null;
  const body = from ? { from_version_id: from, change_summary: summary } : { lessons: [], change_summary: summary };
  const r = await send(`${E}/modules/${moduleId}/versions`, { token, locale, body });
  if (r.ok && isUuid(r.data.id)) redirect(`/${locale}/edition/modules/${moduleId}/versions/${r.data.id}?etat=created`);
  back(locale, returnTo, "erreur", codeOf(r));
}

/** Lignes de composition (indexées) ; une ligne non retenue est ignorée, une ligne retenue invalide est refusée. */
function readLessons(form: FormData): ProposalLine[] | "invalid" {
  const lines: ProposalLine[] = [];
  for (let i = 0; i < 100; i += 1) {
    const lesson = field(form, `lesson_${i}`, 36);
    if (!lesson) continue;
    if (field(form, `inc_${i}`, 5) !== "on") continue;
    const fr = field(form, `fr_${i}`, 36);
    const en = field(form, `en_${i}`, 36);
    const pos = field(form, `pos_${i}`, 4);
    if (!isUuid(lesson) || !isUuid(fr) || (en !== "" && !isUuid(en)) || !POS.test(pos) || Number(pos) > 1000) {
      return "invalid";
    }
    lines.push({
      lesson_id: lesson,
      fr,
      en: en || null,
      position: Number(pos),
      required: field(form, `req_${i}`, 5) === "on",
    });
  }
  return lines;
}

/** Enregistrement d'un brouillon (If-Match). En cas de conflit (412), rien n'est écrit : la proposition est
 * conservée 10 minutes pour être COMPARÉE à la version actuelle, jamais fusionnée automatiquement. */
export async function saveModuleVersionAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const id = field(form, "id", 36);
  const etag = field(form, "etag", 200);
  if (!isUuid(id)) back(locale, returnTo, "erreur", "not_found");
  if (!etag) back(locale, returnTo, "erreur", "stale");
  const lines = readLessons(form);
  if (lines === "invalid") back(locale, returnTo, "erreur", "invalid");
  if (lines.length === 0) back(locale, returnTo, "erreur", "empty_module_version");
  if (new Set(lines.map((l) => l.position)).size !== lines.length) back(locale, returnTo, "erreur", "invalid");
  // Chaque version choisie doit appartenir à SA leçon et à la bonne langue (l'API et la base le revérifient).
  const details = await Promise.all(lines.map((l) => editorial.lesson(l.lesson_id, locale)));
  for (const [i, l] of lines.entries()) {
    const d = details[i];
    if (!d.ok) loadFailed(locale, returnTo, d.status);
    const fr = d.data.versions.find((v) => v.id === l.fr);
    const en = l.en ? d.data.versions.find((v) => v.id === l.en) : null;
    if (!fr || fr.locale !== "fr") back(locale, returnTo, "erreur", "missing_base_locale");
    if (l.en && (!en || en.locale !== "en")) back(locale, returnTo, "erreur", "incoherent_reference");
  }
  const summary = field(form, "change_summary", 4000).trim() || null;
  const lessons = lines.map((l) => ({
    lesson_id: l.lesson_id,
    position: l.position,
    required: l.required,
    versions: l.en ? { fr: l.fr, en: l.en } : { fr: l.fr },
  }));
  const r = await send(`${E}/module-versions/${id}`, {
    method: "PATCH",
    token,
    locale,
    ifMatch: etag,
    body: { lessons, change_summary: summary },
  });
  if (r.ok) {
    await dropProposal();
    back(locale, returnTo, "etat", "saved");
  }
  if (r.status === 412 || codeOf(r) === "reauth")
    await keepProposal({ version_id: id, lessons: lines, summary: summary ?? "" });
  back(locale, returnTo, "erreur", codeOf(r));
}

async function currentStatus(kind: ReviewKind, id: string, locale: Locale): Promise<{ status: string } | number> {
  const got =
    kind === "lesson-versions"
      ? await editorial.lessonVersion(id, locale)
      : kind === "module-versions"
        ? await editorial.moduleVersion(id, locale)
        : await editorial.release(id, locale);
  return got.ok ? { status: got.data.status } : got.status;
}

/** Archivage ou abandon motivé (versions de leçon, versions de module, éditions). Avant toute mutation, l'état
 * est relu : s'il diffère de celui que l'utilisateur a confirmé, rien n'est fait (`state_changed`) et une
 * nouvelle confirmation est exigée. Sur demande de réauthentification, le motif est conservé (cookie HttpOnly,
 * 10 min) et prérempli ; l'action n'est JAMAIS rejouée automatiquement. */
export async function lifecycleAction(form: FormData): Promise<void> {
  const { locale, token, returnTo } = await prepare(form);
  const kind = field(form, "kind", 20);
  const id = field(form, "id", 36);
  const verb = field(form, "verb", 10);
  const expected = field(form, "expected", 20);
  if (!isReviewKind(kind) || !isUuid(id)) back(locale, returnTo, "erreur", "not_found");
  if (verb !== "archive" && verb !== "abandon") back(locale, returnTo, "erreur", "invalid");
  const v = verb as LifecycleVerb;
  const reason = field(form, "reason", 1001).trim();
  const keep = () => keepReason({ kind, id, verb: v, reason: reason.slice(0, 1000) });
  if (reason.length < 5 || reason.length > 1000) {
    await keep();
    back(locale, returnTo, "erreur", "reason_required");
  }
  if (field(form, "confirm", 5) !== "on") {
    await keep();
    back(locale, returnTo, "erreur", "confirm_required");
  }
  const now = await currentStatus(kind, id, locale);
  if (typeof now === "number") {
    await keep();
    loadFailed(locale, returnTo, now);
  }
  if (now.status !== expected) {
    await keep();
    back(locale, returnTo, "erreur", "state_changed");
  }
  const r = await send(`${E}/${kind}/${id}/${v}`, { token, locale, body: { reason } });
  if (r.ok) {
    await dropReason();
    back(locale, returnTo, "etat", v === "archive" ? "archived" : "abandoned");
  }
  await keep();
  back(locale, returnTo, "erreur", codeOf(r));
}

/** Annulation : le motif conservé est effacé, aucune transition n'est envoyée. */
export async function cancelPendingAction(form: FormData): Promise<void> {
  const { locale, returnTo } = await prepare(form);
  await dropReason();
  back(locale, returnTo, "etat", "cancelled");
}
