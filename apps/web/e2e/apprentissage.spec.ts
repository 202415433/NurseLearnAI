import AxeBuilder from "@axe-core/playwright";
import { expect, test, type Browser, type BrowserContext, type Locator, type Page } from "@playwright/test";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

// 2.2.4 (sous-lot D) — parcours de bout en bout du parcours apprenant sur la PILE RÉELLE (Next.js, API,
// media-delivery, PostgreSQL, Redis, stockage S3, ClamAV, media-worker). Données ENTIÈREMENT FICTIVES et
// non médicales préparées par scripts/e2e_learning_setup.py. Exécution en série.
//
// E2E_LEARNING_FILE : fichier JSON de la préparation (comptes à mots de passe aléatoires, identifiants)
// E2E_CAPTURES      : dossier des captures d'écran (facultatif)
type Account = { email: string; password: string; id: string };
type Lesson = { lesson: string; fr: string; en: string; title: string };
type Course = { program: string; release: string; modules: { module: string; lessons: Lesson[] }[] };
type Setup = {
  tag: string;
  accounts: Record<
    "learner" | "learner2" | "member" | "member2" | "memberB" | "manager" | "managerB" | "author" | "reviewer",
    Account
  >;
  orgA: string;
  orgB: string;
  public: Course;
  private: Course;
  media: Record<"image" | "video" | "pdf" | "captions" | "orgImage" | "orgVideo" | "orgCaptions", string>;
};

const RAW = process.env.E2E_LEARNING_FILE ? readFileSync(process.env.E2E_LEARNING_FILE, "utf8") : undefined;
test.skip(!RAW, "E2E_LEARNING_FILE absent : parcours apprenant réservés à la validation 2.2.4 (pile réelle)");
const S: Setup = RAW ? JSON.parse(RAW) : ({} as Setup);
const CAPTURES = process.env.E2E_CAPTURES;
const AXE_TAGS = ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"];
const MOBILE = { width: 390, height: 844 };

test.describe.configure({ mode: "serial" });

const ids: Record<string, string> = {};
let learner: BrowserContext;
let lp: Page;

async function capture(page: Page, name: string) {
  if (!CAPTURES) return;
  mkdirSync(CAPTURES, { recursive: true });
  await page.screenshot({ path: join(CAPTURES, `${name}.png`), fullPage: true });
}

async function expectAccessible(page: Page) {
  await expect(page).toHaveTitle(/NurseLearn AI/);
  const results = await new AxeBuilder({ page }).withTags(AXE_TAGS).analyze();
  expect(results.violations.map((v) => `${v.id} (${v.impact}): ${v.nodes.length}`)).toEqual([]);
}

async function login(page: Page, who: Account, locale: "fr" | "en" = "fr") {
  await page.goto(`/${locale}/connexion`);
  await page.locator("#email").fill(who.email);
  await page.locator("#password").fill(who.password);
  await page.getByTestId("login-submit").click();
  await expect(page).toHaveURL(new RegExp(`/${locale}/compte`));
}

async function newSession(browser: Browser, who: Account, viewport = { width: 1280, height: 900 }) {
  const context = await browser.newContext({ viewport });
  const page = await context.newPage();
  await login(page, who);
  return { context, page };
}

const P = () => S.public;
const lesson = (i: number) => P().modules.flatMap((m) => m.lessons)[i];
const programUrl = (id: string, locale = "fr") => `/${locale}/apprendre/formations/${id}`;
const lessonUrl = (e: string, l: string, locale = "fr") => `${programUrl(e, locale)}/lecons/${l}`;

async function percent(scope: Page | Locator, testId: string): Promise<number> {
  return Number(await scope.getByTestId(testId).getByRole("progressbar").getAttribute("aria-valuenow"));
}

test.beforeAll(async ({ browser }) => {
  ({ context: learner, page: lp } = await newSession(browser, S.accounts.learner));
});
test.afterAll(async () => {
  await learner?.close();
});
// Diagnostic d'un échec (sans trace : elle contiendrait cookies et échanges réseau) : capture de la page
// de l'apprenant, adresse ATTEINTE et marqueurs de l'écran (refus, erreur), dans E2E_CAPTURES/echecs/.
test.afterEach(async ({}, info) => {
  if (!CAPTURES || !lp || info.status === info.expectedStatus) return;
  const dir = join(CAPTURES, "echecs");
  mkdirSync(dir, { recursive: true });
  const name = info.title.split(" ")[0];
  await lp.screenshot({ path: join(dir, `${name}.png`), fullPage: true }).catch(() => undefined);
  const markers = await lp
    .locator("[data-testid]")
    .evaluateAll((els) =>
      els
        .map(
          (e) =>
            `${e.getAttribute("data-testid")}${(e as HTMLElement).dataset.code ? `=${(e as HTMLElement).dataset.code}` : ""}`,
        )
        .slice(0, 40),
    )
    .catch(() => []);
  const heading = await lp
    .locator("h1")
    .first()
    .textContent({ timeout: 1000 })
    .catch(() => null);
  writeFileSync(
    join(dir, `${name}.txt`),
    `url=${new URL(lp.url()).pathname}\nh1=${heading ?? ""}\nmarqueurs=${markers.join(" ")}\n`,
  );
});

// --------------------------------------------------------------------------------------------- 1–3
test("01 connexion apprenant et accès à « Mes formations »", async () => {
  await lp.goto("/fr");
  await lp.getByTestId("learning-link").click();
  await expect(lp).toHaveURL(/\/fr\/apprendre$/);
  await expect(lp.getByRole("heading", { level: 1, name: "Mes formations" })).toBeVisible();
  await expect(lp.getByTestId("progress-notice")).toContainText("ni une compétence clinique");
  await expect(lp.getByTestId("manage-link")).toHaveCount(0); // aucun accès de gestion pour un apprenant
});

test("02 catalogue : filtres, conditions d'inscription, programme privé invisible", async () => {
  await lp.goto(`/fr/apprendre/catalogue?q=${S.tag}`);
  const card = lp.locator(`[data-program="${P().program}"]`);
  await expect(card).toBeVisible();
  await expect(card.getByTestId("enrollment-conditions")).toHaveAttribute("data-reason", "open");
  await expect(card).toContainText(/Anglais, Français|Français, Anglais/);
  await expect(lp.locator(`[data-program="${S.private.program}"]`)).toHaveCount(0);
  // Filtres : langue et accès appliqués par le serveur.
  await lp.locator("#filtre-langue").selectOption("en");
  await lp.locator("#filtre-acces").selectOption("premium");
  await lp.getByTestId("catalog-apply").click();
  await expect(lp).toHaveURL(/langue=en/);
  await expect(lp.locator(`[data-program="${P().program}"]`)).toHaveCount(0);
  await lp.goto(`/fr/apprendre/catalogue?q=${S.tag}&langue=en&acces=free`);
  await expect(lp.locator(`[data-program="${P().program}"]`)).toBeVisible();
  await capture(lp, "01-catalogue-desktop");
  await expectAccessible(lp);
});

test("03 inscription publique (idempotente)", async () => {
  await lp.goto(`/fr/apprendre/catalogue?q=${S.tag}`);
  await lp.locator(`[data-program="${P().program}"]`).getByTestId("enroll-button").click();
  await expect(lp).toHaveURL(/\/fr\/apprendre\/formations\/[0-9a-f-]{36}\?etat=enrolled/);
  ids.enrollment = new URL(lp.url()).pathname.split("/").pop() as string;
  await expect(lp.getByTestId("form-status")).toContainText("Inscription enregistrée");
  await expect(lp.getByTestId("enrollment-status")).toHaveAttribute("data-status", "active");
  // Le catalogue indique désormais l'inscription (aucun doublon possible).
  await lp.goto(`/fr/apprendre/catalogue?q=${S.tag}`);
  const card = lp.locator(`[data-program="${P().program}"]`);
  await expect(card.getByTestId("enrollment-conditions")).toHaveAttribute("data-reason", "enrolled");
  await expect(card.getByTestId("enroll-button")).toHaveCount(0);
});

// --------------------------------------------------------------------------------------------- 4
test("04 inscription privée par le responsable de l'établissement", async ({ browser }) => {
  const { context, page } = await newSession(browser, S.accounts.manager);
  await expect(page.getByTestId("manage-link")).toBeVisible();
  await page.goto(`/fr/etablissement/${S.orgA}/inscriptions?q=e2e-parcours-membre-a`);
  for (const who of [S.accounts.member, S.accounts.member2]) {
    await page.locator("#inscription-apprenant").selectOption(who.id);
    await page.locator("#inscription-programme").selectOption(S.private.program);
    await page.getByTestId("org-enroll-submit").click();
    await expect(page.getByTestId("form-status")).toContainText("Inscription créée");
  }
  await expect(page.getByTestId("org-enrollments")).toContainText(S.accounts.member.email);
  await capture(page, "10-gestion-inscriptions-desktop");
  await expectAccessible(page);
  await context.close();
  // Le membre ne peut pas s'attribuer l'accès privé lui-même : le catalogue ne propose aucune inscription.
  const member = await newSession(browser, S.accounts.member);
  await member.page.goto(`/fr/apprendre/catalogue?q=${S.tag}`);
  const card = member.page.locator(`[data-program="${S.private.program}"]`);
  await expect(card.getByTestId("enrollment-conditions")).toHaveAttribute("data-reason", "enrolled");
  await member.context.close();
});

// --------------------------------------------------------------------------------------------- 5–8
test("05 tableau de bord : formation en cours, progression réelle, reprise", async () => {
  await lp.goto("/fr/apprendre");
  const card = lp.locator(`[data-enrollment="${ids.enrollment}"]`);
  await expect(card).toBeVisible();
  await expect(card.getByTestId("enrollment-status")).toHaveAttribute("data-status", "active");
  expect(await percent(card, "enrollment-progress")).toBe(0);
  await expect(card).toContainText("0 leçon terminée sur 3");
  await expectAccessible(lp);
});

test("06 page de formation : édition suivie, modules, prérequis, progression", async () => {
  await lp.goto(programUrl(ids.enrollment));
  await expect(lp.getByTestId("program-edition")).toContainText("Édition 1");
  const modules = lp.getByTestId("module");
  await expect(modules).toHaveCount(2);
  await expect(modules.nth(0)).toHaveAttribute("data-locked", "false");
  await expect(modules.nth(1)).toHaveAttribute("data-locked", "true");
  await expect(modules.nth(1).getByTestId("module-locked")).toBeVisible();
  await expect(modules.nth(1).getByTestId("lesson-link")).toHaveCount(0); // aucun lien vers une leçon verrouillée
  expect(await percent(lp, "program-progress")).toBe(0);
  await capture(lp, "03-formation-desktop");
  await expectAccessible(lp);
});

test("07 navigation dans les modules : leçon verrouillée refusée par le serveur", async () => {
  await lp.goto(lessonUrl(ids.enrollment, lesson(2).lesson));
  await expect(lp.getByTestId("lesson-denied")).toHaveAttribute("data-code", "prerequisite");
  await lp.goto(programUrl(ids.enrollment));
  await lp.getByTestId("lesson-link").first().click();
  await expect(lp).toHaveURL(new RegExp(`/lecons/${lesson(0).lesson}$`));
  // La navigation n'est achevée qu'au rendu serveur de la leçon (l'adresse change avant, pile Docker lente).
  await expect(lp.getByTestId("lesson")).toBeVisible({ timeout: 30_000 });
});

test("08 consultation d'une leçon : contenu, objectifs de lecture, avis", async () => {
  await expect(lp.getByTestId("lesson")).toHaveAttribute("data-lesson-version", lesson(0).fr);
  await expect(lp.getByRole("heading", { level: 1 })).toContainText("Leçon fictive");
  await expect(lp.getByTestId("lesson-blocks").locator("[data-block-id]")).toHaveCount(7);
  await expect(lp.getByTestId("lesson-media-item")).toHaveCount(3);
  await capture(lp, "04-lecon-desktop");
  await expectAccessible(lp);
});

// --------------------------------------------------------------------------------------------- 9–12
test("09 image protégée servie par le relais (aucune adresse de stockage)", async () => {
  const img = lp
    .getByTestId("lesson-media-item")
    .filter({ has: lp.locator("img") })
    .locator("img");
  await expect(img).toBeVisible();
  const src = (await img.getAttribute("src")) ?? "";
  expect(src).toMatch(/^\/relais\/medias\/[0-9a-f-]{36}\/diffusion\?release=/);
  await expect.poll(() => img.evaluate((el: HTMLImageElement) => el.naturalWidth)).toBeGreaterThan(0);
  expect(await img.getAttribute("alt")).toBe("Schéma fictif de démonstration");
});

test("10 lecture MP4 avec requêtes Range", async () => {
  const video = lp.locator("video");
  await expect(video).toHaveCount(1);
  const src = await video.locator("source").getAttribute("src");
  expect(src).toMatch(/^\/relais\/medias\//);
  const r = await lp.request.get(src as string, { headers: { Range: "bytes=0-1023" } });
  expect(r.status()).toBe(206);
  expect(r.headers()["cache-control"]).toBe("private, no-store");
  await video.evaluate((v: HTMLVideoElement) => {
    v.muted = true;
    return v.play();
  });
  await expect
    .poll(() => video.evaluate((v: HTMLVideoElement) => v.readyState), { timeout: 30_000 })
    .toBeGreaterThan(1);
});

test("11 sous-titres VTT de la vidéo", async () => {
  const track = lp.locator("video track");
  await expect(track).toHaveCount(1);
  const src = (await track.getAttribute("src")) ?? "";
  const r = await lp.request.get(src);
  expect(r.status()).toBe(200);
  expect(r.headers()["content-type"]).toContain("text/vtt");
  expect(await r.text()).toContain("WEBVTT");
});

test("12 téléchargement contrôlé du PDF", async () => {
  const link = lp
    .getByTestId("lesson-media-item")
    .filter({ hasText: /PDF|Fiche/ })
    .locator("a")
    .first();
  const href = (await link.getAttribute("href")) ?? "";
  expect(href).toMatch(/^\/relais\/medias\//);
  const r = await lp.request.get(href);
  expect(r.status()).toBe(200);
  expect(r.headers()["content-disposition"]).toMatch(/^attachment;/);
  expect(r.headers()["content-type"]).toBe("application/pdf");
});

// --------------------------------------------------------------------------------------------- 13–15
test("13 fin de leçon (consultation achevée, idempotente)", async () => {
  await lp.getByTestId("complete-lesson").click();
  await expect(lp).toHaveURL(/etat=completedLesson/);
  await expect(lp.getByTestId("lesson-status")).toHaveAttribute("data-status", "completed");
  await expect(lp.getByTestId("lesson-completed")).toBeVisible();
  await expect(lp.getByTestId("complete-lesson")).toHaveCount(0);
});

test("14 calcul serveur de la progression", async () => {
  await lp.goto(programUrl(ids.enrollment));
  expect(await percent(lp, "program-progress")).toBe(33);
  await expect(lp.getByTestId("program-progress")).toContainText("1 leçon terminée sur 3");
  // Le pourcentage n'est jamais fourni par le navigateur (contrat strict de l'API, tests pytest) ;
  // relu après rechargement, il reste celui calculé par le serveur.
  await lp.reload();
  expect(await percent(lp, "program-progress")).toBe(33);
});

test("15 reprise de la formation et déverrouillage par prérequis", async () => {
  await lp.goto("/fr/apprendre");
  await lp.getByTestId("resume-latest").click();
  await expect(lp).toHaveURL(new RegExp(programUrl(ids.enrollment)));
  await lp.getByTestId("resume-program").click();
  await expect(lp).toHaveURL(new RegExp(`/lecons/${lesson(1).lesson}$`)); // prochaine leçon non terminée
  await lp.getByTestId("complete-lesson").click();
  await expect(lp.getByTestId("lesson-completed")).toBeVisible();
  await lp.goto(programUrl(ids.enrollment));
  await expect(lp.getByTestId("module").nth(1)).toHaveAttribute("data-locked", "false");
  expect(await percent(lp, "program-progress")).toBe(67);
});

// --------------------------------------------------------------------------------------------- 16–18
test("16 suspension d'une inscription : accès arrêté puis rétabli", async ({ browser }) => {
  const member = await newSession(browser, S.accounts.member);
  await member.page.goto("/fr/apprendre");
  const card = member.page
    .locator("[data-testid=enrollment-card]")
    .filter({ hasText: `Programme privé fictif ${S.tag}` })
    .first();
  await card.getByTestId("open-enrollment").click();
  await expect(member.page).toHaveURL(/\/apprendre\/formations\/[0-9a-f-]{36}$/);
  ids.memberEnrollment = new URL(member.page.url()).pathname.split("/").pop() as string;
  const first = S.private.modules[0].lessons[0].lesson;
  await member.page.goto(lessonUrl(ids.memberEnrollment, first));
  await expect(member.page.getByTestId("lesson")).toBeVisible();

  const manager = await newSession(browser, S.accounts.manager);
  const detail = `/fr/etablissement/${S.orgA}/inscriptions/${ids.memberEnrollment}`;
  await manager.page.goto(detail);
  await manager.page.locator("#motif-suspended").fill("Suspension fictive de démonstration");
  await manager.page.getByTestId("transition-suspended-submit").click();
  await expect(manager.page.getByTestId("form-status")).toContainText("mis à jour");
  await expect(manager.page.getByTestId("enrollment-status")).toHaveAttribute("data-status", "suspended");
  await capture(manager.page, "11-gestion-detail-desktop");
  await expectAccessible(manager.page);

  await member.page.reload();
  await expect(member.page.getByTestId("lesson-denied")).toHaveAttribute("data-code", "enrollment_suspended");
  await member.page.goto("/fr/apprendre");
  await expect(
    member.page.locator(`[data-enrollment="${ids.memberEnrollment}"]`).getByTestId("enrollment-blocked"),
  ).toBeVisible();

  await manager.page.getByTestId("transition-active-submit").click();
  await expect(manager.page.getByTestId("enrollment-status")).toHaveAttribute("data-status", "active");
  await expect(manager.page.getByTestId("enrollment-history")).toContainText("Suspension fictive de démonstration");
  await member.page.goto(lessonUrl(ids.memberEnrollment, first));
  await expect(member.page.getByTestId("lesson")).toBeVisible();
  await member.context.close();
  await manager.context.close();
});

test("17 révocation pendant la lecture d'une vidéo", async ({ browser }) => {
  const member = await newSession(browser, S.accounts.member2);
  await member.page.goto("/fr/apprendre");
  await member.page
    .locator("[data-testid=enrollment-card]")
    .filter({ hasText: `Programme privé fictif ${S.tag}` })
    .first()
    .getByTestId("open-enrollment")
    .click();
  await expect(member.page).toHaveURL(/\/apprendre\/formations\/[0-9a-f-]{36}$/);
  const enrollment = new URL(member.page.url()).pathname.split("/").pop() as string;
  await member.page.goto(lessonUrl(enrollment, S.private.modules[0].lessons[1].lesson));
  const video = member.page.locator("video");
  const src = (await video.locator("source").getAttribute("src")) as string;
  expect((await member.page.request.get(src, { headers: { Range: "bytes=0-1023" } })).status()).toBe(206);
  await video.evaluate((v: HTMLVideoElement) => {
    v.muted = true;
    return v.play();
  });

  const manager = await newSession(browser, S.accounts.manager);
  await manager.page.goto(`/fr/etablissement/${S.orgA}/inscriptions/${enrollment}`);
  await manager.page.locator("#motif-revoked").fill("Révocation fictive de démonstration");
  await manager.page.getByTestId("transition-revoked-submit").click();
  await expect(manager.page.getByTestId("enrollment-status")).toHaveAttribute("data-status", "revoked");
  await expect(manager.page.getByTestId("transition-active")).toHaveCount(0); // révocation définitive

  // Toute nouvelle requête de diffusion (dont chaque plage) est refusée ; la page annonce l'arrêt.
  for (const range of ["bytes=0-1023", "bytes=4096-8191"]) {
    expect((await member.page.request.get(src, { headers: { Range: range } })).status()).toBe(404);
  }
  await member.page.reload();
  await expect(member.page.getByTestId("lesson-denied")).toHaveAttribute("data-code", "enrollment_revoked");
  await expect(member.page.getByTestId("lesson-denied")).toContainText("révoquée");
  await expect(member.page.locator("video")).toHaveCount(0);
  await member.context.close();
  await manager.context.close();
});

test("18 refus entre établissements (existence non révélée)", async ({ browser }) => {
  const outsider = await newSession(browser, S.accounts.memberB);
  const r = await outsider.page.goto(programUrl(ids.memberEnrollment));
  expect(r?.status()).toBe(404);
  const managerB = await newSession(browser, S.accounts.managerB);
  const list = await managerB.page.goto(`/fr/etablissement/${S.orgA}/inscriptions`);
  expect(list?.status()).toBe(404);
  const detail = await managerB.page.goto(`/fr/etablissement/${S.orgA}/inscriptions/${ids.memberEnrollment}`);
  expect(detail?.status()).toBe(404);
  // Le média privé n'est jamais servi hors inscription.
  const media = `/relais/medias/${S.media.orgImage}/diffusion?release=${S.private.release}&lesson_version=${S.private.modules[0].lessons[0].fr}`;
  expect((await outsider.page.request.get(media)).status()).toBe(404);
  await outsider.context.close();
  await managerB.context.close();
});

// --------------------------------------------------------------------------------------------- 19–22
test("19 navigation au clavier", async () => {
  await lp.goto(programUrl(ids.enrollment));
  await lp.keyboard.press("Tab");
  await expect(lp.locator(":focus")).toHaveClass(/skip-link/);
  await lp.keyboard.press("Enter");
  let reached = false;
  for (let i = 0; i < 60 && !reached; i++) {
    await lp.keyboard.press("Tab");
    reached = (await lp.locator(":focus").getAttribute("data-testid")) === "lesson-link";
  }
  expect(reached).toBe(true);
  await lp.keyboard.press("Enter");
  await expect(lp).toHaveURL(/\/lecons\//);
});

test("20 interface en français et en anglais", async () => {
  await lp.goto(programUrl(ids.enrollment, "en"));
  await expect(lp.locator("html")).toHaveAttribute("lang", "en");
  await expect(lp.getByTestId("program-edition")).toContainText("Edition 1");
  await expect(lp.getByTestId("lesson-link").first()).toContainText("Fictitious lesson");
  await lp.goto(lessonUrl(ids.enrollment, lesson(0).lesson, "en"));
  await expect(lp.getByTestId("lesson")).toHaveAttribute("data-lesson-version", lesson(0).en);
  await expect(lp.getByTestId("lesson-completed")).toContainText("Reading completed");
  await expectAccessible(lp);
  await capture(lp, "05-lecon-anglais-desktop");
});

test("21 affichage mobile sans débordement horizontal", async ({ browser }) => {
  const { context, page } = await newSession(browser, S.accounts.learner, MOBILE);
  for (const [path, name] of [
    ["/fr/apprendre", "06-tableau-de-bord-mobile"],
    [`/fr/apprendre/catalogue?q=${S.tag}`, "07-catalogue-mobile"],
    [programUrl(ids.enrollment), "08-formation-mobile"],
    [lessonUrl(ids.enrollment, lesson(0).lesson), "09-lecon-mobile"],
  ] as const) {
    await page.goto(path);
    const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
    expect(overflow, path).toBeLessThanOrEqual(1);
    await capture(page, name);
  }
  await expectAccessible(page);
  await context.close();
});

test("22 accessibilité axe des pages restantes et fin de formation", async () => {
  await lp.goto(lessonUrl(ids.enrollment, lesson(2).lesson));
  await expect(lp.getByTestId("lesson")).toBeVisible();
  await lp.getByTestId("complete-lesson").click();
  await expect(lp.getByTestId("lesson-completed")).toBeVisible();
  await lp.goto("/fr/apprendre");
  const card = lp.locator(`[data-enrollment="${ids.enrollment}"]`);
  await expect(card.getByTestId("enrollment-status")).toHaveAttribute("data-status", "completed");
  expect(await percent(card, "enrollment-progress")).toBe(100);
  await capture(lp, "02-tableau-de-bord-desktop");
  await expectAccessible(lp);
  // Formation terminée : consultation en lecture seule.
  await lp.goto(lessonUrl(ids.enrollment, lesson(0).lesson));
  await expect(lp.getByText("lecture seule")).toBeVisible();
});
