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

// 2.2.6-b — composition des versions de module (B1), archivage et abandon (B2), interface (B3) sur la PILE RÉELLE.
// Données ENTIÈREMENT FICTIVES et non médicales préparées par scripts/e2e_266b_setup.py. Exécution en série.
//
// E2E_266B_FILE : fichier JSON de la préparation (comptes à mots de passe aléatoires, identifiants)
// E2E_CAPTURES  : dossier des captures d'écran (facultatif)
// E2E_API_URL   : adresse de l'API pour les appels directs, si elle diffère de celle de la préparation
type Account = { email: string; password: string; id: string };
type Setup = {
  api: string;
  accounts: Record<"author" | "author2" | "reviewer" | "learner" | "authorA" | "authorB", Account> & {
    staleAuthor: Account & { session: string };
  };
  jurisdictions: string[];
  modules: { composition: string; published: string; archive: string; orgB: string };
  lessons: { a: string; b: string; c: string };
  lessonVersions: { frA: string; enA: string; frB: string; frC: string; toArchive: string };
  moduleVersions: { approved: string; published: string; toArchive: string; orgBDraft: string };
  program: string;
  releases: { published: string; draft: string };
};

const RAW = process.env.E2E_266B_FILE ? readFileSync(process.env.E2E_266B_FILE, "utf8") : undefined;
test.skip(!RAW, "E2E_266B_FILE absent : parcours 2.2.6-b réservés à la validation (pile réelle)");
const S: Setup = RAW ? JSON.parse(RAW) : ({} as Setup);
const CAPTURES = process.env.E2E_CAPTURES;
const AXE_TAGS = ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"];
const MOBILE = { width: 390, height: 844 };
const DESKTOP = { width: 1280, height: 900 };
const E = "/api/v1/editorial";

test.describe.configure({ mode: "serial" });

let api: APIRequestContext;
const sessions: BrowserContext[] = [];
const pages = new Map<string, Page>();
const state: { draft?: string; copy?: string; collab?: string } = {};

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

async function noHorizontalOverflow(page: Page) {
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  expect(overflow).toBeLessThanOrEqual(1);
}

async function login(page: Page, who: Account) {
  await page.goto("/fr/connexion");
  await page.locator("#email").fill(who.email);
  await page.locator("#password").fill(who.password);
  await page.getByTestId("login-submit").click();
  await expect(page).toHaveURL(/\/fr\/compte/);
}

/** Une session navigateur PAR COMPTE (limites de connexion existantes respectées, jamais assouplies). */
async function as(browser: Browser, who: Account, viewport = DESKTOP) {
  const cached = pages.get(who.email);
  if (cached) {
    await cached.setViewportSize(viewport);
    return cached;
  }
  const context = await browser.newContext({ viewport });
  sessions.push(context);
  const page = await context.newPage();
  await login(page, who);
  pages.set(who.email, page);
  return page;
}

/** Second onglet du MÊME navigateur (même contexte, mêmes cookies) : la rotation de session reste partagée. */
async function sameSession(page: Page) {
  return page.context().newPage();
}

async function token(who: Account): Promise<string> {
  const page = pages.get(who.email);
  if (!page) throw new Error(`session absente pour ${who.email}`);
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

const moduleUrl = (id: string, locale = "fr") => `/${locale}/edition/modules/${id}`;
const versionUrl = (mod: string, id: string, locale = "fr") => `/${locale}/edition/modules/${mod}/versions/${id}`;
const review = (kind: string, id: string, locale = "fr") => `/${locale}/edition/relecture/${kind}/${id}`;

/** Le panneau natif <details> est ouvert au clavier (Entrée sur le résumé), focus visible. */
async function openPanel(page: Page, verb: "abandon" | "archive") {
  const summary = page.getByTestId(`lifecycle-${verb}-open`);
  await summary.focus();
  await page.keyboard.press("Enter");
  await expect(page.getByTestId(`lifecycle-${verb}-form`)).toBeVisible();
}

async function confirmLifecycle(page: Page, verb: "abandon" | "archive", reason: string) {
  const form = page.getByTestId(`lifecycle-${verb}-form`);
  await form.getByTestId("lifecycle-reason").fill(reason);
  await form.getByTestId("lifecycle-confirm").check();
  await form.getByTestId(`lifecycle-${verb}-submit`).click();
}

test.beforeAll(async () => {
  api = await playwrightRequest.newContext({ baseURL: process.env.E2E_API_URL ?? S.api });
});
test.afterEach(async () => {
  await new Promise((resolve) => setTimeout(resolve, 4000)); // limite de débit existante (300/min) : simple marge
});
test.afterAll(async () => {
  for (const c of sessions) await c.close().catch(() => undefined);
  await api?.dispose();
});

// ============================================================================================ B1
test("G-01 versions du module et création d'un brouillon vide", async ({ browser }) => {
  const page = await as(browser, S.accounts.author);
  await page.goto(moduleUrl(S.modules.composition));
  await expect(page.getByTestId("module-version-list")).toBeVisible();
  await expect(page.getByTestId("module-version-row")).toHaveCount(1);
  await expect(page.getByTestId("module-version-row").first()).toContainText("vous");
  await expectAccessible(page);
  await capture(page, "2.2.6b-module-versions-fr-bureau");
  await page.getByTestId("create-from").selectOption("");
  await page.getByTestId("create-module-version-submit").click();
  await expect(page).toHaveURL(/\/versions\/[0-9a-f-]{36}\?etat=created/);
  state.draft = page.url().match(/versions\/([0-9a-f-]{36})/)![1];
  await expect(page.getByTestId("form-status")).toBeVisible();
  await expect(page.getByTestId("module-version-form")).toBeVisible();
  await expect(page.getByTestId("composition-lesson")).toHaveCount(3);
  await expectAccessible(page);
});

test("G-02 composition FR/EN, ordre, enregistrement et avertissement de juridiction", async ({ browser }) => {
  const page = await as(browser, S.accounts.author);
  await page.goto(versionUrl(S.modules.composition, state.draft!));
  const rows = page.getByTestId("composition-lesson");
  // Juridiction affichée : « sans juridiction » distinguée d'une juridiction spécifique.
  await expect(rows.nth(0).getByTestId("select-fr")).toContainText("sans juridiction (toutes)");
  await expect(rows.nth(1).getByTestId("select-fr")).toContainText("juridiction spécifique");
  for (const [i, pos] of [
    [0, "2"],
    [1, "0"],
    [2, "1"],
  ] as const) {
    await rows.nth(i).getByTestId("include-lesson").check();
    await rows.nth(i).getByTestId("position").fill(pos);
  }
  await rows.nth(0).getByTestId("select-fr").selectOption(S.lessonVersions.frA); // la plus récente est proposée par défaut
  await rows.nth(0).getByTestId("select-en").selectOption(S.lessonVersions.enA);
  await rows.nth(2).getByTestId("required").uncheck();
  await capture(page, "2.2.6b-composition-fr-bureau");
  await page.getByTestId("save-module-version").click();
  await expect(page).toHaveURL(/etat=saved/);
  // Deux juridictions spécifiques différentes : avertissement NON bloquant.
  await expect(page.getByTestId("jurisdiction-warning")).toBeVisible();
  await expect(page.getByTestId("module-version-form")).toBeVisible();
  const got = await (await call("GET", `${E}/module-versions/${state.draft}`, await token(S.accounts.author))).json();
  const lessons = [...got.lessons].sort((a: { position: number }, b: { position: number }) => a.position - b.position);
  expect(lessons.map((l: { lesson_id: string }) => l.lesson_id)).toEqual([S.lessons.b, S.lessons.c, S.lessons.a]);
  expect(lessons[2].versions).toEqual({ fr: S.lessonVersions.frA, en: S.lessonVersions.enA });
  expect(lessons[1].required).toBe(false);
  await expectAccessible(page);
  await capture(page, "2.2.6b-avertissement-juridiction-fr-bureau");
});

test("G-03 recopie d'une version approuvée : original préservé", async ({ browser }) => {
  const page = await as(browser, S.accounts.author);
  const t = await token(S.accounts.author);
  const before = await (await call("GET", `${E}/module-versions/${S.moduleVersions.approved}`, t)).json();
  await page.goto(moduleUrl(S.modules.composition));
  await page.getByTestId("create-from").selectOption(S.moduleVersions.approved);
  await page.getByTestId("create-module-version-submit").click();
  await expect(page).toHaveURL(/etat=created/);
  state.copy = page.url().match(/versions\/([0-9a-f-]{36})/)![1];
  const copy = await (await call("GET", `${E}/module-versions/${state.copy}`, t)).json();
  expect(copy.status).toBe("draft");
  expect(copy.lessons.map((l: { versions: unknown }) => l.versions)).toEqual(
    before.lessons.map((l: { versions: unknown }) => l.versions),
  );
  const after = await (await call("GET", `${E}/module-versions/${S.moduleVersions.approved}`, t)).json();
  expect(after.content_sha256).toBe(before.content_sha256);
  expect(after.status).toBe("approved");
});

test("G-04 conflit 412 : aucun écrasement, proposition conservée, rechargement explicite", async ({ browser }) => {
  const first = await as(browser, S.accounts.author);
  const second = await sameSession(first);
  const url = versionUrl(S.modules.composition, state.copy!);
  await first.goto(url);
  await second.goto(url);
  await first.getByTestId("composition-lesson").nth(1).getByTestId("include-lesson").check();
  await first.getByTestId("composition-lesson").nth(1).getByTestId("position").fill("1");
  await first.getByTestId("save-module-version").click();
  await expect(first).toHaveURL(/etat=saved/);
  // Le second onglet repart d'une lecture périmée.
  await second.getByTestId("composition-lesson").nth(0).getByTestId("position").fill("9");
  await second.getByTestId("save-module-version").click();
  await expect(second).toHaveURL(/erreur=stale/);
  await expect(second.getByTestId("conflict-notice")).toBeVisible();
  await expect(second.getByTestId("kept-proposal")).toContainText("10.");
  const got = await (await call("GET", `${E}/module-versions/${state.copy}`, await token(S.accounts.author))).json();
  expect(got.lessons).toHaveLength(2); // version du premier onglet, intacte
  await expectAccessible(second);
  await capture(second, "2.2.6b-conflit-412-fr-bureau");
  await second.getByTestId("conflict-reload").click();
  await expect(second).not.toHaveURL(/erreur=/);
  await expect(second.getByTestId("conflict-notice")).toHaveCount(0);
});

test("G-05 version figée en lecture seule", async ({ browser }) => {
  const page = await as(browser, S.accounts.author);
  await page.goto(versionUrl(S.modules.composition, S.moduleVersions.approved));
  await expect(page.getByTestId("frozen-notice")).toBeVisible();
  await expect(page.getByTestId("module-version-form")).toHaveCount(0);
  await expect(page.getByTestId("composition-readonly")).toContainText("sans juridiction (toutes)");
  await expect(page.getByTestId("lifecycle")).toHaveCount(0); // l'auteur seul ne peut pas archiver
  await expectAccessible(page);
  await capture(page, "2.2.6b-lecture-seule-fr-bureau");
});

// ============================================================================================ B2
test("G-06 abandon par un co-auteur : annulation, confirmation, historique (modèle collaboratif)", async ({
  browser,
}) => {
  const page = await as(browser, S.accounts.author2);
  await page.goto(versionUrl(S.modules.composition, state.draft!));
  await expect(page.getByTestId("lifecycle")).toBeVisible();
  await expect(page.getByRole("button", { name: /Supprimer|Delete/ })).toHaveCount(0);
  await openPanel(page, "abandon");
  await expect(page.getByTestId("lifecycle-consequences")).toContainText("historique est conservé");
  await page.getByTestId("lifecycle-reason").fill("Motif annulé");
  await page.getByTestId("lifecycle-abandon-cancel").click();
  await expect(page).toHaveURL(/etat=cancelled/);
  await expect(page.getByTestId("form-status")).toContainText("rien n'a été modifié");
  await expect(page.getByTestId("lifecycle-abandon-form")).toBeHidden(); // panneau refermé
  const t = await token(S.accounts.author2);
  expect((await (await call("GET", `${E}/module-versions/${state.draft}`, t)).json()).status).toBe("draft");
  await openPanel(page, "abandon");
  await capture(page, "2.2.6b-confirmation-abandon-fr-bureau");
  await expectAccessible(page);
  await confirmLifecycle(page, "abandon", "Composition remplacée (parcours fictif)");
  await expect(page).toHaveURL(/etat=abandoned/);
  await expect(page.getByTestId("frozen-notice")).toBeVisible();
  const actors = page.getByTestId("decision-actor");
  await expect(actors.last()).toHaveText("vous");
  const hist = await (await call("GET", `${E}/module-versions/${state.draft}/decisions`, t)).json();
  expect(hist.filter((d: { decision: string }) => d.decision === "abandoned")).toHaveLength(1);
  expect(hist.at(-1).actor_id).toBe(S.accounts.author2.id);
});

test("G-07 état changé entre l'affichage et la confirmation : aucune mutation", async ({ browser }) => {
  const page = await as(browser, S.accounts.author);
  const url = versionUrl(S.modules.composition, state.copy!);
  await page.goto(url);
  await openPanel(page, "abandon");
  // Soumission par un autre canal pendant que le panneau est ouvert.
  const r = await call("POST", `${E}/module-versions/${state.copy}/submit`, await token(S.accounts.author));
  expect(r.status()).toBe(200);
  await confirmLifecycle(page, "abandon", "Abandon sur un état périmé");
  await expect(page).toHaveURL(/erreur=state_changed/);
  await expect(page.getByTestId("form-error")).toContainText("rien n'a été fait");
  const got = await (await call("GET", `${E}/module-versions/${state.copy}`, await token(S.accounts.author))).json();
  expect(got.status).toBe("medical_review");
});

test("G-08 réauthentification : motif conservé, nouvelle confirmation, aucune répétition automatique", async ({
  browser,
}) => {
  const probe = await as(browser, S.accounts.learner);
  const name = (await probe.context().cookies()).find((c) => c.name.endsWith("nl_session"))?.name ?? "nl_session";
  const context = await browser.newContext({ viewport: DESKTOP });
  sessions.push(context);
  const url = new URL(test.info().project.use.baseURL ?? "http://localhost:3000");
  await context.addCookies([
    {
      name,
      value: S.accounts.staleAuthor.session,
      domain: url.hostname,
      path: "/",
      httpOnly: true,
      secure: false,
      sameSite: "Lax",
    },
  ]);
  const page = await context.newPage();
  // Brouillon créé directement (le compte inactif ne peut rien créer avant réauthentification).
  const author = await token(S.accounts.author);
  const created = await call("POST", `${E}/modules/${S.modules.composition}/versions`, author, { lessons: [] });
  expect(created.status()).toBe(201);
  state.collab = ((await created.json()) as { id: string }).id;
  const target = versionUrl(S.modules.composition, state.collab);
  await page.goto(target);
  await expect(page.getByTestId("media-reauth")).toHaveCount(1); // une seule carte, jamais dupliquée
  await openPanel(page, "abandon");
  await confirmLifecycle(page, "abandon", "Motif saisi avant réauthentification");
  await expect(page).toHaveURL(/erreur=reauth/);
  await expect(page.getByTestId("lifecycle-kept")).toBeVisible();
  await expect(page.getByTestId("lifecycle-reason")).toHaveValue("Motif saisi avant réauthentification");
  const still = await (await call("GET", `${E}/module-versions/${state.collab}`, author)).json();
  expect(still.status).toBe("draft");
  await capture(page, "2.2.6b-reauthentification-fr-bureau");
  await page.locator("#media-reauth-password").fill(S.accounts.staleAuthor.password);
  await page.getByTestId("media-reauth-submit").click();
  await expect(page).toHaveURL(/etat=confirmed/);
  // Motif prérempli, mais l'action n'a PAS été rejouée : la confirmation doit être redonnée.
  await expect(page.getByTestId("lifecycle-reason")).toHaveValue("Motif saisi avant réauthentification");
  expect((await (await call("GET", `${E}/module-versions/${state.collab}`, author)).json()).status).toBe("draft");
  await page.getByTestId("lifecycle-abandon-form").getByTestId("lifecycle-confirm").check();
  await page.getByTestId("lifecycle-abandon-submit").click();
  await expect(page).toHaveURL(/etat=abandoned/);
});

test("G-09 archivage d'une version de leçon et d'une version de module (relecteur)", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(review("lesson-versions", S.lessonVersions.toArchive));
  await openPanel(page, "archive");
  await confirmLifecycle(page, "archive", "Variante retirée (parcours fictif)");
  await expect(page).toHaveURL(/etat=archived/);
  await page.goto(review("module-versions", S.moduleVersions.toArchive));
  await openPanel(page, "archive");
  await expect(page.getByTestId("lifecycle-consequences")).toContainText("refusée à sa soumission");
  await confirmLifecycle(page, "archive", "Version de module retirée (parcours fictif)");
  await expect(page).toHaveURL(/etat=archived/);
  // Une version citée par une édition publiée ne s'archive pas (message traduit).
  await page.goto(review("module-versions", S.moduleVersions.published));
  await openPanel(page, "archive");
  await confirmLifecycle(page, "archive", "Tentative sur une version citée");
  await expect(page).toHaveURL(/erreur=in_use/);
  await expect(page.getByTestId("form-error")).toContainText("Version utilisée par une édition publiée");
});

test("G-10 édition non publiée citant une version archivée : avertissement, soumission refusée", async ({
  browser,
}) => {
  const page = await as(browser, S.accounts.author);
  await page.goto(`/fr/edition/editions/${S.releases.draft}`);
  await expect(page.getByTestId("archived-module-warning")).toBeVisible();
  await expectAccessible(page);
  await capture(page, "2.2.6b-edition-version-archivee-fr-bureau");
  const r = await call("POST", `${E}/releases/${S.releases.draft}/submit`, await token(S.accounts.author));
  expect(r.status()).toBe(422);
});

test("G-11 archivage d'une édition publiée : conséquences affichées, distinct du retrait", async ({ browser }) => {
  const page = await as(browser, S.accounts.reviewer);
  await page.goto(`/fr/edition/editions/${S.releases.published}`);
  await openPanel(page, "archive");
  await expect(page.getByTestId("lifecycle-consequences")).toContainText("distinct d'un retrait de sécurité");
  await expectAccessible(page);
  await capture(page, "2.2.6b-archivage-edition-fr-bureau");
  await confirmLifecycle(page, "archive", "Édition fictive remplacée (parcours)");
  await expect(page).toHaveURL(/etat=archived/);
  const got = await (
    await call("GET", `${E}/releases/${S.releases.published}`, await token(S.accounts.reviewer))
  ).json();
  expect(got.status).toBe("archived");
});

// ======================================================================================= sécurité
test("G-12 refus d'accès : apprenant, autre établissement, module incohérent, appels directs", async ({ browser }) => {
  const learner = await as(browser, S.accounts.learner);
  await learner.goto(versionUrl(S.modules.composition, S.moduleVersions.approved));
  await expect(learner.getByTestId("module-version-form")).toHaveCount(0);
  await expect(learner.getByTestId("module-version-title")).toHaveCount(0);
  // Auteur de l'établissement A : le brouillon de l'établissement B est introuvable (même réponse qu'inexistant).
  const authorA = await as(browser, S.accounts.authorA);
  const r = await authorA.goto(versionUrl(S.modules.orgB, S.moduleVersions.orgBDraft));
  expect(r?.status()).toBe(404);
  await expect(authorA.getByTestId("module-version-form")).toHaveCount(0);
  const ta = await token(S.accounts.authorA);
  expect(
    (
      await call("POST", `${E}/module-versions/${S.moduleVersions.orgBDraft}/abandon`, ta, { reason: "Hors portée" })
    ).status(),
  ).toBe(404);
  const author = await as(browser, S.accounts.author);
  // Version d'un autre module que celui de l'adresse : introuvable.
  const mismatch = await author.goto(versionUrl(S.modules.archive, S.moduleVersions.approved));
  expect(mismatch?.status()).toBe(404);
  const tl = await token(S.accounts.learner);
  expect([403, 404]).toContain(
    (
      await call("POST", `${E}/module-versions/${S.moduleVersions.approved}/archive`, tl, {
        reason: "Apprenant fictif",
      })
    ).status(),
  );
  expect((await call("GET", `${E}/module-versions/${S.moduleVersions.approved}`, null)).status()).toBe(401);
});

// ============================================================================================ B3
test("G-13 anglais, mobile, clavier et accessibilité", async ({ browser }) => {
  const page = await as(browser, S.accounts.author, MOBILE);
  await page.goto(moduleUrl(S.modules.composition, "en"));
  await expect(page.getByRole("heading", { name: "Module versions" })).toBeVisible();
  await noHorizontalOverflow(page);
  await expectAccessible(page);
  await capture(page, "2.2.6b-module-versions-en-mobile");
  await page.goto(versionUrl(S.modules.composition, S.moduleVersions.approved, "en"));
  await expect(page.getByTestId("frozen-notice")).toContainText("Frozen version");
  await noHorizontalOverflow(page);
  await expectAccessible(page);
  await capture(page, "2.2.6b-lecture-seule-en-mobile");
  const created = await call("POST", `${E}/modules/${S.modules.composition}/versions`, await token(S.accounts.author), {
    lessons: [],
  });
  const id = ((await created.json()) as { id: string }).id;
  await page.goto(versionUrl(S.modules.composition, id, "en"));
  await expect(page.getByTestId("module-version-form")).toBeVisible();
  await noHorizontalOverflow(page);
  await expectAccessible(page);
  await capture(page, "2.2.6b-composition-en-mobile");
  // Clavier : le panneau d'abandon s'ouvre au clavier, le focus est visible.
  await openPanel(page, "abandon");
  const outline = await page
    .getByTestId("lifecycle-abandon-open")
    .evaluate((el) => getComputedStyle(el).outlineStyle + " " + getComputedStyle(el).outlineWidth);
  expect(outline).not.toMatch(/^none/);
  await expect(page.getByTestId("lifecycle-consequences")).toContainText("history is kept");
  await capture(page, "2.2.6b-confirmation-abandon-en-mobile");
  await page.setViewportSize(DESKTOP);
  await capture(page, "2.2.6b-composition-en-bureau");
  await page.goto(moduleUrl(S.modules.composition, "fr"));
  await page.setViewportSize(MOBILE);
  await noHorizontalOverflow(page);
  await capture(page, "2.2.6b-module-versions-fr-mobile");
});
