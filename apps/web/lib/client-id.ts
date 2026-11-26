// Identifiant d'événement côté navigateur (UUID v4) pour l'idempotence de la progression.
//
// crypto.randomUUID() n'existe que dans un « contexte sécurisé » (HTTPS ou localhost) : sur une adresse
// HTTP interne (ex. http://web:3000 dans Docker, réseau d'établissement sans TLS), son absence levait une
// erreur dans la leçon. crypto.getRandomValues() est disponible dans tous les contextes et suffit ici :
// l'identifiant sert à dédoublonner un événement, ce n'est ni un secret ni un jeton.
export function clientEventId(): string {
  const b = crypto.getRandomValues(new Uint8Array(16));
  b[6] = (b[6] & 0x0f) | 0x40; // version 4
  b[8] = (b[8] & 0x3f) | 0x80; // variante RFC 4122
  const h = Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
}
