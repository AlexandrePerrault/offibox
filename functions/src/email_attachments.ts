/**
 * Pièces jointes des mails formulaires (Id Box, Contact, compose).
 * Module sans firebase-functions pour rester testable en isolation.
 */

export class EmailAttachmentError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "EmailAttachmentError";
  }
}

export type EmailAttachmentInput = {
  filename?: string;
  name?: string;
  fileName?: string;
  contentBase64?: string;
  content_base64?: string;
  base64?: string;
  content?: string;
  mimeType?: string;
};

export type ParsedEmailAttachment = {
  filename: string;
  content: Buffer;
};

export type NodemailerAttachment = {
  filename: string;
  content: Buffer;
  contentType: string;
};

const MAX_ATTACHMENT_BYTES = 5 * 1024 * 1024;
const MAX_ATTACHMENTS = 3;
const SAFE_ATTACHMENT_EXTENSIONS = new Set([
  ".pdf", ".png", ".jpg", ".jpeg", ".txt", ".csv", ".doc", ".docx",
]);

const MIME_BY_EXT: Record<string, string> = {
  ".pdf": "application/pdf",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".txt": "text/plain",
  ".csv": "text/csv",
  ".doc": "application/msword",
  ".docx":
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
};

export function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/**
 * Corps HTTP Cloud Functions : `{ data: { …, attachments } }` (client Flutter)
 * ou objet nu. Si les PJ sont restées au niveau racine, on les fusionne.
 */
export function unwrapEmailHttpData(body: unknown): Record<string, unknown> {
  let parsed: unknown = body;
  if (typeof parsed === "string") {
    const trimmed = parsed.trim();
    if (!trimmed) return {};
    try {
      parsed = JSON.parse(trimmed);
    } catch {
      return {};
    }
  }
  if (Buffer.isBuffer(parsed) || parsed instanceof Uint8Array) {
    try {
      parsed = JSON.parse(Buffer.from(parsed).toString("utf8"));
    } catch {
      return {};
    }
  }
  if (!isPlainObject(parsed)) return {};
  const inner = parsed.data;
  const base = isPlainObject(inner) ? { ...inner } : { ...parsed };
  if (base.attachments == null && Array.isArray(parsed.attachments)) {
    base.attachments = parsed.attachments;
  }
  return base;
}

function readFilename(a: EmailAttachmentInput): string {
  const raw =
    (typeof a.filename === "string" && a.filename) ||
    (typeof a.fileName === "string" && a.fileName) ||
    (typeof a.name === "string" && a.name) ||
    "";
  return raw.trim();
}

function readBase64(a: EmailAttachmentInput): string {
  const raw =
    (typeof a.contentBase64 === "string" && a.contentBase64) ||
    (typeof a.content_base64 === "string" && a.content_base64) ||
    (typeof a.base64 === "string" && a.base64) ||
    (typeof a.content === "string" && a.content) ||
    "";
  return raw.replace(/\s+/g, "");
}

export function mimeTypeForFilename(filename: string): string {
  const dot = filename.lastIndexOf(".");
  const ext = dot >= 0 ? filename.substring(dot).toLowerCase() : "";
  return MIME_BY_EXT[ext] || "application/octet-stream";
}

export function parseEmailAttachments(raw: unknown): ParsedEmailAttachment[] {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw) || raw.length > MAX_ATTACHMENTS) {
    throw new EmailAttachmentError("Pièces jointes invalides (maximum 3)");
  }
  let total = 0;
  return raw.map((entry) => {
    const a = (entry ?? {}) as EmailAttachmentInput;
    const original = readFilename(a);
    const b64 = readBase64(a);
    if (!original || !b64 || !/^[A-Za-z0-9+/]+={0,2}$/.test(b64)) {
      throw new EmailAttachmentError("Pièce jointe incomplète ou illisible");
    }
    const filename = original
      .split(/[\\/]/)
      .pop()!
      .replace(/[\r\n\u0000-\u001f\u007f"]/g, "_")
      .slice(0, 160);
    const dot = filename.lastIndexOf(".");
    const ext = dot >= 0 ? filename.substring(dot).toLowerCase() : "";
    if (!filename || !SAFE_ATTACHMENT_EXTENSIONS.has(ext)) {
      throw new EmailAttachmentError(
        "Type de pièce jointe non autorisé (PDF, image, texte, CSV ou document Office)"
      );
    }
    const content = Buffer.from(b64, "base64");
    if (content.length === 0) {
      throw new EmailAttachmentError("La pièce jointe est vide");
    }
    total += content.length;
    if (content.length > MAX_ATTACHMENT_BYTES || total > MAX_ATTACHMENT_BYTES) {
      throw new EmailAttachmentError("Pièce jointe trop volumineuse (max. 5 Mo)");
    }
    return { filename, content };
  });
}

export function toNodemailerAttachments(
  attachments?: ParsedEmailAttachment[] | null
): NodemailerAttachment[] {
  if (!attachments || attachments.length === 0) return [];
  return attachments.map((a) => ({
    filename: a.filename,
    content: a.content,
    contentType: mimeTypeForFilename(a.filename),
  }));
}

/** Refuse d’envoyer un mail « réussi » si une PJ a été fournie mais n’est pas prête pour SMTP. */
export function nodemailerAttachmentsOrThrow(
  attachments?: ParsedEmailAttachment[] | null
): NodemailerAttachment[] {
  const prepared = toNodemailerAttachments(attachments);
  if ((attachments?.length ?? 0) > 0 && prepared.length !== attachments!.length) {
    throw new EmailAttachmentError(
      "Envoi avec pièce jointe indisponible (SMTP non configuré)."
    );
  }
  return prepared;
}
