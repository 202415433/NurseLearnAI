import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";

vi.mock("next/headers", () => ({ cookies: vi.fn(), headers: vi.fn() }));

import {
  Blockers,
  DecisionHistory,
  DiffView,
  EditorialStatus,
  LoadError,
  VerificationBadge,
} from "@/components/edition/EditorialUi";
import type { Me } from "@/lib/auth";
import {
  CODE,
  JURISDICTION,
  REVIEW_KINDS,
  SOURCE_KINDS,
  SOURCE_STATUSES,
  isFrozen,
  isReviewKind,
  isUuid,
  loadFailure,
  mayCreate,
  mayPublish,
  mayReview,
  mayVerifySources,
  pickText,
  query,
} from "@/lib/editorial";
import { editionDictionaries, getEditionDictionary } from "@/lib/i18n-edition";

const fr = getEditionDictionary("fr");

function shape(value: unknown): unknown {
  if (typeof value === "function") return "fn";
  if (value && typeof value === "object") {
    return Object.fromEntries(
      Object.entries(value as Record<string, unknown>)
        .sort(([a], [b]) => a.localeCompare(b))
        .map(([k, v]) => [k, shape(v)]),
    );
  }
  return typeof value;
}

function strings(value: unknown, out: string[] = []): string[] {
  if (typeof value === "string") out.push(value);
  else if (typeof value === "function") out.push(String((value as (...a: unknown[]) => unknown)(3, "a", "b")));
  else if (value && typeof value === "object") for (const v of Object.values(value)) strings(v, out);
  return out;
}

const me = (over: Partial<Me> = {}): Me => ({
  id: "u",
  email: "relecteur@example.test",
  display_name: "Compte fictif",
  locale: "fr",
  status: "active",
  roles: [],
  permissions: [],
  sensitive_fresh: true,
  session_expires_at: "2026-12-01T00:00:00Z",
  ...over,
});

describe("dictionnaire de l'édition (E-19, E-20)", () => {
  it("a exactement la même forme en français et en anglais", () => {
    expect(shape(editionDictionaries.en)).toEqual(shape(editionDictionaries.fr));
  });
  it("ne contient aucune chaîne vide", () => {
    for (const d of Object.values(editionDictionaries)) {
      for (const s of strings(d)) expect(s.trim().length).toBeGreaterThan(0);
    }
  });
  it("couvre chaque type, état de source et motif de blocage connu", () => {
    for (const d of Object.values(editionDictionaries)) {
      for (const k of REVIEW_KINDS) expect(d.kinds[k]).toBeTruthy();
      for (const k of SOURCE_KINDS) expect(d.sources.kinds[k]).toBeTruthy();
      for (const k of SOURCE_STATUSES) expect(d.sources.states[k]).toBeTruthy();
      for (const k of ["D9_mfa_reviewers", "D10_qualified_medical_reviewer", "medical_publication_enabled"]) {
        expect(d.release.conditions[k]).toBeTruthy();
      }
      for (const k of [
        "release_not_approved",
        "medical_publication_disabled",
        "lesson_version_state",
        "withdrawn_source",
      ]) {
        expect(d.release.issues[k]).toBeTruthy();
      }
    }
  });
  it("ne présente jamais la relecture de démonstration comme une validation clinique", () => {
    expect(fr.demo).toMatch(/aucune validation clinique/);
    expect(fr.decision.lead).toMatch(/ne constitue pas une validation clinique/);
    expect(editionDictionaries.en.decision.lead).toMatch(/not a clinical validation/);
    for (const d of Object.values(editionDictionaries)) {
      for (const s of strings(d)) expect(s).not.toMatch(/certifi|validé cliniquement|clinically validated/i);
    }
  });
});

describe("aides d'affichage (aucune autorisation côté navigateur)", () => {
  it("valide strictement les identifiants et les codes", () => {
    expect(isUuid("11111111-2222-4333-8444-555555555555")).toBe(true);
    for (const bad of ["", "x", "../etc", "11111111-2222-4333-8444-55555555555Z"]) expect(isUuid(bad)).toBe(false);
    expect(isReviewKind("releases")).toBe(true);
    expect(isReviewKind("questions")).toBe(false);
    expect(CODE.test("care_assistant_generic")).toBe(true);
    expect(CODE.test("DROP TABLE")).toBe(false);
    expect(JURISDICTION.test("CA-QC")).toBe(true);
    expect(JURISDICTION.test("x".repeat(30))).toBe(false);
  });
  it("construit les requêtes sans valeur vide et en les encodant", () => {
    expect(query({ a: undefined, b: "" })).toBe("");
    expect(query({ kind: "releases", q: "a b&c" })).toBe("?kind=releases&q=a+b%26c");
  });
  it("ne propose les actions qu'aux profils concernés (l'API reste l'autorité)", () => {
    expect(mayReview(me())).toBe(false);
    expect(mayReview(me({ roles: [{ role: "medical_reviewer", organization_id: "o", organization_name: "O" }] }))).toBe(
      true,
    );
    expect(mayCreate(me({ permissions: ["content:create"] }))).toBe(true);
    expect(mayPublish(me({ roles: [{ role: "student", organization_id: null, organization_name: null }] }))).toBe(
      false,
    );
    // Vérification des sources : permission GLOBALE seulement, jamais un rôle d'établissement.
    expect(
      mayVerifySources(me({ roles: [{ role: "medical_reviewer", organization_id: "o", organization_name: "O" }] })),
    ).toBe(false);
    expect(mayVerifySources(me({ permissions: ["content:review"] }))).toBe(true);
  });
  it("considère toute version non brouillon comme figée", () => {
    expect(isFrozen("draft")).toBe(false);
    for (const s of ["medical_review", "approved", "published", "archived"]) expect(isFrozen(s)).toBe(true);
  });
  it("choisit le texte dans la langue demandée, puis en français", () => {
    expect(pickText({ fr: "Bonjour", en: "Hello" }, "en")).toBe("Hello");
    expect(pickText({ fr: "Bonjour" }, "en")).toBe("Bonjour");
    expect(pickText(null, "fr")).toBe("");
  });
});

describe("composants de l'édition", () => {
  it("affiche l'état en texte avec un pictogramme (jamais la couleur seule)", () => {
    render(<EditorialStatus status="medical_review" t={fr} />);
    const badge = screen.getByTestId("editorial-status");
    expect(badge.textContent).toContain(fr.statuses.medical_review);
    expect(badge.getAttribute("data-status")).toBe("medical_review");
  });
  it("n'affiche « vérifiée » que si l'API l'indique", () => {
    render(<VerificationBadge verified={false} label={fr.sources.unverified} />);
    expect(screen.getByTestId("verification").getAttribute("data-verified")).toBe("false");
  });
  it("explique le blocage médical sans aucun bouton de contournement (E-15)", () => {
    const { container } = render(
      <Blockers
        t={fr}
        blockers={[
          {
            issue: "medical_publication_disabled",
            entity_id: "r",
            conditions: ["D9_mfa_reviewers", "D10_qualified_medical_reviewer", "medical_publication_enabled"],
          },
          { issue: "lesson_version_state", entity_id: "l" },
        ]}
      />,
    );
    expect(screen.getByTestId("medical-block").textContent).toContain("D9");
    expect(screen.getByTestId("medical-block").textContent).toContain("D10");
    expect(container.querySelectorAll("button, form, a").length).toBe(0);
    expect(container.textContent).toContain(fr.release.issues.lesson_version_state);
  });
  it("signale l'absence de blocage", () => {
    render(<Blockers t={fr} blockers={[]} />);
    expect(screen.getByTestId("checks-ok").textContent).toContain(fr.release.ok);
  });
  it("présente une comparaison lisible en texte", () => {
    render(
      <DiffView
        t={fr}
        diff={{
          kind: "lesson-versions",
          from: "a",
          to: "b",
          changes: {
            title_changed: true,
            blocks: { added: ["p2"], removed: [], changed: [{ id: "p1", fields: ["text"] }] },
            sources: { added: [], removed: [], changed: [] },
          },
        }}
      />,
    );
    const view = screen.getByTestId("diff-view");
    expect(view.textContent).toContain(fr.diff.title_changed);
    expect(view.textContent).toContain("p2");
    expect(view.textContent).toContain("p1 (text)");
  });
  it("indique une comparaison sans différence", () => {
    render(
      <DiffView
        t={fr}
        diff={{ kind: "releases", from: "a", to: "b", changes: { modules: { added: [], removed: [], changed: [] } } }}
      />,
    );
    expect(screen.getByTestId("diff-none").textContent).toBe(fr.diff.none);
  });
  it("affiche l'historique des décisions avec le motif", () => {
    render(
      <DecisionHistory
        t={fr}
        format={(iso) => iso.slice(0, 10)}
        decisions={[
          {
            id: 1,
            decision: "changes_requested",
            from_status: "medical_review",
            to_status: "draft",
            actor_id: "x",
            organization_id: null,
            content_sha256: null,
            comment: "Motif fictif",
            decided_at: "2026-11-29T10:00:00Z",
          },
        ]}
      />,
    );
    const table = screen.getByTestId("decision-history");
    expect(table.textContent).toContain("Motif fictif");
    expect(table.textContent).toContain(fr.statuses.draft);
  });
});

describe("échec de chargement d'une page de détail (2.2.6-a)", () => {
  it("n'assimile jamais une limitation de débit ou une panne à une absence", () => {
    expect(loadFailure(404)).toBe("not_found");
    expect(loadFailure(403)).toBe("not_found");
    expect(loadFailure(422)).toBe("not_found");
    expect(loadFailure(401)).toBe("signed_out");
    expect(loadFailure(429)).toBe("too_many");
    for (const status of [500, 502, 503, 504]) expect(loadFailure(status)).toBe("unavailable");
  });

  it("affiche un message explicite en français et en anglais", () => {
    for (const locale of ["fr", "en"] as const) {
      const t = getEditionDictionary(locale);
      const { unmount } = render(<LoadError code="too_many" t={t} />);
      expect(screen.getByTestId("load-error").dataset.code).toBe("too_many");
      expect(screen.getByRole("alert").textContent).toContain(t.loadError.too_many);
      unmount();
    }
  });
});
