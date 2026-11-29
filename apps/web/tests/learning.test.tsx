import { render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { LessonBlocks } from "@/components/learning/LessonBlocks";
import { ProgressMeter } from "@/components/learning/ProgressMeter";
import { RichText } from "@/components/learning/RichText";
import { EnrollmentBadge } from "@/components/learning/StatusBadge";
import type { Me } from "@/lib/auth";
import { clientEventId } from "@/lib/client-id";
import { getLearningDictionary } from "@/lib/i18n-learning";
import { ENROLLMENT_STATUSES, displayPercent, isEnrollmentStatus, managedOrganizations } from "@/lib/learning";

// Actions serveur : dépendances remplacées (aucun appel réseau) ; redirect lève comme dans Next.js.
const callApi = vi.fn();
vi.mock("@/lib/auth", () => ({
  assertSameOrigin: vi.fn(async () => undefined),
  sessionToken: vi.fn(async () => "jeton-de-test-fictif"),
  setSessionCookie: vi.fn(async () => undefined),
  callApi: (...args: unknown[]) => callApi(...args),
}));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ refresh: vi.fn(), push: vi.fn(), replace: vi.fn() }),
  redirect: (to: string) => {
    throw new Error(`REDIRECT:${to}`);
  },
}));

const E = "11111111-2222-4333-8444-555555555555";
const LV = "99999999-8888-4777-8666-555555555555";
const LESSON = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
const ORG = "12345678-1234-4123-8123-123456789abc";

function keys(value: unknown, prefix = ""): string[] {
  if (typeof value === "function") return [prefix];
  if (typeof value !== "object" || value === null || Array.isArray(value)) return [prefix];
  return Object.entries(value).flatMap(([k, v]) => keys(v, prefix ? `${prefix}.${k}` : k));
}

function form(values: Record<string, string>): FormData {
  const f = new FormData();
  for (const [k, v] of Object.entries(values)) f.set(k, v);
  return f;
}

async function redirectOf(p: Promise<unknown>): Promise<string> {
  try {
    await p;
  } catch (e) {
    return String((e as Error).message).replace("REDIRECT:", "");
  }
  throw new Error("aucune redirection");
}

describe("dictionnaire du parcours apprenant", () => {
  it("a les mêmes clés en français et en anglais", () => {
    expect(keys(getLearningDictionary("en")).sort()).toEqual(keys(getLearningDictionary("fr")).sort());
  });
  it("nomme chaque état d'inscription et ne confond jamais consultation et compétence", () => {
    for (const locale of ["fr", "en"] as const) {
      const t = getLearningDictionary(locale);
      for (const s of ENROLLMENT_STATUSES) expect(t.status[s]).toBeTruthy();
      expect(t.common.notice).toMatch(locale === "fr" ? /ni une compétence clinique/ : /does not certify/);
    }
  });
  it("aucun texte ne code en dur une juridiction ni un métier", () => {
    const all = JSON.stringify(getLearningDictionary("fr")) + JSON.stringify(getLearningDictionary("en"));
    expect(all).not.toMatch(/Québec|Quebec|PAB|préposé/i);
  });
});

describe("indicateurs", () => {
  it("affiche le pourcentage calculé par le serveur, borné", () => {
    expect(displayPercent({ total_lessons: 4, completed_lessons: 1, percent: 25 })).toBe(25);
    expect(displayPercent({ total_lessons: 1, completed_lessons: 1, percent: 140 })).toBe(100);
    expect(displayPercent({ total_lessons: 0, completed_lessons: 0, percent: -3 })).toBe(0);
  });
  it("jauge accessible : rôle, bornes, valeur et texte", () => {
    render(<ProgressMeter percent={66.67} label="Progression" text="Progression : 67 %" />);
    const bar = screen.getByRole("progressbar", { name: "Progression" });
    expect(bar.getAttribute("aria-valuenow")).toBe("67");
    expect(bar.getAttribute("aria-valuemin")).toBe("0");
    expect(bar.getAttribute("aria-valuemax")).toBe("100");
    expect(bar.getAttribute("aria-valuetext")).toBe("Progression : 67 %");
  });
  it("badge d'état : texte explicite", () => {
    render(<EnrollmentBadge status="revoked" t={getLearningDictionary("fr")} />);
    expect(screen.getByTestId("enrollment-status").textContent).toContain("Révoquée");
  });
  it("établissements gérés : rôles d'établissement seulement", () => {
    const me = {
      roles: [
        { role: "student", organization_id: null, organization_name: null },
        { role: "org_admin", organization_id: ORG, organization_name: "Institut fictif" },
        { role: "student", organization_id: E, organization_name: "Autre" },
      ],
    } as unknown as Me;
    expect(managedOrganizations(me)).toEqual([{ id: ORG, name: "Institut fictif" }]);
    expect(managedOrganizations(null)).toEqual([]);
    expect(isEnrollmentStatus("revoked") && !isEnrollmentStatus("deleted")).toBe(true);
  });
});

describe("rendu sûr du contenu", () => {
  it("n'interprète aucun HTML et neutralise les liens dangereux", () => {
    const { container } = render(
      <p>
        <RichText text={"<script>alert(1)</script> **gras** [x](javascript:alert(1)) [ok](https://example.test/a)"} />
      </p>,
    );
    expect(container.querySelector("script")).toBeNull();
    expect(container.textContent).toContain("<script>alert(1)</script>");
    expect(container.querySelector("strong")?.textContent).toBe("gras");
    const links = Array.from(container.querySelectorAll("a"));
    expect(links.map((a) => a.getAttribute("href"))).toEqual(["https://example.test/a"]);
    expect(links[0].getAttribute("rel")).toBe("noopener noreferrer");
  });
  it("rend les blocs avec leurs identifiants de reprise et ignore les types inconnus", () => {
    const t = getLearningDictionary("fr");
    const { container } = render(
      <LessonBlocks
        t={t}
        resumeBlock="b1"
        blocks={[
          { id: "b0", type: "heading", level: 2, text: "Titre fictif" },
          { id: "b1", type: "list", ordered: true, items: ["Un", "Deux"] },
          { id: "b2", type: "callout", tone: "safety", text: "Note fictive" },
          { id: "b3", type: "inconnu", text: "?" },
        ]}
      />,
    );
    expect(
      Array.from(container.querySelectorAll("[data-block-id]")).map((n) => n.getAttribute("data-block-id")),
    ).toEqual(["b0", "b1", "b2", "b3"]);
    expect(screen.getByRole("heading", { level: 2 }).textContent).toBe("Titre fictif");
    expect(container.querySelectorAll("ol li")).toHaveLength(2);
    expect(screen.getByTestId("resume-marker").closest("[data-block-id]")?.getAttribute("data-block-id")).toBe("b1");
    expect(container.textContent).toContain(t.lesson.callout.safety);
  });
});

describe("actions serveur", () => {
  beforeEach(() => callApi.mockReset());

  it("le signal de progression valide ses entrées avant tout appel", async () => {
    const { recordProgressAction } = await import("@/lib/learning-actions");
    const bad = [
      { enrollment: "x", lessonVersion: LV, action: "open" as const, clientEvent: E },
      { enrollment: E, lessonVersion: LV, action: "position" as const, block: "<b>", clientEvent: E },
      { enrollment: E, lessonVersion: LV, action: "complete" as unknown as "open", clientEvent: E },
    ];
    for (const signal of bad) expect(await recordProgressAction(signal)).toEqual({ ok: false, code: "invalid" });
    expect(callApi).not.toHaveBeenCalled();
    callApi.mockResolvedValueOnce({ ok: true, status: 200, data: {} });
    const ok = await recordProgressAction({
      enrollment: E,
      lessonVersion: LV,
      action: "position",
      block: "b2",
      clientEvent: LESSON,
    });
    expect(ok).toEqual({ ok: true });
    const [path, options] = callApi.mock.calls[0];
    expect(path).toBe(`/api/v1/learning/enrollments/${E}/progress`);
    expect(options.body).toEqual({
      lesson_version_id: LV,
      action: "position",
      client_event_id: LESSON,
      block_id: "b2",
    });
    expect(JSON.stringify(options.body)).not.toMatch(/percent/);
  });

  it("une révocation renvoie un code de la liste fermée", async () => {
    const { recordProgressAction } = await import("@/lib/learning-actions");
    callApi.mockResolvedValueOnce({ ok: false, status: 403, data: { code: "enrollment_revoked", detail: "<html>" } });
    expect(
      await recordProgressAction({ enrollment: E, lessonVersion: LV, action: "open", clientEvent: LESSON }),
    ).toEqual({
      ok: false,
      code: "enrollment_revoked",
    });
    callApi.mockResolvedValueOnce({ ok: false, status: 500, data: { code: "texte arbitraire" } });
    expect(
      (await recordProgressAction({ enrollment: E, lessonVersion: LV, action: "open", clientEvent: LESSON })).code,
    ).toBe("generic");
  });

  it("terminer une leçon : idempotent par identifiant d'événement, retour sur la leçon", async () => {
    const { completeLessonAction } = await import("@/lib/learning-actions");
    callApi.mockResolvedValueOnce({ ok: true, status: 200, data: {} });
    const to = await redirectOf(
      completeLessonAction(form({ locale: "fr", enrollment: E, lesson: LESSON, version: LV, event: ORG })),
    );
    expect(to).toBe(`/fr/apprendre/formations/${E}/lecons/${LESSON}?etat=completedLesson`);
    expect(callApi.mock.calls[0][1].body).toEqual({ lesson_version_id: LV, action: "complete", client_event_id: ORG });
  });

  it("gestion : justification exigée et aucune redirection ouverte", async () => {
    const { orgTransitionAction, confirmLearningPasswordAction } = await import("@/lib/learning-actions");
    const to = await redirectOf(
      orgTransitionAction(form({ locale: "fr", org: ORG, enrollment: E, status: "revoked", reason: "x" })),
    );
    expect(to).toBe(`/fr/etablissement/${ORG}/inscriptions/${E}?erreur=reason_required`);
    expect(callApi).not.toHaveBeenCalled();
    const bad = await redirectOf(
      orgTransitionAction(form({ locale: "fr", org: ORG, enrollment: E, status: "deleted" })),
    );
    expect(bad).toBe("/fr/etablissement?erreur=not_found");
    callApi.mockResolvedValueOnce({ ok: false, status: 401, data: {} });
    const away = await redirectOf(
      confirmLearningPasswordAction(form({ locale: "fr", retour: "https://evil.example/x", password: "x" })),
    );
    expect(away).toBe("/fr/etablissement?erreur=reauth");
  });
});

describe("identifiant d'événement côté navigateur", () => {
  it("produit un UUID v4 même hors contexte sécurisé (crypto.randomUUID absent, ex. http://web:3000)", () => {
    const original = crypto.randomUUID;
    Object.defineProperty(crypto, "randomUUID", { value: undefined, configurable: true });
    try {
      const ids = new Set(Array.from({ length: 200 }, () => clientEventId()));
      expect(ids.size).toBe(200);
      for (const id of ids) expect(id).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    } finally {
      Object.defineProperty(crypto, "randomUUID", { value: original, configurable: true });
    }
  });
});
