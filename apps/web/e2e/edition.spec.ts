import AxeBuilder from "@axe-core/playwright";
import {
  expect,
  request as playwrightRequest,
  test,
  type APIRequestContext,
  type Browser,
  type BrowserContext,
  type Page,
} from "@playwright/test";
import { mkdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

// 2.2.6-a — parcours de l'interface éditoriale (relecture, sources, composition des éditions) sur la PILE RÉELLE.
// Données ENTIÈREMENT FICTIVES et non médicales préparées par scripts/e2e_editorial_setup.py. Aucun compte
// n'est un relecteur médical qualifié ; aucune décision n'est une validation clinique. Exécution en série.
//
// E2E_EDITORIAL_FILE : fichier JSON de la préparation (comptes à mots de passe aléatoires, identifiants)
// E2E_CAPTURES       : dossier des captures d'écran (facultatif)
// E2E_API_URL        : adresse de l'API pour les appels directs, si elle diffère de celle de la préparation
type Account = { email: string; password: string; id: string };
type Setup = {
  tag: string;
  api: string;
  accounts: Record<"author" | "reviewer" | "orgReviewer" | "authorB" | "learner" | "authorReviewer", Account> & {
    staleReviewer: Account & { session: string };
  };
  orgA: string;
  orgB: string;
  sources: { verified: string; unverified: string };
  program: string;
  medicalProgram: string;
  modules: string[];
  moduleVersions: string[];
  lessons: { lesson: string; fr: string; en: string }[];
  releases: { published: string; draft: string; approved: string; medical: string };
  review: { approvable: string; changes: string; unverified: string; own: string; orgB: string };
};

const RAW = process.env.E2E_EDITORIAL_FILE ? readFileSync(process.env.E2E_EDITORIAL_FILE, "utf8") : undefined;
test.skip(!RAW, "E2E_EDITORIAL_FILE absent : parcours éditoriaux réservés à la validation 2.2.6-a (pile réelle)");
const S: Setup = RAW ? JSON.parse(RAW) : ({} as Setup);
const CAPTURES = process.env.E2E_CAPTURES;
const AXE_TAGS = ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"];
const MOBILE = { width: 390, height: 844 };
const DESKTOP = { width: 1280, height: 900 };
const E = "/api/v1/editorial";

test.describe.configure({ mode: "serial" });

let api: APIRequestContext;
const sessions: { context: BrowserContext; page: Page }[] = [];

async function capture(page: Page, name: string) {
  if (!CAPTURES) return;
  mkdirSync(CAPTURES, { recursive: true });
  await page.screenshot({ path: join(CAPTURES, `${name}.png`), fullPage: true });
}

async function expectAccessible(page: Page) {
  await expect(page).toHaveTitle(/NurseLearn AI/);
  const results = await new AxeBuilder({ page }).withTags(AXE_TAGS).analyze();
  expect(
    results.violations.map((v) => `${v.id} (${v.impact}): ${v.nodes.map((n) => n.target.join(" ")).join(", ")}`),
  ).toEqual([]);
}

async function login(page: Page, who: Account, locale: "fr" | "en" = "fr") {
  await page.goto(`/${locale}/connexion`);
  await page.locator("#email").fill(who.email);
  await page.locator("#password").fill(who.password);
  await page.getByTestId("login-submit").click();
  await expect(page).toHaveURL(new RegExp(`/${locale}/compte`));
}

// Une session navigateur PAR COMPTE, réutilisée d'un cas à l'autre ; les appels directs à l'API utilisent le jeton de
// CETTE session (cookie HttpOnly lu par Playwright, jamais exposé à la page). Cinq connexions au total : les limites
// existantes (30 connexions par 10 minutes et par adresse, partagées avec les parcours médias et apprenant) ne sont
// ni contournées ni assouplies.
const pages = new Map<string, Page>();

async function as(browser: Browser, who: Account, viewport = DESKTOP) {
  const cached = pages.get(who.email);
  if (cached) {
    await cached.setViewportSize(viewport);
    return cached;
  }
  const context = await browser.newContext({ viewport });
  const page = await context.newPage();
  await login(page, who);
  sessions.push({ context, page });
  pages.set(who.email, page);
  return page;
}

/** Second onglet de la MÊME session (copie de l'état du navigateur, aucune nouvelle connexion). */
async function sameSession(browser: Browser, page: Page) {
  const context = await browser.newContext({ viewport: DESKTOP, storageState: await page.context().storageState() });
  const second = await context.newPage();
  sessions.push({ context, page: second });
  return second;
}

/** Jeton d'API d'un compte fictif = jeton de sa session navigateur (appels DIRECTS : l'API refuse quoi qu'affiche
 * l'interface). */
async function token(who: Account): Promise<string> {
  const page = pages.get(who.email);
  if (!page) throw new Error(`session absente pour ${who.email} : ouvrir la session avant l'appel direct`);
  const cookie = (await page.context().cookies()).find((c) => c.name.endsWith("nl_session"));
  if (!cookie) throw new Error("cookie de session introuvable");
  return cookie.value;
}

async function call(method: string, path: string, bearer: string | null, data?: unknown, headers = {}) {
  return api.fetch(path, {
    method,
    data,
    headers: { ...(bearer ? { Authorization: `Bearer ${bearer}` } : {}), Accept: "application/json", ...headers },
  });
}

async function problemCode(r: { json: () => Promise<unknown> }): Promise<string | undefined> {
  const body = (await r.json()) as { code?: string; type?: string };
  return body.code ?? body.type?.split("/").pop()?.replace(/-/g, "_");
}

const review = (kind: string, id: string, locale = "fr") => `/${locale}/edition/relecture/${kind}/${id}`;
const editionUrl = (id: string, locale = "fr") => `/${locale}/edition/editions/${id}`;

test.beforeAll(async () => {
  // Appels directs à l'API : adresse interne de la pile (réseau Docker) ou, en CI, port publié sur l'hôte.
  api = await playwrightRequest.newContext({ baseURL: process.env.E2E_API_URL ?? S.api });
});
// Rythme : la limite existante de l'API (300 requêtes par minute et par adresse) s'applique aussi aux parcours ;
// elle n'est ni contournée ni relevée, on laisse simplement une marge entre deux cas.
test.afterEach(async () => {
  await new Promise((resolve) => setTimeout(resolve, 2000));
});
test.afterAll(async () => {
  for (const s of sessions) await s.context.close().catch(() => undefined);
  await api?.dispose();
});

// ------------------------------------------------------------------------------------- accès
test("E-01 accès éditorial autorisé (auteur, relecteur) et bandeau de démonstration (E-40)", async ({ browser }) => {
  const author = await as(browser, S.accounts.author);
  await author.goto("/fr/edition");
  for (const id of ["hub-review", "hub-sources", "hub-programs", "hub-library"]) {
    await expect(author.getByTestId(id)).toBeVisible();
  }
  await expectAccessible(author);
  const reviewer = await as(browser, S.accounts.reviewer);
  await reviewer.goto("/fr/edition/relecture");
  await expect(reviewer.getByTestId("queue-table")).toBeVisible();
  await expect(reviewer.getByTestId("demo-banner")).toBeVisible();
  await expectAccessible(reviewer);
  await capture(reviewer, "2.2.6a-file-relecture-fr");
});

test("E-02 accès apprenant refusé (page et API)", async ({ browser }) => {
  const learner = await as(browser, S.accounts.learner);
  for (const path of ["/fr/edition/relecture", "/fr/edition/sources", "/fr/edition/programmes"]) {
    await learner.goto(path);
    await expect(learner.getByRole("note").first()).toBeVisible();
    await expect(learner.getByTestId("queue-table")).toHaveCount(0);
    await expect(learner.getByTestId("sources-table")).toHaveCount(0);
    await expect(learner.getByTestId("programs-table")).toHaveCount(0);
  }
  await learner.goto(review("lesson-versions", S.review.approvable));
  await expect(learner.getByTestId("decision-form")).toHaveCount(0);
  const t = await token(S.accounts.learner);
  expect((await call("GET", `${E}/review-queue`, t)).status()).toBe(403);
  expect([403, 404]).toContain((await call("GET", `${E}/lesson-versions/${S.review.approvable}`, t)).status());
});

test("E-03 accès inter-établissements refusé (IDOR : même réponse qu'inexistant)", async ({ browser }) => {
  const orgReviewer = await as(browser, S.accounts.orgReviewer);
  const r = await orgReviewer.goto(review("lesson-versions", S.review.orgB));
  expect(r?.status()).toBe(404);
  await expect(orgReviewer.getByTestId("decision-form")).toHaveCount(0);
  const t = await token(S.accounts.orgReviewer);
  expect((await call("GET", `${E}/lesson-versions/${S.review.orgB}`, t)).status()).toBe(404);
  expect((await call("GET", `${E}/lesson-versions/${crypto.randomUUID()}`, t)).status()).toBe(404);
  const queue = (await (await call("GET", `${E}/review-queue?organization=${S.orgB}`, t)).json()) as unknown[];
  expect(queue).toEqual([]);
});

// ---------------------------------------------------------------------------------- relecture
test("E-04 consultation d'une version précise (contenu, sources, médias, historique)", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(review("lesson-versions", S.review.approvable));
  await expect(page.getByTestId("version-title")).toContainText("Leçon fictive 1");
  await expect(page.getByTestId("editorial-status")).toBeVisible();
  await expect(page.getByTestId("cited-sources")).toContainText("Guide fictif vérifié");
  await expect(page.locator("#medias-titre")).toBeVisible(); // médias autorisés (liste ou état vide)
  await expect(page.getByTestId("decision-history")).toBeVisible();
  await expect(page.getByTestId("decision-form")).toBeVisible();
  await expectAccessible(page);
  await capture(page, "2.2.6a-version-fr");
});

test("E-05 auto-approbation refusée (interface et API)", async ({ browser }) => {
  const page = await as(browser, S.accounts.authorReviewer);
  await page.goto("/fr/edition/relecture");
  await expect(page.getByTestId("queue-own").first()).toBeVisible();
  await page.goto(review("lesson-versions", S.review.own));
  await expect(page.getByTestId("decision-unavailable")).toBeVisible();
  await expect(page.getByTestId("decision-form")).toHaveCount(0);
  const t = await token(S.accounts.authorReviewer);
  const r = await call("POST", `${E}/lesson-versions/${S.review.own}/approve`, t, { next_review_due: null });
  expect(r.status()).toBe(403);
  expect(await problemCode(r)).toBe("self_approval");
});

test("E-06 demande de correction : motif obligatoire, puis retour en brouillon", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(review("lesson-versions", S.review.changes));
  await page.locator("#d-changes").check();
  await page.getByTestId("decision-submit").click();
  await expect(page.getByTestId("form-error")).toBeVisible();
  await expect(page.getByTestId("editorial-status")).toContainText(/relecture/i);
  await page.locator("#d-changes").check();
  await page.locator("#d-comment").fill("Correction fictive demandée (démonstration).");
  await page.getByTestId("decision-submit").click();
  await expect(page.getByTestId("form-status")).toBeVisible();
  await expect(page.getByTestId("editorial-status")).toContainText(/brouillon/i);
  await expect(page.getByTestId("decision-history")).toContainText("Correction fictive demandée");
});

test("E-12 source non vérifiée : approbation refusée, version inchangée", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(review("lesson-versions", S.review.unverified));
  await expect(page.getByTestId("cited-sources")).toContainText("Référence fictive non vérifiée");
  await page.locator("#d-approve").check();
  await page.getByTestId("decision-submit").click();
  await expect(page.getByTestId("form-error")).toContainText(/vérifiées/);
  await expect(page.getByTestId("editorial-status")).toContainText(/relecture/i);
});

test("E-07 approbation autorisée sur données fictives, puis E-08 version figée", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(review("lesson-versions", S.review.approvable));
  await page.locator("#d-approve").check();
  await expect(page.locator("#d-due")).not.toHaveValue("");
  await page.getByTestId("decision-submit").click();
  await expect(page.getByTestId("form-status")).toBeVisible();
  await expect(page.getByTestId("editorial-status")).toContainText(/approuv/i);
  // E-08 : version figée — aucun formulaire, et l'API refuse la modification directe.
  await expect(page.getByTestId("frozen-notice")).toBeVisible();
  await expect(page.getByTestId("decision-form")).toHaveCount(0);
  await expect(page.getByTestId("submit-form")).toHaveCount(0);
  const t = await token(S.accounts.author);
  const r = await call(
    "PATCH",
    `${E}/lesson-versions/${S.review.approvable}`,
    t,
    { title: "Tentative de modification" },
    { "If-Match": '"x"' },
  );
  expect(r.status()).toBe(409);
});

test("E-29 comparaison de versions d'une même leçon ; éléments différents refusés", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  const v1 = S.lessons[0].fr;
  await page.goto(`${review("lesson-versions", S.review.approvable)}/comparer?avec=${v1}`);
  await expect(page.getByTestId("diff-view")).toBeVisible();
  await expectAccessible(page);
  await capture(page, "2.2.6a-comparaison-fr");
  const t = await token(S.accounts.reviewer);
  const r = await call("GET", `${E}/lesson-versions/${S.review.approvable}/diff?against=${S.lessons[1].fr}`, t);
  expect(r.status()).toBe(422);
  expect(await problemCode(r)).toBe("incomparable");
});

test("E-28 filtres de la file (M1) : restreignent sans fuite ; valeurs invalides refusées", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto("/fr/edition/relecture?type=releases");
  await expect(page.getByTestId("queue-filters")).toBeVisible();
  const rows = page.getByTestId("queue-row");
  const n = await rows.count();
  for (let i = 0; i < n; i += 1) await expect(rows.nth(i)).toContainText(/dition/);
  const t = await token(S.accounts.reviewer);
  expect((await call("GET", `${E}/review-queue?kind=inconnu`, t)).status()).toBe(422);
  expect((await call("GET", `${E}/review-queue?jurisdiction=${"x".repeat(40)}`, t)).status()).toBe(422);
  const ta = await token(S.accounts.orgReviewer);
  const scoped = (await (await call("GET", `${E}/review-queue`, ta)).json()) as { id: string }[];
  expect(scoped.map((x) => x.id)).not.toContain(S.review.orgB);
});

test("E-26 réauthentification exigée pour une session inactive", async ({ browser }) => {
  // Connexion préalable d'un autre compte : seulement pour connaître le nom réel du cookie de session.
  const probe = await as(browser, S.accounts.learner);
  const name = (await probe.context().cookies()).find((c) => c.name.endsWith("nl_session"))?.name ?? "nl_session";
  const context = await browser.newContext({ viewport: DESKTOP });
  sessions.push({ context, page: await context.newPage() });
  const url = new URL(test.info().project.use.baseURL ?? "http://localhost:3000");
  await context.addCookies([
    {
      name,
      value: S.accounts.staleReviewer.session,
      domain: url.hostname,
      path: "/",
      httpOnly: true,
      secure: false,
      sameSite: "Lax",
    },
  ]);
  const page = sessions[sessions.length - 1].page;
  await page.goto(review("lesson-versions", S.review.unverified));
  await expect(page.getByTestId("media-reauth")).toBeVisible();
  await capture(page, "2.2.6a-reauthentification-fr");
});

test("E-27 bouton masqué ≠ autorisation : appels directs refusés par l'API", async ({ browser }) => {
  await as(browser, S.accounts.learner);
  await as(browser, S.accounts.orgReviewer);
  const learner = await token(S.accounts.learner);
  expect([403, 404]).toContain(
    (await call("POST", `${E}/lesson-versions/${S.review.unverified}/approve`, learner, {})).status(),
  );
  const orgReviewer = await token(S.accounts.orgReviewer);
  // Édition du catalogue public : un relecteur d'établissement n'a pas la portée de publication globale.
  expect([403, 404]).toContain(
    (await call("POST", `${E}/releases/${S.releases.approved}/publish`, orgReviewer)).status(),
  );
  expect([403, 404]).toContain(
    (
      await call("POST", `${E}/lesson-versions/${S.review.orgB}/request-changes`, orgReviewer, { comment: "Essai" })
    ).status(),
  );
  expect((await call("POST", `${E}/references/${S.sources.unverified}/verify`, orgReviewer)).status()).toBe(403);
});

// ------------------------------------------------------------------------------------- sources
test("E-35 statut de vérification : jamais « vérifiée » sans preuve ; recherche et filtres (M5)", async ({
  browser,
}) => {
  const page = await as(browser, S.accounts.author);
  await page.goto(`/fr/edition/sources?q=${encodeURIComponent(S.tag)}`);
  await expect(page.getByTestId("sources-table")).toBeVisible();
  const verified = page.getByTestId("source-row").filter({ hasText: "Guide fictif vérifié" });
  const unverified = page.getByTestId("source-row").filter({ hasText: "Référence fictive non vérifiée" });
  await expect(verified.getByTestId("verification")).toHaveAttribute("data-verified", "true");
  await expect(unverified.getByTestId("verification")).toHaveAttribute("data-verified", "false");
  await page.goto(`/fr/edition/sources?q=${encodeURIComponent(S.tag)}&verification=false&type=guideline`);
  await expect(page.getByTestId("source-row").filter({ hasText: "Guide fictif vérifié" })).toHaveCount(0);
  await expectAccessible(page);
  await capture(page, "2.2.6a-sources-fr");
});

test("E-34 source sans adresse, DOI ni ISBN, ou adresse non https : refusée", async () => {
  const t = await token(S.accounts.author);
  const base = { kind: "article", title: `Source fictive invalide ${S.tag}` };
  expect((await call("POST", `${E}/references`, t, base)).status()).toBe(422);
  expect((await call("POST", `${E}/references`, t, { ...base, url: "http://exemple.invalid/x" })).status()).toBe(422);
});

let createdSource = "";
test("E-13 création d'une source (non vérifiée) puis vérification par un relecteur global seulement", async ({
  browser,
}) => {
  const author = await as(browser, S.accounts.author);
  await author.goto("/fr/edition/sources/nouvelle");
  await expect(author.getByTestId("source-form")).toBeVisible();
  await expectAccessible(author);
  await author.locator("#src-title").fill(`Source fictive créée E2E ${S.tag}`);
  await author.locator("#src-publisher").fill("Éditeur fictif");
  await author.locator("#src-url").fill(`https://exemple.invalid/e2e-${S.tag}`);
  await author.getByTestId("source-create").click();
  await expect(author).toHaveURL(/\/fr\/edition\/sources\/[0-9a-f-]{36}/);
  createdSource = author.url().split("/sources/")[1].split("?")[0];
  await expect(author.getByTestId("verification")).toHaveAttribute("data-verified", "false");
  await expect(author.getByTestId("source-verify-form")).toHaveCount(0);
  // Relecteur d'établissement (portée non globale) : aucune action de vérification.
  const orgReviewer = await as(browser, S.accounts.orgReviewer);
  await orgReviewer.goto(`/fr/edition/sources/${createdSource}`);
  await expect(orgReviewer.getByTestId("source-verify-form")).toHaveCount(0);
  // Relecteur plateforme : vérification enregistrée par la base (acteur de la session).
  const reviewer = await as(browser, S.accounts.reviewer);
  await reviewer.goto(`/fr/edition/sources/${createdSource}`);
  await reviewer.getByTestId("source-verify").click();
  await expect(reviewer.getByTestId("form-status")).toBeVisible();
  await expect(reviewer.getByTestId("verification")).toHaveAttribute("data-verified", "true");
  await capture(reviewer, "2.2.6a-source-fiche-fr");
});

test("E-36 retrait d'une source : motif obligatoire", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(`/fr/edition/sources/${createdSource}`);
  // Motif vide : le navigateur bloque l'envoi (champ requis) ; l'API le refuse aussi en appel direct.
  await page.getByTestId("source-withdraw").click();
  expect(await page.locator("#w-reason").evaluate((el) => (el as HTMLTextAreaElement).validity.valueMissing)).toBe(
    true,
  );
  await expect(page.getByTestId("form-status")).toHaveCount(0);
  const t = await token(S.accounts.reviewer);
  const r = await call("POST", `${E}/references/${createdSource}/withdraw`, t, { reason: "" });
  expect(r.status()).toBe(422);
  await page.locator("#w-reason").fill("Retrait fictif de démonstration");
  await page.getByTestId("source-withdraw").click();
  await expect(page.getByTestId("form-status")).toBeVisible();
  await expect(page.getByTestId("source-withdraw-form")).toHaveCount(0);
});

// ------------------------------------------------------------------------------------ éditions
test("E-32 édition historique publiée : consultation seule", async ({ browser }) => {
  const page = await as(browser, S.accounts.author);
  await page.goto(`/fr/edition/programmes/${S.program}`);
  await expect(page.getByTestId("releases-table")).toBeVisible();
  await expectAccessible(page);
  await page.goto(editionUrl(S.releases.published));
  await expect(page.getByTestId("frozen-notice")).toBeVisible();
  await expect(page.getByTestId("composition-form")).toHaveCount(0);
  await expect(page.getByTestId("release-publish-form")).toHaveCount(0);
});

test("E-09 composition d'une édition valide (ajout d'une version approuvée, prérequis)", async ({ browser }) => {
  const page = await as(browser, S.accounts.author);
  await page.goto(editionUrl(S.releases.draft));
  await expect(page.getByTestId("composition-form")).toBeVisible();
  await page.locator("#ajouter").selectOption(S.modules[1]);
  await page.getByTestId("add-module-choose").click();
  await page.locator("#add_mv").selectOption(S.moduleVersions[1]);
  await page.locator("#change_summary").fill("Composition fictive : deux modules");
  await page.getByTestId("composition-save").click();
  await expect(page.getByTestId("form-status")).toBeVisible();
  await expect(page.getByTestId("composition-row")).toHaveCount(2);
  await page.locator("#add_pre_module").selectOption(S.modules[1]);
  await page.locator("#add_pre_requires").selectOption(S.modules[0]);
  await page.locator("#change_summary").fill("Composition fictive : prérequis");
  await page.getByTestId("composition-save").click();
  await expect(page.getByTestId("form-status")).toBeVisible();
  await expect(page.getByTestId("release-checks")).toBeVisible();
  await expectAccessible(page);
  await capture(page, "2.2.6a-composition-fr");
});

test("E-17 conflit de modification concurrente : ETag périmé refusé (412)", async ({ browser }) => {
  const first = await as(browser, S.accounts.author);
  const second = await sameSession(browser, first);
  await first.goto(editionUrl(S.releases.draft));
  await second.goto(editionUrl(S.releases.draft));
  await first.locator("#change_summary").fill("Modification fictive A");
  await first.getByTestId("composition-save").click();
  await expect(first.getByTestId("form-status")).toBeVisible();
  await second.locator("#change_summary").fill("Modification fictive B");
  await second.getByTestId("composition-save").click();
  await expect(second.getByTestId("form-error")).toContainText(/modifié depuis votre lecture/);
});

test("E-10 composition incompatible refusée ; E-11 prérequis circulaires annoncés (M3) puis refusés", async () => {
  const t = await token(S.accounts.author);
  const read = await call("GET", `${E}/releases/${S.releases.draft}`, t);
  const etag = read.headers()["etag"];
  const modules = S.moduleVersions.map((id, position) => ({ module_version_id: id, position }));
  const bad = await call(
    "PATCH",
    `${E}/releases/${S.releases.draft}`,
    t,
    { modules: [{ module_version_id: crypto.randomUUID(), position: 0 }], change_summary: "Version inconnue" },
    { "If-Match": etag },
  );
  expect([404, 409, 422]).toContain(bad.status());
  const cycle = await call(
    "PATCH",
    `${E}/releases/${S.releases.draft}`,
    t,
    {
      modules,
      prerequisites: [
        { module_id: S.modules[0], requires: S.modules[1] },
        { module_id: S.modules[1], requires: S.modules[0] },
      ],
      change_summary: "Prérequis circulaires",
    },
    { "If-Match": etag },
  );
  // Brouillon : composition de travail acceptée ; le cycle est annoncé par M3 et refusé à la soumission.
  expect(cycle.status()).toBe(200);
  const checks = await (await call("GET", `${E}/releases/${S.releases.draft}/checks`, t)).json();
  expect(checks.blockers.map((b: { issue: string }) => b.issue)).toContain("prerequisite_cycle");
  const submitted = await call("POST", `${E}/releases/${S.releases.draft}/submit`, t);
  expect(submitted.status()).toBe(422);
  expect(await problemCode(submitted)).toBe("prerequisite_cycle");
  expect((await (await call("GET", `${E}/releases/${S.releases.draft}`, t)).json()).status).toBe("draft");
});

test("E-31 contrôle de complétude (M3) sans effet de bord ; E-30 publication d'un brouillon refusée", async () => {
  const t = await token(S.accounts.reviewer);
  const before = (await (await call("GET", `${E}/releases/${S.releases.approved}`, t)).json()).status;
  const checks = await (await call("GET", `${E}/releases/${S.releases.approved}/checks`, t)).json();
  expect(checks.publishable).toBe(true);
  const after = (await (await call("GET", `${E}/releases/${S.releases.approved}`, t)).json()).status;
  expect([before, after]).toEqual(["approved", "approved"]);
  const draftChecks = await (await call("GET", `${E}/releases/${S.releases.draft}/checks`, t)).json();
  expect(draftChecks.publishable).toBe(false);
  const r = await call("POST", `${E}/releases/${S.releases.draft}/publish`, t);
  expect(r.status()).toBe(409);
  expect(await problemCode(r)).toBe("transition_forbidden");
});

test("E-15 publication médicale bloquée : explication D9/D10, aucun bouton, API refuse", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(editionUrl(S.releases.medical));
  await expect(page.getByTestId("medical-block")).toBeVisible();
  await expect(page.getByTestId("medical-block")).toContainText("D9");
  await expect(page.getByTestId("medical-block")).toContainText("D10");
  await expect(page.getByTestId("release-publish-form")).toHaveCount(0);
  await expectAccessible(page);
  await capture(page, "2.2.6a-blocage-medical-fr");
  const t = await token(S.accounts.reviewer);
  const r = await call("POST", `${E}/releases/${S.releases.medical}/publish`, t);
  expect(r.status()).toBe(403);
  expect(await problemCode(r)).toBe("medical_publication_disabled");
  const checks = await (await call("GET", `${E}/releases/${S.releases.medical}/checks`, t)).json();
  expect(checks.publishable).toBe(false);
  expect(checks.status).toBe("approved");
});

test("E-33 publication non médicale fictive par content:publish", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(editionUrl(S.releases.approved));
  await expect(page.getByTestId("checks-ok")).toBeVisible();
  await page.getByTestId("release-publish").click();
  await expect(page.getByTestId("form-status")).toBeVisible();
  await expect(page.getByTestId("frozen-notice")).toBeVisible();
  await expect(page.getByTestId("release-publish-form")).toHaveCount(0);
});

// ------------------------------------------------------------------- langues, mobile, clavier
test("E-19 interface française et E-20 interface anglaise", async ({ browser }) => {
  const fr = await as(browser, S.accounts.reviewer);
  await fr.goto("/fr/edition/relecture");
  await expect(fr.locator("html")).toHaveAttribute("lang", "fr");
  await expect(fr.locator("h1")).toContainText("relecture", { ignoreCase: true });
  const en = fr; // même session : la langue est portée par l'adresse
  for (const path of [
    "/en/edition/relecture",
    `/en/edition/sources/${S.sources.verified}`,
    editionUrl(S.releases.medical, "en"),
    review("lesson-versions", S.review.unverified, "en"),
  ]) {
    await en.goto(path);
    await expect(en.locator("html")).toHaveAttribute("lang", "en");
    const text = await en.locator("main").innerText();
    expect(text).not.toMatch(/undefined|\[object Object\]/);
    await expectAccessible(en);
  }
  await en.goto("/en/edition/relecture");
  await expect(en.locator("h1")).toContainText("review", { ignoreCase: true });
  await capture(en, "2.2.6a-file-relecture-en");
  await en.goto(editionUrl(S.releases.medical, "en"));
  await capture(en, "2.2.6a-blocage-medical-en");
});

test("E-21 mobile (390 × 844) : aucune perte d'action, aucun défilement horizontal", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer, MOBILE);
  for (const [path, testId] of [
    ["/fr/edition/relecture", "queue-table"],
    [review("lesson-versions", S.review.unverified), "decision-form"],
    [`/fr/edition/sources?q=${encodeURIComponent(S.tag)}`, "sources-table"],
    [editionUrl(S.releases.medical), "medical-block"],
  ] as const) {
    await page.goto(path);
    await expect(page.getByTestId(testId)).toBeVisible();
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
    expect(overflow).toBeLessThanOrEqual(1);
    await expectAccessible(page);
  }
  await page.goto(review("lesson-versions", S.review.unverified));
  await capture(page, "2.2.6a-version-mobile");
  await page.goto("/fr/edition/relecture");
  await capture(page, "2.2.6a-file-relecture-mobile");
});

test("E-18 navigation clavier : ouverture d'un élément et décision au clavier", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto("/fr/edition/relecture");
  const target = page.getByTestId("queue-open").first();
  for (let i = 0; i < 80; i += 1) {
    await page.keyboard.press("Tab");
    if (await target.evaluate((el) => el === document.activeElement)) break;
  }
  await expect(target).toBeFocused();
  await page.keyboard.press("Enter");
  await expect(page).toHaveURL(/\/edition\/relecture\/[a-z-]+\/[0-9a-f-]{36}/);
  await page.goto(review("lesson-versions", S.review.unverified));
  await page.locator("#d-changes").focus();
  await page.keyboard.press("Space");
  await expect(page.locator("#d-changes")).toBeChecked();
  await page.keyboard.press("Tab");
  const focused = await page.evaluate(() => document.activeElement?.id ?? document.activeElement?.tagName);
  expect(focused).toBeTruthy();
});

test("E-22 axe : écrans vides et d'erreur", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(`/fr/edition/sources?q=${encodeURIComponent("aucun-resultat-" + S.tag)}`);
  await expect(page.getByTestId("sources-empty")).toBeVisible();
  await expectAccessible(page);
  await page.goto(`${review("lesson-versions", S.review.unverified)}?erreur=source_unverified`);
  await expect(page.getByTestId("form-error")).toBeVisible();
  await expectAccessible(page);
});

test("E-23 aucune fuite de secret ni de jeton dans le HTML et le flux d'hydratation", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  const secrets = [
    ...Object.values(S.accounts).map((a) => a.password),
    S.accounts.staleReviewer.session,
    "session_token",
    "BEGIN PRIVATE",
  ].filter(Boolean);
  for (const path of [
    "/fr/edition/relecture",
    review("lesson-versions", S.review.unverified),
    `/fr/edition/sources/${S.sources.verified}`,
    editionUrl(S.releases.draft),
    editionUrl(S.releases.medical),
  ]) {
    await page.goto(path);
    const html = await page.content();
    for (const s of secrets) expect(html.includes(s), `secret dans ${path}`).toBe(false);
    expect(html).not.toMatch(/X-Amz-Signature|rustfs|:9000\//i);
  }
});

test("E-16 session révoquée : plus aucun accès à l'espace d'édition", async ({ browser }) => {
  const page = await as(browser, S.accounts.author);
  await page.goto("/fr/edition/relecture");
  const t = await token(S.accounts.author);
  expect((await call("POST", "/api/v1/auth/logout-all", t)).status()).toBe(204);
  await page.goto(editionUrl(S.releases.draft));
  await expect(page).toHaveURL(/\/fr\/connexion/);
  await expect(page.getByTestId("composition-form")).toHaveCount(0);
});
