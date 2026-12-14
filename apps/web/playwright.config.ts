import { defineConfig, devices } from "@playwright/test";

// Deux modes :
// - E2E_BASE_URL défini (ex. http://web:3000 dans Docker) : on teste un serveur déjà démarré ;
// - sinon : « npm run start » est lancé (prérequis : « npm run build » et l'API sur API_INTERNAL_URL).
const external = process.env.E2E_BASE_URL;

export default defineConfig({
  testDir: "./e2e",
  timeout: 30_000,
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? [["list"], ["html", { open: "never" }]] : "list",
  use: { baseURL: external ?? "http://localhost:3000", trace: "retain-on-failure" },
  projects: [
    {
      name: "chromium",
      testIgnore: /(medias|apprentissage|edition|edition-266b)\.spec\.ts/,
      use: { ...devices["Desktop Chrome"] },
    },
    // 2.2.3-e (E3) : parcours des médias protégés sur la pile réelle (E2E_MEDIA fourni par
    // scripts/validate-phase2.2.3e.ps1). Google Chrome : décodage H.264 de la vidéo de test.
    ...(process.env.E2E_MEDIA || process.env.E2E_MEDIA_FILE
      ? [
          {
            name: "chrome-media",
            testMatch: /medias\.spec\.ts/,
            timeout: 240_000,
            retries: 0,
            // Aucune trace : elle contiendrait cookies de session et échanges réseau (artefacts CI assainis).
            use: { ...devices["Desktop Chrome"], channel: "chrome", trace: "off" as const },
          },
        ]
      : []),
    // 2.2.4 : parcours apprenant sur la pile réelle (E2E_LEARNING_FILE fourni par la validation 2.2.4).
    ...(process.env.E2E_LEARNING_FILE
      ? [
          {
            name: "chrome-learning",
            testMatch: /apprentissage\.spec\.ts/,
            timeout: 180_000,
            retries: 0,
            // Pile réelle sous Docker (Windows, CI) : rendus serveur plus lents qu'en local ; attente seulement,
            // aucune assertion assouplie.
            expect: { timeout: 15_000 },
            use: { ...devices["Desktop Chrome"], channel: "chrome", trace: "off" as const },
          },
        ]
      : []),
    // 2.2.6-a : interface éditoriale sur la pile réelle (E2E_EDITORIAL_FILE fourni par la validation 2.2.6-a).
    ...(process.env.E2E_EDITORIAL_FILE
      ? [
          {
            name: "chrome-editorial",
            testMatch: /edition\.spec\.ts/,
            timeout: 180_000,
            retries: 0,
            expect: { timeout: 15_000 },
            use: { ...devices["Desktop Chrome"], channel: "chrome", trace: "off" as const },
          },
        ]
      : []),
    // 2.2.6-b : composition des versions de module, archivage et abandon (E2E_266B_FILE fourni par la validation).
    ...(process.env.E2E_266B_FILE
      ? [
          {
            name: "chrome-266b",
            testMatch: /edition-266b\.spec\.ts/,
            timeout: 180_000,
            retries: 0,
            expect: { timeout: 15_000 },
            use: { ...devices["Desktop Chrome"], channel: "chrome", trace: "off" as const },
          },
        ]
      : []),
  ],
  webServer: external
    ? undefined
    : { command: "npm run start", url: "http://localhost:3000/fr", reuseExistingServer: true, timeout: 120_000 },
});
