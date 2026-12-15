/** Boîte SMTP authentifiée Offibox (MAIL FROM / bounces / SPF). */
export const OFFIBOX_MAILBOX = "contact@offibox.fr";
export const OFFIBOX_FROM_NAME = "Offibox";

export function defaultOffiboxFromHeader(): string {
  return `${OFFIBOX_FROM_NAME} <${OFFIBOX_MAILBOX}>`;
}

function sanitizeDisplayEmail(value: string): string {
  return value.replace(/["<>\r\n]/g, "").trim();
}

/**
 * En-tête From aligné SPF/DKIM/DMARC : toujours @offibox.fr.
 * Ne jamais mettre un e-mail en nom d’affichage : Gmail affiche alors
 * `pharmacie@… <contact@offibox.fr>`. Nom d’officine, sinon « Offibox ».
 */
export function composeFromHeader(
  clientEmail: string,
  displayName = ""
): string {
  const name = sanitizeDisplayEmail(displayName);
  if (name && !name.includes("@")) {
    return `"${name}" <${OFFIBOX_MAILBOX}>`;
  }
  return defaultOffiboxFromHeader();
}

/**
 * Expéditeur d’un mail composé (commande, scan, annuaires…).
 * From = boîte SMTP Offibox (pas de usurpation @offisecure.com / gmail / etc.).
 * Reply-To = adresse pharmacie pour que le destinataire réponde au bon endroit.
 */
export function composeClientSender(
  fromEmail: string,
  displayName = ""
): {
  from: string;
  replyTo: string;
  envelopeFrom: string;
} {
  const client = fromEmail.trim();
  return {
    from: composeFromHeader(client, displayName),
    replyTo: client,
    envelopeFrom: OFFIBOX_MAILBOX,
  };
}

/** Message FR si Nodemailer / le relais SMTP refuse l’envoi. */
export function smtpFailureMessage(err: unknown): string {
  const raw =
    err instanceof Error ? `${err.message} ${String(err)}` : String(err);
  const s = raw.toLowerCase();
  if (
    s.includes("550") ||
    s.includes("553") ||
    s.includes("5.7.1") ||
    s.includes("dmarc") ||
    s.includes("spf") ||
    s.includes("dkim") ||
    s.includes("unauthenticated") ||
    s.includes("sender address rejected") ||
    s.includes("relay access denied") ||
    s.includes("not allowed to send")
  ) {
    return (
      "Le serveur mail a refusé l’envoi (sécurité ou destinataire). " +
      "Le message n’est pas parti."
    );
  }
  if (
    s.includes("eauth") ||
    s.includes("invalid login") ||
    s.includes("535") ||
    s.includes("authentication failed")
  ) {
    return (
      "Authentification du serveur mail impossible. " +
      "Le message n’est pas parti."
    );
  }
  if (
    s.includes("etimedout") ||
    s.includes("econnection") ||
    s.includes("enotfound") ||
    s.includes("econnreset") ||
    s.includes("connect")
  ) {
    return (
      "Connexion au serveur mail impossible. " +
      "Le message n’est pas parti. Réessayez."
    );
  }
  return "L’envoi a échoué. Le message n’est pas parti. Réessayez.";
}
