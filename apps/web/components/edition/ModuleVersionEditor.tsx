// Éditeur de composition d'un brouillon de version de module (2.2.6-b, B1). Composant serveur, formulaire
// sans JavaScript obligatoire : pour chaque leçon du module, retenue ou non, version française obligatoire,
// version anglaise facultative, position et caractère obligatoire. La juridiction de chaque version est
// affichée (« sans juridiction » distinguée d'une juridiction spécifique). L'API et la base revérifient tout.
import { CONTROL, TEXTAREA } from "@/components/edition/EditorialUi";
import { PendingSubmit } from "@/components/edition/PendingSubmit";
import { saveModuleVersionAction } from "@/lib/editorial-actions";
import { shortRef, type LessonVersionRow, type LessonWithVersions, type ModuleVersionLesson } from "@/lib/editorial";
import type { EditionDictionary } from "@/lib/i18n-edition";

export function jurisdictionLabel(j: string | null, t: EditionDictionary): string {
  return j ? t.moduleVersions.specificJurisdiction(shortRef(j)) : t.moduleVersions.allJurisdictions;
}

/** Versions proposées pour une langue : toutes sauf archivées, plus la version déjà retenue (même archivée). */
function choices(lesson: LessonWithVersions, locale: string, selected: string | undefined): LessonVersionRow[] {
  return lesson.versions
    .filter((v) => v.locale === locale && (v.status !== "archived" || v.id === selected))
    .sort((a, b) => b.version_no - a.version_no);
}

export function ModuleVersionEditor({
  locale,
  path,
  versionId,
  etag,
  summary,
  moduleLessons,
  details,
  current,
  t,
}: {
  locale: string;
  path: string;
  versionId: string;
  etag: string;
  summary: string | null;
  moduleLessons: { id: string; code: string; position: number }[];
  details: Map<string, LessonWithVersions>;
  current: ModuleVersionLesson[];
  t: EditionDictionary;
}) {
  const tv = t.moduleVersions;
  const byLesson = new Map(current.map((l) => [l.lesson_id, l]));
  const ordered = [...moduleLessons].sort((a, b) => a.position - b.position);
  const option = (v: LessonVersionRow) => (
    <option key={v.id} value={v.id}>
      {tv.optionLabel(v.version_no, t.statuses[v.status] ?? v.status, jurisdictionLabel(v.jurisdiction_id, t))}
    </option>
  );
  return (
    <form action={saveModuleVersionAction} className="space-y-6" data-testid="module-version-form">
      <input type="hidden" name="locale" value={locale} />
      <input type="hidden" name="retour" value={path} />
      <input type="hidden" name="id" value={versionId} />
      <input type="hidden" name="etag" value={etag} />
      <p className="text-fg-muted">{tv.compositionLead}</p>
      {ordered.length === 0 ? <p className="text-fg-muted">{tv.lessonsOfModule}</p> : null}
      {ordered.map((lesson, i) => {
        const d = details.get(lesson.id);
        const cur = byLesson.get(lesson.id);
        const fr = d ? choices(d, "fr", cur?.versions.fr) : [];
        const en = d ? choices(d, "en", cur?.versions.en) : [];
        return (
          <fieldset
            key={lesson.id}
            className="space-y-3 rounded-lg border border-border p-4"
            data-testid="composition-lesson"
            data-lesson={lesson.code}
          >
            <legend className="px-1 text-lg font-semibold">{lesson.code}</legend>
            {fr.length === 0 ? (
              <p className="text-fg-muted" data-testid="no-fr-version">
                {tv.noVersionFr}
              </p>
            ) : (
              <>
                <input type="hidden" name={`lesson_${i}`} value={lesson.id} />
                <div className="flex min-h-11 items-center gap-3">
                  <input
                    id={`inc-${i}`}
                    type="checkbox"
                    name={`inc_${i}`}
                    defaultChecked={Boolean(cur)}
                    className="size-5 accent-primary"
                    data-testid="include-lesson"
                  />
                  <label htmlFor={`inc-${i}`}>{tv.include}</label>
                </div>
                <div className="grid gap-3 md:grid-cols-2">
                  <div className="space-y-1">
                    <label htmlFor={`fr-${i}`} className="block font-semibold">
                      {tv.versionFr}
                    </label>
                    <select
                      id={`fr-${i}`}
                      name={`fr_${i}`}
                      defaultValue={cur?.versions.fr ?? fr[0]?.id}
                      className={CONTROL}
                      data-testid="select-fr"
                    >
                      {fr.map(option)}
                    </select>
                  </div>
                  <div className="space-y-1">
                    <label htmlFor={`en-${i}`} className="block font-semibold">
                      {tv.versionEn}
                    </label>
                    <select
                      id={`en-${i}`}
                      name={`en_${i}`}
                      defaultValue={cur?.versions.en ?? ""}
                      className={CONTROL}
                      data-testid="select-en"
                    >
                      <option value="">{tv.noEn}</option>
                      {en.map(option)}
                    </select>
                  </div>
                  <div className="space-y-1">
                    <label htmlFor={`pos-${i}`} className="block font-semibold">
                      {tv.position}
                    </label>
                    <input
                      id={`pos-${i}`}
                      type="number"
                      name={`pos_${i}`}
                      min={0}
                      max={1000}
                      required
                      defaultValue={cur?.position ?? i}
                      className={CONTROL}
                      data-testid="position"
                    />
                  </div>
                  <div className="flex min-h-11 items-center gap-3 self-end">
                    <input
                      id={`req-${i}`}
                      type="checkbox"
                      name={`req_${i}`}
                      defaultChecked={cur ? cur.required : true}
                      className="size-5 accent-primary"
                      data-testid="required"
                    />
                    <label htmlFor={`req-${i}`}>{tv.required}</label>
                  </div>
                </div>
              </>
            )}
          </fieldset>
        );
      })}
      <div className="space-y-1">
        <label htmlFor="mv-change-summary" className="block font-semibold">
          {tv.summary}
        </label>
        <textarea
          id="mv-change-summary"
          name="change_summary"
          maxLength={4000}
          defaultValue={summary ?? ""}
          className={TEXTAREA}
        />
      </div>
      <PendingSubmit pendingLabel={tv.sending} testId="save-module-version">
        {tv.save}
      </PendingSubmit>
    </form>
  );
}
