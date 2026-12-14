// Phase 2.2.6-b : composition des versions de module (B1), archivage et abandon (B2), garanties S-01 à S-11.
import { readFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";

import { render, screen, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// ------------------------------------------------------------------ simulations de Next (cookies, en-têtes)
const jar = new Map<string, string>();
vi.mock("next/headers", () => ({
  cookies: vi.fn(async () => ({
    get: (name: string) => (jar.has(name) ? { name, value: jar.get(name) } : undefined),
    set: (name: string, value: string) => void jar.set(name, value),
    delete: (name: string) => void jar.delete(name),
  })),
  headers: vi.fn(async () => new Headers({ host: "web:3000", "sec-fetch-site": "same-origin" })),
}));
class Redirected extends Error {
  constructor(public url: string) {
    super(url);
  }
}
vi.mock("next/navigation", () => ({
  redirect: (url: string) => {
    throw new Redirected(url);
  },
  notFound: () => {
    throw new Error("notFound");
  },
}));

import { DecisionHistory } from "@/components/edition/EditorialUi";
import { ModuleVersionEditor, jurisdictionLabel } from "@/components/edition/ModuleVersionEditor";
import type { Me } from "@/lib/auth";
import { SESSION_COOKIE } from "@/lib/auth";
import { jurisdictionMix, lifecycleOptions, type LessonWithVersions } from "@/lib/editorial";
import { lifecycleAction, saveModuleVersionAction, cancelPendingAction } from "@/lib/editorial-actions";
import { readProposal, readReason } from "@/lib/editorial-pending";
import { getEditionDictionary } from "@/lib/i18n-edition";

const fr = getEditionDictionary("fr");
const en = getEditionDictionary("en");
const ID = "11111111-1111-4111-8111-111111111111";
const LESSON = "22222222-2222-4222-8222-222222222222";
const FR1 = "33333333-3333-4333-8333-333333333333";
const EN1 = "44444444-4444-4444-8444-444444444444";
const OLD = "55555555-5555-4555-8555-555555555555";
const QC = "66666666-6666-4666-8666-666666666666";
const ON = "77777777-7777-4777-8777-777777777777";
const PATH = `/fr/edition/modules/${ID}/versions/${ID}`;

const me = (over: Partial<Me> = {}): Me => ({
  id: "u",
  email: "auteur@example.test",
  display_name: "Compte fictif",
  locale: "fr",
  status: "active",
  permissions: [],
  roles: [],
  sensitive_fresh: true,
  session_expires_at: "2099-01-01T00:00:00Z",
  ...over,
});

async function run(action: (f: FormData) => Promise<void>, fields: Record<string, string>): Promise<string> {
  const form = new FormData();
  for (const [k, v] of Object.entries(fields)) form.set(k, v);
  try {
    await action(form);
  } catch (e) {
    if (e instanceof Redirected) return e.url;
    throw e;
  }
  throw new Error("aucune redirection");
}

type Call = { url: string; method: string; body: unknown; ifMatch: string | null };
let calls: Call[] = [];
function mockApi(routes: (c: Call) => Response) {
  calls = [];
  vi.stubGlobal(
    "fetch",
    vi.fn(async (url: string, init: RequestInit = {}) => {
      const h = new Headers(init.headers);
      const c = {
        url: String(url).replace(/^https?:\/\/[^/]+/, ""),
        method: init.method ?? "GET",
        body: init.body ? JSON.parse(String(init.body)) : undefined,
        ifMatch: h.get("If-Match"),
      };
      calls.push(c);
      return routes(c);
    }),
  );
}
const json = (status: number, data: unknown, headers: Record<string, string> = {}) =>
  new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json", ...headers } });

beforeEach(() => {
  jar.clear();
  jar.set(SESSION_COOKIE, "jeton-fictif");
});
afterEach(() => vi.unstubAllGlobals());

// ================================================================================== dictionnaires
describe("dictionnaires 2.2.6-b (B1-13, B3-01)", () => {
  it("traduit en français et en anglais chaque code d'erreur de la liste fermée", () => {
    const src = readFileSync(join(__dirname, "../lib/editorial-actions.ts"), "utf8");
    const known = [...src.slice(src.indexOf("const KNOWN"), src.indexOf("]);")).matchAll(/"([a-z_]+)"/g)].map(
      (m) => m[1],
    );
    expect(known).toEqual(expect.arrayContaining(["state_changed", "confirm_required", "missing_base_locale"]));
    for (const code of known) {
      expect(fr.errors[code], `fr ${code}`).toBeTruthy();
      expect(en.errors[code], `en ${code}`).toBeTruthy();
    }
    for (const m of ["archived", "abandoned", "created", "saved", "submitted"]) {
      expect(fr.messages[m]).toBeTruthy();
      expect(en.messages[m]).toBeTruthy();
    }
  });

  it("explique l'archivage d'une édition sans le confondre avec un retrait de sécurité (S-05)", () => {
    expect(fr.lifecycle.effects.releases.archive).toMatch(/distinct d'un retrait/);
    expect(fr.lifecycle.effects.releases.archive).toMatch(/conservent l'accès/);
    expect(fr.lifecycle.effects.releases.archive).toMatch(/nouvelles inscriptions deviennent impossibles/);
    expect(en.lifecycle.effects.releases.archive).toMatch(/distinct from a security retraction/);
    for (const kind of ["lesson-versions", "module-versions", "releases"] as const) {
      for (const verb of ["archive", "abandon"] as const) {
        expect(fr.lifecycle.effects[kind][verb].length).toBeGreaterThan(40);
        expect(en.lifecycle.effects[kind][verb].length).toBeGreaterThan(40);
      }
    }
  });
});

// ================================================================================ aucune suppression
function files(dir: string): string[] {
  return readdirSync(dir).flatMap((n) => {
    const p = join(dir, n);
    return statSync(p).isDirectory() ? files(p) : /\.(ts|tsx)$/.test(n) ? [p] : [];
  });
}

describe("aucune suppression destructive dans l'interface (S-01, B2-08)", () => {
  it("aucune action serveur n'appelle DELETE sur une version pédagogique", () => {
    const src = readFileSync(join(__dirname, "../lib/editorial-actions.ts"), "utf8");
    expect(src).not.toMatch(/method:\s*"DELETE"/);
    for (const f of [
      ...files(join(__dirname, "../app/[locale]/edition")),
      ...files(join(__dirname, "../components/edition")),
    ]) {
      const text = readFileSync(f, "utf8");
      expect(text, f).not.toMatch(/"DELETE"/);
      expect(text, f).not.toMatch(/Supprimer|>\s*Delete\s*</);
    }
  });
});

// ========================================================================================= aides
describe("aides d'affichage (l'API reste l'autorité)", () => {
  it("propose l'abandon aux auteurs (brouillon) et l'archivage aux relecteurs ou éditeurs", () => {
    const author = me({ permissions: ["content:create"] });
    const reviewer = me({ permissions: ["content:review"] });
    const publisher = me({ permissions: ["content:publish"] });
    expect(lifecycleOptions(author, "draft")).toEqual({ abandon: true, archive: false });
    expect(lifecycleOptions(author, "approved")).toEqual({ abandon: false, archive: false });
    expect(lifecycleOptions(reviewer, "draft")).toEqual({ abandon: false, archive: false });
    expect(lifecycleOptions(reviewer, "approved")).toEqual({ abandon: false, archive: true });
    expect(lifecycleOptions(publisher, "published")).toEqual({ abandon: false, archive: true });
    for (const s of ["medical_review", "archived"])
      expect(lifecycleOptions(reviewer, s)).toEqual({ abandon: false, archive: false });
    expect(lifecycleOptions(null, "draft")).toEqual({ abandon: false, archive: false });
  });

  it("ne signale un mélange que pour plusieurs juridictions spécifiques (D-B4)", () => {
    expect(jurisdictionMix([null, null, QC])).toEqual([QC]);
    expect(jurisdictionMix([QC, QC, undefined])).toEqual([QC]);
    expect(jurisdictionMix([QC, ON, null])).toHaveLength(2);
    expect(jurisdictionLabel(null, fr)).toBe("sans juridiction (toutes)");
    expect(jurisdictionLabel(QC, fr)).toBe("juridiction spécifique (réf. 66666666)");
    expect(jurisdictionLabel(null, en)).toBe("no jurisdiction (all)");
  });
});

// ==================================================================================== composants
const lesson = (versions: LessonWithVersions["versions"]): LessonWithVersions => ({
  id: LESSON,
  module_id: ID,
  code: "lecon-fictive",
  versions,
});

describe("éditeur de composition (B1-04 à B1-08)", () => {
  it("présente FR obligatoire, EN facultative, juridiction, position et caractère obligatoire", () => {
    const details = new Map([
      [
        LESSON,
        lesson([
          { id: FR1, locale: "fr", jurisdiction_id: null, version_no: 2, status: "medical_review", author_id: "u" },
          { id: OLD, locale: "fr", jurisdiction_id: QC, version_no: 1, status: "archived", author_id: "u" },
          { id: EN1, locale: "en", jurisdiction_id: QC, version_no: 1, status: "approved", author_id: "u" },
        ]),
      ],
    ]);
    render(
      <ModuleVersionEditor
        locale="fr"
        path={PATH}
        versionId={ID}
        etag='"e1"'
        summary={null}
        moduleLessons={[{ id: LESSON, code: "lecon-fictive", position: 0 }]}
        details={details}
        current={[]}
        t={fr}
      />,
    );
    const group = screen.getByRole("group", { name: "lecon-fictive" });
    const frSelect = within(group).getByLabelText("Version française (obligatoire)") as HTMLSelectElement;
    expect([...frSelect.options].map((o) => o.value)).toEqual([FR1]); // version archivée exclue
    expect(frSelect.options[0].textContent).toContain("sans juridiction (toutes)");
    const enSelect = within(group).getByLabelText("Version anglaise (facultative)") as HTMLSelectElement;
    expect(enSelect.value).toBe("");
    expect(enSelect.options[1].textContent).toContain("juridiction spécifique");
    expect(within(group).getByLabelText("Position").getAttribute("max")).toBe("1000");
    expect((within(group).getByLabelText("Leçon obligatoire") as HTMLInputElement).checked).toBe(true);
    expect((within(group).getByLabelText("Retenir cette leçon") as HTMLInputElement).checked).toBe(false);
    expect((document.querySelector('input[name="etag"]') as HTMLInputElement).value).toBe('"e1"');
    expect((screen.getByRole("button", { name: "Enregistrer le brouillon" }) as HTMLButtonElement).disabled).toBe(
      false,
    );
  });

  it("explique qu'une leçon sans version française ne peut pas être retenue", () => {
    render(
      <ModuleVersionEditor
        locale="fr"
        path={PATH}
        versionId={ID}
        etag='"e1"'
        summary={null}
        moduleLessons={[{ id: LESSON, code: "lecon-fictive", position: 0 }]}
        details={new Map([[LESSON, lesson([])]])}
        current={[]}
        t={fr}
      />,
    );
    expect(screen.getByTestId("no-fr-version").textContent).toContain("Aucune version française");
    expect(document.querySelector(`input[name="lesson_0"]`)).toBeNull();
  });

  it("affiche l'acteur réel de chaque décision (S-10)", () => {
    render(
      <DecisionHistory
        t={fr}
        format={(x) => x}
        meId="moi"
        decisions={[
          {
            id: 1,
            decision: "abandoned",
            from_status: "draft",
            to_status: "archived",
            actor_id: "moi",
            organization_id: null,
            content_sha256: null,
            comment: "Motif fictif",
            decided_at: "2026-12-14",
          },
          {
            id: 2,
            decision: "approved",
            from_status: "medical_review",
            to_status: "approved",
            actor_id: "abcdef1234",
            organization_id: null,
            content_sha256: null,
            comment: null,
            decided_at: "2026-12-14",
          },
        ]}
      />,
    );
    const actors = screen.getAllByTestId("decision-actor").map((x) => x.textContent);
    expect(actors).toEqual(["vous", "autre auteur (abcdef12)"]);
  });
});

// ======================================================================================= actions
const base = { locale: "fr", retour: PATH, kind: "module-versions", id: ID };

describe("archivage et abandon (B2, S-02, S-03, S-11)", () => {
  it("refuse un motif trop court ou une confirmation absente sans rien envoyer, et conserve le motif", async () => {
    mockApi(() => json(500, {}));
    expect(
      await run(lifecycleAction, { ...base, verb: "abandon", expected: "draft", reason: "abc", confirm: "on" }),
    ).toBe(`${PATH}?erreur=reason_required`);
    expect(await run(lifecycleAction, { ...base, verb: "abandon", expected: "draft", reason: "Motif fictif" })).toBe(
      `${PATH}?erreur=confirm_required`,
    );
    expect(calls).toEqual([]);
    expect(await readReason("module-versions", ID)).toEqual({
      kind: "module-versions",
      id: ID,
      verb: "abandon",
      reason: "Motif fictif",
    });
  });

  it("relit l'état : s'il a changé, aucune mutation et nouvelle confirmation exigée", async () => {
    mockApi((c) => (c.method === "GET" ? json(200, { id: ID, status: "medical_review" }) : json(200, {})));
    const url = await run(lifecycleAction, {
      ...base,
      verb: "abandon",
      expected: "draft",
      reason: "Motif fictif",
      confirm: "on",
    });
    expect(url).toBe(`${PATH}?erreur=state_changed`);
    expect(calls.filter((c) => c.method === "POST")).toEqual([]);
  });

  it("envoie la transition motivée puis efface le motif conservé", async () => {
    mockApi((c) => (c.method === "GET" ? json(200, { id: ID, status: "draft" }) : json(200, { status: "archived" })));
    const url = await run(lifecycleAction, {
      ...base,
      verb: "abandon",
      expected: "draft",
      reason: "Motif fictif",
      confirm: "on",
    });
    expect(url).toBe(`${PATH}?etat=abandoned`);
    const post = calls.find((c) => c.method === "POST");
    expect(post).toMatchObject({
      url: `/api/v1/editorial/module-versions/${ID}/abandon`,
      body: { reason: "Motif fictif" },
    });
    expect(await readReason("module-versions", ID)).toBeNull();
  });

  it("sur demande de réauthentification, conserve le motif sans rejouer l'action", async () => {
    mockApi((c) =>
      c.method === "GET"
        ? json(200, { id: ID, status: "approved" })
        : json(403, { type: "https://nurselearn.ai/problems/reauthentication-required" }),
    );
    const fields = {
      ...base,
      kind: "releases",
      verb: "archive",
      expected: "approved",
      reason: "Archivage fictif",
      confirm: "on",
    };
    expect(await run(lifecycleAction, fields)).toBe(`${PATH}?erreur=reauth`);
    expect(calls.filter((c) => c.method === "POST")).toHaveLength(1);
    expect((await readReason("releases", ID))?.reason).toBe("Archivage fictif");
    expect(await readReason("module-versions", ID)).toBeNull(); // propre à l'élément et à son type
    // L'annulation efface le motif sans aucune requête.
    mockApi(() => json(500, {}));
    expect(await run(cancelPendingAction, { locale: "fr", retour: `${PATH}?erreur=reauth` })).toBe(
      `${PATH}?etat=cancelled`,
    );
    expect(calls).toEqual([]);
    expect(await readReason("releases", ID)).toBeNull();
  });

  it("traduit les refus de l'API (version citée, transition, conflit) sans texte réfléchi", async () => {
    for (const [status, body, code] of [
      [409, { code: "in_use", detail: "<script>" }, "in_use"],
      [409, { code: "transition_forbidden" }, "transition_forbidden"],
      [403, { type: "x/forbidden" }, "forbidden"],
      [404, {}, "not_found"],
    ] as const) {
      mockApi((c) => (c.method === "GET" ? json(200, { id: ID, status: "approved" }) : json(status, body)));
      const fields = { ...base, verb: "archive", expected: "approved", reason: "Motif fictif", confirm: "on" };
      expect(await run(lifecycleAction, fields)).toBe(`${PATH}?erreur=${code}`);
    }
  });

  it("refuse un retour hors de l'espace d'édition (aucune redirection ouverte)", async () => {
    mockApi(() => json(500, {}));
    const url = await run(lifecycleAction, {
      ...base,
      retour: "https://evil.example/x",
      verb: "abandon",
      expected: "draft",
      reason: "a",
    });
    expect(url).toBe("/fr/edition?erreur=reason_required");
  });
});

describe("enregistrement d'un brouillon et conflit 412 (B1-11, S-08)", () => {
  const lessonApi = (c: Call) =>
    c.url.startsWith(`/api/v1/editorial/lessons/${LESSON}`)
      ? json(
          200,
          lesson([
            { id: FR1, locale: "fr", jurisdiction_id: null, version_no: 1, status: "draft", author_id: "u" },
            { id: EN1, locale: "en", jurisdiction_id: null, version_no: 1, status: "draft", author_id: "u" },
          ]),
        )
      : null;
  const fields = {
    locale: "fr",
    retour: PATH,
    id: ID,
    etag: '"e1"',
    lesson_0: LESSON,
    inc_0: "on",
    fr_0: FR1,
    en_0: EN1,
    pos_0: "0",
    req_0: "on",
  };

  it("envoie If-Match et la composition FR/EN", async () => {
    mockApi((c) => lessonApi(c) ?? json(200, {}));
    expect(await run(saveModuleVersionAction, fields)).toBe(`${PATH}?etat=saved`);
    const patch = calls.find((c) => c.method === "PATCH");
    expect(patch?.ifMatch).toBe('"e1"');
    expect(patch?.body).toMatchObject({
      lessons: [{ lesson_id: LESSON, position: 0, required: true, versions: { fr: FR1, en: EN1 } }],
    });
  });

  it("conflit : rien n'est écrasé, la proposition est conservée pour comparaison", async () => {
    mockApi((c) => lessonApi(c) ?? json(412, { type: "x/stale-draft" }));
    expect(await run(saveModuleVersionAction, fields)).toBe(`${PATH}?erreur=stale`);
    expect(calls.filter((c) => c.method === "PATCH")).toHaveLength(1); // aucune nouvelle tentative automatique
    const kept = await readProposal(ID);
    expect(kept?.lessons).toEqual([{ lesson_id: LESSON, fr: FR1, en: EN1, position: 0, required: true }]);
    expect(await readProposal(LESSON)).toBeNull(); // propre à cette version
  });

  it("refuse une version de la mauvaise langue ou sans ETag avant tout envoi", async () => {
    mockApi((c) => lessonApi(c) ?? json(200, {}));
    expect(await run(saveModuleVersionAction, { ...fields, fr_0: EN1 })).toBe(`${PATH}?erreur=missing_base_locale`);
    expect(await run(saveModuleVersionAction, { ...fields, etag: "" })).toBe(`${PATH}?erreur=stale`);
    expect(await run(saveModuleVersionAction, { ...fields, inc_0: "" })).toBe(`${PATH}?erreur=empty_module_version`);
    expect(await run(saveModuleVersionAction, { ...fields, pos_0: "-1" })).toBe(`${PATH}?erreur=invalid`);
    expect(calls.filter((c) => c.method === "PATCH")).toEqual([]);
  });

  it("ignore une proposition conservée falsifiée ou malformée", async () => {
    jar.set("nl_mv_proposal", "pas-du-base64-valide!!");
    jar.set("__Host-nl_mv_proposal", "pas-du-base64-valide!!");
    expect(await readProposal(ID)).toBeNull();
  });
});
