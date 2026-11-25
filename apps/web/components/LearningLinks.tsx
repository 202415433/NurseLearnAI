import Link from "next/link";

import { currentUser } from "@/lib/auth";
import { managedOrganizations } from "@/lib/learning";

// Liens d'en-tête du parcours apprenant (compte connecté) et de la gestion des inscriptions (responsables
// d'établissement). Affichage seulement : l'API revérifie chaque droit dans sa portée.
const LINK =
  "inline-flex min-h-11 items-center rounded-md px-3 font-semibold text-primary hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-primary";

export async function LearningLinks({
  locale,
  labels,
}: {
  locale: string;
  labels: { learning: string; manage: string };
}) {
  const me = await currentUser();
  if (!me) return null;
  const manages = managedOrganizations(me).length > 0 || me.permissions.includes("cohort:manage");
  return (
    <>
      <Link href={`/${locale}/apprendre`} data-testid="learning-link" className={LINK}>
        {labels.learning}
      </Link>
      {manages ? (
        <Link href={`/${locale}/etablissement`} data-testid="manage-link" className={LINK}>
          {labels.manage}
        </Link>
      ) : null}
    </>
  );
}
