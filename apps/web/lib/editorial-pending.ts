// Saisies non abouties conservées brièvement pour l'utilisateur (2.2.6-b) : proposition de composition refusée
// par un conflit 412 (affichée en lecture seule pour comparaison) et motif d'archivage ou d'abandon saisi avant
// une réauthentification (prérempli, jamais renvoyé automatiquement). Cookie HttpOnly, SameSite=Strict,
// 10 minutes, propre au navigateur de l'utilisateur ; contenu relu et validé, jamais interprété comme du HTML.
import { cookies } from "next/headers";

import { SESSION_COOKIE_SECURE } from "./auth";
import { isUuid, type ReviewKind, isReviewKind } from "./editorial";

const MAX_BYTES = 3500;
const TTL_SECONDS = 600;
const PROPOSAL = SESSION_COOKIE_SECURE ? "__Host-nl_mv_proposal" : "nl_mv_proposal";
const REASON = SESSION_COOKIE_SECURE ? "__Host-nl_pending_reason" : "nl_pending_reason";

export type ProposalLine = { lesson_id: string; fr: string; en: string | null; position: number; required: boolean };
export type Proposal = { version_id: string; lessons: ProposalLine[]; summary: string };
export type LifecycleVerb = "archive" | "abandon";
export type PendingReason = { kind: ReviewKind; id: string; verb: LifecycleVerb; reason: string };

function encode(value: unknown): string | null {
  const raw = Buffer.from(JSON.stringify(value), "utf8").toString("base64url");
  return raw.length <= MAX_BYTES ? raw : null;
}

function decode(raw: string | undefined): unknown {
  if (!raw || raw.length > MAX_BYTES || !/^[A-Za-z0-9_-]+$/.test(raw)) return null;
  try {
    return JSON.parse(Buffer.from(raw, "base64url").toString("utf8"));
  } catch {
    return null;
  }
}

async function put(name: string, value: unknown): Promise<void> {
  const raw = encode(value);
  const jar = await cookies();
  if (raw === null) {
    jar.delete(name);
    return;
  }
  jar.set(name, raw, {
    httpOnly: true,
    secure: SESSION_COOKIE_SECURE,
    sameSite: "strict",
    path: "/",
    maxAge: TTL_SECONDS,
  });
}

/** À n'appeler que depuis une action serveur. */
export async function keepProposal(p: Proposal): Promise<void> {
  await put(PROPOSAL, p);
}
export async function dropProposal(): Promise<void> {
  (await cookies()).delete(PROPOSAL);
}
export async function keepReason(p: PendingReason): Promise<void> {
  await put(REASON, p);
}
export async function dropReason(): Promise<void> {
  (await cookies()).delete(REASON);
}

/** Proposition conservée pour CETTE version seulement ; toute valeur malformée est ignorée. */
export async function readProposal(versionId: string): Promise<Proposal | null> {
  const v = decode((await cookies()).get(PROPOSAL)?.value) as Partial<Proposal> | null;
  if (!v || v.version_id !== versionId || !Array.isArray(v.lessons) || typeof v.summary !== "string") return null;
  const lessons = v.lessons
    .filter(
      (l): l is ProposalLine =>
        Boolean(l) &&
        isUuid(l.lesson_id) &&
        isUuid(l.fr) &&
        (l.en === null || isUuid(l.en)) &&
        Number.isInteger(l.position) &&
        typeof l.required === "boolean",
    )
    .slice(0, 100);
  return { version_id: versionId, lessons, summary: v.summary.slice(0, 4000) };
}

/** Motif conservé pour CET élément et CETTE action seulement. */
export async function readReason(kind: ReviewKind, id: string): Promise<PendingReason | null> {
  const v = decode((await cookies()).get(REASON)?.value) as Partial<PendingReason> | null;
  if (!v || !isReviewKind(v.kind) || v.kind !== kind || v.id !== id) return null;
  if ((v.verb !== "archive" && v.verb !== "abandon") || typeof v.reason !== "string") return null;
  return { kind, id, verb: v.verb, reason: v.reason.slice(0, 1000) };
}
