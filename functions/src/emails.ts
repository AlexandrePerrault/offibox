/**
 * Envoi d'emails Offibox (contact@offibox.fr)
 *
 * Option 1 - Extension Firebase "Trigger Email from Firestore" :
 *   Installez l'extension, configurez SMTP. Les docs créés dans `mail`
 *   sont envoyés automatiquement.
 *
 * Option 2 - Nodemailer (config via Firebase Secret Manager) :
 *   Définir les secrets OFFIBOX_SMTP_HOST, OFFIBOX_SMTP_USER, OFFIBOX_SMTP_PASS (voir README_EMAILS.md).
 */

import * as admin from "firebase-admin";
import { defineSecret } from "firebase-functions/params";
import { onCall, onRequest, HttpsError } from "firebase-functions/v2/https";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { onSchedule } from "firebase-functions/v2/scheduler";
import * as nodemailer from "nodemailer";
import {
  adhesionFormPdf,
  adhesionFormPlainText,
  adhesionFormSubject,
  ADHESION_FORM_RECIPIENT,
  AdhesionFormError,
  parseAdhesionForm,
} from "./adhesion_form";
import {
  composeClientSender,
  defaultOffiboxFromHeader,
  OFFIBOX_MAILBOX,
  smtpFailureMessage,
} from "./compose_from";
import {
  EmailAttachmentError,
  nodemailerAttachmentsOrThrow,
  parseEmailAttachments,
  unwrapEmailHttpData,
  type ParsedEmailAttachment,
} from "./email_attachments";
import {
  EmailPayloadError,
  buildComposeEmailContent,
  buildContactEmailPayload,
  buildForgotApiKeyEmail,
  buildIdeasEmailPayload,
  canSendForgotApiKeyEmail,
  clientSenderEmailFromInput,
  normalizeAccountEmail,
  type ContactEmailInput,
} from "./email_payloads";

/** Secrets SMTP (Firebase Secret Manager). Préfixe OFFIBOX_ pour éviter conflit avec d’éventuelles env vars SMTP_* sur Cloud Run. */
const smtpHost = defineSecret("OFFIBOX_SMTP_HOST");
const smtpUser = defineSecret("OFFIBOX_SMTP_USER");
const smtpPass = defineSecret("OFFIBOX_SMTP_PASS");

const emailSecrets = [smtpHost, smtpUser, smtpPass];

/** Options runtime 2nd gen — compose + PJ : un peu plus de RAM / temps. */
const runOpts = { memory: "256MiB" as const, timeoutSeconds: 30 };
const composeEmailRunOpts = { memory: "512MiB" as const, timeoutSeconds: 60 };

// Mails système (bienvenue, essai, vérif, MDP) : From = Offibox <contact@offibox.fr>.
// Mails composés, Id Box, Contact : From = Offibox, Reply-To = pharmacie (Mon compte).
const FROM_EMAIL = OFFIBOX_MAILBOX;

/** Crée un doc dans la collection mail pour l'extension Trigger Email */
function createMailDoc(
  to: string,
  subject: string,
  text: string,
  html?: string,
  headerFrom?: string
) {
  return admin.firestore().collection("mail").add({
    to,
    message: {
      subject,
      text,
      html: html || text.replace(/\n/g, "<br>"),
    },
    from: headerFrom?.trim() || defaultOffiboxFromHeader(),
  });
}

export type SmtpConfig = {
  host: string;
  port: number;
  user: string;
  pass: string;
  secure: boolean;
};

/** Envoi via nodemailer si config fournie (secrets) ou process.env (rétrocompat). */
async function sendWithNodemailer(
  to: string,
  subject: string,
  text: string,
  html: string | undefined,
  config?: SmtpConfig | null,
  replyTo?: string,
  attachments?: ParsedEmailAttachment[],
  headerFrom?: string
): Promise<boolean> {
  const host = config?.host ?? process.env.OFFIBOX_SMTP_HOST ?? process.env.SMTP_HOST;
  const user = config?.user ?? process.env.OFFIBOX_SMTP_USER ?? process.env.SMTP_USER;
  const pass = config?.pass ?? process.env.OFFIBOX_SMTP_PASS ?? process.env.SMTP_PASS;
  const configured = !!(host && user && pass);
  const mailAttachments = nodemailerAttachmentsOrThrow(attachments);
  console.log(
    `[sendEmail] SMTP configuré: ${configured} (host=${!!host}, user=${!!user}, pass=${!!pass}, pj=${mailAttachments.length})`
  );
  if (!host || !user || !pass) return false;
  if ((attachments?.length ?? 0) > 0 && mailAttachments.length === 0) {
    throw new HttpsError(
      "failed-precondition",
      "Envoi avec pièce jointe indisponible (SMTP non configuré)."
    );
  }

  const port = config?.port ?? parseInt(process.env.SMTP_PORT || "587", 10);
  const secure = config?.secure ?? process.env.SMTP_SECURE === "true";

  const transporter = nodemailer.createTransport({
    host,
    port,
    secure,
    auth: { user, pass },
    // Défauts Nodemailer trop longs (2–10 min) vs timeout Cloud Function 60 s.
    connectionTimeout: 15_000,
    greetingTimeout: 15_000,
    socketTimeout: 45_000,
  });

  const visibleFrom = headerFrom?.trim() || defaultOffiboxFromHeader();
  await transporter.sendMail({
    from: visibleFrom,
    // MAIL FROM + From = boîte SMTP Offibox (SPF/DKIM). Reply-To = pharmacie.
    envelope: {
      from: FROM_EMAIL,
      to,
    },
    to,
    replyTo: replyTo?.trim() || undefined,
    subject,
    text,
    html: html || undefined,
    attachments: mailAttachments.length > 0 ? mailAttachments : undefined,
  });
  return true;
}

/** Envoi : Nodemailer (immédiat) si config SMTP, sinon Firestore "mail" (extension Trigger Email).
 *  smtpConfig : optionnel, fourni par les handlers quand les secrets sont définis.
 */
async function sendEmail(
  to: string,
  subject: string,
  text: string,
  html?: string,
  smtpConfig?: SmtpConfig | null,
  replyTo?: string,
  attachments?: ParsedEmailAttachment[],
  headerFrom?: string
): Promise<"smtp" | "firestore"> {
  const hasAttachments = (attachments?.length ?? 0) > 0;
  let sent: boolean;
  try {
    sent = await sendWithNodemailer(
      to,
      subject,
      text,
      html,
      smtpConfig,
      replyTo,
      attachments,
      headerFrom
    );
  } catch (err) {
    if (err instanceof EmailAttachmentError) {
      throw new HttpsError("failed-precondition", err.message);
    }
    if (err instanceof HttpsError) throw err;
    console.error("[sendEmail] SMTP error", err);
    throw new HttpsError("unavailable", smtpFailureMessage(err));
  }
  if (sent) {
    console.log(`[sendEmail] Envoyé via SMTP vers ${to} (pj=${attachments?.length ?? 0})`);
    return "smtp";
  }
  // Firestore Trigger Email ne serialise pas les Buffer : ne jamais « réussir » sans PJ.
  if (hasAttachments) {
    throw new HttpsError(
      "failed-precondition",
      "Envoi avec pièce jointe indisponible (SMTP non configuré)."
    );
  }
  await createMailDoc(to, subject, text, html, headerFrom);
  console.log(`[sendEmail] Doc créé dans mail/ vers ${to} (envoi par extension Trigger Email si configurée)`);
  return "firestore";
}

/** Construit la config SMTP à partir des secrets (à appeler dans chaque handler qui envoie un email). */
function getSmtpConfigFromSecrets(): SmtpConfig | null {
  try {
    const host = smtpHost.value();
    const user = smtpUser.value();
    const pass = smtpPass.value();
    if (!host || !user || !pass) return null;
    return {
      host,
      user,
      pass,
      port: parseInt(process.env.SMTP_PORT || "587", 10),
      secure: process.env.SMTP_SECURE === "true",
    };
  } catch {
    return null;
  }
}

const IDEAS_RECIPIENT = "contact@offibox.fr";

function ideasEmailPayload(
  message: string,
  contactEmail: string,
  requestedSubject?: string
) {
  try {
    return buildIdeasEmailPayload(message, contactEmail, requestedSubject);
  } catch (err) {
    if (err instanceof EmailPayloadError) {
      throw new HttpsError("invalid-argument", err.message);
    }
    throw err;
  }
}

function contactEmailPayload(data: ContactEmailInput) {
  try {
    return buildContactEmailPayload(data);
  } catch (err) {
    if (err instanceof EmailPayloadError) {
      throw new HttpsError("invalid-argument", err.message);
    }
    throw err;
  }
}

type ComposeAttachmentInput = {
  filename?: string;
  contentBase64?: string;
  mimeType?: string;
};

function parseAttachments(raw: unknown): ParsedEmailAttachment[] {
  try {
    return parseEmailAttachments(raw);
  } catch (err) {
    if (err instanceof EmailAttachmentError) {
      throw new HttpsError("invalid-argument", err.message);
    }
    throw err;
  }
}

function buildComposeEmailPayload(data: {
  to?: string;
  fromEmail?: string;
  fromName?: string;
  subject?: string;
  message?: string;
  body?: string;
  html?: string;
  attachments?: ComposeAttachmentInput[];
}) {
  let content;
  try {
    content = buildComposeEmailContent(data);
  } catch (err) {
    if (err instanceof EmailPayloadError) {
      throw new HttpsError("invalid-argument", err.message);
    }
    throw err;
  }
  const attachments = parseAttachments(data.attachments);
  const sender = composeClientSender(content.fromEmail, content.fromName);
  return {
    to: content.to,
    subject: content.subject,
    text: content.text,
    html: content.html,
    from: sender.from,
    replyTo: sender.replyTo,
    attachments,
  };
}

/** Courriel composé depuis l’app (commande directe, annuaires…) — From = client.
 *  Auth Firebase non exigée : les postes Windows CERP / clé API n’ont souvent
 *  pas de session Firebase (PostApiKeyGate). L’accès métier reste la clé poste. */
export const sendComposeEmail = onCall(
  { ...composeEmailRunOpts, secrets: emailSecrets, invoker: "public" },
  async (request) => {
    const data = request.data as {
      to?: string;
      fromEmail?: string;
      fromName?: string;
      subject?: string;
      message?: string;
      body?: string;
      html?: string;
      attachments?: ComposeAttachmentInput[];
    };
    const { to, subject, text, html, from, replyTo, attachments } =
      buildComposeEmailPayload(data);
    const smtp = getSmtpConfigFromSecrets();
    if (attachments.length > 0 && !smtp) {
      throw new HttpsError(
        "failed-precondition",
        "Envoi avec pièce jointe indisponible (SMTP non configuré)."
      );
    }
    const delivery = await sendEmail(
      to,
      subject,
      text,
      html,
      smtp,
      replyTo,
      attachments,
      from
    );
    return { success: true, to, delivery };
  }
);

export const sendComposeEmailHttp = onRequest(
  { ...composeEmailRunOpts, secrets: emailSecrets, invoker: "public" },
  async (req, res) => {
    if (req.method !== "POST") {
      res.status(405).json({ error: "Method not allowed" });
      return;
    }
    const data = unwrapEmailHttpData(req.body) as {
      to?: string;
      fromEmail?: string;
      fromName?: string;
      subject?: string;
      message?: string;
      body?: string;
      html?: string;
      attachments?: ComposeAttachmentInput[];
    };
    try {
      const { to, subject, text, html, from, replyTo, attachments } =
        buildComposeEmailPayload(data);
      const smtp = getSmtpConfigFromSecrets();
      if (attachments.length > 0 && !smtp) {
        res.status(503).json({
          error: "Envoi impossible",
          code: "smtp-not-configured",
          detail:
            "Envoi avec pièce jointe indisponible (SMTP non configuré).",
        });
        return;
      }
      const delivery = await sendEmail(
        to,
        subject,
        text,
        html,
        smtp,
        replyTo,
        attachments,
        from
      );
      res.status(200).json({
        success: true,
        to,
        delivery,
        attachmentCount: attachments.length,
      });
    } catch (err) {
      console.error("sendComposeEmailHttp error:", err);
      const status = httpStatusForEmailError(err);
      const detail =
        err instanceof HttpsError
          ? err.message
          : err instanceof Error
            ? err.message
            : smtpFailureMessage(err);
      res.status(status).json({
        error: "Envoi impossible",
        code: status === 503 ? "smtp-not-configured" : undefined,
        detail,
      });
    }
  }
);

/** Email de bienvenue (1ère connexion, essai 15 jours). onCreate ciblé = pas de surcoût onWrite. */
export const onUserFirstConnection = onDocumentCreated(
  { document: "users/{userId}", ...runOpts, secrets: emailSecrets },
  async (event) => {
    const after = event.data?.data();

    if (!after?.onboardingDone) return;

    const email = after.email as string | undefined;
    if (!email) return;

    const trialEndsAt = after.trialEndsAt?.toDate?.();
    const endStr = trialEndsAt
      ? trialEndsAt.toLocaleDateString("fr-FR", {
          day: "2-digit",
          month: "long",
          year: "numeric",
        })
      : "15 jours";

    const subject = "Bienvenue sur Offibox – Votre essai de 15 jours a commencé";
    const text = `Bonjour,

Vous êtes désormais connecté à Offibox.

Votre période d'essai gratuit de 15 jours a démarré. Elle se termine le ${endStr}.

Profitez de toutes les fonctionnalités pour découvrir la boîte à outils de l'officine.

À bientôt,
L'équipe Offibox`;

    const smtp = getSmtpConfigFromSecrets();
    await sendEmail(email, subject, text, undefined, smtp);
  }
);

/** Envoi email fin d'essai (tous les jours à 8h) */
export const sendTrialEndEmails = onSchedule(
  { schedule: "0 8 * * *", timeZone: "Europe/Paris", ...runOpts, secrets: emailSecrets },
  async () => {
    const db = admin.firestore();
    const now = new Date();
    const usersSnap = await db.collection("users").get();

    for (const doc of usersSnap.docs) {
      const d = doc.data();
      if (d.plan === "pro") continue;
      if (d.trialEndEmailSent === true) continue;

      const trialEndsAt = d.trialEndsAt?.toDate?.();
      if (!trialEndsAt || trialEndsAt > now) continue;

      const email = d.email as string | undefined;
      if (!email) continue;

      const subject = "Votre période d'essai Offibox est terminée";
      const text = `Bonjour,

Votre période d'essai gratuit de 15 jours sur Offibox est désormais terminée.

Pour continuer à utiliser Offibox et accéder à toutes les fonctionnalités, souscrivez à notre offre à partir de 29,90 €/mois sur https://www.offibox.fr/

À bientôt,
L'équipe Offibox`;

      const smtp = getSmtpConfigFromSecrets();
      await sendEmail(email, subject, text, undefined, smtp);
      await doc.ref.update({ trialEndEmailSent: true });
    }
  }
);

function httpStatusForEmailError(err: unknown): number {
  if (err instanceof HttpsError) {
    if (err.code === "unauthenticated") return 401;
    if (err.code === "invalid-argument") return 400;
    if (err.code === "failed-precondition") return 503;
    if (err.code === "unavailable") return 503;
  }
  return 500;
}

/** Envoi depuis la Boîte à idées (sans ouvrir le client mail).
 *  Pas d’auth Firebase : même modèle que Contact (destinataire fixe Offibox). */
export const sendIdeasEmail = onCall(
  { ...composeEmailRunOpts, secrets: emailSecrets, invoker: "public" },
  async (request) => {
    const data = unwrapEmailHttpData(request.data ?? {});
    const message = typeof data.message === "string" ? data.message : "";
    const contactEmail = clientSenderEmailFromInput(
      typeof data.email === "string" ? data.email : "",
      typeof data.fromEmail === "string" ? data.fromEmail : ""
    );
    const requestedSubject =
      typeof data.subject === "string" ? data.subject : undefined;
    const { subject, text, from, replyTo } = ideasEmailPayload(
      message,
      contactEmail,
      requestedSubject
    );
    const attachments = parseAttachments(data.attachments);
    const sender = composeClientSender(from);

    const smtp = getSmtpConfigFromSecrets();
    if (attachments.length > 0 && !smtp) {
      throw new HttpsError(
        "failed-precondition",
        "Envoi avec pièce jointe indisponible (SMTP non configuré)."
      );
    }
    const delivery = await sendEmail(
      IDEAS_RECIPIENT,
      subject,
      text,
      undefined,
      smtp,
      sender.replyTo ?? replyTo,
      attachments,
      sender.from
    );
    return {
      success: true,
      to: IDEAS_RECIPIENT,
      delivery,
      attachmentCount: attachments.length,
    };
  }
);

/** Boîte à idées — version HTTP pour clients desktop (Windows) où le callable n’est pas disponible.
 *  Destinataire : contact@offibox.fr (IDEAS_RECIPIENT).
 *  Pour que le mail parte vraiment : configurer SMTP (OFFIBOX_SMTP_*) ou l’extension Firestore "Trigger Email".
 */
export const sendIdeasEmailHttp = onRequest(
  { ...composeEmailRunOpts, secrets: emailSecrets, invoker: "public" },
  async (req, res) => {
  if (req.method !== "POST") {
    res.status(405).json({ error: "Method not allowed" });
    return;
  }
  const data = unwrapEmailHttpData(req.body);
  const message = typeof data.message === "string" ? data.message : "";
  const contactEmail = clientSenderEmailFromInput(
    typeof data.email === "string" ? data.email : "",
    typeof data.fromEmail === "string" ? data.fromEmail : ""
  );
  const requestedSubject =
    typeof data.subject === "string" ? data.subject : undefined;
  try {
    const { subject, text, from, replyTo } = ideasEmailPayload(
      message,
      contactEmail,
      requestedSubject
    );
    const attachments = parseAttachments(data.attachments);
    const sender = composeClientSender(from);
    const smtp = getSmtpConfigFromSecrets();
    if (attachments.length > 0 && !smtp) {
      res.status(503).json({
        error: "Envoi impossible",
        code: "smtp-not-configured",
        detail: "Envoi avec pièce jointe indisponible (SMTP non configuré).",
      });
      return;
    }
    const delivery = await sendEmail(
      IDEAS_RECIPIENT,
      subject,
      text,
      undefined,
      smtp,
      sender.replyTo ?? replyTo,
      attachments,
      sender.from
    );
    res.status(200).json({
      success: true,
      to: IDEAS_RECIPIENT,
      delivery,
      attachmentCount: attachments.length,
    });
  } catch (err) {
    console.error("sendIdeasEmailHttp error:", err);
    const status = httpStatusForEmailError(err);
    res.status(status).json({
      error: "Envoi impossible",
      code: status === 503 ? "smtp-not-configured" : undefined,
      detail: err instanceof Error ? err.message : String(err),
      to: IDEAS_RECIPIENT,
    });
  }
});

/** Formulaire "Contact" (sans ouvrir Outlook / mailto) → envoie à contact@offibox.fr.
 *  Auth Firebase non exigée (postes clé API / essai sans login). */
export const sendContactEmail = onCall(
  { ...composeEmailRunOpts, secrets: emailSecrets, invoker: "public" },
  async (request) => {
  const data = unwrapEmailHttpData(request.data ?? {}) as ContactEmailInput;
  const { subject, text, from, replyTo } = contactEmailPayload(data);
  const attachments = parseAttachments(data.attachments);
  const sender = from ? composeClientSender(from) : undefined;

  const smtp = getSmtpConfigFromSecrets();
  if (attachments.length > 0 && !smtp) {
    throw new HttpsError(
      "failed-precondition",
      "Envoi avec pièce jointe indisponible (SMTP non configuré)."
    );
  }
  const delivery = await sendEmail(
    IDEAS_RECIPIENT,
    subject,
    text,
    undefined,
    smtp,
    sender?.replyTo ?? replyTo,
    attachments,
    sender?.from
  );
  return {
    success: true,
    to: IDEAS_RECIPIENT,
    delivery,
    attachmentCount: attachments.length,
  };
});

/** Contact — version HTTP pour clients desktop (Windows) où le callable n’est pas disponible. */
export const sendContactEmailHttp = onRequest(
  { ...composeEmailRunOpts, secrets: emailSecrets, invoker: "public" },
  async (req, res) => {
  if (req.method !== "POST") {
    res.status(405).json({ error: "Method not allowed" });
    return;
  }
  const data = unwrapEmailHttpData(req.body) as ContactEmailInput;
  try {
    const { subject, text, from, replyTo } = contactEmailPayload(data);
    const attachments = parseAttachments(data.attachments);
    const sender = from ? composeClientSender(from) : undefined;
    const smtp = getSmtpConfigFromSecrets();
    if (attachments.length > 0 && !smtp) {
      res.status(503).json({
        error: "Envoi impossible",
        code: "smtp-not-configured",
        detail: "Envoi avec pièce jointe indisponible (SMTP non configuré).",
      });
      return;
    }
    const delivery = await sendEmail(
      IDEAS_RECIPIENT,
      subject,
      text,
      undefined,
      smtp,
      sender?.replyTo ?? replyTo,
      attachments,
      sender?.from
    );
    res.status(200).json({
      success: true,
      to: IDEAS_RECIPIENT,
      delivery,
      attachmentCount: attachments.length,
    });
  } catch (err) {
    console.error("sendContactEmailHttp error:", err);
    const status = httpStatusForEmailError(err);
    res.status(status).json({
      error: "Envoi impossible",
      code: status === 503 ? "smtp-not-configured" : undefined,
      detail: err instanceof Error ? err.message : String(err),
      to: IDEAS_RECIPIENT,
    });
  }
});

/** URL vers laquelle rediriger l'utilisateur après avoir cliqué sur le lien (vérification ou réinitialisation). */
const AUTH_CONTINUE_URL = "https://www.offibox.fr/";

/**
 * Envoie un e-mail de vérification d'adresse en français (remplace le modèle Firebase en anglais).
 * À appeler après l'inscription au lieu de sendEmailVerification() côté client.
 * L'utilisateur doit être connecté (auth).
 */
export const sendVerificationEmailFr = onCall(
  { ...runOpts, secrets: emailSecrets },
  async (request) => {
  const auth = request.auth;
  if (!auth) {
    throw new HttpsError("unauthenticated", "Utilisateur non connecté");
  }

  const email = auth.token?.email;
  if (!email || typeof email !== "string") {
    throw new HttpsError("invalid-argument", "Adresse e-mail non disponible");
  }

  const displayName = auth.token?.name ?? (auth.token?.email ?? "").split("@")[0];

  let link: string;
  try {
    link = await admin.auth().generateEmailVerificationLink(email, {
      url: AUTH_CONTINUE_URL,
      handleCodeInApp: false,
    });
  } catch (err) {
    console.error("generateEmailVerificationLink error:", err);
    throw new HttpsError("internal", "Impossible de générer le lien de vérification");
  }

  const subject = "Validez votre adresse e-mail pour Offibox";
  const text = `Bonjour ${displayName},

Cliquez sur le lien ci-dessous pour valider votre adresse e-mail et activer votre compte Offibox :

${link}

Si vous n'êtes pas à l'origine de cette demande, vous pouvez ignorer cet e-mail.

À bientôt,
L'équipe Offibox`;

  const html = `<!DOCTYPE html>
<html>
<head><meta charset="utf-8"></head>
<body style="font-family: sans-serif; line-height: 1.5; color: #334155;">
  <p>Bonjour ${escapeHtml(displayName)},</p>
  <p>Cliquez sur le lien ci-dessous pour valider votre adresse e-mail et activer votre compte Offibox :</p>
  <p><a href="${escapeHtml(link)}" style="color: #5A9094;">Valider mon adresse e-mail</a></p>
  <p style="font-size: 0.9em; color: #64748b;">Si le lien ne s'ouvre pas, copiez-collez cette adresse dans votre navigateur :<br><span style="word-break: break-all;">${escapeHtml(link)}</span></p>
  <p>Si vous n'êtes pas à l'origine de cette demande, vous pouvez ignorer cet e-mail.</p>
  <p>À bientôt,<br>L'équipe Offibox</p>
</body>
</html>`;

  const smtp = getSmtpConfigFromSecrets();
  const delivery = await sendEmail(email, subject, text, html, smtp);
  return { success: true, delivery };
});

/**
 * Envoie un e-mail de réinitialisation de mot de passe en français (lien « Définir le mot de passe »).
 * Utilisable après inscription ou pour « Mot de passe oublié ». Appelable sans être connecté en passant { email }.
 */
export const sendPasswordResetEmailFr = onCall(
  { ...runOpts, secrets: emailSecrets },
  async (request) => {
  const auth = request.auth;
  const data = (request.data as { email?: string } | undefined) ?? {};
  const email = (auth?.token?.email ?? data.email ?? "").toString().trim().toLowerCase();
  if (!email) {
    throw new HttpsError("invalid-argument", "Adresse e-mail requise");
  }

  let link: string;
  try {
    link = await admin.auth().generatePasswordResetLink(email, {
      url: AUTH_CONTINUE_URL,
      handleCodeInApp: false,
    });
  } catch (err) {
    console.error("generatePasswordResetLink error:", err);
    throw new HttpsError("internal", "Impossible de générer le lien");
  }

  const subject = "Définir votre mot de passe Offibox";
  const text = `Bonjour,

Vous avez demandé à définir ou réinitialiser votre mot de passe Offibox. Cliquez sur le lien ci-dessous :

${link}

Si vous n'êtes pas à l'origine de cette demande, vous pouvez ignorer cet e-mail. Le lien expirera sous 1 heure.

À bientôt,
L'équipe Offibox`;

  const html = `<!DOCTYPE html>
<html>
<head><meta charset="utf-8"></head>
<body style="font-family: sans-serif; line-height: 1.5; color: #334155;">
  <p>Bonjour,</p>
  <p>Vous avez demandé à définir ou réinitialiser votre mot de passe Offibox. Cliquez sur le lien ci-dessous :</p>
  <p><a href="${escapeHtml(link)}" style="color: #5A9094;">Définir mon mot de passe</a></p>
  <p style="font-size: 0.9em; color: #64748b;">Si le lien ne s'ouvre pas, copiez-collez cette adresse dans votre navigateur :<br><span style="word-break: break-all;">${escapeHtml(link)}</span></p>
  <p>Si vous n'êtes pas à l'origine de cette demande, vous pouvez ignorer cet e-mail. Le lien expirera sous 1 heure.</p>
  <p>À bientôt,<br>L'équipe Offibox</p>
</body>
</html>`;

  const smtp = getSmtpConfigFromSecrets();
  const delivery = await sendEmail(email, subject, text, html, smtp);
  return { success: true, delivery };
});

function accountEmailFromUserData(data: Record<string, unknown> | undefined): string {
  return normalizeAccountEmail(
    (typeof data?.email === "string" ? data.email : "") ||
      (typeof data?.mail === "string" ? data.mail : "")
  );
}

function apiKeyFromUserData(data: Record<string, unknown> | undefined): string {
  const raw =
    (typeof data?.apiKey === "string" ? data.apiKey : "") ||
    (typeof data?.api_key === "string" ? data.api_key : "");
  return raw.replace(/[\s-]/g, "").trim();
}

async function findUserByAccountEmail(
  email: string
): Promise<{ accountEmail: string; apiKey: string } | null> {
  const typed = normalizeAccountEmail(email);
  if (!typed) return null;
  const db = admin.firestore();
  let data: Record<string, unknown> | undefined;
  let authEmail = typed;
  try {
    const rec = await admin.auth().getUserByEmail(typed);
    authEmail = normalizeAccountEmail(rec.email);
    const doc = await db.collection("users").doc(rec.uid).get();
    if (doc.exists) data = doc.data() as Record<string, unknown>;
  } catch {
    // Pas de compte Auth : recherche Firestore.
  }
  if (!data) {
    for (const field of ["email", "mail"] as const) {
      const snap = await db
        .collection("users")
        .where(field, "==", typed)
        .limit(1)
        .get();
      if (!snap.empty) {
        data = snap.docs[0].data() as Record<string, unknown>;
        break;
      }
    }
  }
  if (!data) return null;
  const accountEmail = accountEmailFromUserData(data) || authEmail;
  const apiKey = apiKeyFromUserData(data);
  return { accountEmail, apiKey };
}

async function sendForgotApiKeyForEmail(typedEmail: string): Promise<{
  success: boolean;
  sent: boolean;
  delivery?: "smtp" | "firestore";
}> {
  const typed = normalizeAccountEmail(typedEmail);
  if (!typed || !typed.includes("@")) {
    throw new HttpsError("invalid-argument", "Adresse e-mail requise");
  }
  const found = await findUserByAccountEmail(typed);
  if (
    !found ||
    !canSendForgotApiKeyEmail({
      typedEmail: typed,
      accountEmail: found.accountEmail,
      apiKey: found.apiKey,
    })
  ) {
    return { success: false, sent: false };
  }
  const { subject, text, html } = buildForgotApiKeyEmail(found.apiKey);
  const smtp = getSmtpConfigFromSecrets();
  const delivery = await sendEmail(typed, subject, text, html, smtp);
  return { success: true, sent: true, delivery };
}

/**
 * Première connexion : « J’ai oublié mon code ».
 * Envoie la clé API uniquement si l’e-mail correspond au compte. Sans auth.
 */
export const sendForgotApiKeyEmail = onCall(
  { ...runOpts, secrets: emailSecrets, invoker: "public" },
  async (request) => {
    const data = (request.data as { email?: string } | undefined) ?? {};
    return sendForgotApiKeyForEmail(
      (data.email ?? "").toString()
    );
  }
);

export const sendForgotApiKeyEmailHttp = onRequest(
  { ...runOpts, secrets: emailSecrets, invoker: "public", cors: true },
  async (req, res) => {
    if (req.method === "OPTIONS") {
      res.status(204).send("");
      return;
    }
    if (req.method !== "POST") {
      res.status(405).json({ error: "Method not allowed" });
      return;
    }
    try {
      const data = unwrapEmailHttpData(req.body) as { email?: string };
      const result = await sendForgotApiKeyForEmail(
        (data.email ?? "").toString()
      );
      res.status(200).json(result);
    } catch (err) {
      console.error("sendForgotApiKeyEmailHttp error:", err);
      const status = httpStatusForEmailError(err);
      res.status(status).json({
        success: false,
        sent: false,
        error: err instanceof Error ? err.message : String(err),
      });
    }
  }
);

/**
 * Formulaire d’adhésion public. PDF envoyé depuis contact@offibox.fr
 * vers offiboxcerpba@gmail.com et laurence.simon@cerpba.fr.
 * Les destinataires ne sont pas choisis par le navigateur.
 */
export const sendAdhesionFormHttp = onRequest(
  {
    ...composeEmailRunOpts,
    region: "us-central1",
    secrets: emailSecrets,
    invoker: "public",
    cors: true,
  },
  async (req, res) => {
    if (req.method === "OPTIONS") {
      res.status(204).send("");
      return;
    }
    if (req.method !== "POST") {
      res.status(405).json({ error: "Method not allowed" });
      return;
    }
    try {
      const input = parseAdhesionForm(unwrapEmailHttpData(req.body));
      const pdf = await adhesionFormPdf(input);
      const text = adhesionFormPlainText(input);
      const smtp = getSmtpConfigFromSecrets();
      const delivery = await sendEmail(
        ADHESION_FORM_RECIPIENT,
        adhesionFormSubject(input),
        text,
        undefined,
        smtp,
        input.mail,
        [{ filename: "formulaire-adhesion.pdf", content: pdf }],
        defaultOffiboxFromHeader()
      );
      res.status(200).json({
        success: true,
        to: ADHESION_FORM_RECIPIENT,
        delivery,
      });
    } catch (err) {
      console.error("sendAdhesionFormHttp error:", err);
      const wrapped =
        err instanceof AdhesionFormError
          ? new HttpsError("invalid-argument", err.message)
          : err;
      const status = httpStatusForEmailError(wrapped);
      res.status(status).json({
        success: false,
        error: wrapped instanceof Error ? wrapped.message : String(wrapped),
      });
    }
  }
);

function escapeHtml(s: string): string {
  return s
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}
