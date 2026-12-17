// Archivage et abandon motivés (2.2.6-b, B2) pour les versions de leçon, les versions de module et les
// éditions. Composant serveur réutilisable ; confirmation dans un panneau natif <details> (clavier et lecteurs
// d'écran sans script) : conséquences expliquées, motif de 5 à 1 000 caractères, case de confirmation
// explicite, annulation. Aucune suppression n'est proposée (D-B2). L'API reste l'autorité : état, portée,
// permission, réauthentification et concurrence y sont revérifiés.
import { PendingSubmit } from "@/components/edition/PendingSubmit";
import { TEXTAREA } from "@/components/edition/EditorialUi";
import { ReauthCard } from "@/components/media/ReauthCard";
import type { Me } from "@/lib/auth";
import { cancelPendingAction, lifecycleAction } from "@/lib/editorial-actions";
import { lifecycleOptions, type ReviewKind } from "@/lib/editorial";
import { readReason, type LifecycleVerb } from "@/lib/editorial-pending";
import type { Locale } from "@/lib/i18n";
import type { EditionDictionary } from "@/lib/i18n-edition";
import { getMediaDictionary } from "@/lib/i18n-media";

const SUMMARY =
  "inline-flex min-h-11 cursor-pointer list-none items-center rounded-md border px-4 font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";

export async function LifecycleActions({
  kind,
  id,
  status,
  me,
  locale,
  path,
  t,
  reauthShown = false,
  resetKey = "",
}: {
  kind: ReviewKind;
  id: string;
  status: string;
  me: Me;
  locale: Locale;
  path: string;
  t: EditionDictionary;
  /** La page affiche déjà la carte de réauthentification : ne pas la dupliquer. */
  reauthShown?: boolean;
  /** Change après chaque retour d'action (état ou erreur) : le panneau est refermé, sauf motif conservé. */
  resetKey?: string;
}) {
  const options = lifecycleOptions(me, status);
  const verbs = (["abandon", "archive"] as LifecycleVerb[]).filter((v) => options[v]);
  if (verbs.length === 0) return null;
  const pending = await readReason(kind, id);
  const tl = t.lifecycle;
  return (
    <section
      aria-labelledby={`cycle-${id}`}
      className="space-y-4 rounded-lg border border-border bg-surface p-6"
      data-testid="lifecycle"
    >
      <h2 id={`cycle-${id}`} className="text-xl font-semibold">
        {tl.title}
      </h2>
      <p className="text-fg-muted">{tl.noDelete}</p>
      {!me.sensitive_fresh && !reauthShown ? (
        <ReauthCard locale={locale} returnTo={path} t={getMediaDictionary(locale)} />
      ) : null}
      {verbs.map((verb) => {
        const kept = pending && pending.verb === verb ? pending.reason : "";
        const fid = `${verb}-${id}`;
        return (
          <details
            key={`${verb}-${resetKey}`}
            open={Boolean(kept)}
            className="rounded-md border border-border p-4"
            data-testid={`lifecycle-${verb}`}
          >
            <summary
              className={`${SUMMARY} ${verb === "abandon" ? "border-border-strong text-fg" : "border-danger text-danger"}`}
              data-testid={`lifecycle-${verb}-open`}
            >
              {verb === "abandon" ? tl.abandon : tl.archive}
            </summary>
            <form action={lifecycleAction} className="mt-4 space-y-4" data-testid={`lifecycle-${verb}-form`}>
              <input type="hidden" name="locale" value={locale} />
              <input type="hidden" name="retour" value={path} />
              <input type="hidden" name="kind" value={kind} />
              <input type="hidden" name="id" value={id} />
              <input type="hidden" name="verb" value={verb} />
              <input type="hidden" name="expected" value={status} />
              <div className="space-y-1" id={`${fid}-consequences`}>
                <h3 className="font-semibold">{tl.consequences}</h3>
                <p data-testid="lifecycle-consequences">{tl.effects[kind][verb]}</p>
              </div>
              {kept ? (
                <p className="font-semibold" role="status" data-testid="lifecycle-kept">
                  {tl.pending}
                </p>
              ) : null}
              <div className="space-y-1">
                <label htmlFor={`${fid}-reason`} className="block font-semibold">
                  {tl.reason}
                </label>
                <textarea
                  id={`${fid}-reason`}
                  name="reason"
                  required
                  minLength={5}
                  maxLength={1000}
                  defaultValue={kept}
                  aria-describedby={`${fid}-consequences`}
                  className={TEXTAREA}
                  data-testid="lifecycle-reason"
                />
              </div>
              <div className="flex min-h-11 items-center gap-3">
                <input
                  id={`${fid}-confirm`}
                  type="checkbox"
                  name="confirm"
                  required
                  className="size-5 accent-primary"
                  data-testid="lifecycle-confirm"
                />
                <label htmlFor={`${fid}-confirm`}>{tl.confirm}</label>
              </div>
              <div className="flex flex-wrap items-center gap-3">
                <PendingSubmit
                  variant="danger"
                  pendingLabel={t.moduleVersions.sending}
                  testId={`lifecycle-${verb}-submit`}
                >
                  {verb === "abandon" ? tl.submitAbandon : tl.submitArchive}
                </PendingSubmit>
                <button
                  type="submit"
                  formAction={cancelPendingAction}
                  formNoValidate
                  className="inline-flex min-h-11 items-center px-3 font-semibold text-primary underline-offset-4 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary"
                  data-testid={`lifecycle-${verb}-cancel`}
                >
                  {tl.cancel}
                </button>
              </div>
            </form>
          </details>
        );
      })}
    </section>
  );
}
