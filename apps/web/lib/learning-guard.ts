// Garde des pages du parcours et de la gestion : session obligatoire (sinon connexion puis retour).
import { redirect } from "next/navigation";

import { currentUser, type Me } from "./auth";
import type { Locale } from "./i18n";

export async function signedInOrRedirect(locale: Locale, path: string): Promise<Me> {
  const me = await currentUser();
  if (!me) redirect(`/${locale}/connexion?suite=${encodeURIComponent(path)}`);
  return me;
}

/** Message d'état ou d'erreur venant de l'adresse : seuls les codes connus du dictionnaire sont affichés. */
export function known(code: string | undefined, table: Record<string, string>): string | undefined {
  return code && Object.prototype.hasOwnProperty.call(table, code) ? table[code] : undefined;
}
