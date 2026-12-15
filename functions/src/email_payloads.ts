/**
 * Objets / corps des mails Id Box et Contact (sans firebase-functions, testable).
 */

export class EmailPayloadError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "EmailPayloadError";
  }
}

/** Objet par défaut Id Box — uniquement si le client n’envoie pas d’objet. */
export const IDEAS_DEFAULT_SUBJECT = "Boîte à idées";

/** Objet SMTP du formulaire Contact. Le champ « Objet » du formulaire va dans le corps. */
export const CONTACT_FORM_EMAIL_SUBJECT = "formulaire de contact";

export type ContactEmailInput = {
  nom?: string;
  prenom?: string;
  email?: string;
  fromEmail?: string;
  pharmacie?: string;
  telephone?: string;
  subject?: string;
  message?: string;
  attachments?: unknown;
};

/** Normalisation e-mail compte (trim + minuscules). */
export function normalizeAccountEmail(
  raw: string | undefined | null
): string {
  return (raw ?? "").trim().toLowerCase();
}

/**
 * Mot de passe oublié : n’envoyer la clé que si l’e-mail saisi est celui du
 * compte associé à la clé API. Sinon : aucun mail.
 */
export function canSendForgotApiKeyEmail(input: {
  typedEmail?: string | null;
  accountEmail?: string | null;
  apiKey?: string | null;
}): boolean {
  const typed = normalizeAccountEmail(input.typedEmail);
  const account = normalizeAccountEmail(input.accountEmail);
  const apiKey = (input.apiKey ?? "").replace(/[\s-]/g, "").trim();
  if (!typed || !account || apiKey.length === 0) return false;
  return typed === account;
}

export const FORGOT_API_KEY_EMAIL_SUBJECT = "Votre code Offibox";
export const TELECHARGER_OFFIBOX_URL = "https://www.offibox.fr/telechargement";

export function formatApiKeyForEmail(raw: string): string {
  const d = (raw ?? "").replace(/[\s-]/g, "").toUpperCase();
  if (d.length === 16) {
    return `${d.slice(0, 4)}-${d.slice(4, 8)}-${d.slice(8, 12)}-${d.slice(12, 16)}`;
  }
  return (raw ?? "").trim();
}

function escapeForgotHtml(s: string): string {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

export function buildForgotApiKeyEmail(apiKey: string): {
  subject: string;
  text: string;
  html: string;
} {
  const formatted = formatApiKeyForEmail(apiKey);
  const downloadUrl = TELECHARGER_OFFIBOX_URL;
  const text = `Bonjour,

Vous avez demandé à recevoir votre code de connexion Offibox. Voici la clé API associée à votre compte :

${formatted}

Saisissez cette clé (16 caractères) dans l'écran « Première connexion » de l'application, avec l'adresse e-mail de votre compte.
Cette clé est strictement personnelle : ne la transmettez à personne.

Télécharger Offibox pour PC : ${downloadUrl}

Si vous n'êtes pas à l'origine de cette demande, ignorez cet e-mail ou contactez-nous : contact@offibox.fr

À bientôt,
L'équipe Offibox`;

  const html = `<!doctype html>
<html lang="fr">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Votre code Offibox</title>
  </head>
  <body style="margin:0;padding:0;background:#f3f7f7;color:#263238;font-family:Arial,Helvetica,sans-serif;">
    <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="background:#f3f7f7;">
      <tr>
        <td align="center" style="padding:32px 16px;">
          <table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="max-width:640px;background:#ffffff;border:1px solid #dbe7e7;border-radius:24px;">
            <tr>
              <td align="center" style="padding:30px 32px 16px;">
                <div style="margin-top:12px;font-size:28px;font-weight:700;line-height:34px;color:#263238;">
                  Mot de passe oublié
                </div>
              </td>
            </tr>
            <tr>
              <td style="padding:8px 40px 36px;font-size:16px;line-height:25px;">
                <p style="margin:0 0 20px;">Bonjour,</p>
                <p style="margin:0 0 24px;">
                  Vous avez demandé à recevoir votre code de connexion
                  <span style="color:#3e7f83;">Offi</span><span style="color:#3f4547;">box</span>.
                  Voici la clé API associée à votre compte :
                </p>
                <p style="margin:0 0 6px;font-size:13px;font-weight:700;letter-spacing:.4px;text-transform:uppercase;color:#607d7e;">
                  Votre clé API
                </p>
                <div style="margin:0 0 14px;padding:13px 16px;background:#fff8e8;border:1px solid #ead7a4;border-radius:12px;font-size:15px;font-weight:700;line-height:22px;word-break:break-all;color:#5d4a1f;">
                  ${escapeForgotHtml(formatted)}
                </div>
                <p style="margin:0 0 24px;color:#546e7a;">
                  Saisissez cette clé (16 caractères) dans l’écran « Première connexion » de l’application, avec l’adresse e-mail de votre compte.
                  Cette clé est strictement personnelle : ne la transmettez à personne.
                </p>
                <table role="presentation" cellspacing="0" cellpadding="0" border="0" align="center" style="margin:0 auto 30px;">
                  <tr>
                    <td align="center" bgcolor="#3e7f83" style="border-radius:30px;">
                      <a href="${escapeForgotHtml(downloadUrl)}" style="display:inline-block;padding:15px 28px;font-size:16px;font-weight:700;color:#ffffff;text-decoration:none;border-radius:30px;">
                        Télécharger Offibox pour PC
                      </a>
                    </td>
                  </tr>
                </table>
                <p style="margin:0 0 24px;color:#546e7a;">
                  Si vous n’êtes pas à l’origine de cette demande, ignorez cet e-mail ou contactez-nous.
                </p>
                <p style="margin:26px 0 0;">
                  À bientôt,<br>
                  <strong>L’équipe <span style="color:#3e7f83;">Offi</span><span style="color:#3f4547;">box</span></strong>
                </p>
              </td>
            </tr>
          </table>
        </td>
      </tr>
    </table>
  </body>
</html>`;

  return {
    subject: FORGOT_API_KEY_EMAIL_SUBJECT,
    text,
    html,
  };
}

/** Expéditeur visible : fromEmail (compose) sinon email (formulaire Id Box / Contact). */
export function clientSenderEmailFromInput(
  email?: string,
  fromEmail?: string
): string {
  const from = (fromEmail ?? "").trim();
  if (from) return from;
  return (email ?? "").trim();
}

export function buildIdeasEmailPayload(
  message: string,
  contactEmail: string,
  requestedSubject?: string
) {
  const trimmedMessage = message.trim();
  const trimmedEmail = contactEmail.trim();
  if (!trimmedMessage) {
    throw new EmailPayloadError("Message requis");
  }
  if (!trimmedEmail) {
    throw new EmailPayloadError("Email expéditeur requis");
  }
  const requested = requestedSubject?.trim() ?? "";
  const subject = requested || IDEAS_DEFAULT_SUBJECT;
  const text = [
    "Suggestion reçue depuis Id Box (app Offibox).",
    "",
    "Message :",
    trimmedMessage,
    "",
    `Expéditeur : ${trimmedEmail}`,
  ].join("\n");
  return {
    subject,
    text,
    from: trimmedEmail,
    replyTo: trimmedEmail,
  };
}

export function buildContactEmailPayload(data: ContactEmailInput) {
  const nom = typeof data.nom === "string" ? data.nom.trim() : "";
  const prenom = typeof data.prenom === "string" ? data.prenom.trim() : "";
  const email = clientSenderEmailFromInput(data.email, data.fromEmail);
  const pharmacie = typeof data.pharmacie === "string" ? data.pharmacie.trim() : "";
  const telephone = typeof data.telephone === "string" ? data.telephone.trim() : "";
  const subjectRaw = typeof data.subject === "string" ? data.subject.trim() : "";
  const message = typeof data.message === "string" ? data.message.trim() : "";

  if (!message) {
    throw new EmailPayloadError("Message requis");
  }

  const subject = CONTACT_FORM_EMAIL_SUBJECT;
  const text = [
    "Message reçu depuis le formulaire Contact (app Offibox).",
    "",
    nom ? `Nom : ${nom}` : "",
    prenom ? `Prénom : ${prenom}` : "",
    email ? `Mail : ${email}` : "",
    pharmacie ? `Pharmacie : ${pharmacie}` : "",
    telephone ? `Téléphone : ${telephone}` : "",
    subjectRaw ? `Objet : ${subjectRaw}` : "",
    "",
    "—",
    message,
  ]
    .filter(Boolean)
    .join("\n");

  return {
    subject,
    text,
    from: email || undefined,
    replyTo: email || undefined,
  };
}

/** Corps HTML aligné sur le texte brut (même contenu que le champ formulaire). */
export function plainTextToEmailHtml(text: string): string {
  return linkifyEmailHtml(
    text
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/\r\n/g, "<br>")
      .replace(/\n/g, "<br>")
      .replace(/\r/g, "<br>")
  );
}

const _emailUrlRe = /https?:\/\/[^\s<]+/gi;

function _splitUrlTrail(url: string): { core: string; trail: string } {
  let core = url;
  let trail = "";
  while (core.length > 0 && /[.,;:!?)\]\u00bb]$/.test(core)) {
    if (
      core.endsWith(")") &&
      (core.match(/\(/g) || []).length >= (core.match(/\)/g) || []).length
    ) {
      break;
    }
    trail = core.slice(-1) + trail;
    core = core.slice(0, -1);
  }
  return { core, trail };
}

/** Rend cliquable une URL écrite en clair, sans toucher au HTML déjà balisé. */
export function linkifyEmailHtml(html: string): string {
  let inAnchor = false;
  return html.replace(
    /(<[^>]*>)|([^<]+)/g,
    (full, tag?: string, text?: string) => {
      if (tag) {
        if (/^<a\b/i.test(tag) && !/\/>\s*$/.test(tag)) inAnchor = true;
        if (/^<\/a\b/i.test(tag)) inAnchor = false;
        return tag;
      }
      if (!text || inAnchor) return full;
      return text.replace(_emailUrlRe, (url) => {
        const { core, trail } = _splitUrlTrail(url);
        if (!core) return url;
        return `<a href="${core}">${core}</a>${trail}`;
      });
    }
  );
}

export type ComposeEmailInput = {
  to?: string;
  fromEmail?: string;
  fromName?: string;
  subject?: string;
  message?: string;
  body?: string;
  html?: string;
};

/**
 * Mail composé (Envoyer un mail, commande directe) : objet et corps du
 * formulaire tels quels — pas de gabarit pharmacie ni de pied Offibox.
 */
export function buildComposeEmailContent(data: ComposeEmailInput): {
  to: string;
  fromEmail: string;
  fromName: string;
  subject: string;
  text: string;
  html: string;
} {
  const to = typeof data.to === "string" ? data.to.trim() : "";
  const fromEmail =
    typeof data.fromEmail === "string" ? data.fromEmail.trim() : "";
  const fromName =
    typeof data.fromName === "string" ? data.fromName.trim() : "";
  const subject = typeof data.subject === "string" ? data.subject.trim() : "";
  const message =
    (typeof data.message === "string" && data.message.trim()) ||
    (typeof data.body === "string" && data.body.trim()) ||
    "";
  if (!to || !to.includes("@")) {
    throw new EmailPayloadError("Destinataire invalide");
  }
  if (!fromEmail || !fromEmail.includes("@")) {
    throw new EmailPayloadError("Email expéditeur invalide");
  }
  if (!subject) {
    throw new EmailPayloadError("Objet requis");
  }
  if (!message) {
    throw new EmailPayloadError("Message requis");
  }
  const htmlRaw = typeof data.html === "string" ? data.html.trim() : "";
  return {
    to,
    fromEmail,
    fromName,
    subject,
    text: message,
    html: linkifyEmailHtml(htmlRaw || plainTextToEmailHtml(message)),
  };
}
